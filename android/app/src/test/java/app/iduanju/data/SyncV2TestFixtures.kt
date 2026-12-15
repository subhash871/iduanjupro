package app.iduanju.data

import app.iduanju.core.sync.SyncDocument
import app.iduanju.core.sync.SyncV2Deflate
import app.iduanju.core.sync.SyncV2Manifest
import org.json.JSONObject

/** 内存 transport：记录每次读写，可注入 412 与前一代 manifest。 */
internal class FakeSyncV2Transport : SyncV2Transport {
    class Put(val relative: String, val precondition: UploadPrecondition, val succeeded: Boolean)

    val log = ArrayList<String>()
    var v1Bytes: ByteArray? = null
    var v1Writes = 0
    val puts = ArrayList<Put>()
    val deleted = ArrayList<String>()
    private val files = LinkedHashMap<String, ByteArray>()
    private val blobs = LinkedHashMap<String, ByteArray>()
    private var manifestEtag: String? = null
    private var pendingManifestConflicts = 0
    private var version = 0
    /** 用于断言网络读写不发生在协程所在线程（Android 上即主线程）。 */
    var forbiddenThread: Thread? = null

    private fun checkThread() {
        check(Thread.currentThread() !== forbiddenThread) { "transport 不得在调用方线程上执行网络读写" }
    }

    fun storeV1(bytes: ByteArray) {
        v1Bytes = bytes
    }

    fun putRawFile(relative: String, bytes: ByteArray) {
        files[relative] = bytes
        if (relative == SyncV2Manifest.MANIFEST_PATH) manifestEtag = etag()
    }

    fun manifestBytes(): ByteArray? = files[SyncV2Manifest.MANIFEST_PATH]

    fun previousBytes(): ByteArray? = files[SyncV2Manifest.PREVIOUS_PATH]

    fun blobRaw(sha: String): ByteArray = SyncV2Deflate.inflate(requireNotNull(blobs[sha]))

    /** 由云端 manifest + blob 还原完整归档（断言跨端元数据用）。 */
    fun archive(): JSONObject {
        val manifest = SyncV2Manifest.decode(requireNotNull(files[SyncV2Manifest.MANIFEST_PATH]))
        val segments = SyncV2Manifest.SEGMENT_NAMES.associateWith { blobRaw(manifest.segment(it).sha256) }
        return app.iduanju.core.sync.SyncV2Archive.join(segments)
    }

    fun hasBlob(sha: String): Boolean = blobs.containsKey(sha)

    /** 清空读写记录，保留云端内容与缓存。 */
    fun reset() {
        log.clear()
        puts.clear()
        deleted.clear()
    }

    fun blobPuts(): List<Put> = puts.filter { it.relative.startsWith(SyncV2Manifest.BLOBS_DIR) }

    fun failNextManifestPuts(count: Int) {
        pendingManifestConflicts = count
    }

    override fun getManifest(): RemoteSnapshot? {
        checkThread()
        log += "GET manifest"
        val bytes = files[SyncV2Manifest.MANIFEST_PATH] ?: return null
        return RemoteSnapshot(bytes, manifestEtag)
    }

    override fun getPreviousManifest(): RemoteSnapshot? {
        checkThread()
        log += "GET previous"
        return files[SyncV2Manifest.PREVIOUS_PATH]?.let { RemoteSnapshot(it, null) }
    }

    override fun getBlob(sha256: String): ByteArray? {
        checkThread()
        log += "GET blob $sha256"
        return blobs[sha256]
    }

    override fun putBlob(sha256: String, bytes: ByteArray): Boolean {
        checkThread()
        log += "PUT blob $sha256"
        puts += Put("${SyncV2Manifest.BLOBS_DIR}/$sha256", UploadPrecondition.None, true)
        blobs[sha256] = bytes
        return true
    }

    override fun putFile(relative: String, bytes: ByteArray, precondition: UploadPrecondition): Boolean {
        checkThread()
        val conflict = relative == SyncV2Manifest.MANIFEST_PATH && pendingManifestConflicts > 0
        if (conflict) pendingManifestConflicts--
        log += "PUT $relative ${preconditionLabel(precondition)}${if (conflict) " -> 412" else ""}"
        puts += Put(relative, precondition, !conflict)
        if (conflict) return false
        files[relative] = bytes
        if (relative == SyncV2Manifest.MANIFEST_PATH) {
            version++
            manifestEtag = etag()
        }
        return true
    }

    override fun deleteBlob(sha256: String) {
        checkThread()
        log += "DELETE $sha256"
        deleted += sha256
        blobs.remove(sha256)
    }

    override fun getV1(): RemoteSnapshot? {
        checkThread()
        log += "GET v1"
        return v1Bytes?.let { RemoteSnapshot(it, "\"v1\"") }
    }

    private fun etag(): String = "\"m$version\""

    private fun preconditionLabel(precondition: UploadPrecondition): String = when (precondition) {
        is UploadPrecondition.IfMatch -> "If-Match=${precondition.etag}"
        UploadPrecondition.IfAbsent -> "If-None-Match=*"
        UploadPrecondition.None -> "none"
    }
}

/** 假归档层：L 由测试改的 archive 决定，合并/恢复只记录调用。 */
internal class FakeSyncV2Gateway(val archive: JSONObject) : SyncV2Gateway {
    var base: SyncDocument? = null
    var savedBase: SyncDocument? = null
    var restoredRoot: JSONObject? = null
    var lastExportCarryover: AppBackup.RemoteCarryover? = null

    override suspend fun localDoc(): SyncDocument = docOf(archive)

    override suspend fun docOf(root: JSONObject): SyncDocument = SyncDocument()

    override suspend fun baseDoc(requireV2: Boolean): SyncDocument? = base

    override suspend fun merge(local: SyncDocument, base: SyncDocument?, remote: SyncDocument): SyncDocument = SyncDocument()

    override suspend fun applyMerged(remoteRoot: JSONObject, local: SyncDocument, merged: SyncDocument): AppBackup.RestoreSummary {
        restoredRoot = remoteRoot
        return AppBackup.RestoreSummary()
    }

    override suspend fun stampTombstones(
        root: JSONObject,
        tombstones: Map<String, Map<String, Long>>,
    ): Pair<SyncDocument, Map<String, Map<String, Long>>> = SyncDocument() to tombstones

    override suspend fun saveBase(doc: SyncDocument, tombstones: Map<String, Map<String, Long>>) {
        savedBase = doc
    }

    override suspend fun export(carryover: AppBackup.RemoteCarryover?): JSONObject {
        lastExportCarryover = carryover
        val root = JSONObject(archive.toString())
        carryover?.defaultsPlistBase64?.let { root.put("defaultsPlistBase64", it) }
        carryover?.extraNovelFiles?.forEach { (path, data) ->
            val novels = root.optJSONObject("novelFiles") ?: JSONObject().also { root.put("novelFiles", it) }
            if (!novels.has(path)) novels.put(path, data)
        }
        return root
    }

    override fun isBackupArchive(bytes: ByteArray): Boolean = bytes.isNotEmpty() && bytes[0] == '{'.code.toByte()

    override fun parseArchive(bytes: ByteArray): JSONObject = JSONObject(String(bytes, Charsets.UTF_8))
}
