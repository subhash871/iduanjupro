package app.iduanju.core.plugin

import app.iduanju.core.novel.NovelChapter
import app.iduanju.core.novel.NovelHit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

/** idj1 `type: "novel"` contract mapping (SPEC_ZH §6.6) — pure JSON → model translation, no JS engine. */
class PluginNovelTest {
    private val pluginId = "com.test.novel"

    @Test fun manifestRequiresNovelCapabilities() {
        fun m(caps: String) = PluginManifest.decode(
            """{"schema":1,"id":"com.test.novel","name":"N","version":"1.0.0","author":{"name":"t"},"type":"novel",
               "adult":false,"minAppVersion":"1.6.50","entry":"main.js","permissions":{"http":["books.example.com"]},
               "capabilities":$caps}"""
        )
        assertEquals(PluginType.novel, m("""["detail","chapters","content"]""").type)
        assertEquals(emptyList<String>(), m("""["detail","chapters","content"]""").problems())
        assertTrue(m("""["detail","content"]""").problems().contains("type=novel 必须实现 chapters"))
        assertTrue(m("""["detail","chapters"]""").problems().contains("type=novel 必须实现 content"))
        assertTrue(PluginManifest.decode(
            """{"schema":1,"id":"com.test.unknown","name":"N","version":"1.0.0","author":{"name":"t"},"type":"podcast",
               "adult":false,"minAppVersion":"1.6.50","entry":"main.js","permissions":{"http":["a.example.com"]},"capabilities":[]}"""
        ).problems().any { it.startsWith("type 只能是") })
    }

    @Test fun sourceMarkersRouteToThePlugin() {
        val json = PluginNovelBridge.sourceJson(pluginId, "测试书源")
        assertEquals(pluginId, json.getString("_idjPlugin"))
        assertEquals("plugin:$pluginId", json.getString("bookSourceUrl"))
        assertEquals(pluginId, PluginNovelSource.pluginIdOf(json.getString("bookSourceUrl")))
        assertNull(PluginNovelSource.pluginIdOf("https://books.example.com/"))
        assertNull(PluginNovelSource.pluginIdOf("plugin:"))
    }

    @Test fun itemsAreSanitisedAndDeduped() {
        val rows = JSONArray()
            .put(JSONObject().put("id", "b1").put("title", "江湖行").put("author", "某人")
                .put("tags", JSONArray().put("武侠")).put("status", "ongoing").put("chapterCount", 2)
                .put("cover", "https://cdn.example.com/1.jpg").put("latestChapter", "第二章"))
            .put(JSONObject().put("id", "b1").put("title", "重复"))
            .put(JSONObject().put("id", "").put("title", "没有 id"))
            .put(JSONObject().put("id", "b2"))
        val hits = PluginNovelOut.hits(pluginId, rows)
        assertEquals(1, hits.size)
        val hit = hits.first()
        assertEquals("江湖行", hit.name)
        assertEquals("武侠", hit.kind)
        assertEquals("第二章", hit.latest)
        // Non-http covers are dropped instead of being stored as broken refs.
        val noCover = PluginNovelOut.hit(pluginId, JSONObject().put("id", "b3").put("title", "无封面").put("cover", "javascript:alert(1)"))
        assertEquals("", noCover!!.cover)
    }

    @Test fun chaptersKeepOrderAndFallbackIndices() {
        val rows = JSONArray()
            .put(JSONObject().put("id", "c1").put("title", "第一回").put("index", 0))
            .put(JSONObject().put("id", "c2"))
            .put(JSONObject().put("id", "c1").put("title", "重复"))
            .put(JSONObject().put("id", "c3").put("index", 2).put("isVip", true))
        val chapters = PluginNovelOut.chapters(rows)
        assertEquals(listOf("c1", "c2", "c3"), chapters.map { it.url })
        assertEquals(listOf(0, 1, 2), chapters.map { it.index })
        assertEquals("第2章", chapters[1].title)
        assertTrue(chapters[2].isVip)
        val page2 = PluginNovelOut.chapters(JSONArray().put(JSONObject().put("id", "c4")).put(JSONObject().put("id", "c5")), startIndex = 3)
        assertEquals(listOf(3, 4), page2.map { it.index })
    }

    @Test fun contentAcceptsParagraphsOrTextAndBuildsReaderText() {
        val obj = JSONObject()
            .put("title", "第一章 出山")
            .put("paragraphs", JSONArray().put(JSONObject().put("text", "少年提剑下山。").put("commentCount", 2)).put("风很冷。"))
            .put("images", JSONArray().put(JSONObject().put("url", "https://cdn.example.com/p.jpg")))
            .put("authorNote", "求收藏")
        val content = PluginNovelContent.parse(pluginId, obj)
        assertEquals(listOf("少年提剑下山。", "风很冷。"), content.paragraphs)
        assertEquals(1, content.images.size)
        assertTrue(content.images.first().startsWith(PluginMedia.scheme))
        val text = content.toText()
        assertTrue(text.startsWith("第一章 出山"))
        assertTrue(text.contains("少年提剑下山。\n\n风很冷。"))
        // 插图以 idjimg:// 标签内联，滚动阅读器会拆段渲染（图片走 Coil 的插件 fetcher）。
        assertTrue(text.contains("<img src=\"idjimg://"))
        assertTrue(text.contains("作者的话：求收藏"))
        // text-only chapters work too; an empty payload is a parse error the caller must surface.
        val textOnly = PluginNovelContent.parse(pluginId, JSONObject().put("text", "第一段\n第二段"))
        assertEquals(listOf("第一段", "第二段"), textOnly.toText().split("\n\n"))
        assertTrue(PluginNovelContent.parse(pluginId, JSONObject()).isEmpty)
        // Explicit 1-based / sparse paragraph indices must be preserved for paragraphComments().
        val sparse = PluginNovelContent.parse(
            pluginId,
            JSONObject().put("paragraphs", JSONArray()
                .put(JSONObject().put("index", 1).put("text", "第一段").put("commentCount", 3))
                .put(JSONObject().put("index", 5).put("text", "第五段").put("commentCount", 1))
                .put(JSONObject().put("text", "下一段"))),
        )
        assertEquals(listOf(1, 5, 6), sparse.paragraphIndices)
    }

    @Test fun shelfRowsMergeIntoLocalModel() {
        val o = JSONObject()
            .put("groups", JSONArray().put(JSONObject().put("id", "g1").put("name", "在读").put("count", 1)))
            .put("items", JSONArray().put(JSONObject()
                .put("id", "b1").put("title", "江湖行").put("author", "某人")
                .put("groupId", "g1").put("groupName", "在读").put("pinned", true)
                .put("chapterId", "c2").put("chapterIndex", 1).put("progressRatio", 0.5)
                .put("addedAtMs", 1700000000000L).put("updatedAtMs", 1700000100000L).put("readAtMs", 1700000100000L)))
        val groups = PluginOut.objs(o.opt("groups"), 50).map { g ->
            PluginNovelShelfGroup(g.optString("id"), g.optString("name"), PluginNovelOut.int(g.opt("count")))
        }
        val items = PluginOut.objs(o.opt("items"), 500).mapNotNull { PluginNovelShelfItem.of(it) }
        assertEquals(1, groups.size)
        assertEquals("在读", groups[0].name)
        assertEquals(1, items.size)
        assertEquals("c2", items[0].chapterId)
        assertEquals(1, items[0].chapterIndex)
        assertEquals(0.5, items[0].progressRatio!!, 0.0001)
        assertTrue(items[0].pinned)
        // Round-trip through the JSON we persist for the shelf UI (preserving idjimg:// covers).
        val withMediaCover = items[0].copy(cover = PluginMedia.ref(pluginId, "https://cdn.example.com/c.jpg"))
        val back = PluginNovelShelfItem.of(JSONObject(withMediaCover.toJSON().toString()))!!
        assertEquals(withMediaCover, back)
        assertTrue(back.cover.startsWith(PluginMedia.scheme))
    }

    @Test fun cacheSaveBookPreservesCloudShelfMeta() {
        val dir = java.nio.file.Files.createTempDirectory("novel-cache-meta").toFile()
        try {
            val cache = app.iduanju.core.novel.NovelCache(dir)
            val src = PluginNovelSource.key(pluginId)
            val hit = NovelHit(name = "江湖行", author = "某人", url = "b1")
            val ch = listOf(NovelChapter("第一章", "c1", 0))
            cache.saveBook(src, hit, ch)
            cache.updateShelfMeta(src, "b1", group = "追更", pinned = true, sortOrder = 2)
            // Re-saving after TOC refresh must not erase group / pinned / sortOrder.
            cache.saveBook(src, hit, ch + NovelChapter("第二章", "c2", 1))
            val saved = cache.books().single()
            assertEquals("追更", saved.groupName)
            assertTrue(saved.pinned)
            assertEquals(2, saved.sortOrder)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun pluginCategoriesBecomeExploreCategories() {
        // 发现页分类来自 home() 的声明，组名缺省时归到「分类」——与书源分类同一套 NovelCategory 模型。
        val cats = listOf(
            PluginOutCategory("wuxia", "武侠", false, "分类"),
            PluginOutCategory("xuanhuan", "玄幻", false, "分类"),
            PluginOutCategory("rank", "热榜", true, "榜单"),
        )
        val mapped = cats.map { c -> app.iduanju.core.novel.NovelCategory(title = c.name, url = c.id, group = c.group ?: "分类") }
        assertEquals(listOf("武侠", "玄幻", "热榜"), mapped.map { it.title })
        assertEquals(listOf("wuxia", "xuanhuan", "rank"), mapped.map { it.url })
        assertEquals(listOf("分类", "分类", "榜单"), mapped.map { it.group })
        assertFalse(mapped.first().isControl)
    }

    @Test fun pluginSourceSharesCacheKeysWithReader() {
        // NovelSource JSON for a plugin must satisfy the engine's own source wrapper without Legado rules.
        val source = app.iduanju.core.novel.NovelSource(PluginNovelBridge.sourceJson(pluginId, "测试书源"))
        assertTrue(source.isPlugin)
        assertEquals(pluginId, source.pluginId)
        assertEquals("plugin:$pluginId", source.id)
        val hit = NovelHit(name = "江湖行", author = "某人", url = "b1")
        val chapter = NovelChapter(title = "第一章", url = "c1", index = 0)
        // Cache identity is source + book + chapter URL, unchanged for plugin books.
        assertEquals("c1", chapter.url)
        assertEquals("b1", hit.url)
    }
}
