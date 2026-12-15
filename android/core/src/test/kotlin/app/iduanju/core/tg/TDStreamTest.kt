package app.iduanju.core.tg

import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class TDStreamTest {
    private class MockTDSource(private val data: ByteArray) : TDFileStreamSource {
        private val downloaded = BooleanArray(data.size)
        val requests = ArrayList<Pair<Long, Long>>()
        var cancelled = 0

        override suspend fun fileState(fileId: Int) =
            TDFileState(size = data.size.toLong(), expectedSize = data.size.toLong(), completed = false, path = "")

        override suspend fun requestDownload(fileId: Int, offset: Long, limit: Long, priority: Int) {
            requests.add(offset to limit)
            val lo = offset.toInt().coerceIn(0, data.size)
            val hi = if (limit <= 0L) data.size else minOf(data.size, lo + limit.toInt())
            for (i in lo until hi) downloaded[i] = true
        }

        override suspend fun downloadedPrefix(fileId: Int, offset: Long): Long {
            var i = offset.toInt().coerceIn(0, data.size)
            var count = 0L
            while (i < data.size && downloaded[i]) {
                count++
                i++
            }
            return count
        }

        override suspend fun readPart(fileId: Int, offset: Long, count: Int): ByteArray {
            val lo = offset.toInt().coerceIn(0, data.size)
            val hi = minOf(data.size, lo + count)
            return data.copyOfRange(lo, hi)
        }

        override suspend fun cancelDownload(fileId: Int) {
            cancelled++
        }
    }

    @Test
    fun fileRefRoundTripAndLegacyForm() {
        val ref = TDFileRef(id = 4242, mime = "video/mp4", streaming = true, size = 12_345_678L)
        val parsed = TDFileRef.parse(ref.toUriString())
        assertEquals(ref, parsed)

        val legacy = TDFileRef.parse("tdfile://99")
        assertEquals(TDFileRef(id = 99, mime = "video/mp4", streaming = true, size = 0L), legacy)
        assertNull(TDFileRef.parse("https://example.com/v.mp4"))
    }

    @Test
    fun credentialsMsgIdAndBotLinkParsing() {
        assertTrue(TDCredentials("123456", "0123456789abcdef0123456789abcdef").isValid)
        assertFalse(TDCredentials("abc", "0123456789abcdef0123456789abcdef").isValid)
        assertFalse(TDCredentials("123", "short").isValid)

        assertEquals(42, TDMsgId.server(TDMsgId.td(42)))

        assertEquals(TGBotLink("my_bot", "abc_123"), TGBotLink.parse("https://t.me/my_bot?start=abc_123"))
        assertEquals(TGBotLink("my_bot", "hello world"), TGBotLink.parse("tg://resolve?domain=my_bot&start=hello+world"))
        assertNull(TGBotLink.parse("https://t.me/my_channel/123"))
    }

    @Test
    fun streamSessionReadsHeadTailSeekAndRespectsFullDownloadPin() = runBlocking {
        val payload = ByteArray(256 * 1024) { i -> ((i * 31 + (i ushr 7)) and 0xFF).toByte() }
        val src = MockTDSource(payload)
        val ref = TDFileRef(id = 777, size = payload.size.toLong())
        val session = TDStreamSession(ref, src, chunkBytes = 16 * 1024, readAheadBytes = 64 * 1024, pollMs = 5L)

        assertEquals(payload.size.toLong(), session.totalLength())
        // Read head bytes
        val head = session.read(0L, 4096)
        assertArrayEquals(payload.copyOfRange(0, 4096), head)
        // Jump to moov at tail
        val tailOff = (payload.size - 8192).toLong()
        val tail = session.read(tailOff, 8192)
        assertArrayEquals(payload.copyOfRange(payload.size - 8192, payload.size), tail)
        assertTrue(src.requests.size >= 2)

        // Pinning via TDFullDownloads prevents cancel from stopping a user download
        TDFullDownloads.begin(777)
        try {
            session.cancel()
            assertEquals(0, src.cancelled)
        } finally {
            TDFullDownloads.end(777)
        }
        session.cancel()
        assertEquals(1, src.cancelled)
    }

    @Test
    fun tgVideoResolvesTdFileStreamDirectly() {
        val ref = TDFileRef(id = 555, mime = "video/mp4", streaming = true, size = 1_048_576L).toUriString()
        val post = TGPost(
            channel = "td123",
            msgId = 88,
            text = "私有频道测试视频",
            media = listOf(TGMedia(TGMedia.Kind.video, thumb = "tdfile://554", video = ref, duration = 120)),
        )
        val sid = TGVideo.tdSid(123L, post, 0)
        assertTrue(TGVideo.isTG(sid))
        val detail = TGVideo.detail(TGClient(), sid, ch = null, cachedPost = post)
        assertEquals("私有频道测试视频", detail.title)
        val resolved = TGVideo.resolve(TGClient(), detail.episodes.first(), cachedPost = post)
        assertEquals(ref, resolved.url)
        assertEquals("原画", resolved.streams.first().quality)
    }
}
