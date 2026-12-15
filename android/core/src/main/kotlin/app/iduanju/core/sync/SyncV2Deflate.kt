package app.iduanju.core.sync

import java.io.ByteArrayOutputStream
import java.util.zip.DataFormatException
import java.util.zip.Deflater
import java.util.zip.Inflater

/** 段内容的 raw deflate（RFC 1951）编解码：不带 `IDJB` 头、zlib 包装或 base64（规格「路径与兼容」）。 */
object SyncV2Deflate {
    private const val BUFFER_BYTES = 8192
    private val EMPTY_RAW_DEFLATE = byteArrayOf(0x03, 0x00)

    fun deflate(bytes: ByteArray): ByteArray {
        val deflater = Deflater(Deflater.DEFAULT_COMPRESSION, true)
        return try {
            deflater.setInput(bytes)
            deflater.finish()
            val out = ByteArrayOutputStream(maxOf(bytes.size / 2, 16))
            val buffer = ByteArray(BUFFER_BYTES)
            while (!deflater.finished()) {
                val written = deflater.deflate(buffer)
                if (written <= 0) break
                out.write(buffer, 0, written)
            }
            out.toByteArray()
        } finally {
            deflater.end()
        }
    }

    /** [maxBytes] 是解压上限（段最大 96 MiB）；超限、数据损坏或有多余尾随数据都失败。 */
    fun inflate(payload: ByteArray, maxBytes: Long = IdjsFileSet.MAX_SEGMENT_BYTES): ByteArray {
        // Android 的 Inflater 对合法空流 03 00 会误报 needsInput；各端都把它解码为空字节
        if (payload.contentEquals(EMPTY_RAW_DEFLATE)) return ByteArray(0)
        val inflater = Inflater(true)
        return try {
            inflater.setInput(payload)
            val out = ByteArrayOutputStream(payload.size * 2 + BUFFER_BYTES)
            val buffer = ByteArray(BUFFER_BYTES)
            while (!inflater.finished()) {
                val written = inflater.inflate(buffer)
                if (written <= 0) {
                    if (inflater.needsInput() || inflater.needsDictionary()) throw SyncV2FormatException("段解压失败：数据不完整")
                } else {
                    out.write(buffer, 0, written)
                    if (out.size().toLong() > maxBytes) throw SyncV2FormatException("段解压后超过上限：$maxBytes 字节")
                }
            }
            if (inflater.remaining > 0) throw SyncV2FormatException("段解压后有多余数据")
            out.toByteArray()
        } catch (e: DataFormatException) {
            throw SyncV2FormatException("段解压失败：${e.message.orEmpty()}")
        } finally {
            inflater.end()
        }
    }
}
