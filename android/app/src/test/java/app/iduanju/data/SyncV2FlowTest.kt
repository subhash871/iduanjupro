package app.iduanju.data

import app.iduanju.core.sync.SyncV2BlobCache
import app.iduanju.core.sync.SyncV2Canonical
import app.iduanju.core.sync.SyncV2Deflate
import app.iduanju.core.sync.SyncV2Manifest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import kotlinx.coroutines.asCoroutineDispatcher
import java.io.File
import java.nio.file.Files

/**
 * 完整 v2 流程（`SyncV2Flow`）在 JVM 上的行为：内存 transport + 假归档层。
 * 覆盖共用用例之外的真实交互：v1 回退、只传变化段、只下载缺段、缓存命中、无变化零 PUT、412 整轮重来、两代清理。
 */
class SyncV2FlowTest {

    private val transport = FakeSyncV2Transport()
    private lateinit var cacheDir: File
    private lateinit var cache: SyncV2BlobCache
    private lateinit var gateway: FakeSyncV2Gateway
    private lateinit var flow: SyncV2Flow

    @Before fun setUp() {
        cacheDir = Files.createTempDirectory("syncv2-flow").toFile()
        cache = SyncV2BlobCache(cacheDir)
        gateway = FakeSyncV2Gateway(archive())
        flow = SyncV2Flow(transport, gateway, cache)
    }

    @Test
    fun readsV1WhenManifestMissingThenWritesV2AndKeepsV1Untouched() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        val outcome = flow.syncNow()

        assertTrue("从 v1 迁移应算合并过远端", outcome.hasMergedRemote)
        assertEquals(listOf("GET manifest", "GET v1"), transport.log.take(2))
        assertTrue("v1 文件不得被修改", transport.v1Writes == 0)
        val manifestPut = transport.puts.last()
        assertEquals(SyncV2Manifest.MANIFEST_PATH, manifestPut.relative)
        assertEquals(UploadPrecondition.IfAbsent, manifestPut.precondition)
        assertEquals("首次创建要传六段", 6, transport.blobPuts().size)
        assertNotNull(transport.manifestBytes())
    }

    @Test
    fun unchangedSecondSyncDoesZeroPut() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        flow.syncNow()
        transport.reset()

        flow.syncNow()

        assertTrue("无变化不得有任何 PUT：${transport.log}", transport.log.none { it.startsWith("PUT") })
        assertTrue("无变化也不应重复下载：${transport.log}", transport.log.none { it.startsWith("GET blob") })
    }

    @Test
    fun onlyChangedSegmentIsUploaded() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        flow.syncNow()
        transport.reset()

        gateway.archive.getJSONObject("portable").put("adultUnlocked", true)
        flow.syncNow()

        val segmentPuts = transport.blobPuts().map { nameOfBlob(it.relative.removePrefix("${SyncV2Manifest.BLOBS_DIR}/")) }
        assertEquals("只应上传 portable 段，实际 $segmentPuts", listOf("portable"), segmentPuts)
        val manifestPut = transport.puts.last()
        assertEquals(SyncV2Manifest.MANIFEST_PATH, manifestPut.relative)
        assertTrue("有变化时提交 manifest 必须带 If-Match", manifestPut.precondition is UploadPrecondition.IfMatch)
    }

    @Test
    fun onlyCacheMissingSegmentIsDownloaded() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        flow.syncNow()
        val manifest = requireNotNull(transport.manifestBytes()).let { SyncV2Manifest.decode(it) }
        cacheDir.deleteRecursively()
        cacheDir.mkdirs()
        // 只有 legado 段缺缓存，其余五段预先放好
        SyncV2Manifest.SEGMENT_NAMES.filter { it != "legado" }.forEach { name ->
            val raw = transport.blobRaw(manifest.segment(name).sha256)
            cache.store(raw)
        }
        transport.reset()

        flow.syncNow()

        assertEquals(
            "只应下载缺缓存的段",
            listOf(manifest.segment("legado").sha256),
            transport.log.filter { it.startsWith("GET blob") }.map { it.removePrefix("GET blob ") },
        )
    }

    @Test
    fun cacheHitAvoidsDownloadAndUpload() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        flow.syncNow()
        transport.reset()

        flow.syncNow()

        assertTrue(transport.log.none { it.startsWith("GET blob") })
        assertTrue(transport.log.none { it.startsWith("PUT") })
        assertEquals(6, cache.hashes().size)
    }

    @Test
    fun initialUploadWhenNothingIsRemote() = runBlockingTest {
        val outcome = flow.syncNow()

        assertFalse("首次上传不应算合并远端", outcome.hasMergedRemote)
        assertEquals(6, transport.blobPuts().size)
        assertEquals(UploadPrecondition.IfAbsent, transport.puts.last().precondition)
        assertEquals(null, transport.v1Bytes)
    }

    @Test
    fun manifest412RetriesWholeRoundThenCommits() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        flow.syncNow()
        transport.reset()
        gateway.archive.getJSONObject("portable").put("adultUnlocked", true)
        transport.failNextManifestPuts(1)

        flow.syncNow()

        val manifestPuts = transport.puts.filter { it.relative == SyncV2Manifest.MANIFEST_PATH }
        assertEquals("412 后应整轮重来：$manifestPuts", 2, manifestPuts.size)
        assertTrue("第二次提交应成功", manifestPuts.last().succeeded)
    }

    @Test
    fun corruptManifestNeverFallsBackToV1() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        transport.putRawFile(SyncV2Manifest.MANIFEST_PATH, "{broken".toByteArray())
        try {
            flow.syncNow()
            fail("损坏的 manifest 必须报错")
        } catch (e: WebDAVSync.SyncException) {
            assertTrue(e.message.orEmpty(), e.message.orEmpty().contains("清单"))
        }
        assertTrue(transport.puts.isEmpty())
        assertEquals(0, transport.v1Writes)
    }

    @Test
    fun twoGenerationCleanupDeletesOnlyOrphans() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        flow.syncNow()
        val first = manifest()
        gateway.archive.getJSONObject("portable").put("adultUnlocked", true)
        flow.syncNow()
        val second = manifest()
        gateway.archive.put("androidPrefsBase64", b64("{\"idj\":{\"stv.danmaku.opacity\":{\"t\":\"i\",\"v\":40}}}"))
        transport.reset()

        flow.syncNow()

        val current = manifest()
        val orphan = first.segment("portable").sha256
        assertEquals("只删除前一代独有的 blob", listOf(orphan), transport.deleted)
        assertFalse(transport.hasBlob(orphan))
        assertTrue("仍被当前引用的段不得删除", current.blobHashes().all { transport.hasBlob(it) })
        assertTrue("仍被前一代引用的段不得删除", second.blobHashes().all { transport.hasBlob(it) })
        val previous = transport.previousBytes()
        assertEquals("previous 应被覆盖为更新前的当前 manifest", String(second.encode(), Charsets.UTF_8), String(requireNotNull(previous), Charsets.UTF_8))
        assertNotNull("前一代引用的段仍要留在本地缓存", cache.read(orphan, first.segment("portable").bytes))
    }

    @Test
    fun adStripChangeOnlyUploadsPortable() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        flow.syncNow()
        transport.reset()
        // 真机上 adStripEnabled 同时写 portable.adStripEnabled 与原生 idj/stv.hls.adstrip
        gateway.archive.getJSONObject("portable").put("adStripEnabled", false)
        gateway.archive.put("androidPrefsBase64", b64("{\"idj\":{\"stv.hls.adstrip\":{\"t\":\"b\",\"v\":false},\"stv.danmaku.opacity\":{\"t\":\"i\",\"v\":80}}}"))
        flow.syncNow()

        val segmentPuts = transport.blobPuts().map { nameOfBlob(it.relative.removePrefix("${SyncV2Manifest.BLOBS_DIR}/")) }
        assertEquals("只应上传 portable 段（原生重复键已剪枝），实际 $segmentPuts", listOf("portable"), segmentPuts)
    }

    @Test
    fun pushOnlyKeepsPeerSegmentsAndSkipsUnchangedPut() = runBlockingTest {
        val peer = remoteArchive()
            .put("defaultsPlistBase64", b64("peer-plist"))
            .put("novelFiles", org.json.JSONObject().put("ios/book.epub", b64("epub")))
        transport.storeV1(textBytes(peer))
        flow.syncNow()
        transport.reset()

        assertEquals("无变化时仅上传必须零 PUT", 0, flow.pushOnly())
        assertTrue("仅上传零变化不得有任何 PUT：${transport.log}", transport.log.none { it.startsWith("PUT") })
        assertNotNull("pushOnly 也要保留对端 plist", gateway.lastExportCarryover?.defaultsPlistBase64)
        assertTrue("pushOnly 也要保留对端小说文件", gateway.lastExportCarryover?.extraNovelFiles?.containsKey("ios/book.epub") == true)
    }

    @Test
    fun keepsPeerCreatedAtAndAppVersionThenSecondRoundIsZeroPut() = runBlockingTest {
        val peer = remoteArchive().put("createdAt", PEER_CREATED_AT).put("appVersion", PEER_APP_VERSION)
        transport.storeV1(textBytes(peer))
        flow.syncNow()

        val cloud = transport.archive()
        assertEquals("首轮上传要保留对端 createdAt", SyncV2Canonical.of(PEER_CREATED_AT), SyncV2Canonical.of(cloud.opt("createdAt")))
        assertEquals("首轮上传要保留对端 appVersion", PEER_APP_VERSION, cloud.optString("appVersion"))

        transport.reset()
        flow.syncNow()
        assertTrue("第二轮零 PUT，实际 ${transport.log}", transport.log.none { it.startsWith("PUT") })
        assertEquals(SyncV2Canonical.of(PEER_CREATED_AT), SyncV2Canonical.of(transport.archive().opt("createdAt")))
    }

    @Test
    fun transportNeverRunsOnTheCallerThread() = runBlockingTest {
        // 模拟 UI：flow 在「主线程」协程里跑，网络读写必须切到 IO，否则 Android 会抛 NetworkOnMainThreadException
        val executor = java.util.concurrent.Executors.newSingleThreadExecutor()
        try {
            kotlinx.coroutines.withContext(executor.asCoroutineDispatcher()) {
                transport.forbiddenThread = Thread.currentThread()
                transport.storeV1(textBytes(remoteArchive()))
                flow.syncNow()
                transport.reset()
                gateway.archive.getJSONObject("portable").put("adultUnlocked", true)
                flow.syncNow()
            }
        } finally {
            executor.shutdown()
        }
        assertTrue(transport.log.any { it.startsWith("PUT") })
    }

    @Test
    fun pullOnlyNeverWrites() = runBlockingTest {
        transport.storeV1(textBytes(remoteArchive()))
        flow.syncNow()
        transport.reset()

        flow.pullOnly()

        assertTrue("仅拉取不得 PUT/DELETE：${transport.log}", transport.log.none { it.startsWith("PUT") || it.startsWith("DELETE") })
    }

    private fun manifest(): SyncV2Manifest = SyncV2Manifest.decode(requireNotNull(transport.manifestBytes()))

    private fun nameOfBlob(sha: String): String {
        val manifest = requireNotNull(transport.manifestBytes()).let { SyncV2Manifest.decode(it) }
        return SyncV2Manifest.SEGMENT_NAMES.firstOrNull { manifest.segment(it).sha256 == sha } ?: sha
    }

    private fun runBlockingTest(block: suspend () -> Unit) = kotlinx.coroutines.runBlocking { block() }

    private fun textBytes(json: JSONObject): ByteArray = json.toString().toByteArray(Charsets.UTF_8)

    private fun remoteArchive(): JSONObject = archive().put("portable", JSONObject().put("adultUnlocked", false))

    private fun archive(): JSONObject = JSONObject()
        .put("magic", "idjbackup-v1")
        .put("version", 1)
        .put("createdAt", 700000000.0)
        .put("appVersion", "1.6")
        .put("portable", JSONObject().put("adultUnlocked", false).put("cmsSites", JSONArray()))
        .put("androidPrefsBase64", b64("{\"idj\":{\"stv.danmaku.opacity\":{\"t\":\"i\",\"v\":80}}}"))
        .put("pluginFiles", JSONObject())
        .put("tvboxFiles", JSONObject().put("tvbox_store_v2.json", b64("{}")))
        .put("novelFiles", JSONObject().put("android-books/a/book.json", b64("{}")))
        .put("legadoSourcesBase64", b64("[]"))

    private fun b64(text: String): String = java.util.Base64.getEncoder().encodeToString(text.toByteArray(Charsets.UTF_8))

    private companion object {
        const val PEER_CREATED_AT = 123456789.5
        const val PEER_APP_VERSION = "0.9-peer"
    }
}
