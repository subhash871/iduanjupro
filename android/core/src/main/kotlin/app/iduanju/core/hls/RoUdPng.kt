package app.iduanju.core.hls

import java.io.ByteArrayOutputStream
import java.util.zip.Inflater

/**
 * Unwraps PNG `roUd` chunk encapsulation used for disguised HLS playlists and MPEG-TS segments:
 * - flag 0x00: raw payload bytes (e.g. MPEG-TS starting with 0x47)
 * - flag 0x01: zlib-compressed payload (e.g. `#EXTM3U` playlist)
 * Non-PNG or non-`roUd` payloads are returned untouched.
 */
object RoUdPng {
    private val PNG_SIG = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)

    fun isPng(bytes: ByteArray, len: Int = bytes.size): Boolean {
        if (len < 8 || bytes.size < 8) return false
        for (i in 0 until 8) {
            if (bytes[i] != PNG_SIG[i]) return false
        }
        return true
    }

    fun unwrap(data: ByteArray, maxBytes: Int = 32 shl 20): ByteArray {
        if (!isPng(data)) return data
        var off = 8
        val total = data.size
        while (off + 12 <= total) {
            val len = ((data[off].toInt() and 0xFF) shl 24) or
                ((data[off + 1].toInt() and 0xFF) shl 16) or
                ((data[off + 2].toInt() and 0xFF) shl 8) or
                (data[off + 3].toInt() and 0xFF)
            if (len < 0 || off + 12L + len.toLong() > total.toLong()) break
            if (data[off + 4] == 'r'.code.toByte() &&
                data[off + 5] == 'o'.code.toByte() &&
                data[off + 6] == 'U'.code.toByte() &&
                data[off + 7] == 'd'.code.toByte()
            ) {
                if (len < 1) break
                val start = off + 8
                val flag = data[start].toInt() and 0xFF
                val body = data.copyOfRange(start + 1, start + len)
                if (flag == 0x00) return if (body.size <= maxBytes) body else data
                if (flag == 0x01) {
                    inflate(body, false, maxBytes)?.let { return it }
                    inflate(body, true, maxBytes)?.let { return it }
                }
                val full = data.copyOfRange(start, start + len)
                inflate(full, false, maxBytes)?.let { return it }
                inflate(full, true, maxBytes)?.let { return it }
                return body
            }
            off += 12 + len
        }
        return data
    }

    private fun inflate(src: ByteArray, nowrap: Boolean, maxBytes: Int): ByteArray? {
        val inflater = Inflater(nowrap)
        return try {
            inflater.setInput(src)
            val out = ByteArrayOutputStream(minOf(maxBytes, maxOf(src.size * 2, 1024)))
            val buf = ByteArray(16_384)
            while (!inflater.finished()) {
                val n = inflater.inflate(buf)
                if (n > 0) {
                    if (out.size() + n > maxBytes) return null
                    out.write(buf, 0, n)
                } else if (inflater.needsInput() || inflater.needsDictionary()) {
                    break
                }
            }
            if (out.size() > 0) out.toByteArray() else null
        } catch (_: Exception) {
            null
        } finally {
            inflater.end()
        }
    }
}
