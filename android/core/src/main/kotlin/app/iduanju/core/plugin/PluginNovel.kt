package app.iduanju.core.plugin

import app.iduanju.core.novel.NovelBookDetails
import app.iduanju.core.novel.NovelChapter
import app.iduanju.core.novel.NovelHit
import app.iduanju.core.util.ContentFilter
import app.iduanju.core.util.NetGuard
import app.iduanju.core.util.ProviderException
import org.json.JSONArray
import org.json.JSONObject

/**
 * idj1 `type: "novel"` bridge (SPEC_ZH §6.6) — mirrors iOS `JSNovelProvider` / PC `novel.*` RPC.
 *
 * The plugin owns discovery / TOC / chapter bodies; the app keeps the reader, the App-private chapter cache,
 * the shelf (LWW tombstones) and the cloud-bookshelf merge. A plugin source is stored as a synthetic
 * [NovelSource] whose `bookSourceUrl` is `plugin:<pluginId>` and whose `_idjPlugin` marker routes every call
 * here, so `NovelSources.search/details/content` keep their existing signatures.
 */
object PluginNovelSource {
    const val PREFIX = "plugin:"
    fun key(pluginId: String) = PREFIX + pluginId
    fun pluginIdOf(sourceUrl: String?): String? =
        sourceUrl?.takeIf { it.startsWith(PREFIX) }?.removePrefix(PREFIX)?.takeIf { it.isNotBlank() }
}

/** Sanitising JSON readers for plugin output (iOS `PluginNovelOut`). */
object PluginNovelOut {
    fun int(v: Any?): Int? = when (v) { is Number -> v.toInt(); is String -> v.trim().toIntOrNull(); else -> null }
    fun long(v: Any?): Long? = when (v) { is Number -> v.toLong(); is String -> v.trim().toLongOrNull(); else -> null }
    fun double(v: Any?): Double? = when (v) { is Number -> v.toDouble(); is String -> v.trim().toDoubleOrNull(); else -> null }

    fun status(v: Any?): String = when (PluginOut.s(v, 20)) {
        "completed" -> "已完结"; "ongoing" -> "连载中"; else -> ""
    }

    private fun transformOf(v: Any?): JSONObject? {
        val o = v as? JSONObject ?: return null
        return if (o.optString("type") in setOf("stripes", "aes", "xor")) o else null
    }

    fun cover(pluginId: String, o: JSONObject): String {
        val raw = PluginOut.url(o.opt("cover"))
        if (raw.isEmpty()) return ""
        val host = runCatching { java.net.URI(raw).host }.getOrNull() ?: return ""
        if (NetGuard.isIPLiteral(host)) return ""
        val headers = PluginOut.headers(o.opt("coverHeaders"))
        val transform = transformOf(o.opt("coverTransform"))
        return PluginMedia.ref(pluginId, raw, headers, transform)
    }

    fun hit(pluginId: String, o: JSONObject): NovelHit? {
        val id = PluginOut.s(o.opt("id"), 200)
        val title = PluginOut.s(o.opt("title"), 200)
        if (id.isEmpty() || title.isEmpty()) return null
        val cover = cover(pluginId, o)
        val tags = PluginOut.strings(o.opt("tags")) + PluginOut.strings(o.opt("badges"))
        if (ContentFilter.isBlocked(listOf(title) + tags)) return null
        return NovelHit(
            name = title,
            author = PluginOut.s(o.opt("author"), 80),
            url = id,
            cover = cover,
            kind = tags.joinToString(","),
            latest = PluginOut.s(o.opt("latestChapter").takeIf { it != null } ?: o.opt("remarks"), 120),
            intro = PluginOut.s(o.opt("desc") ?: o.opt("intro"), 4000),
            wordCount = PluginOut.s(o.opt("wordCount"), 40),
            updateTime = "",
        )
    }

    fun hits(pluginId: String, arr: Any?, limit: Int = 500): List<NovelHit> {
        val a = arr as? JSONArray ?: return emptyList()
        val out = ArrayList<NovelHit>(minOf(a.length(), limit))
        val seen = HashSet<String>()
        for (i in 0 until minOf(a.length(), limit)) {
            val o = a.optJSONObject(i) ?: continue
            val hit = hit(pluginId, o) ?: continue
            if (seen.add(hit.url)) out += hit
        }
        return out
    }

    /** Old → new, gap-free indices; a row without `index` continues from the previous row. */
    fun chapters(arr: Any?, startIndex: Int = 0): List<NovelChapter> {
        val a = arr as? JSONArray ?: return emptyList()
        val out = ArrayList<NovelChapter>(minOf(a.length(), 5000))
        val seen = HashSet<String>()
        for (i in 0 until minOf(a.length(), 5000)) {
            val o = a.optJSONObject(i) ?: continue
            val id = PluginOut.s(o.opt("id"), 300)
            if (id.isEmpty() || !seen.add(id)) continue
            val index = int(o.opt("index")) ?: (out.lastOrNull()?.index?.plus(1) ?: startIndex)
            val title = PluginOut.s(o.opt("title"), 160).ifEmpty { "第${index + 1}章" }
            out += NovelChapter(
                title = title,
                url = id,
                index = index,
                isVolume = false,
                isVip = o.optBoolean("isVip", false),
                isPay = false,
                updateTime = long(o.opt("updatedAtMs"))?.toString().orEmpty(),
            )
        }
        return out
    }

    fun details(pluginId: String, base: NovelHit, o: JSONObject, chapters: List<NovelChapter>): NovelBookDetails {
        val name = PluginOut.s(o.opt("title"), 200).ifEmpty { base.name }
        val cover = cover(pluginId, o).ifEmpty { base.cover }
        return NovelBookDetails(
            name = name,
            author = PluginOut.s(o.opt("author"), 80).ifEmpty { base.author },
            intro = PluginOut.s(o.opt("desc") ?: o.opt("intro"), 8000).ifEmpty { base.intro },
            cover = cover,
            kind = PluginOut.strings(o.opt("tags")).joinToString(",").ifEmpty { base.kind },
            latest = PluginOut.s(o.opt("latestChapter"), 120).ifEmpty { base.latest },
            chapters = chapters,
            wordCount = PluginOut.s(o.opt("wordCount"), 40).ifEmpty { base.wordCount },
            updateTime = status(o.opt("status")),
        )
    }
}

/** One chapter body, plus the reviewer-only affordances the reader draws around it. */
data class PluginNovelContent(
    val title: String,
    val paragraphs: List<String>,
    val text: String,
    val images: List<String>,
    val authorNote: String,
    val commentCounts: List<Int> = emptyList(),
    val paragraphIndices: List<Int> = emptyList(),
) {
    val isEmpty: Boolean get() = paragraphs.isEmpty() && text.isEmpty() && images.isEmpty()

    /**
     * Reader text: heading first, paragraphs separated by a blank line. Inline `images` stay in the model
     * (`images`, `idjimg://` refs) for the illustrated-novel reader; the text reader would print the tags verbatim.
     */
    fun toText(): String {
        val lines = ArrayList<String>()
        lines += if (paragraphs.isNotEmpty()) paragraphs else text.split("\n").map { it.trim() }.filter { it.isNotEmpty() }
        // 插图以 `<img src="idjimg://…"/>` 内联；滚动阅读器会拆成图片段（Coil 走插件媒体白名单）。
        for (img in images) lines += "<img src=\"$img\"/>"
        if (authorNote.isNotEmpty()) lines += "作者的话：$authorNote"
        var body = lines.joinToString("\n\n")
        if (title.isNotEmpty() && !body.startsWith(title)) body = "$title\n$body"
        return body
    }

    companion object {
        private fun transformOf(v: Any?): JSONObject? {
            val o = v as? JSONObject ?: return null
            return if (o.optString("type") in setOf("stripes", "aes", "xor")) o else null
        }

        fun parse(pluginId: String, o: JSONObject): PluginNovelContent {
            val common = PluginOut.headers(o.opt("headers"))
            val paragraphs = ArrayList<String>()
            val counts = ArrayList<Int>()
            val indices = ArrayList<Int>()
            val rawParas = o.optJSONArray("paragraphs")
            if (rawParas != null) {
                var nextIdx = 0
                for (i in 0 until minOf(rawParas.length(), 5000)) {
                    val row = rawParas.opt(i)
                    val text: String
                    var count = 0
                    var explicitIdx: Int? = null
                    when (row) {
                        is String -> text = row.trim()
                        is JSONObject -> {
                            text = PluginOut.s(row.opt("text"), 20_000)
                            count = row.optInt("commentCount", 0)
                            explicitIdx = PluginNovelOut.int(row.opt("index"))
                        }
                        else -> continue
                    }
                    if (text.isEmpty()) continue
                    val idx = explicitIdx ?: nextIdx
                    nextIdx = maxOf(nextIdx, idx + 1)
                    paragraphs += text
                    counts += count
                    indices += idx
                }
            }
            val images = ArrayList<String>()
            val rawImages = o.optJSONArray("images")
            if (rawImages != null) {
                for (i in 0 until minOf(rawImages.length(), 200)) {
                    val row = rawImages.opt(i)
                    val url = when (row) {
                        is String -> PluginOut.url(row)
                        is JSONObject -> PluginOut.url(row.opt("url"))
                        else -> ""
                    }
                    if (url.isEmpty()) continue
                    val host = runCatching { java.net.URI(url).host }.getOrNull() ?: continue
                    if (NetGuard.isIPLiteral(host)) continue
                    val hdrs = if (row is JSONObject) common + PluginOut.headers(row.opt("headers")) else common
                    val transform = if (row is JSONObject) transformOf(row.opt("transform")) else null
                    images += PluginMedia.ref(pluginId, url, hdrs, transform)
                }
            }
            return PluginNovelContent(
                title = PluginOut.s(o.opt("title"), 200),
                paragraphs = paragraphs,
                text = PluginOut.s(o.opt("text"), 2_000_000),
                images = images,
                authorNote = PluginOut.s(o.opt("authorNote"), 2000),
                commentCounts = counts,
                paragraphIndices = indices,
            )
        }
    }
}

data class PluginNovelReview(
    val id: String,
    val author: String,
    val avatar: String,
    val rating: Double?,
    val content: String,
    val likes: Int,
    val createdAtMs: Long,
)

data class PluginNovelAudioTone(val id: String, val name: String)

data class PluginNovelAudio(
    val url: String,
    val headers: Map<String, String> = emptyMap(),
    val format: String = "",
    val durationMs: Long = 0L,
    val tones: List<PluginNovelAudioTone> = emptyList(),
)

data class PluginNovelShelfGroup(val id: String, val name: String, val count: Int?)

data class PluginNovelShelfItem(
    val id: String,
    val title: String,
    val author: String,
    val cover: String,
    val groupId: String?,
    val groupName: String?,
    val pinned: Boolean,
    val sortOrder: Int?,
    val latestChapter: String?,
    val chapterId: String?,
    val chapterIndex: Int?,
    val progressRatio: Double?,
    val addedAtMs: Long,
    val updatedAtMs: Long,
    val readAtMs: Long,
) {
    fun toJSON(): JSONObject = JSONObject()
        .put("id", id).put("title", title).put("author", author).put("cover", cover)
        .put("groupId", groupId).put("groupName", groupName).put("pinned", pinned).put("sortOrder", sortOrder)
        .put("latestChapter", latestChapter).put("chapterId", chapterId).put("chapterIndex", chapterIndex)
        .put("progressRatio", progressRatio)
        .put("addedAtMs", addedAtMs).put("updatedAtMs", updatedAtMs).put("readAtMs", readAtMs)

    companion object {
        fun of(o: JSONObject): PluginNovelShelfItem? {
            val id = PluginOut.s(o.opt("id"), 200)
            val title = PluginOut.s(o.opt("title"), 200)
            if (id.isEmpty() || title.isEmpty()) return null
            val rawCover = o.optString("cover").trim()
            val cover = if (rawCover.startsWith(PluginMedia.scheme)) rawCover else PluginOut.url(rawCover)
            return PluginNovelShelfItem(
                id = id, title = title,
                author = PluginOut.s(o.opt("author"), 80),
                cover = cover,
                groupId = PluginOut.s(o.opt("groupId"), 100).ifEmpty { null },
                groupName = PluginOut.s(o.opt("groupName"), 40).ifEmpty { null },
                pinned = o.optBoolean("pinned", false),
                sortOrder = PluginNovelOut.int(o.opt("sortOrder")),
                latestChapter = PluginOut.s(o.opt("latestChapter"), 120).ifEmpty { null },
                chapterId = PluginOut.s(o.opt("chapterId"), 300).ifEmpty { null },
                chapterIndex = PluginNovelOut.int(o.opt("chapterIndex")),
                progressRatio = PluginNovelOut.double(o.opt("progressRatio")),
                addedAtMs = PluginNovelOut.long(o.opt("addedAtMs")) ?: 0L,
                updatedAtMs = PluginNovelOut.long(o.opt("updatedAtMs")) ?: 0L,
                readAtMs = PluginNovelOut.long(o.opt("readAtMs")) ?: 0L,
            )
        }
    }
}

data class PluginNovelShelf(
    val groups: List<PluginNovelShelfGroup>,
    val items: List<PluginNovelShelfItem>,
    val hasMore: Boolean,
)

/** Runs one installed `type: "novel"` plugin instance (shared with [PluginVideo] via the same QuickJS context). */
class PluginNovel(private val inst: PluginInstance) {
    val pluginId get() = inst.bundle.manifest.id
    val label get() = inst.bundle.manifest.name

    /** 声明过的能力（读 manifest，不触发 JS，可在组合期安全使用）。 */
    val capabilities: List<String> get() = inst.bundle.manifest.capabilities

    fun supports(cap: String): Boolean =
        cap in inst.bundle.manifest.capabilities || runCatching { inst.has(cap) }.getOrDefault(false)

    private fun call(fn: String, arg: JSONObject, timeout: Double = 30.0): JSONObject = try {
        inst.call(fn, arg, timeout) as? JSONObject ?: JSONObject()
    } catch (e: PluginException) {
        throw ProviderException(e.friendly)
    }

    fun home(): Pair<List<PluginOutCategory>, List<NovelHit>> {
        val o = call("home", JSONObject(), 20.0)
        val cats = PluginOut.objs(o.opt("categories"), 60).mapNotNull { c ->
            val id = PluginOut.s(c.opt("id")); val name = PluginOut.s(c.opt("name"), 40)
            if (id.isEmpty() || name.isEmpty() || ContentFilter.isBlocked(listOf(name, id))) null
            else PluginOutCategory(id, name, c.optBoolean("isRank", false), PluginOut.s(c.opt("group"), 30).ifEmpty { null })
        }
        return cats to PluginNovelOut.hits(pluginId, o.opt("items"))
    }

    fun category(id: String, page: Int): Pair<List<NovelHit>, Boolean> {
        val o = call("category", JSONObject().put("id", id).put("page", maxOf(1, page)), 25.0)
        val items = PluginNovelOut.hits(pluginId, o.opt("items"))
        return items to (o.optBoolean("hasMore", false) && items.isNotEmpty())
    }

    fun search(keyword: String, page: Int): List<NovelHit> {
        val kw = keyword.trim()
        if (kw.isEmpty()) return emptyList()
        val o = call("search", JSONObject().put("keyword", kw).put("page", maxOf(1, page)), 25.0)
        return PluginNovelOut.hits(pluginId, o.opt("items"))
    }

    fun chapters(bookId: String): List<NovelChapter> {
        val chapters = ArrayList<NovelChapter>()
        val seenIds = HashSet<String>()
        val seenCursors = HashSet<String>()
        var page = 1
        var cursor: String? = null
        var guard = 0
        while (guard++ < 50) {
            val arg = JSONObject().put("id", bookId).put("page", page)
            cursor?.let { arg.put("cursor", it) }
            val o = call("chapters", arg, 30.0)
            val startIdx = (chapters.lastOrNull()?.index ?: -1) + 1
            var added = 0
            for (ch in PluginNovelOut.chapters(o.opt("chapters"), startIndex = startIdx)) {
                if (seenIds.add(ch.url)) {
                    chapters += ch
                    added++
                }
            }
            if (!o.optBoolean("hasMore", false) || added == 0) break
            val next = PluginOut.s(o.opt("nextCursor"), 200).ifEmpty { null }
            if (next != null) {
                if (!seenCursors.add(next)) break
                cursor = next
            } else {
                cursor = null
            }
            page++
        }
        return chapters
    }

    fun detail(book: NovelHit): NovelBookDetails {
        val o = call("detail", JSONObject().put("id", book.url), 25.0)
        val inline = PluginNovelOut.chapters(o.opt("chapters"))
        val chapters = if (inline.isNotEmpty()) inline else chapters(book.url)
        return PluginNovelOut.details(pluginId, book, o, chapters)
    }

    fun content(bookId: String, chapterId: String): PluginNovelContent {
        val o = call("content", JSONObject().put("bookId", bookId).put("chapterId", chapterId), 30.0)
        val parsed = PluginNovelContent.parse(pluginId, o)
        if (parsed.isEmpty) throw ProviderException.upstream("插件没有返回正文")
        return parsed
    }

    fun reviews(bookId: String, page: Int = 1): List<PluginNovelReview> {
        if (!supports("reviews")) return emptyList()
        val o = call("reviews", JSONObject().put("bookId", bookId).put("page", maxOf(1, page)), 20.0)
        return reviewRows(o)
    }

    fun paragraphComments(bookId: String, chapterId: String, paraIndex: Int): List<PluginNovelReview> {
        if (!supports("paragraphComments")) return emptyList()
        val o = call("paragraphComments", JSONObject().put("bookId", bookId).put("chapterId", chapterId).put("paraIndex", paraIndex), 20.0)
        return reviewRows(o)
    }

    private fun reviewRows(o: JSONObject): List<PluginNovelReview> = PluginOut.objs(o.opt("items"), 200).mapNotNull { r ->
        val content = PluginOut.s(r.opt("content"), 4000)
        if (content.isEmpty()) return@mapNotNull null
        PluginNovelReview(
            id = PluginOut.s(r.opt("id"), 200).ifEmpty { "${pluginId}:${System.nanoTime()}" },
            author = PluginOut.s(r.opt("author"), 80),
            avatar = PluginOut.url(r.opt("avatar")).let { if (it.isEmpty()) "" else PluginMedia.ref(pluginId, it) },
            rating = PluginNovelOut.double(r.opt("rating")),
            content = content,
            likes = PluginNovelOut.int(r.opt("likes")) ?: 0,
            createdAtMs = PluginNovelOut.long(r.opt("createdAtMs")) ?: 0L,
        )
    }

    /** 有声书 / AI 音色：`audioPlay` 返回可播放地址 + 允许的请求头（URL 须为公网 HTTPS 且在插件媒体白名单内）。 */
    fun audio(bookId: String, chapterId: String, toneId: String? = null): PluginNovelAudio {
        if (!supports("audioPlay")) throw ProviderException.upstream("这个插件没有声明听书能力")
        val arg = JSONObject().put("bookId", bookId).put("chapterId", chapterId)
        toneId?.takeIf { it.isNotBlank() }?.let { arg.put("toneId", it) }
        val o = call("audioPlay", arg, 20.0)
        val url = PluginOut.url(o.opt("url"))
        if (url.isEmpty()) throw ProviderException.upstream("插件没有返回音频地址")
        val parsed = runCatching { java.net.URI(url) }.getOrNull()
        val host = parsed?.host
        if (parsed == null || host.isNullOrBlank() || parsed.scheme != "https" ||
            parsed.rawUserInfo != null || (parsed.port != -1 && parsed.port != 443) ||
            NetGuard.isIPLiteral(host) || !inst.host.allowsMedia(host) ||
            (inst.host.fixture == null && NetGuard.resolvesToBlocked(host))
        ) {
            throw ProviderException.upstream("音频地址不在插件白名单或不是安全的公网 HTTPS 地址")
        }
        val tones = PluginOut.objs(o.opt("tones"), 50).mapNotNull { t ->
            val id = PluginOut.s(t.opt("id"), 100); val name = PluginOut.s(t.opt("name"), 40)
            if (id.isEmpty() || name.isEmpty()) null else PluginNovelAudioTone(id, name)
        }
        return PluginNovelAudio(
            url = url,
            headers = PluginOut.headers(o.opt("headers")),
            format = PluginOut.s(o.opt("format"), 20),
            durationMs = PluginNovelOut.long(o.opt("durationMs")) ?: 0L,
            tones = tones,
        )
    }

    fun bookshelf(group: String? = null, page: Int = 1): PluginNovelShelf {
        val arg = JSONObject().put("page", maxOf(1, page))
        group?.takeIf { it.isNotBlank() }?.let { arg.put("group", it) }
        val o = call("accountBookshelf", arg, 25.0)
        val groups = PluginOut.objs(o.opt("groups"), 50).mapNotNull { g ->
            val id = PluginOut.s(g.opt("id"), 100); val name = PluginOut.s(g.opt("name"), 40)
            if (id.isEmpty() || name.isEmpty()) null else PluginNovelShelfGroup(id, name, PluginNovelOut.int(g.opt("count")))
        }
        val items = PluginOut.objs(o.opt("items"), 500).mapNotNull { PluginNovelShelfItem.of(it) }
            .distinctBy { it.id }
            .map {
                val c = it.cover
                val wrapped = when {
                    c.isEmpty() -> ""
                    c.startsWith(PluginMedia.scheme) -> c
                    else -> PluginMedia.ref(pluginId, c)
                }
                it.copy(cover = wrapped)
            }
        return PluginNovelShelf(groups, items, o.optBoolean("hasMore", false) && items.isNotEmpty())
    }

    fun setBookshelf(bookId: String, inShelf: Boolean, groupId: String? = null): String {
        val arg = JSONObject().put("bookId", bookId).put("inShelf", inShelf)
        groupId?.takeIf { it.isNotBlank() }?.let { arg.put("groupId", it) }
        val o = call("accountSetBookshelf", arg, 20.0)
        if (!o.optBoolean("ok", false)) throw ProviderException.upstream(PluginOut.s(o.opt("message"), 200).ifEmpty { "云端书架未生效" })
        return PluginOut.s(o.opt("message"), 200)
    }

    fun reportProgress(bookId: String, chapterId: String, chapterIndex: Int, ratio: Double, readAtMs: Long): String {
        val o = call(
            "accountReportNovelProgress",
            JSONObject()
                .put("bookId", bookId)
                .put("chapterId", chapterId)
                .put("chapterIndex", maxOf(0, chapterIndex))
                .put("progressRatio", ratio.coerceIn(0.0, 1.0))
                .put("readAtMs", readAtMs),
            15.0,
        )
        if (!o.optBoolean("ok", false)) throw ProviderException.upstream(PluginOut.s(o.opt("message"), 200).ifEmpty { "阅读进度未同步" })
        return PluginOut.s(o.opt("message"), 200)
    }
}

/** Minimal category carrier shared with the plugin video/comic providers (`CMSCategory` keeps its own shape). */
data class PluginOutCategory(val id: String, val name: String, val isRank: Boolean, val group: String?)

/**
 * Core → app seam: the Core module cannot reach the installed-plugin store, so the app installs the resolver at
 * startup (`IdjApp.onCreate`). A null resolver (unit tests / no plugins) simply means "this source is not a plugin".
 */
object PluginNovelBridge {
    @Volatile var resolver: ((String) -> PluginNovel?)? = null

    fun of(pluginId: String): PluginNovel? = resolver?.invoke(pluginId)

    /** Synthetic [app.iduanju.core.novel.NovelSource] JSON for an enabled novel plugin. */
    fun sourceJson(pluginId: String, name: String, group: String = "插件"): org.json.JSONObject = org.json.JSONObject()
        .put("bookSourceUrl", PluginNovelSource.key(pluginId))
        .put("_idjPlugin", pluginId)
        .put("bookSourceName", name)
        .put("bookSourceGroup", group)
        .put("bookSourceType", 0)
        .put("enabled", true)
}
