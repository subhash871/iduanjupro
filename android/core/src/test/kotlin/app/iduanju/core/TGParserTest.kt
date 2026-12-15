package app.iduanju.core

import app.iduanju.core.tg.*
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

/** Ported from iOS TelegramMangaTests (same fixtures, STVTests/Fixtures). */
class TGParserTest {
    private fun fx(n: String) = File("../../STVTests/Fixtures/$n").readText()

    @Test fun telegram() {
        val p = TGParser.page(fx("tg_telegram.html"), "telegram")
        assertEquals(20, p.posts.size); assertEquals("Telegram News", p.info?.title); assertFalse(p.info!!.subscribers.isEmpty())
        assertEquals(441, p.before)
        assertEquals(p.posts.map { it.msgId }.sortedDescending(), p.posts.map { it.msgId })
        assertTrue(p.posts.all { it.date > 0 })
        val videos = p.posts.flatMap { it.media }.filter { it.kind == TGMedia.Kind.video }
        assertFalse(videos.isEmpty())
        assertTrue(videos.all { it.video?.startsWith("https://") == true && it.thumb.isNotEmpty() })
        assertTrue(videos.any { it.duration > 0 })
        assertTrue(p.posts.any { it.text.isNotEmpty() && !it.text.contains("<") })
    }

    @Test fun durov() {
        val p = TGParser.page(fx("tg_durov.html"), "durov")
        assertEquals(20, p.posts.size)
        assertTrue(p.posts.any { it.text.contains("Georgia") }); assertTrue(p.posts.any { it.preview != null }); assertTrue(p.posts.any { it.views.isNotEmpty() })
        val older = TGParser.page(fx("tg_durov_older.html"), "durov")
        val album = older.posts.firstOrNull { it.media.size > 1 }
        assertNotNull(album); assertTrue(album!!.media.all { !it.link.contains("?single") })
        assertTrue(older.posts.flatMap { it.media }.any { it.kind == TGMedia.Kind.photo })
        assertEquals("durov", TGChannel.normalize("https://t.me/s/durov?before=3")); assertEquals("telegram", TGChannel.normalize("@telegram"))
        assertNull(TGChannel.normalize("ab")); assertNull(TGChannel.normalize("频道名"))
    }

    @Test fun htmlTextLinksPreserveExactUtf16Offsets() {
        val html = """
            <div class="tgme_widget_message_wrap">
              <div class="tgme_widget_message" data-post="demo_ch/88">
                <div class="tgme_widget_message_text js-message_text">
                  🎬 <b>今日更新</b><br/><br/>第1集：<a href="https://t.me/AV16899/123">点击观看</a> · 机器人 <b><a
                  href="tg://resolve?domain=files_bot&amp;start=ep1">直达资源</a></b><br/><a
                  href="?q=%23%E7%9F%AD%E5%89%A7">#短剧</a> <a href="https://example.com/more">官网</a>
                </div>
              </div>
            </div>
        """.trimIndent()
        val page = TGParser.page(html, "demo_ch")
        assertEquals(1, page.posts.size)
        val p = page.posts.first()
        assertEquals("🎬 今日更新\n\n第1集：点击观看 · 机器人 直达资源\n#短剧 官网", p.text)
        assertEquals(3, p.textLinks.size)

        val first = p.textLinks[0]
        assertEquals("点击观看", p.text.substring(first.offset, first.offset + first.length))
        assertEquals("https://t.me/AV16899/123", first.url)

        val second = p.textLinks[1]
        assertEquals("直达资源", p.text.substring(second.offset, second.offset + second.length))
        assertEquals("tg://resolve?domain=files_bot&start=ep1", second.url)

        val third = p.textLinks[2]
        assertEquals("官网", p.text.substring(third.offset, third.offset + third.length))
        assertEquals("https://example.com/more", third.url)

        // Verify fixture posts with anchor tags also map exact substring offsets
        val fixturePosts = TGParser.page(fx("tg_telegram.html"), "telegram").posts
        val withLinks = fixturePosts.filter { it.textLinks.isNotEmpty() }
        assertFalse(withLinks.isEmpty())
        for (fp in withLinks) {
            for (tl in fp.textLinks) {
                assertTrue(tl.offset >= 0 && tl.length > 0 && tl.offset + tl.length <= fp.text.length)
            }
        }

        assertEquals("https://t.me/c/1234567890/42", TGPost("td-1001234567890", 42).permalink)
        assertEquals("https://t.me/durov/42", TGPost("durov", 42).permalink)
    }

    @Test fun live() {
        assumeTrue(System.getProperty("idj.live") == "1")
        val p = TGClient().page("telegram")
        println("tg live posts=${p.posts.size} title=${p.info?.title} videos=${p.posts.sumOf { it.media.count { m -> m.video != null } }}")
        p.posts.take(6).forEach { println("tg post ${it.msgId} " + it.media.joinToString { m -> "${m.kind} thumb=${m.thumb.take(40)} v=${m.video?.take(40)}" }) }
        assertTrue(p.posts.isNotEmpty())
    }
}
