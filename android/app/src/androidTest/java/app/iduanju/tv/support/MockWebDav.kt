package app.iduanju.tv.support

import android.util.Base64
import app.iduanju.core.sync.SyncV2Archive
import app.iduanju.core.sync.SyncV2Deflate
import app.iduanju.core.sync.SyncV2Hash
import app.iduanju.core.sync.SyncV2Manifest
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.json.JSONObject

/** 一次 PUT 的记录：路径、条件头与响应码。 */
data class PutRecord(val path: String, val condition: String, val code: Int)

/**
 * 测试进程内模拟的 WebDAV 服务器（开发说明 §6）：PROPFIND(Depth 0) / MKCOL / GET / PUT / DELETE，
 * 校验 Basic 认证；v1 `sync.idjbackup` 由 [seed] 写入，v2 `sync2/` 由 [seedV2] / [writeV2] 写入。
 * GET 返回强 ETag，PUT 校验 If-Match / If-None-Match（不符返回 412）；[failNextPuts] 模拟另一台设备抢先上传。
 */
class MockWebDav(username: String, password: String) {
    val server = MockWebServer()
    private val auth = "Basic " + Base64.encodeToString("$username:$password".toByteArray(), Base64.NO_WRAP)
    private val files = HashMap<String, ByteArray>()
    private val versions = HashMap<String, Int>()
    private val collections = HashSet<String>()
    private var pendingConflicts = 0
    val requests = ArrayList<String>()
    /** 每次 PUT：路径、条件头（`If-Match=…` / `If-None-Match=*` / `none`）与响应码。 */
    val putLog = ArrayList<PutRecord>()
    val putConditions get() = putLog.map { "${it.path} ${it.condition} -> ${it.code}" }
    /** 被 DELETE 的路径（两代清理断言用）。 */
    val deletedPaths = ArrayList<String>()

    /** 启动并返回根地址（带 /dav/ 路径）。 */
    fun start(): String {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse = synchronized(this@MockWebDav) { respond(request) }
        }
        server.start()
        return server.url("/dav/").toString()
    }

    private fun respond(request: RecordedRequest): MockResponse {
        val path = request.path.orEmpty().substringBefore('?')
        requests += "${request.method} $path"
        if (request.getHeader("Authorization") != auth) return MockResponse().setResponseCode(401)
        val body = request.body.readByteArray()
        return when (request.method) {
            "PROPFIND" -> if (path.trimEnd('/') in collections || path in files) MockResponse().setResponseCode(207) else MockResponse().setResponseCode(404)
            "MKCOL" -> { collections += path.trimEnd('/'); MockResponse().setResponseCode(201) }
            "GET" -> files[path]?.let { MockResponse().setResponseCode(200).setHeader("ETag", etagOf(path)).setBody(okio.Buffer().write(it)) }
                ?: MockResponse().setResponseCode(404)
            "PUT" -> put(path, body, request)
            "DELETE" -> delete(path)
            else -> MockResponse().setResponseCode(405)
        }
    }

    private fun put(path: String, body: ByteArray, request: RecordedRequest): MockResponse {
        val ifMatch = request.getHeader("If-Match")
        val ifNoneMatch = request.getHeader("If-None-Match")
        val condition = when {
            ifMatch != null -> "If-Match=$ifMatch"
            ifNoneMatch != null -> "If-None-Match=$ifNoneMatch"
            else -> "none"
        }
        // 只对 manifest 注入冲突：段 blob 是内容寻址的无条件写入，真实服务器不会对它返回 412
        val isManifest = path.endsWith(MANIFEST_PATH)
        val injected = isManifest && pendingConflicts > 0
        if (injected) pendingConflicts--
        val isConflict = injected ||
            (ifMatch != null && (path !in files || ifMatch != etagOf(path))) ||
            (ifNoneMatch == "*" && path in files)
        putLog += PutRecord(path, condition, if (isConflict) PRECONDITION_FAILED else NO_CONTENT)
        if (isConflict) return MockResponse().setResponseCode(PRECONDITION_FAILED)
        store(path, body)
        return MockResponse().setResponseCode(NO_CONTENT)
    }

    private fun delete(path: String): MockResponse {
        val existed = files.remove(path) != null
        deletedPaths += path
        return MockResponse().setResponseCode(if (existed) NO_CONTENT else 404)
    }

    private fun store(path: String, body: ByteArray) {
        files[path] = body
        versions[path] = (versions[path] ?: 0) + 1
    }

    private fun etagOf(path: String): String = "\"v${versions[path] ?: 0}\""

    /** 云端初始文件：一份带有「另一台设备」进度的快照（复刻原型里 iPhone 那条进度）。 */
    @Synchronized
    fun seed(body: ByteArray) {
        seedFolder()
        store(CLOUD_PATH, body)
    }

    /** 只建目录、不放同步文件（云端尚无文件）。 */
    @Synchronized
    fun seedFolder() {
        collections += "/dav"
        collections += "/dav/iDuanJu"
    }

    /** 另一台设备上传了新文件：内容替换，ETag 随之变化。 */
    @Synchronized
    fun replaceCloudFile(body: ByteArray) = store(CLOUD_PATH, body)

    /** 接下来 [count] 次 manifest PUT 返回 412，模拟同步期间被其他设备抢先改了云端文件（blob 不受影响）。 */
    @Synchronized
    fun failNextPuts(count: Int) {
        pendingConflicts = count
    }

    /** 云端当前的 v1 同步文件（没有则 null）。 */
    @Synchronized
    fun cloudFile(): ByteArray? = files[CLOUD_PATH]

    /** 写入 v2：六段（压缩）+ 当前 manifest（不写 previous）。 */
    @Synchronized
    fun writeV2(archive: JSONObject) {
        seedFolder()
        val segments = SyncV2Archive.split(archive)
        val manifest = SyncV2Archive.describe(segments)
        segments.forEach { (_, raw) ->
            store(BLOB_PREFIX + SyncV2Hash.of(raw), SyncV2Deflate.deflate(raw))
        }
        store(MANIFEST_PATH, manifest.encode())
    }

    @Synchronized
    fun seedV2(archive: JSONObject) = writeV2(archive)

    /** 从云端 v2 还原完整归档；没有 manifest 返回 null。 */
    @Synchronized
    fun v2Archive(): JSONObject? {
        val manifest = files[MANIFEST_PATH]?.let { SyncV2Manifest.decode(it) } ?: return null
        val segments = SyncV2Manifest.SEGMENT_NAMES.associateWith { name ->
            val descriptor = manifest.segment(name)
            val blob = files[BLOB_PREFIX + descriptor.sha256] ?: error("云端缺少段 ${name} 的 blob")
            SyncV2Deflate.inflate(blob)
        }
        return SyncV2Archive.join(segments)
    }

    /** 模拟另一台设备改了云端 v2 内容：重写 blob 与 manifest（ETag 随之变化）。 */
    @Synchronized
    fun editV2(change: (JSONObject) -> Unit) {
        val archive = requireNotNull(v2Archive()) { "云端没有 v2 数据" }
        change(archive)
        writeV2(archive)
    }

    /** 云端保存的前一代 manifest（两代保留断言用）。 */
    @Synchronized
    fun previousManifestBytes(): ByteArray? = files[PREVIOUS_PATH]

    /** 云端 v2 manifest 里的六段描述符（下载/清理断言用）。 */
    @Synchronized
    fun manifest(): SyncV2Manifest? = files[MANIFEST_PATH]?.let { SyncV2Manifest.decode(it) }

    @Synchronized
    fun hasBlob(sha256: String): Boolean = files.containsKey(BLOB_PREFIX + sha256)

    /** 云端某段的未压缩内容（打印/校验段差异用）。 */
    @Synchronized
    fun blobBytes(sha256: String): ByteArray? = files[BLOB_PREFIX + sha256]?.let { SyncV2Deflate.inflate(it) }

    fun shutdown() = server.shutdown()

    companion object {
        const val CLOUD_PATH = "/dav/iDuanJu/sync.idjbackup"
        const val MANIFEST_PATH = "/dav/iDuanJu/sync2/manifest.json"
        const val PREVIOUS_PATH = "/dav/iDuanJu/sync2/manifest.previous.json"
        const val BLOB_PREFIX = "/dav/iDuanJu/sync2/blobs/"
        private const val PRECONDITION_FAILED = 412
        private const val NO_CONTENT = 204

        /** 便携 JSON 里一条观看进度（与 AppBackup.buildPortable 的 progress 项一致）。 */
        fun progressJson(sid: String, title: String, episode: Int, seconds: Double, duration: Double, updatedAt: Long): JSONObject = JSONObject()
            .put("sid", sid).put("title", title).put("cover", "").put("epIndex", episode - 1).put("ep", episode)
            .put("sec", seconds).put("dur", duration).put("updatedAtMs", updatedAt).put("epTitle", "").put("epGroup", "")
    }
}
