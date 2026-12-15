package app.iduanju.core.sync

import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/** 本地 blob 缓存（规格「本地缓存」）：哈希/长度校验、损坏降级与剪枝。 */
class SyncV2BlobCacheTest {

    private val root: File = Files.createTempDirectory("syncv2-cache").toFile()
    private val cache = SyncV2BlobCache(root)

    @After fun cleanup() {
        root.deleteRecursively()
    }

    @Test
    fun storesRawBytesUnderTheirHash() {
        val content = "段内容".toByteArray()
        val sha = cache.store(content)
        assertEquals(SyncV2Hash.of(content), sha)
        assertArrayEquals(content, cache.read(sha, content.size.toLong()))
        assertTrue(sha in cache.hashes())
    }

    @Test
    fun corruptedContentIsTreatedAsMissAndRemoved() {
        val content = "payload".toByteArray()
        val sha = cache.store(content)
        File(root, sha).writeBytes("other".toByteArray())
        assertNull(cache.read(sha, content.size.toLong()))
        assertEquals(false, File(root, sha).exists())
    }

    @Test
    fun sameLengthDifferentContentIsReplacedOnStore() {
        val sha = cache.store("first".toByteArray())
        File(root, sha).writeBytes("other".toByteArray())
        assertEquals("同长度但内容不同的缓存必须覆盖", sha, cache.store("first".toByteArray()))
        assertArrayEquals("first".toByteArray(), cache.read(sha, 5))
    }

    @Test
    fun lengthMismatchIsAMiss() {
        val content = "payload".toByteArray()
        val sha = cache.store(content)
        assertNull(cache.read(sha, content.size.toLong() + 1))
    }

    @Test
    fun pruneKeepsReferencedHashesOnly() {
        val kept = cache.store("keep".toByteArray())
        val dropped = cache.store("drop".toByteArray())
        File(root, "stale.tmp").writeBytes(byteArrayOf(1))
        cache.prune(setOf(kept))
        assertEquals(setOf(kept), cache.hashes())
        assertEquals(false, File(root, dropped).exists())
        assertEquals(false, File(root, "stale.tmp").exists())
    }

    @Test
    fun storeIsIdempotent() {
        val content = "same".toByteArray()
        assertEquals(cache.store(content), cache.store(content))
        assertEquals(1, root.listFiles()?.count { it.isFile })
    }
}
