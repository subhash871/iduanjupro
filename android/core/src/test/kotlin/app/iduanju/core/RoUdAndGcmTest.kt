package app.iduanju.core

import app.iduanju.core.hls.RoUdPng
import app.iduanju.core.plugin.PluginHost
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.zip.Deflater

class RoUdAndGcmTest {
    private fun makeRoUdPng(flag: Int, body: ByteArray): ByteArray {
        val payload = ByteArray(1 + body.size)
        payload[0] = flag.toByte()
        System.arraycopy(body, 0, payload, 1, body.size)
        val out = ByteArrayOutputStream()
        out.write(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A))
        out.write(ByteBuffer.allocate(4).putInt(payload.size).array())
        out.write("roUd".toByteArray(Charsets.US_ASCII))
        out.write(payload)
        out.write(ByteArray(4))
        return out.toByteArray()
    }

    @Test fun unwrapRawAndZlibRoUdPng() {
        val ts = ByteArray(188) { idx -> if (idx == 0) 0x47 else 0x5A }
        assertArrayEquals(ts, RoUdPng.unwrap(makeRoUdPng(0x00, ts)))

        val playlist = "#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:8.0,\nhttps://cdn.example.com/C-000.png\n#EXT-X-ENDLIST\n".toByteArray()
        val deflater = Deflater()
        deflater.setInput(playlist)
        deflater.finish()
        val zOut = ByteArrayOutputStream()
        val buf = ByteArray(1024)
        while (!deflater.finished()) {
            val n = deflater.deflate(buf)
            if (n > 0) zOut.write(buf, 0, n)
        }
        deflater.end()
        assertArrayEquals(playlist, RoUdPng.unwrap(makeRoUdPng(0x01, zOut.toByteArray())))

        // Plain non-PNG bytes remain untouched
        assertArrayEquals(playlist, RoUdPng.unwrap(playlist))
    }

    @Test fun aesGcmWithAadRoundTripAndMismatchRejects() {
        val key = PluginHost.hash("sha256", "htv-insecure-handshake-v1".toByteArray())
        val iv = byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12)
        val aad = "htv-insecure-v1".toByteArray()
        val plain = """{"directive":"htv_player_handshake","slug":"test"}""".toByteArray()
        val ct = PluginHost.aes(true, "gcm", key, iv, plain, false, aad)
        assertEquals(plain.size + 16, ct.size)
        val dec = PluginHost.aes(false, "gcm", key, iv, ct, false, aad)
        assertArrayEquals(plain, dec)
        assertThrows(Exception::class.java) {
            PluginHost.aes(false, "gcm", key, iv, ct, false, "wrong-aad".toByteArray())
        }
    }
}
