package app.iduanju.data

import app.iduanju.core.sync.SyncBaseline
import app.iduanju.core.sync.SyncDocument
import java.io.File

/** 云端同步文件及其强 ETag（弱 ETag 不能用于 If-Match，记为 null）。 */
internal class RemoteSnapshot(val bytes: ByteArray, val etag: String?)

/** 上传时的前置条件。 */
internal sealed interface UploadPrecondition {
    /** 无条件覆盖（仅上传，或服务器没给 ETag）。 */
    data object None : UploadPrecondition

    data class IfMatch(val etag: String) : UploadPrecondition

    /** 云端原本没有文件：If-None-Match: *。 */
    data object IfAbsent : UploadPrecondition
}

/** 本地基线 `filesDir/sync-base.json`：不上传；目标不一致或读不出来时视为没有基线。 */
internal class SyncBaseStore(private val file: File) {
    fun load(target: String, requireV2: Boolean = false): SyncDocument? =
        runCatching { file.takeIf { it.isFile }?.readText()?.let { SyncBaseline.decode(it, target, requireV2) } }.getOrNull()

    fun save(doc: SyncDocument, target: String) {
        val tmp = File(file.path + ".tmp")
        tmp.writeText(SyncBaseline.encode(SyncBaseline.hash(doc), target))
        if (!tmp.renameTo(file)) { file.delete(); tmp.renameTo(file) }
    }

    fun clear() {
        file.delete()
    }

    companion object {
        const val FILE_NAME = "sync-base.json"
    }
}

/** 一轮同步的结果。 */
internal data class SyncOutcome(
    val hasMergedRemote: Boolean,
    val books: Int,
    val pulled: List<WatchProgress>,
)
