package app.iduanju.core.sync

import java.io.File

/**
 * 本地 blob 缓存（规格「本地缓存」）：目录里一个段一个文件，文件名是段原始字节的 SHA-256，
 * 内容是**未压缩**段原始字节。读取时核对文件名哈希、内容哈希与 manifest 的 `bytes`，
 * 损坏按未命中处理并覆盖；写入原子化。
 */
class SyncV2BlobCache(private val root: File) {

    /** 命中返回原始字节；文件名/内容/长度任一不符都删除该文件并返回 null。 */
    fun read(sha256: String, bytes: Long): ByteArray? {
        if (!SyncV2Hash.isDigest(sha256)) return null
        val file = File(root, sha256)
        if (!file.isFile) return null
        val content = runCatching { file.readBytes() }.getOrNull()
        if (content == null || content.size.toLong() != bytes || SyncV2Hash.of(content) != sha256) {
            file.delete()
            return null
        }
        return content
    }

    /** 写入段原始字节并返回其哈希；已存在时必须内容哈希一致才复用，同长度但内容不同会覆盖。 */
    fun store(content: ByteArray): String {
        val sha256 = SyncV2Hash.of(content)
        val target = File(root, sha256)
        if (target.isFile && target.length() == content.size.toLong() && runCatching { SyncV2Hash.of(target.readBytes()) }.getOrNull() == sha256) {
            return sha256
        }
        root.mkdirs()
        val tmp = File(root, "$sha256.tmp")
        tmp.writeBytes(content)
        if (!tmp.renameTo(target)) {
            target.delete()
            tmp.renameTo(target)
        }
        return sha256
    }

    /** 目录里现有的段哈希（供规划时判断缓存是否可能命中；命中与否仍以 [read] 为准）。 */
    fun hashes(): Set<String> =
        root.list()?.filter { SyncV2Hash.isDigest(it) }?.toSet().orEmpty()

    /** 缓存剪枝：只保留 [keep] 里引用的段；其余在容量压力下清理，不影响正确性。 */
    fun prune(keep: Set<String>) {
        root.listFiles()?.forEach { file ->
            val name = file.name
            if (name.endsWith(".tmp") && file.isFile) {
                file.delete()
                return@forEach
            }
            if (SyncV2Hash.isDigest(name) && name !in keep) file.delete()
        }
    }
}
