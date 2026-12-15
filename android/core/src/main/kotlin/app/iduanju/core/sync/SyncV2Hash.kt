package app.iduanju.core.sync

import java.io.ByteArrayOutputStream
import java.security.MessageDigest

/** 段内容的 SHA-256（小写十六进制），对应 manifest 里的 `sha256`。 */
object SyncV2Hash {
    private const val HEX = "0123456789abcdef"
    private const val NIBBLE = 4
    private const val NIBBLE_MASK = 0x0F

    fun of(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        val out = StringBuilder(digest.size * 2)
        for (byte in digest) {
            val value = byte.toInt() and 0xFF
            out.append(HEX[value shr NIBBLE]).append(HEX[value and NIBBLE_MASK])
        }
        return out.toString()
    }

    /** 64 位小写十六进制。 */
    fun isDigest(text: String): Boolean =
        text.length == 64 && text.all { it in '0'..'9' || it in 'a'..'f' }

    /** 段描述符：未压缩原始字节的哈希与长度。 */
    fun describe(bytes: ByteArray): SyncV2Segment = SyncV2Segment(sha256 = of(bytes), bytes = bytes.size.toLong())

    /** 压缩后的 blob 与 manifest 描述符对不上时的统一错误。 */
    fun mismatch(expected: SyncV2Segment, actual: ByteArray): Boolean =
        actual.size.toLong() != expected.bytes || of(actual) != expected.sha256
}

/** 大端 u32 写入（文件集与 96 MiB 上限校验共用）。 */
internal fun ByteArrayOutputStream.writeU32(value: Long) {
    require(value in 0..0xFFFFFFFFL) { "u32 越界：$value" }
    write((value ushr 24).toInt() and 0xFF)
    write((value ushr 16).toInt() and 0xFF)
    write((value ushr 8).toInt() and 0xFF)
    write(value.toInt() and 0xFF)
}
