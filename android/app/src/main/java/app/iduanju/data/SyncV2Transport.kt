package app.iduanju.data

import app.iduanju.core.sync.SyncV2Manifest
import okhttp3.HttpUrl

/**
 * 同步 v2 的远端读写（规格「路径与兼容」）：`sync2/manifest.json`、`sync2/manifest.previous.json`、
 * `sync2/blobs/<sha256>`；`sync.idjbackup` 只读兼容。
 */
internal interface SyncV2Transport {
    /** 当前 manifest；404 返回 null。 */
    fun getManifest(): RemoteSnapshot?

    /** 前一代 manifest；404 返回 null。 */
    fun getPreviousManifest(): RemoteSnapshot?

    /** 段压缩 blob；404 返回 null。 */
    fun getBlob(sha256: String): ByteArray?

    /** 写入段 blob；412 返回 false（整轮重来）。 */
    fun putBlob(sha256: String, bytes: ByteArray): Boolean

    /** 写入 `sync2/` 下的文件；412 返回 false。 */
    fun putFile(relative: String, bytes: ByteArray, precondition: UploadPrecondition): Boolean

    /** 删除不再被两代 manifest 引用的 blob；404 不算失败。 */
    fun deleteBlob(sha256: String)

    /** v1 单文件归档（只读回退）；404 返回 null。 */
    fun getV1(): RemoteSnapshot?
}

/** WebDAV 实现：路径由「服务器 + 远程目录」拼出，鉴权与重定向沿用 [WebDAVSync] 的同一个请求器。 */
internal class WebDavSyncV2Transport(private val target: WebDAVSync.Target) : SyncV2Transport {
    private var foldersReady = false

    override fun getManifest(): RemoteSnapshot? = readFile(SyncV2Manifest.MANIFEST_PATH)

    override fun getPreviousManifest(): RemoteSnapshot? = readFile(SyncV2Manifest.PREVIOUS_PATH)

    override fun getBlob(sha256: String): ByteArray? = readFile("${SyncV2Manifest.BLOBS_DIR}/$sha256")?.bytes

    override fun putBlob(sha256: String, bytes: ByteArray): Boolean {
        ensureFolders()
        return writeFile("${SyncV2Manifest.BLOBS_DIR}/$sha256", bytes, UploadPrecondition.None)
    }

    override fun putFile(relative: String, bytes: ByteArray, precondition: UploadPrecondition): Boolean = writeFile(relative, bytes, precondition)

    override fun deleteBlob(sha256: String) {
        WebDAVSync.executeSameHost(fileUrl("${SyncV2Manifest.BLOBS_DIR}/$sha256"), "DELETE", target.authHeader)
    }

    override fun getV1(): RemoteSnapshot? = WebDAVSync.getFile(target)

    private fun readFile(relative: String): RemoteSnapshot? {
        val response = WebDAVSync.executeSameHost(fileUrl(relative), "GET", target.authHeader)
        when {
            response.code == HTTP_NOT_FOUND -> return null
            response.code == HTTP_UNAUTHORIZED || response.code == HTTP_FORBIDDEN ->
                throw WebDAVSync.SyncException("WebDAV 鉴权失败（${response.code}），请检查账号与应用专用密码")
            response.code !in 200..299 -> throw WebDAVSync.SyncException("读取云端同步文件失败（HTTP ${response.code}）")
        }
        return RemoteSnapshot(response.body, response.etag?.takeUnless { it.startsWith("W/") })
    }

    private fun writeFile(relative: String, bytes: ByteArray, precondition: UploadPrecondition): Boolean {
        val headers = linkedMapOf("Content-Type" to "application/octet-stream")
        when (precondition) {
            is UploadPrecondition.IfMatch -> headers["If-Match"] = precondition.etag
            UploadPrecondition.IfAbsent -> headers["If-None-Match"] = "*"
            UploadPrecondition.None -> Unit
        }
        val response = WebDAVSync.executeSameHost(fileUrl(relative), "PUT", target.authHeader, bodyBytes = bytes, headers = headers)
        if (response.code == HTTP_PRECONDITION_FAILED) return false
        if (response.code == HTTP_UNAUTHORIZED || response.code == HTTP_FORBIDDEN) {
            throw WebDAVSync.SyncException("WebDAV 鉴权失败（${response.code}），请检查账号与应用专用密码")
        }
        if (response.code !in 200..299) throw WebDAVSync.SyncException("写入云端同步文件失败（HTTP ${response.code}）")
        return true
    }

    /** 首次写入前建 `sync2/` 与 `sync2/blobs/`；已存在（405）忽略。 */
    private fun ensureFolders() {
        if (foldersReady) return
        createCollection(listOf("sync2"))
        createCollection(listOf("sync2", "blobs"))
        foldersReady = true
    }

    private fun createCollection(segments: List<String>) {
        val response = WebDAVSync.executeSameHost(collectionUrl(segments), "MKCOL", target.authHeader)
        if (response.code == HTTP_UNAUTHORIZED || response.code == HTTP_FORBIDDEN) {
            throw WebDAVSync.SyncException("WebDAV 鉴权失败（${response.code}），请检查账号与应用专用密码")
        }
    }

    private fun collectionUrl(extra: List<String>): HttpUrl = buildUrl(extra, trailingSlash = true)

    private fun fileUrl(relative: String): HttpUrl = buildUrl(relative.split('/'), trailingSlash = false)

    private fun buildUrl(extra: List<String>, trailingSlash: Boolean): HttpUrl {
        val builder = target.baseUrl.newBuilder()
        target.folderSegments.forEach { builder.addPathSegment(it) }
        extra.filter { it.isNotEmpty() }.forEach { builder.addPathSegment(it) }
        if (trailingSlash) builder.addPathSegment("")
        return builder.build()
    }

    private companion object {
        const val HTTP_NOT_FOUND = 404
        const val HTTP_UNAUTHORIZED = 401
        const val HTTP_FORBIDDEN = 403
        const val HTTP_PRECONDITION_FAILED = 412
    }
}
