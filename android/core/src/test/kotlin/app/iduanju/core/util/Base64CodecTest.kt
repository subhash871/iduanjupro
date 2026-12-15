package app.iduanju.core.util

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

/** Base64Codec 与 java.util.Base64 的行为对齐测试：JVM 上两者都可用，Android 5 上只有 Base64Codec 可用。 */
class Base64CodecTest {
    private val random = java.util.Random(20241203)
    private val rfc4648Samples = listOf("", "f", "fo", "foo", "foob", "fooba", "foobar", "foobarfoobar")

    @Test
    fun encodeMatchesJdkBasicEncoder() {
        for (n in (0..80) + listOf(255, 256, 257, 4095, 4096)) {
            val bytes = ByteArray(n).also { random.nextBytes(it) }
            assertEquals("长度 $n", Base64.getEncoder().encodeToString(bytes), Base64Codec.encode(bytes))
        }
    }

    @Test
    fun encodeUrlNoPaddingMatchesJdkUrlEncoder() {
        for (n in 0..80) {
            val bytes = ByteArray(n).also { random.nextBytes(it) }
            assertEquals("长度 $n", Base64.getUrlEncoder().withoutPadding().encodeToString(bytes), Base64Codec.encodeUrlNoPadding(bytes))
            assertTrue("长度 $n 不应含 + / =", Base64Codec.encodeUrlNoPadding(bytes).none { it == '+' || it == '/' || it == '=' })
        }
    }

    @Test
    fun encodeFollowsRfc4648TestVectors() {
        val expected = listOf("", "Zg==", "Zm8=", "Zm9v", "Zm9vYg==", "Zm9vYmE=", "Zm9vYmFy", "Zm9vYmFyZm9vYmFy")
        assertEquals(expected, rfc4648Samples.map { Base64Codec.encode(it.toByteArray()) })
    }

    @Test
    fun decodeMatchesJdkBasicDecoder() {
        for (s in rfc4648Samples) {
            val bytes = s.toByteArray()
            val padded = Base64.getEncoder().encodeToString(bytes)
            assertArrayEquals(s, bytes, Base64Codec.decode(padded))
            assertArrayEquals("$s 去掉 padding", bytes, Base64Codec.decode(padded.trimEnd('=')))
        }
        assertArrayEquals(byteArrayOf(0xFF.toByte(), 0x00, 0x7F), Base64Codec.decode("/wB/"))
    }

    @Test
    fun decodeUrlMatchesJdkUrlDecoder() {
        val bytes = byteArrayOf(0xFB.toByte(), 0xFF.toByte(), 0xEF.toByte(), 0xBE.toByte())
        val encoded = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
        assertEquals("-__vvg", encoded)
        assertArrayEquals(bytes, Base64Codec.decodeUrl(encoded))
        assertArrayEquals(bytes, Base64Codec.decodeUrl(encoded + "=="))
        assertArrayEquals(Base64.getUrlDecoder().decode(encoded), Base64Codec.decodeUrl(encoded))
    }

    @Test
    fun decodeMimeIgnoresLineBreaksAndForeignCharacters() {
        val bytes = ByteArray(300).also { random.nextBytes(it) }
        val encoded = Base64.getEncoder().encodeToString(bytes)
        val wrapped = encoded.chunked(MIME_LINE_WIDTH).joinToString("\r\n") + "\r\n"
        assertArrayEquals(bytes, Base64Codec.decodeMime(wrapped))
        assertArrayEquals(Base64.getMimeDecoder().decode(wrapped), Base64Codec.decodeMime(wrapped))
        val spaced = " \t" + encoded.take(10) + "\n" + encoded.drop(10) + " "
        assertArrayEquals(Base64.getMimeDecoder().decode(spaced), Base64Codec.decodeMime(spaced))
        assertArrayEquals(ByteArray(0), Base64Codec.decodeMime("\r\n"))
    }

    @Test
    fun decodeMimeAcceptsLineWrappedPadding() {
        // RFC 2045 允许把 padding 折到下一行；JDK 的 MIME 解码器在这里会误报，本实现按"忽略非字母表字符"处理
        assertArrayEquals("A".toByteArray(), Base64Codec.decodeMime("QQ=\r\n="))
    }

    @Test
    fun decodeMimeRejectsSurplusTrailingPadding() {
        // JDK 的 MIME 解码器会放过多余的尾部 "="，本实现按 decode 的规则拒绝
        for (s in listOf("QQ===", "QQ====", "QQQ==")) {
            assertTrue("应拒绝 \"$s\"", runCatching { Base64Codec.decodeMime(s) }.isFailure)
        }
    }

    @Test
    fun malformedInputIsRejectedInsteadOfPartiallyDecoded() {
        val malformed = listOf(
            "=", "==", "===", "Q", "Q=", "Q==", "Q===", "QQ=", "QQ===", "QQ====", "Q=QQ", "QQ=Q", "QQQ=Q", "QQ==Q",
            "QQQ==", "QQQQ=", "QQQQ==", "A", "AAAAA", "QQ==x", "Q x", "QQ\n", "QQ==\n", "中文",
        )
        for (s in malformed) {
            assertTrue("JDK 也应拒绝 \"$s\"", runCatching { Base64.getDecoder().decode(s) }.isFailure)
            assertTrue("应拒绝 \"$s\"", runCatching { Base64Codec.decode(s) }.isFailure)
            assertTrue("URL-safe 也应拒绝 \"$s\"", runCatching { Base64Codec.decodeUrl(s.replace('+', '-').replace('/', '_')) }.isFailure)
        }
    }

    @Test
    fun decodeMimeAgreesWithJdkOnPaddingErrors() {
        val inputs = listOf("=", "==", "===", "Q", "Q=", "Q==", "Q=QQ", "QQ=", "QQ=Q", "QQQ=Q", "QQ==Q", "QQQQ=", "QQQQ==")
        for (s in inputs) {
            val jdk = runCatching { Base64.getMimeDecoder().decode(s) }
            val codec = runCatching { Base64Codec.decodeMime(s) }
            assertEquals("输入 \"$s\" 的成功与否应一致", jdk.isSuccess, codec.isSuccess)
        }
    }

    @Test
    fun decodeRejectsCharactersOutsideItsAlphabet() {
        assertTrue(runCatching { Base64Codec.decode("-_") }.isFailure)
        assertTrue(runCatching { Base64Codec.decodeUrl("+/") }.isFailure)
        assertTrue(runCatching { Base64Codec.decodeUrl("QQ==Q") }.isFailure)
        assertTrue(runCatching { Base64Codec.decodeUrl("Q") }.isFailure)
    }

    @Test
    fun exhaustiveShortStringsAgreeWithJdk() {
        val inputs = allStringsOver(listOf('A', 'B', '+', '/', '='), MAX_EXHAUSTIVE_LENGTH) +
            allStringsOver(listOf('A', 'B', '=', 'x', '\n'), MAX_EXHAUSTIVE_LENGTH)
        for (s in inputs) assertAgreesWithJdk(s)
    }

    private fun assertAgreesWithJdk(s: String) {
        val jdk = runCatching { Base64.getDecoder().decode(s) }
        val codec = runCatching { Base64Codec.decode(s) }
        assertEquals("输入 \"$s\" 的成功与否应一致", jdk.isSuccess, codec.isSuccess)
        if (jdk.isSuccess) assertArrayEquals("输入 \"$s\"", jdk.getOrThrow(), codec.getOrThrow())
    }

    /** 长度 0..maxLength 的全部组合。 */
    private fun allStringsOver(alphabet: List<Char>, maxLength: Int): List<String> {
        var current = listOf("")
        return buildList {
            addAll(current)
            repeat(maxLength) {
                current = current.flatMap { prefix -> alphabet.map { prefix + it } }
                addAll(current)
            }
        }
    }

    private companion object {
        const val MIME_LINE_WIDTH = 76
        const val MAX_EXHAUSTIVE_LENGTH = 5
    }
}
