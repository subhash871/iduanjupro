package app.iduanju.core.tg

import app.iduanju.core.hongguo.*
import app.iduanju.core.util.ProviderException
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import org.jsoup.Jsoup
import org.jsoup.nodes.Element
import java.time.Instant
import java.util.concurrent.TimeUnit

/** Telegram public channel read through the web preview `t.me/s/<name>` (iOS TGModels/TGParser/TGClient). No account, no keys. */
data class TGChannel(val username: String, var title: String = "", var avatar: String = "", var subscribers: String = "", var about: String = "",
                     val isAdult: Boolean = false, val addedAt: Long = System.currentTimeMillis(),
                     var previewUnavailable: String? = null, val adBlock: Boolean = true) {
    val id get() = username.lowercase()
    val displayName get() = title.ifEmpty { "@$username" }
    fun toJSON(): JSONObject = JSONObject().put("username", username).put("title", title).put("avatar", avatar).put("subscribers", subscribers).put("about", about).put("isAdult", isAdult).put("addedAt", addedAt)
        .apply { if (!previewUnavailable.isNullOrEmpty()) put("previewUnavailable", previewUnavailable); put("adBlock", adBlock) }
    companion object {
        fun fromJSON(o: JSONObject) = TGChannel(
            o.optString("username"), o.optString("title"), o.optString("avatar"), o.optString("subscribers"), o.optString("about"),
            o.optBoolean("isAdult"), o.optLong("addedAt"),
            o.optString("previewUnavailable").takeIf { it.isNotEmpty() },
            o.optBoolean("adBlock", true),
        )
        /** Accepts `name`, `@name`, `t.me/name`, `https://t.me/s/name`, `https://t.me/name/123`. */
        fun normalize(raw: String): String? {
            var s = raw.trim()
            for (p in listOf("https://", "http://")) if (s.lowercase().startsWith(p)) s = s.drop(p.length)
            for (p in listOf("www.t.me/", "t.me/s/", "t.me/", "telegram.me/s/", "telegram.me/", "@")) if (s.lowercase().startsWith(p)) s = s.drop(p.length)
            if (s.lowercase().startsWith("s/")) s = s.drop(2)
            s = s.split('/', '?', '#').firstOrNull() ?: ""
            return if (s.length in 4..64 && s.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '_' }) s else null
        }
    }
}

data class TGMedia(val kind: Kind, val thumb: String, val video: String? = null, val duration: Int = 0, val link: String = "", val spoiler: Boolean = false) {
    enum class Kind { photo, video, gif }
}
data class TGButton(val text: String, val url: String)
data class TGLinkPreview(val site: String, val title: String, val desc: String, val image: String, val url: String)
data class TGTextLink(val offset: Int, val length: Int, val url: String)
data class TGPost(
    val channel: String, val msgId: Int, var date: Long = 0, var author: String = "", var text: String = "",
    var media: List<TGMedia> = emptyList(), var links: List<String> = emptyList(), var buttons: List<TGButton> = emptyList(),
    var preview: TGLinkPreview? = null, var views: String = "", var forwardedFrom: String = "", var isService: Boolean = false,
    var textLinks: List<TGTextLink> = emptyList(),
) {
    val id get() = channel.lowercase() + "/" + msgId
    val permalink: String
        get() {
            if (channel.startsWith("td-")) {
                val cid = channel.removePrefix("td").toLongOrNull()
                if (cid != null && cid < -1_000_000_000_000L) {
                    return "https://t.me/c/${-1_000_000_000_000L - cid}/$msgId"
                }
            }
            return "https://t.me/$channel/$msgId"
        }
}
data class TGChannelPage(val info: TGChannel?, val posts: List<TGPost>, val before: Int?)

object TGParser {
    private fun bg(e: Element?): String = e?.attr("style")?.let { Regex("background-image:url\\('([^']+)'\\)").find(it)?.groupValues?.get(1) } ?: ""
    private fun clock(s: String) = s.split(":").fold(0) { a, p -> a * 60 + (p.toIntOrNull() ?: 0) }
    private fun normalizeHref(raw: String): String? {
        val h = raw.trim()
        return when {
            h.isEmpty() || h.startsWith("?") || h.startsWith("#") || h.startsWith("javascript:", ignoreCase = true) -> null
            h.startsWith("http://", ignoreCase = true) || h.startsWith("https://", ignoreCase = true) || h.startsWith("tg:", ignoreCase = true) -> h
            h.startsWith("//") -> "https:$h"
            h.startsWith("t.me/", ignoreCase = true) || h.startsWith("telegram.me/", ignoreCase = true) -> "https://$h"
            h.startsWith("/") -> "https://t.me$h"
            else -> null
        }
    }

    /** Message HTML -> plain text keeping line breaks + UTF-16 anchor offsets. */
    fun richText(e: Element?): Pair<String, List<TGTextLink>> {
        if (e == null) return "" to emptyList()
        val sb = StringBuilder()
        val rawLinks = ArrayList<TGTextLink>()
        fun walk(node: org.jsoup.nodes.Node) {
            when (node) {
                is org.jsoup.nodes.TextNode -> sb.append(org.jsoup.parser.Parser.unescapeEntities(node.wholeText, false))
                is Element -> {
                    if (node.normalName() == "br") {
                        sb.append('\n')
                        return
                    }
                    val href = if (node.normalName() == "a") normalizeHref(node.attr("href")) else null
                    val start = sb.length
                    for (child in node.childNodes()) walk(child)
                    val end = sb.length
                    if (href != null && end > start) rawLinks.add(TGTextLink(start, end - start, href))
                }
            }
        }
        for (child in e.childNodes()) walk(child)
        val full = sb.toString()
        var lead = 0
        while (lead < full.length && full[lead].isWhitespace()) lead++
        var tail = full.length
        while (tail > lead && full[tail - 1].isWhitespace()) tail--
        if (lead >= tail) return "" to emptyList()
        val trimmed = full.substring(lead, tail)
        if (rawLinks.isEmpty()) return trimmed to emptyList()
        val links = ArrayList<TGTextLink>(rawLinks.size)
        for (l in rawLinks) {
            val s = maxOf(l.offset, lead) - lead
            val end = minOf(l.offset + l.length, tail) - lead
            if (end > s) links.add(TGTextLink(s, end - s, l.url))
        }
        return trimmed to links
    }

    fun text(e: Element?): String = richText(e).first

    fun page(html: String, channel: String): TGChannelPage {
        val doc = Jsoup.parse(html, "https://t.me/")
        val posts = doc.select("div.tgme_widget_message_wrap").mapNotNull { post(it) }.sortedByDescending { it.msgId }
        val before = Regex("data-before=\"(\\d+)\"").find(html)?.groupValues?.get(1)?.toIntOrNull()
            ?: Regex("<link rel=\"prev\" href=\"[^\"]*before=(\\d+)").find(html)?.groupValues?.get(1)?.toIntOrNull()
        return TGChannelPage(info(doc, channel), posts, before)
    }

    fun info(doc: org.jsoup.nodes.Document, channel: String): TGChannel? {
        val title = doc.selectFirst(".tgme_channel_info_header_title")?.text()?.trim().orEmpty()
        if (title.isEmpty()) return null
        val user = doc.selectFirst(".tgme_channel_info_header_username a")?.text()?.removePrefix("@")?.takeIf { it.isNotEmpty() } ?: channel
        val subs = doc.select(".tgme_channel_info_counter").firstOrNull { it.selectFirst(".counter_type")?.text()?.startsWith("subscriber") == true }?.selectFirst(".counter_value")?.text() ?: ""
        return TGChannel(user, title, doc.selectFirst("i.tgme_page_photo_image img")?.attr("src") ?: "", subs, text(doc.selectFirst(".tgme_channel_info_description")))
    }

    fun post(w: Element): TGPost? {
        val m = w.selectFirst("[data-post]") ?: return null
        val dp = m.attr("data-post").split("/"); if (dp.size != 2) return null
        val id = dp[1].toIntOrNull() ?: return null
        val p = TGPost(dp[0], id)
        p.isService = m.hasClass("service_message") || w.outerHtml().contains("service_message")
        p.author = w.selectFirst(".tgme_widget_message_from_author")?.text().orEmpty()
        p.forwardedFrom = w.selectFirst(".tgme_widget_message_forwarded_from_name")?.text().orEmpty()
        w.selectFirst("time[datetime]")?.attr("datetime")?.let { p.date = runCatching { java.time.OffsetDateTime.parse(it).toEpochSecond() }.getOrDefault(0) }
        p.views = w.selectFirst(".tgme_widget_message_views")?.text().orEmpty()
        // the post's own text is the last js-message_text (a reply quote comes first)
        w.select("div.js-message_text").lastOrNull()?.let { body ->
            val (plain, rich) = richText(body)
            p.text = plain
            p.textLinks = rich
            p.links = body.select("a[href]").mapNotNull { normalizeHref(it.attr("href")) }
        }
        p.media = w.select("a.tgme_widget_message_photo_wrap, a.tgme_widget_message_video_player").mapNotNull { a ->
            val link = a.attr("href").replace("?single", "")
            val spoiler = a.className().contains("blured")
            if (a.hasClass("tgme_widget_message_photo_wrap")) bg(a).takeIf { it.isNotEmpty() }?.let { TGMedia(TGMedia.Kind.photo, it, link = link, spoiler = spoiler) }
            else {
                val src = a.selectFirst("video[src]")?.attr("src")
                val dur = a.selectFirst(".message_video_duration")?.text()?.let(::clock) ?: 0
                val gif = a.selectFirst(".tgme_widget_message_gif") != null || (src != null && dur == 0 && a.selectFirst("video[loop]") != null)
                TGMedia(if (gif) TGMedia.Kind.gif else TGMedia.Kind.video, bg(a.selectFirst("i.tgme_widget_message_video_thumb")), src, dur, link, spoiler)
            }
        }
        p.buttons = w.select("a.tgme_widget_message_inline_button[href]").map { TGButton(it.text().trim(), it.attr("href")) }
        w.selectFirst("a.tgme_widget_message_link_preview[href]")?.let { lp ->
            p.preview = TGLinkPreview(lp.selectFirst(".link_preview_site_name")?.text().orEmpty(), lp.selectFirst(".link_preview_title")?.text().orEmpty(),
                lp.selectFirst(".link_preview_description")?.text().orEmpty(), bg(lp.selectFirst("i[style]")), lp.attr("href"))
        }
        if (p.text.isEmpty() && p.media.isEmpty() && p.preview == null && !p.isService) p.text = w.selectFirst(".message_media_not_supported_label")?.text().orEmpty()
        return p
    }
}

class TGClient(var base: String = "https://t.me") {
    private val http = OkHttpClient.Builder().callTimeout(15, TimeUnit.SECONDS).build()
    @Volatile var fixture: ((String) -> Pair<String, String>?)? = null

    fun page(channel: String, before: Int? = null, query: String? = null): TGChannelPage {
        val q = listOfNotNull(query?.takeIf { it.isNotEmpty() }?.let { "q=" + java.net.URLEncoder.encode(it, "UTF-8") }, before?.let { "before=$it" })
        val (html, final) = get("$base/s/$channel" + if (q.isEmpty()) "" else "?" + q.joinToString("&"))
        if (!java.net.URI(final).path.startsWith("/s/")) throw ProviderException("@$channel 的网页预览不可用（频道关闭了网页预览或不是公开频道）。可「在 Telegram 中打开」。")
        return TGParser.page(html, channel)
    }

    /** Fresh copy of one post (video URLs carry an expiring token). */
    fun post(channel: String, id: Int): TGPost? = page(channel, before = id + 1).posts.firstOrNull { it.msgId == id }

    private fun get(url: String): Pair<String, String> {
        fixture?.invoke(url)?.let { return it }
        http.newCall(Request.Builder().url(url).header("User-Agent", UA).header("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8").build()).execute().use { r ->
            if (r.code !in 200..299) throw ProviderException("Telegram 网页预览 HTTP ${r.code}")
            return (r.body?.string() ?: "") to r.request.url.toString()
        }
    }

    companion object { const val UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1" }
}

/** Telegram videos reuse the long-video player: series id `tg:<channel>:<msgId>:<mediaIndex>` (no slashes: it travels in nav routes) (iOS TGVideoProvider). */
object TGVideo {
    fun isTG(id: String) = id.startsWith("tg:") || id.startsWith("td:")
    fun sid(p: TGPost, i: Int) = "tg:${p.channel}:${p.msgId}:$i"
    fun tdSid(chatId: Long, p: TGPost, i: Int) = "td:$chatId:${p.msgId}:$i"
    fun series(p: TGPost, i: Int, ch: TGChannel?): HGSeries? {
        val m = p.media.getOrNull(i) ?: return null; if (m.video == null) return null
        val title = p.text.lineSequence().firstOrNull()?.take(60).orEmpty()
        return HGSeries(seriesId = sid(p, i), title = title.ifEmpty { "${ch?.displayName ?: "@" + p.channel} · 视频" }, cover = m.thumb,
            subtitle = ch?.displayName ?: "@${p.channel}", author = p.channel, duration = m.duration, onlineTime = p.date, orientation = "landscape")
    }
    data class SidParts(val isTd: Boolean, val target: String, val msgId: Int, val mediaIndex: Int)

    fun parseSid(id: String): SidParts? {
        val isTd = id.startsWith("td:")
        val stripped = when {
            id.startsWith("tg:") -> id.removePrefix("tg:")
            isTd -> id.removePrefix("td:")
            else -> return null
        }
        val s = stripped.split(":")
        if (s.size != 3 || s[0].isEmpty()) return null
        val msgId = s[1].toIntOrNull() ?: return null
        val mediaIndex = s[2].toIntOrNull() ?: return null
        return SidParts(isTd = isTd, target = s[0], msgId = msgId, mediaIndex = mediaIndex)
    }

    private fun parts(id: String): Triple<String, Int, Int>? =
        parseSid(id)?.let { Triple(it.target, it.msgId, it.mediaIndex) }
    fun detailFromPost(id: String, p: TGPost, mediaIndex: Int, channelTitle: String?): HGSeriesDetail {
        val m = p.media.getOrNull(mediaIndex) ?: throw ProviderException("视频不存在")
        val url = m.video ?: throw ProviderException("视频过大，网页预览不提供直链，请登录 TDLib 或在 Telegram 中打开")
        val title = p.text.lineSequence().firstOrNull()?.take(60).orEmpty().ifEmpty { "${channelTitle ?: "@" + p.channel} · 视频" }
        return HGSeriesDetail(
            seriesId = id, title = title, cover = m.thumb, desc = p.text, author = channelTitle ?: p.channel,
            onlineTime = p.date, totalEps = 1,
            episodes = listOf(HGEpisode(1, id, m.duration, title, page = url)),
            episodeLabel = "频道视频", source = "Telegram",
        )
    }
    fun detail(client: TGClient, id: String, ch: TGChannel?, cachedPost: TGPost? = null): HGSeriesDetail {
        val (c, msg, i) = parts(id) ?: throw ProviderException.invalid("频道视频 id 无效")
        if (cachedPost != null && cachedPost.media.getOrNull(i)?.video != null) {
            return detailFromPost(id, cachedPost, i, ch?.displayName)
        }
        if (id.startsWith("td:")) throw ProviderException("TDLib 帖子缓存已失效，请返回刷新频道后再试")
        val p = client.post(c, msg) ?: throw ProviderException("帖子已删除或不可见")
        val s = series(p, i, ch) ?: throw ProviderException("视频过大，网页预览不提供直链，请在 Telegram 中打开")
        return HGSeriesDetail(seriesId = id, title = s.title, cover = s.cover, desc = p.text, author = c, onlineTime = p.date, totalEps = 1,
            episodes = listOf(HGEpisode(1, id, s.duration, s.title, page = p.media[i].video)), episodeLabel = "频道视频", source = "Telegram")
    }
    fun resolve(client: TGClient, ep: HGEpisode, cachedPost: TGPost? = null): HGResolvedVideo {
        val (c, msg, i) = parts(ep.vid) ?: throw ProviderException.invalid("频道视频 id 无效")
        val cachedUrl = cachedPost?.media?.getOrNull(i)?.video ?: ep.page
        if (cachedUrl != null && (cachedUrl.startsWith("${TDFileRef.SCHEME}://") || cachedUrl.startsWith("file://"))) {
            val ref = TDFileRef.parse(cachedUrl)
            val quality = if (ref?.streaming == false) "原画·整段" else "原画"
            val st = HGStream("tg", quality, cachedUrl, kind = HGStreamKind.mp4Clear, headers = emptyMap(), format = ref?.mime)
            return HGResolvedVideo(ep.vid, cachedUrl, streams = listOf(st))
        }
        // CDN links carry an expiring token: refetch the post for a fresh one (falls back to the cached link)
        val url = runCatching { client.post(c, msg)?.media?.getOrNull(i)?.video }.getOrNull() ?: cachedUrl ?: throw ProviderException.upstream("视频地址为空")
        val st = HGStream("tg", "原画", url, kind = HGStreamKind.mp4Clear, headers = mapOf("User-Agent" to TGClient.UA))
        return HGResolvedVideo(ep.vid, url, streams = listOf(st))
    }
}
