package app.iduanju.core.sync

/**
 * 同步 v2 的文件集二进制容器（规格「文件集二进制格式」）：
 * `"IDJS" + 0x02`、u32 文件数，随后按路径 UTF-8 字节升序排列的 `u32 路径长度 / u64 内容长度 / 路径 / 内容`。
 * 整数均大端；路径必须是安全的相对路径；重复路径、非升序、越界长度与尾随字节一律失败。
 */
object IdjsFileSet {
    const val MAX_FILES = 10_000
    const val MAX_PATH_BYTES = 1024
    const val MAX_SEGMENT_BYTES = 96L shl 20
    private val MAGIC = byteArrayOf(0x49, 0x44, 0x4A, 0x53) // "IDJS"
    private const val FORMAT = 2
    private const val HEADER_BYTES = 5
    private const val COUNT_BYTES = 4
    private const val LENGTHS_BYTES = 12

    fun encode(files: Map<String, ByteArray>): ByteArray {
        if (files.size > MAX_FILES) throw SyncV2FormatException("文件集条目过多：${files.size}")
        val sortedPaths = files.keys.sortedWith(SyncV2Canonical.utf8Order)
        val encodedPaths = ArrayList<ByteArray>(sortedPaths.size)
        var totalContent = 0L
        var totalOutput = (HEADER_BYTES + COUNT_BYTES).toLong()
        for (path in sortedPaths) {
            if (!isSafeRelativePath(path)) throw SyncV2FormatException("非法文件集路径：$path")
            val pathBytes = path.toByteArray(Charsets.UTF_8)
            if (pathBytes.size > MAX_PATH_BYTES) throw SyncV2FormatException("路径过长：$path")
            val content = requireNotNull(files[path])
            totalContent += content.size
            if (totalContent > MAX_SEGMENT_BYTES) throw SyncV2FormatException("文件集超过上限：$totalContent 字节")
            encodedPaths.add(pathBytes)
            totalOutput += LENGTHS_BYTES.toLong() + pathBytes.size + content.size
        }
        // Allocate exact output buffer once to avoid ByteArrayOutputStream doubling & extra copy on large segments.
        val out = ByteArray(totalOutput.toInt())
        var cursor = 0
        System.arraycopy(MAGIC, 0, out, cursor, MAGIC.size)
        cursor += MAGIC.size
        out[cursor++] = FORMAT.toByte()
        cursor = writeU32(out, cursor, sortedPaths.size.toLong())
        for (i in sortedPaths.indices) {
            val pathBytes = encodedPaths[i]
            val content = requireNotNull(files[sortedPaths[i]])
            cursor = writeU32(out, cursor, pathBytes.size.toLong())
            cursor = writeU64(out, cursor, content.size.toLong())
            System.arraycopy(pathBytes, 0, out, cursor, pathBytes.size)
            cursor += pathBytes.size
            System.arraycopy(content, 0, out, cursor, content.size)
            cursor += content.size
        }
        return out
    }

    fun decode(bytes: ByteArray): Map<String, ByteArray> {
        if (bytes.size < HEADER_BYTES) throw SyncV2FormatException("文件集过短")
        if (!MAGIC.indices.all { bytes[it] == MAGIC[it] } || (bytes[4].toInt() and 0xFF) != FORMAT) {
            throw SyncV2FormatException("文件集头无效（需要 IDJS 2）")
        }
        var cursor = HEADER_BYTES
        val count = readU32(bytes, cursor).also { cursor += COUNT_BYTES }
        if (count > MAX_FILES) throw SyncV2FormatException("文件集条目过多：$count")
        val files = LinkedHashMap<String, ByteArray>()
        var total = 0L
        var previousPath: String? = null
        repeat(count.toInt()) {
            val head = readEntryHead(bytes, cursor)
            cursor += LENGTHS_BYTES
            val path = readPath(bytes, cursor, head.pathBytes)
            cursor += head.pathBytes
            val content = readContent(bytes, cursor, head.contentBytes)
            cursor += head.contentBytes.toInt()
            if (previousPath != null && SyncV2Canonical.utf8Order.compare(previousPath!!, path) >= 0) {
                throw SyncV2FormatException("文件集路径未按升序排列或重复：$path")
            }
            previousPath = path
            total += head.contentBytes
            if (total > MAX_SEGMENT_BYTES) throw SyncV2FormatException("文件集超过上限：$total 字节")
            files[path] = content
        }
        if (cursor != bytes.size) throw SyncV2FormatException("文件集有 ${bytes.size - cursor} 字节尾随数据")
        return files
    }

    /** 安全的相对路径：非空、以 `/` 分隔、不含 `\`、NUL、空段、`.` 或 `..`，不以 `/` 开头。 */
    fun isSafeRelativePath(path: String): Boolean {
        if (path.isEmpty() || path.length > MAX_PATH_BYTES || path.startsWith('/') || path.contains('\\') || path.contains('\u0000')) return false
        return path.split('/').all { it.isNotEmpty() && it != "." && it != ".." }
    }

    private class EntryHead(val pathBytes: Int, val contentBytes: Long)

    private fun readEntryHead(bytes: ByteArray, cursor: Int): EntryHead {
        if (cursor + LENGTHS_BYTES > bytes.size) throw SyncV2FormatException("文件集条目头被截断")
        val pathBytes = readU32(bytes, cursor).toInt()
        if (pathBytes <= 0 || pathBytes > MAX_PATH_BYTES) throw SyncV2FormatException("路径长度非法：$pathBytes")
        val contentBytes = readU64(bytes, cursor + 4)
        if (contentBytes < 0 || contentBytes > MAX_SEGMENT_BYTES) throw SyncV2FormatException("内容长度非法：$contentBytes")
        return EntryHead(pathBytes, contentBytes)
    }

    private fun readPath(bytes: ByteArray, cursor: Int, length: Int): String {
        if (cursor + length > bytes.size) throw SyncV2FormatException("文件集路径被截断")
        val raw = bytes.copyOfRange(cursor, cursor + length)
        val text = String(raw, Charsets.UTF_8)
        if (!text.toByteArray(Charsets.UTF_8).contentEquals(raw)) throw SyncV2FormatException("路径不是合法的 UTF-8")
        if (!isSafeRelativePath(text)) throw SyncV2FormatException("非法文件集路径：$text")
        return text
    }

    private fun readContent(bytes: ByteArray, cursor: Int, length: Long): ByteArray {
        val size = length.toInt()
        if (size < 0 || cursor + size > bytes.size) throw SyncV2FormatException("文件集内容被截断")
        return bytes.copyOfRange(cursor, cursor + size)
    }

    private fun readU32(bytes: ByteArray, cursor: Int): Long {
        if (cursor + 4 > bytes.size) throw SyncV2FormatException("u32 被截断")
        return ((bytes[cursor].toLong() and 0xFF) shl 24) or
            ((bytes[cursor + 1].toLong() and 0xFF) shl 16) or
            ((bytes[cursor + 2].toLong() and 0xFF) shl 8) or
            (bytes[cursor + 3].toLong() and 0xFF)
    }

    private fun readU64(bytes: ByteArray, cursor: Int): Long {
        if (cursor + 8 > bytes.size) throw SyncV2FormatException("u64 被截断")
        var value = 0L
        for (offset in 0 until 8) value = (value shl 8) or (bytes[cursor + offset].toLong() and 0xFF)
        if (value < 0) throw SyncV2FormatException("u64 超出范围")
        return value
    }

    private fun writeU32(out: ByteArray, cursor: Int, value: Long): Int {
        out[cursor] = ((value ushr 24) and 0xFF).toByte()
        out[cursor + 1] = ((value ushr 16) and 0xFF).toByte()
        out[cursor + 2] = ((value ushr 8) and 0xFF).toByte()
        out[cursor + 3] = (value and 0xFF).toByte()
        return cursor + 4
    }

    private fun writeU64(out: ByteArray, cursor: Int, value: Long): Int {
        var pos = cursor
        for (shift in 56 downTo 0 step 8) out[pos++] = ((value ushr shift) and 0xFF).toByte()
        return pos
    }
}
