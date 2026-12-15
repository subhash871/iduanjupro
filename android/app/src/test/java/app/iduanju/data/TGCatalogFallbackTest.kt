package app.iduanju.data

import app.iduanju.core.tg.TGClient
import app.iduanju.core.tg.TGMedia
import app.iduanju.core.tg.TGPost
import app.iduanju.core.tg.TGVideo
import app.iduanju.core.util.ProviderException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 回归测试（Issue #136）：从收藏/历史冷启动打开 TG/TD 频道视频且网页预览不可用时，若已登录 TDLib 应优先兜底解析。 */
class TGCatalogFallbackTest {

    @Test
    fun parseSidParsesPublicAndPrivateTelegramIds() {
        val pub = TGVideo.parseSid("tg:dd88ad:456:0")!!
        assertFalse(pub.isTd)
        assertEquals("dd88ad", pub.target)
        assertEquals(456, pub.msgId)
        assertEquals(0, pub.mediaIndex)

        val priv = TGVideo.parseSid("td:-1001234567890:99:1")!!
        assertTrue(priv.isTd)
        assertEquals("-1001234567890", priv.target)
        assertEquals(99, priv.msgId)
        assertEquals(1, priv.mediaIndex)

        assertNull(TGVideo.parseSid("tg::1:0"))
        assertNull(TGVideo.parseSid("tg:dd88ad:bad:0"))
        assertNull(TGVideo.parseSid("cms:site:1"))
    }

    @Test
    fun resolveTGPostIfNeededUsesTdlibWhenColdCacheAndWebPreviewBlocked() = runBlocking {
        val sid = "tg:dd88ad:888:0"
        val blockedClient = TGClient().apply {
            fixture = { _ ->
                // Simulate Telegram redirecting /s/dd88ad when channel disables web preview
                "" to "https://t.me/dd88ad/888"
            }
        }
        var started = false
        var resolvedSid: String? = null
        val tdPost = TGPost(channel = "dd88ad", msgId = 888, date = 1_700_000_000L, text = "频道测试视频").apply {
            media = listOf(TGMedia(kind = TGMedia.Kind.video, thumb = "tdfile://10", video = "tdfile://11?streaming=1", duration = 95))
        }

        val post = resolveTGPostIfNeeded(
            sid = sid,
            cached = null,
            canUseTdlib = true,
            ensureStarted = { started = true },
            resolveViaTdlib = { s -> resolvedSid = s; tdPost },
        )

        assertTrue(started)
        assertEquals(sid, resolvedSid)
        val detail = TGVideo.detail(blockedClient, sid, null, post)
        assertEquals("频道测试视频", detail.title)
        assertEquals("tdfile://11?streaming=1", detail.episodes.single().page)

        val resolved = TGVideo.resolve(blockedClient, detail.episodes.single(), post)
        assertEquals("tdfile://11?streaming=1", resolved.url)
    }

    @Test
    fun resolveTGPostIfNeededResolvesPrivateTdSidWithoutCacheError() = runBlocking {
        val sid = "td:-100222333:42:0"
        val tdPost = TGPost(channel = "td-100222333", msgId = 42, date = 1_700_000_100L, text = "群组视频").apply {
            media = listOf(TGMedia(kind = TGMedia.Kind.video, thumb = "tdfile://20", video = "tdfile://21?streaming=1", duration = 60))
        }

        val post = resolveTGPostIfNeeded(
            sid = sid,
            cached = null,
            canUseTdlib = true,
            resolveViaTdlib = { tdPost },
        )
        val detail = TGVideo.detail(TGClient(), sid, null, post)
        assertEquals("群组视频", detail.title)
        assertEquals("tdfile://21?streaming=1", detail.episodes.single().page)
    }

    @Test
    fun resolveTGPostIfNeededUpgradesWebPlaceholderWithoutVideoUrl() = runBlocking {
        val sid = "tg:dd88ad:777:0"
        val placeholder = TGPost(channel = "dd88ad", msgId = 777, text = "大视频占位").apply {
            media = listOf(TGMedia(kind = TGMedia.Kind.video, thumb = "https://cdn.example/thumb.jpg", video = null, duration = 300))
        }
        val upgraded = TGPost(channel = "dd88ad", msgId = 777, text = "大视频占位").apply {
            media = listOf(TGMedia(kind = TGMedia.Kind.video, thumb = "tdfile://30", video = "tdfile://31?streaming=1", duration = 300))
        }

        val out = resolveTGPostIfNeeded(
            sid = sid,
            cached = placeholder,
            canUseTdlib = true,
            resolveViaTdlib = { upgraded },
        )
        assertEquals("tdfile://31?streaming=1", out?.media?.single()?.video)
    }

    @Test
    fun resolveTGPostIfNeededSkipsTdlibWhenCacheHitOrLoggedOut() = runBlocking {
        val sid = "tg:dd88ad:999:0"
        val cachedOk = TGPost(channel = "dd88ad", msgId = 999, text = "已缓存").apply {
            media = listOf(TGMedia(kind = TGMedia.Kind.video, thumb = "t", video = "https://cdn.example/v.mp4", duration = 12))
        }
        var called = false
        val hit = resolveTGPostIfNeeded(sid, cached = cachedOk, canUseTdlib = true) {
            called = true
            null
        }
        assertFalse(called)
        assertEquals("https://cdn.example/v.mp4", hit?.media?.single()?.video)

        val blockedClient = TGClient().apply { fixture = { _ -> "" to "https://t.me/dd88ad/999" } }
        val loggedOutPost = resolveTGPostIfNeeded(sid, cached = null, canUseTdlib = false) {
            called = true
            cachedOk
        }
        assertFalse(called)
        var thrown: ProviderException? = null
        try {
            TGVideo.detail(blockedClient, sid, null, loggedOutPost)
        } catch (e: ProviderException) {
            thrown = e
        }
        assertTrue(thrown?.message?.contains("网页预览不可用") == true)
    }
}
