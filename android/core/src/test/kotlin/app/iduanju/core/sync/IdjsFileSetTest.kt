package app.iduanju.core.sync

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream

/** 文件集二进制容器（规格「文件集二进制格式」）。 */
class IdjsFileSetTest {

    @Test
    fun roundTripsAndSortsByUtf8PathBytes() {
        val files = linkedMapOf(
            "z/last.json" to "z".toByteArray(),
            "a/first.json" to "a".toByteArray(),
            "a/nested/deep.bin" to byteArrayOf(0, 1, 2),
        )
        val decoded = IdjsFileSet.decode(IdjsFileSet.encode(files))
        assertEquals(listOf("a/first.json", "a/nested/deep.bin", "z/last.json"), decoded.keys.toList())
        files.forEach { (path, content) -> assertArrayEquals(content, decoded.getValue(path)) }
    }

    @Test
    fun headerIsIdjsVersion2WithBigEndianCount() {
        val bytes = IdjsFileSet.encode(emptyMap())
        assertArrayEquals(byteArrayOf(0x49, 0x44, 0x4A, 0x53, 0x02, 0, 0, 0, 0), bytes)
    }

    @Test
    fun emptySetIsValid() {
        assertTrue(IdjsFileSet.decode(IdjsFileSet.encode(emptyMap())).isEmpty())
    }

    @Test
    fun rejectsTrailingBytes() {
        val bytes = IdjsFileSet.encode(mapOf("a" to byteArrayOf(1)))
        assertThrows(SyncV2FormatException::class.java) { IdjsFileSet.decode(bytes + byteArrayOf(0)) }
    }

    @Test
    fun rejectsUnsafeOrDuplicatePaths() {
        assertThrows(SyncV2FormatException::class.java) { IdjsFileSet.encode(mapOf("../escape" to byteArrayOf(1))) }
        assertThrows(SyncV2FormatException::class.java) { IdjsFileSet.encode(mapOf("/abs" to byteArrayOf(1))) }
        assertThrows(SyncV2FormatException::class.java) { IdjsFileSet.encode(mapOf("a//b" to byteArrayOf(1))) }
        assertThrows(SyncV2FormatException::class.java) { IdjsFileSet.encode(mapOf("a\\b" to byteArrayOf(1))) }
        assertThrows(SyncV2FormatException::class.java) { IdjsFileSet.decode(duplicateEntryBytes()) }
    }

    @Test
    fun rejectsUnknownFormatAndTruncation() {
        assertThrows(IllegalArgumentException::class.java) { IdjsFileSet.decode(byteArrayOf(0x49, 0x44, 0x4A, 0x53, 0x01, 0, 0, 0, 0)) }
        assertThrows(IllegalArgumentException::class.java) { IdjsFileSet.decode(byteArrayOf(0x49, 0x44)) }
        assertThrows(SyncV2FormatException::class.java) { IdjsFileSet.decode(IdjsFileSet.encode(mapOf("a" to ByteArray(4))).copyOf(12)) }
    }

    @Test
    fun rejectsOverlongPath() {
        val path = "d/" + "x".repeat(IdjsFileSet.MAX_PATH_BYTES)
        assertThrows(SyncV2FormatException::class.java) { IdjsFileSet.encode(mapOf(path to byteArrayOf(1))) }
    }

    /** 两条同名条目：编码侧不允许，手工构造字节验证解码侧的升序/重复校验。 */
    private fun duplicateEntryBytes(): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(byteArrayOf(0x49, 0x44, 0x4A, 0x53, 0x02))
        out.write(byteArrayOf(0, 0, 0, 2))
        repeat(2) {
            out.write(byteArrayOf(0, 0, 0, 1)) // path length 1
            out.write(ByteArray(8).also { it[7] = 1 }) // content length 1
            out.write(byteArrayOf('a'.code.toByte()))
            out.write(byteArrayOf(1))
        }
        return out.toByteArray()
    }
}
