package app.iduanju.core.hongguo

import app.iduanju.core.util.Bytes
import app.iduanju.core.util.GoURL
import app.iduanju.core.util.J
import app.iduanju.core.util.ProviderException
import app.iduanju.core.util.u
import okhttp3.CookieJar
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.File
import java.net.InetSocketAddress
import java.net.Proxy
import java.security.MessageDigest
import java.util.concurrent.Callable
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPOutputStream
import java.io.ByteArrayOutputStream
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec
import app.iduanju.core.hongguo.HongguoClient.Companion.UA
import app.iduanju.core.hongguo.HongguoClient.Companion.URL_BOOK_DIR
import app.iduanju.core.hongguo.HongguoClient.Companion.URL_DETAIL
import app.iduanju.core.hongguo.HongguoClient.Companion.URL_RANK_CELL
import app.iduanju.core.hongguo.HongguoClient.Companion.nowMs
import app.iduanju.core.hongguo.HongguoClient.Companion.rankSelected
import app.iduanju.core.hongguo.HongguoClient.Companion.rankSubIds
import app.iduanju.core.hongguo.HongguoClient.PlayerEmptyBody

// ---- search (list.go buildSearchTabURL / parseSearchJSONForTab) ----

private fun HongguoClient.selectorId(f: HGContentFilter): String? = when (f) {
    HGContentFilter.human -> "content_type_short_play"; HGContentFilter.comic -> "content_type_dynamic_comic"
    HGContentFilter.ai -> "content_type_ai_dynamic_comic"; HGContentFilter.all -> null
}

private fun HongguoClient.contentFilterOf(vd: JSONObject): HGContentFilter? {
    val det = J.dict(vd.opt("video_detail"))
    return when (J.firstPositive(vd.opt("content_type"), det.opt("content_type"))) {
        1L -> HGContentFilter.human
        1004L -> if (J.firstNonEmpty(J.str(det.opt("video_category_type")), J.str(vd.opt("video_category_type"))) == "ai_video") HGContentFilter.ai else HGContentFilter.comic
        else -> null
    }
}

/** cursor = previous nextCursor ("offset|passback"). Series-landing expansion (系列剧卡) not yet ported. */
internal fun HongguoClient.searchImpl(q: String, contentFilter: HGContentFilter = HGContentFilter.all, cursor: String? = null): HGPage {
    val d = ensureDevice()
    var offset = 0; var passback = ""
    if (!cursor.isNullOrEmpty()) {
        val parts = cursor.split("|", limit = 2)
        offset = parts[0].toIntOrNull() ?: 0
        if (parts.size > 1) passback = parts[1]
    }
    val last = lastSearchQuery.ifEmpty { q }
    val interval = if (lastSearchAt > 0) maxOf(0L, nowMs() - lastSearchAt) else 0L
    val first = offset == 0 && !searchEntered
    if (offset == 0) { searchEntered = true; lastSearchQuery = q; lastSearchAt = nowMs() }
    val sid = d.cdid.ifEmpty { "0" }
    var u = "https://api5-normal-sinfonlinec.fqnovel.com/reading/bookapi/search/tab/v?" +
        "bookshelf_search_plan=4&live_room_id=0&user_is_login=0&bookstore_tab=-1&biz_config_ctx_infos&last_book_id=0" +
        "&last_search_page_query=" + GoURL.queryEscape(last) +
        "&clicked_content=page_search_button&report_info&use_lynx=false&last_book_consume_time=0&product_id=0&line_words_num=0" +
        "&tab_name&last_consume_interval=0&pad_column_cover=0&last_chapter_id=0&only_feed=false&offset=$offset" +
        "&from_rs=false&only_large_card=false&query=" + GoURL.queryEscape(q) +
        "&count=0&search_source=0&search_source_id=clks%23%23%23&use_correct=false&last_search_page_interval=$interval" +
        "&seed_product_id=0&from_half_screen=false&is_first_enter_search=$first" +
        "&iid=${d.iid}&device_id=${d.deviceId}&ac=wifi&channel=vivo_8662_64&aid=8662&app_name=novelread" +
        "&version_code=73532&version_name=7.3.5.32&device_platform=android&os=android&ssmix=a" +
        "&device_type=NX809J&device_brand=Nubia&language=zh&os_api=31&os_version=12" +
        "&manifest_version_code=73532&resolution=1280*720&dpi=240&update_version_code=73532&_rticket=${nowMs()}" +
        "&normal_session_cnt_in_day=1&gender=2&cold_start_session_cnt_in_day=1&host_abi=arm64-v8a&dragon_device_type=pad" +
        "&sys_mini_window=0&pv_player=73532&app_mini_window=0&normal_session_id=" + GoURL.queryEscape("$sid#1") +
        "&compliance_status=0&har_status=1&cold_start_session_id=" + GoURL.queryEscape(sid) +
        "&cold_start_session_cnt_in_life=1&charging=0&normal_session_cnt_in_life=1&is_power_save_mode=0&app_dark_mode=0" +
        "&screen_brightness=102&battery_pct=80&down_speed=30000&sys_dark_mode=0&need_personal_recommend=1&player_so_load=1" +
        "&font_scale=100&is_android_pad_screen=1&network_type=4&rom_version=Nubia-user+12.0.0+20171130.276299+release-keys" +
        "&current_volume=33&cdid=${d.cdid}&client_ab_info=" +
        GoURL.queryEscape("""{"middle_style_from_video":false,"result_style_from_video":false}""")
    selectorId(contentFilter)?.let { u += "&selected_items=" + GoURL.queryEscape(it) }
    if (passback.isNotEmpty()) u += "&passback=" + GoURL.queryEscape(passback)

    var lastErr: Exception = ProviderException.upstream("搜索失败")
    for (attempt in 0 until 3) {
        if (attempt > 0) Thread.sleep(1600)
        val j = try { list(u, signed = true) } catch (e: Exception) { lastErr = e; continue }
        val code = J.str(j.opt("code"))
        if (code != "0") {
            lastErr = ProviderException.upstream("search code=$code ${J.str(j.opt("message"))}")
            if (code == "100103") continue
            break
        }
        for (tab in J.arr(j.opt("search_tabs"))) {
            val tm = J.dict(tab)
            if (!(J.int(tm.opt("tab_type")) == 11 || J.str(tm.opt("title")) == "综合")) continue
            val items = ArrayList<HGSeries>(); val seen = HashSet<String>()
            val lands = ArrayList<HGDetailExtras.SeriesLandRef>()
            for (c in J.arr(tm.opt("data"))) {
                val cm = J.dict(c)
                val land = HGDetailExtras.seriesLandFromCell(cm)
                if (land.stickIds.isNotEmpty()) {
                    lands.add(land)
                    continue
                }
                var vds = J.arr(cm.opt("video_data"))
                if (vds.isEmpty()) (cm.opt("video_data") as? JSONObject)?.let { vds = listOf(it) }
                val fallbackSid = firstID(cm, "book_id", "search_result_id")
                for (v in vds) {
                    val vm = J.dict(v)
                    if (contentFilter != HGContentFilter.all && contentFilterOf(vm) != contentFilter) continue
                    val s = parseVideoData(vm)
                    if (s.seriesId.isEmpty() && s.title.isNotEmpty()) s.seriesId = fallbackSid
                    if (!looksSID(s.seriesId) || s.title.isEmpty()) continue
                    if (!seen.add(s.seriesId)) continue
                    items.add(s)
                }
            }
            for (land in lands) {
                val more = try { HGDetailExtras.seriesLanding(this, land.stickIds, land.from, land.query, land.bookId) } catch (_: Exception) { emptyList() }
                for (s in more) {
                    if (!looksSID(s.seriesId) || s.title.isEmpty()) continue
                    if (seen.add(s.seriesId)) items.add(s)
                }
            }
            val next = J.int(tm.opt("next_offset"))
            return HGPage(items, J.bool(tm.opt("has_more")), next, "$next|${J.str(tm.opt("passback"))}")
        }
        lastErr = ProviderException.upstream("search 缺少综合栏")
    }
    throw lastErr
}

// ---- panel / category (gateway category_transport.go) ----

internal fun HongguoClient.panelImpl(genre: String = ""): HGPanel {
    require(genre in listOf("", "short_play", "comic_series", "ai_series")) { "未知剧种" }
    panelCache[genre]?.let { (at, p) -> if (nowMs() - at < 600_000) return p }
    val data = categoryData(if (genre.isEmpty()) emptyMap() else mapOf("genre" to listOf(genre)), 0, "", emptyList(), true)
    val rows = J.arr(data.opt("selector_rows")).map { r ->
        val rm = J.dict(r)
        HGFilterRow(J.str(rm.opt("type")), J.str(rm.opt("row_name")), J.int(rm.opt("selection_type")),
            J.arr(rm.opt("items")).map { HGFilterOption(J.str(J.dict(it).opt("selector_item_id")), J.str(J.dict(it).opt("show_name"))) })
    }
    return HGPanel(rows).also { panelCache[genre] = nowMs() to it }
}

internal fun HongguoClient.categoryImpl(filterIds: List<String>, offset: Int = 0, sessionId: String? = null, seenIds: List<String> = emptyList()): HGPage {
    val genre = filterIds.firstOrNull { it in listOf("short_play", "comic_series", "ai_series") } ?: ""
    val selection = categorySelection(panel(genre), filterIds)
    val data = categoryData(selection, offset, sessionId ?: "", seenIds, false)
    val next = J.int(data.opt("next_offset"))
    val sess = J.str(data.opt("session_id")).ifEmpty { sessionId ?: "" }
    val more = J.bool(data.opt("has_more")) && next > offset && sess.isNotEmpty()
    return HGPage(J.arr(data.opt("video_data")).map { parseVideoData(J.dict(it)) }, more, next, null, sess)
}

private fun HongguoClient.categoryData(selection: Map<String, List<String>>, offset: Int, session: String, seen: List<String>, panel: Boolean): JSONObject {
    val d = ensureDevice()
    val body = categoryBody(selection, offset, session, seen, panel)
    val pairs = listQuery(d, 0).split("&").mapNotNull { part ->
        val i = part.indexOf('='); val key = if (i < 0) part else part.substring(0, i)
        if (key.isEmpty() || key == "_rticket") null else key to java.net.URLDecoder.decode(if (i < 0) "" else part.substring(i + 1), "UTF-8")
    }
    val now = nowMs()
    val query = HGPlayerSign.encodeQuery(pairs + listOf("ts" to (now / 1000).toString(), "_rticket" to now.toString()))
    val headers = HGPlaybackSign.headers(query, body, (now / 1000).toUInt(), emptyInstallToken = true).toMutableMap().apply {
        put("x-ss-req-ticket", now.toString()); put("sdk-version", "2"); put("x-xs-from-web", "0")
    }
    val rb = Request.Builder().url("https://api5-normal-sinfonlinea.fqnovel.com$categoryPath?$query").post(body.toRequestBody("application/json; charset=UTF-8".toMediaType()))
    for ((k, v) in headers) rb.header(k, v)
    rb.header("User-Agent", UA).header("x-ss-dp", "8662")
    val j = send(rb.build(), retries = 0)
    if (J.str(j.opt("code")) != "0") throw ProviderException.upstream("分类 code=${J.str(j.opt("code"))}")
    return J.dict(j.opt("data"))
}

internal fun HongguoClient.categoryBodyImpl(selection: Map<String, List<String>>, offset: Int, session: String, seen: List<String>, panel: Boolean): ByteArray {
    val scene = selection["genre"]?.singleOrNull()?.takeUnless { it == "short_play" } ?: "default"
    return J.encodeSorted(mapOf(
        "filter_ids" to seen.joinToString(","), "req_scene" to scene, "offset" to offset, "session_id" to session,
        "limit" to 12, "need_selector_panel" to panel, "select_items" to selection,
        "req_type" to if (panel) "only_panel" else "only_content", "client_req_type" to 3,
    ))
}

internal fun HongguoClient.categorySelectionImpl(panel: HGPanel, filterIds: List<String>): Map<String, List<String>> {
    val selection = panel.rows.associate { it.type to mutableListOf<String>() }.toMutableMap()
    val types = panel.rows.flatMap { row -> row.items.filter { it.id.isNotEmpty() }.map { it.id to row.type } }.toMap()
    for (id in filterIds.distinct().filter { it.isNotEmpty() }) {
        val kind = types[id] ?: throw ProviderException.invalid("未知分类筛选 $id")
        val values = selection.getOrPut(kind) { mutableListOf() }
        if (panel.rows.firstOrNull { it.type == kind }?.selectType == 2 && values.isNotEmpty()) throw ProviderException.invalid("分类维度 $kind 只能选一个")
        values += id
    }
    return selection
}

// ---- rank ----
internal fun HongguoClient.rankImpl(sub: HGRankSub, genre: HGRankGenre, offset: Int = 0, seenIds: List<String> = emptyList()): HGPage {
    val selected = rankSelected[genre] ?: throw ProviderException.invalid("${genre.label} 没有 ${sub.label} 榜")
    val subId = rankSubIds[genre]?.get(sub) ?: throw ProviderException.invalid("${genre.label} 没有 ${sub.label} 榜")
    val d = ensureDevice()
    val u = URL_RANK_CELL + "background_selected_items&celebrity_user_id&cell_id=7470092475068071998" +
        "&client_req_type=2&client_template=2&filter_ids=" + GoURL.queryEscape(seenIds.joinToString(",")) +
        "&offset=$offset&panel_selected_items&rank_version=${(System.currentTimeMillis() / 1000)}&screen_width_px=1080" +
        "&selected_items=$selected&sub_selected_items=$subId&tab_type=26&unlimited_selector_change_type=1&" +
        listQuery(d, nowMs())
    val data = ok(list(u), "rank")
    val items = ArrayList<HGSeries>()
    var rank = offset
    for (c in J.arr(J.dict(data.opt("cell_view")).opt("cell_data"))) {
        for (v in J.arr(J.dict(c).opt("video_data"))) {
            rank += 1
            val s = parseVideoData(J.dict(v)); s.rank = rank; items.add(s)
        }
    }
    return HGPage(items, J.bool(data.opt("has_more")), J.int(data.opt("next_offset")), null, J.str(data.opt("session_id")).ifEmpty { null })
}


// ---- detail ----
internal fun HongguoClient.detailImpl(seriesId: String, web: Boolean = true): HGSeriesDetail {
    val body = mapOf(
        "biz_param" to mapOf(
            "detail_page_version" to 0, "disable_digg_stat" to false, "disable_video_relate_book" to false,
            "image_shrink_datas_str" to "W3siaW1hZ2VfdHlwZSI6MywiaW1hZ2Vfd2lkdGgiOjEwNzksInNocmlua190eXBlIjozfSx7ImltYWdlX3R5cGUiOjQsImltYWdlX3dpZHRoIjo5NCwic2hyaW5rX3R5cGUiOjR9XQ==",
            "need_all_video_definition" to false, "need_mp4_align" to false, "screen_width_px" to "1079", "source" to 7,
            "use_os_player" to false, "use_server_dns" to false,
        ),
        "dr_scene" to "preload", "series_id" to seriesId,
    )
    // Dedicated IO pool (never starves ForkJoinPool.commonPool on low-core mobile devices)
    val detailF = detailPool.submit(Callable { try { postJSON(URL_DETAIL, detailQuery(nowMs()), J.encodeSorted(body), retries = 0) } catch (_: Exception) { null } })
    val dirF = detailPool.submit(Callable { try { bookDirectory(seriesId) } catch (_: Exception) { null } })
    val landedF = detailPool.submit(Callable { try { HGDetailExtras.seriesLanding(this, seriesId, maxPages = 2) } catch (_: Exception) { null } })
    val webF = if (web) detailPool.submit(Callable { try { HGDetailExtras.webDetail(seriesId) } catch (_: Exception) { null } }) else null
    val detailJ = runCatching { detailF.get(12, TimeUnit.SECONDS) }.getOrNull()
    val dirJ = runCatching { dirF.get(15, TimeUnit.SECONDS) }.getOrNull()
    val landed = runCatching { landedF.get(8, TimeUnit.SECONDS) }.getOrNull()
    var webD = webF?.let { runCatching { it.get(10, TimeUnit.SECONDS) }.getOrNull() }
    var vd = JSONObject()
    if (detailJ != null && J.str(detailJ.opt("code")) == "0") {
        vd = J.dict(J.dict(J.dict(detailJ.opt("data")).opt(seriesId)).opt("video_data"))
    }
    val info = J.dict(J.dict(dirJ?.opt("data")).opt("book_info"))
    if (vd.length() == 0) {
        if (dirJ != null) {
            lastDetailRoute = "directory"
            val data = J.dict(dirJ.opt("data"))
            val eps = ArrayList<HGEpisode>()
            J.arr(data.opt("item_data_list")).forEachIndexed { i, raw ->
                val m = J.dict(raw)
                val vid = J.firstNonEmpty(J.str(m.opt("item_id")), J.str(m.opt("vid")))
                if (vid.isEmpty()) return@forEachIndexed
                val n = J.int(m.opt("chapter_index"))
                eps.add(HGEpisode(if (n > 0) n else i + 1, vid, 0, J.str(m.opt("title"))))
            }
            val normEps = normalizeSeasonEpisodes(eps)
            if (normEps.isEmpty() && webD == null) {
                webD = try { HGDetailExtras.webDetail(seriesId) } catch (_: Exception) { null }
            }
            val title = J.firstNonEmpty(J.str(info.opt("book_name")), J.str(info.opt("original_book_name")), webD?.title.orEmpty())
            val cover = J.firstNonEmpty(J.str(info.opt("thumb_url")), webD?.cover.orEmpty())
            val total = maxOf(J.int(info.opt("serial_count")), normEps.size, webD?.totalEps ?: 0)
            if (normEps.isNotEmpty() || title.isNotEmpty()) {
                val related = HGDetailExtras.loadRelatedSeries(seriesId, title, cover, total, JSONObject(), landed)
                return HGDetailExtras.enrich(HGSeriesDetail(
                    seriesId = seriesId, title = title, cover = cover, desc = J.str(info.opt("abstract")),
                    author = J.str(info.opt("author")), actors = names(info.opt("roles"), info.opt("role")),
                    onlineTime = J.unix(info.opt("create_time")), totalEps = total, episodes = normEps, relatedSeries = related,
                ), webD)
            }
        }
        // Independent 3rd fallback: official web page (hongguoduanju.com _ROUTER_DATA carries full vid_list + metadata)
        if (webD == null) webD = try { HGDetailExtras.webDetail(seriesId) } catch (_: Exception) { null }
        val w = webD
        if (w != null && (w.episodes.isNotEmpty() || w.title.isNotEmpty())) {
            lastDetailRoute = "web"
            val total = maxOf(w.totalEps, w.episodes.size)
            val related = HGDetailExtras.loadRelatedSeries(seriesId, w.title, w.cover, total, JSONObject(), landed)
            return HGDetailExtras.enrich(HGSeriesDetail(
                seriesId = seriesId, title = w.title, cover = w.cover, desc = w.intro,
                actors = w.cast.map { it.name }, onlineTime = w.onlineTime,
                totalEps = total, episodes = w.episodes, relatedSeries = related,
            ), w)
        }
        throw ProviderException.upstream("详情获取失败")
    }
    lastDetailRoute = "preload"
    val eps = ArrayList<HGEpisode>()
    for (e in J.arr(vd.opt("video_list"))) {
        val em = J.dict(e); val vid = J.str(em.opt("vid")); if (vid.isEmpty()) continue
        eps.add(HGEpisode(J.int(em.opt("vid_index")), vid, J.int(em.opt("duration")), J.str(em.opt("title"))))
    }
    val normEps = normalizeSeasonEpisodes(eps)
    var actors = celebrities(vd)
    if (actors.isEmpty()) actors = names(info.opt("roles"), info.opt("role"))
    val title = J.str(vd.opt("series_title")); val cover = J.str(vd.opt("series_cover")); val total = J.int(vd.opt("episode_cnt"))
    val related = HGDetailExtras.loadRelatedSeries(seriesId, title, cover, maxOf(total, normEps.size), vd, landed)
    return HGDetailExtras.enrich(HGSeriesDetail(
        seriesId = seriesId, title = title, cover = cover,
        desc = J.firstNonEmpty(J.str(vd.opt("series_intro")), J.str(info.opt("abstract"))),
        author = J.firstNonEmpty(J.str(info.opt("author")), J.str(info.opt("source"))),
        actors = actors, onlineTime = J.unix(info.opt("create_time")),
        totalEps = total, episodes = normEps, relatedSeries = related,
    ), webD)
}

/**
 * Normalizes per-season episode indices to 1..size so multi-season Hongguo dramas whose upstream
 * `vid_index` / `chapter_index` / `title` continue cumulatively from prior seasons (e.g. S3 starting at 161)
 * display accurate within-season numbers while preserving genuine plot titles.
 */
internal fun HongguoClient.normalizeSeasonEpisodesImpl(raw: List<HGEpisode>): List<HGEpisode> {
    if (raw.isEmpty()) return raw
    val ordered = if (raw.all { it.ep > 0 } && raw.map { it.ep }.toSet().size == raw.size) {
        raw.sortedBy { it.ep }
    } else raw
    val count = ordered.size
    val pureNumericRe = Regex("""^第?\s*0*(\d{1,5})\s*[集话話回期章]?$""")
    val prefixNumericRe = Regex("""^第\s*0*(\d{1,5})\s*集(?:\s*[·:\-\s]\s*(.+))?$""")
    return ordered.mapIndexed { idx, e ->
        val localEp = idx + 1
        val trimmed = e.title.trim()
        val cleanTitle = when {
            trimmed.isEmpty() -> "第${localEp}集"
            else -> {
                val pure = pureNumericRe.matchEntire(trimmed)
                val pref = if (pure == null) prefixNumericRe.matchEntire(trimmed) else null
                when {
                    pure != null && pure.groupValues[1].toIntOrNull() != localEp -> "第${localEp}集"
                    pref != null -> {
                        val parsed = pref.groupValues[1].toIntOrNull() ?: localEp
                        if (parsed > count && parsed != localEp) {
                            val sub = pref.groupValues.getOrNull(2)?.trim().orEmpty()
                            if (sub.isEmpty()) "第${localEp}集" else "第${localEp}集 · $sub"
                        } else e.title
                    }
                    else -> e.title
                }
            }
        }
        e.copy(ep = localEp, title = cleanTitle)
    }
}

private fun HongguoClient.isDirOk(j: JSONObject): Boolean {
    val code = J.str(j.opt("code"))
    if (!(code == "0" || code.uppercase() == "SUCCESS" || J.str(j.opt("message")).uppercase() == "SUCCESS")) return false
    val data = J.dict(j.opt("data"))
    return data.length() > 0 && (J.arr(data.opt("item_data_list")).isNotEmpty() || J.dict(data.opt("book_info")).length() > 0)
}

private fun HongguoClient.bookDirectory(sid: String): JSONObject {
    var lastErr: Exception = ProviderException.upstream("directory 请求失败")
    // 1) Fast unsigned playerQuery path
    try {
        val now = nowMs()
        val rb = Request.Builder().url(URL_BOOK_DIR + playerQuery(now) + "&book_id=$sid")
            .header("User-Agent", UA)
            .header("Accept", "application/json; charset=utf-8,application/x-protobuf")
            .header("x-ss-dp", "8662").header("x-ss-req-ticket", now.toString())
            .header("x-khronos", (now / 1000).toString()).header("sdk-version", "2")
            .header("passport-sdk-version", "5051452")
        val j = send(rb.build(), retries = 0)
        if (isDirOk(j)) return j
        lastErr = ProviderException.upstream("directory code=${J.str(j.opt("code"))}")
    } catch (e: Exception) {
        lastErr = e
        if (!hasPureOverride()) runCatching { HGPlayerDevice.remint() }
    }
    // 2) Registered device + full 6-header HGSign fallback (survives minted-ID rate limits / soft-rejects)
    try {
        val d = ensureDevice()
        val u = URL_BOOK_DIR + listQuery(d, nowMs()) + "&book_id=$sid"
        val j = list(u, signed = true)
        if (isDirOk(j)) return j
        lastErr = ProviderException.upstream("directory(signed) code=${J.str(j.opt("code"))}")
    } catch (e: Exception) {
        lastErr = e
    }
    // 3) Brief backoff + fresh playerQuery retry for transient 100103 / network blips
    Thread.sleep(500)
    val now = nowMs()
    val rb = Request.Builder().url(URL_BOOK_DIR + playerQuery(now) + "&book_id=$sid")
        .header("User-Agent", UA)
        .header("Accept", "application/json; charset=utf-8,application/x-protobuf")
        .header("x-ss-dp", "8662").header("x-ss-req-ticket", now.toString())
        .header("x-khronos", (now / 1000).toString()).header("sdk-version", "2")
        .header("passport-sdk-version", "5051452")
    val j = send(rb.build(), retries = 0)
    if (isDirOk(j)) return j
    throw lastErr
}


// ---- parsing ----
private fun HongguoClient.celebrityData(id: String, path: String, query: String): JSONObject {
    require(id.isNotEmpty() && id.all { it in '0'..'9' }) { "演员 ID 无效" }
    val url = "https://api5-normal-sinfonlineb.fqnovel.com/reading/user/celebrity/$path/v1/?$query&" +
        listQuery(ensureDevice(), System.currentTimeMillis())
    return ok(list(url), "演员资料")
}

internal fun HongguoClient.celebrityProfileImpl(id: String): HGActorProfile {
    val info = J.dict(celebrityData(id, "homepage", "encrypted_celebrity_id=$id").opt("celebrity_info"))
    if (info.length() == 0) throw ProviderException.upstream("未查询到该演员信息")
    fun actor(key: String, item: JSONObject) = HGCelebrity(key, J.str(item.opt("nickname")),
        J.str(item.opt("avatar")), intro = J.str(item.opt("intro")))
    val related = J.arr(info.opt("related_celebrities")).map { raw ->
        val item = J.dict(raw)
        actor(J.str(item.opt("celebrity_id")), item)
    }.filter { it.id.isNotEmpty() && it.name.isNotEmpty() }.distinctBy { it.id }
    return HGActorProfile(actor(id, info), related)
}

internal fun HongguoClient.celebrityWorksImpl(id: String): HGActorWorks {
    val data = celebrityData(id, "works", "encrypted_celebrity_ids=$id&offset=0&count=200&req_scene=0")
    val works = J.dict(J.dict(data.opt("works")).opt(id))
    val items = J.arr(works.opt("video_list")).map { raw ->
        val video = J.dict(raw)
        parseVideoData(video).apply {
            if (episodeCount == 0) episodeCount = Regex("""\d+(?=\s*集)""").find(J.str(video.opt("sub_title")))?.value?.toIntOrNull() ?: 0
        }
    }.filter { looksSID(it.seriesId) && it.title.isNotEmpty() }.distinctBy { it.seriesId }
    return HGActorWorks(items, maxOf(items.size, J.int(works.opt("total_count"))))
}


internal fun HongguoClient.firstIDImpl(m: JSONObject, vararg keys: String): String {
    for (k in keys) {
        val s = J.str(m.opt(k)).trim()
        if (looksSID(s)) return s
    }
    return ""
}

internal fun HongguoClient.parseVideoDataImpl(vd: JSONObject): HGSeries {
    val det = J.dict(vd.opt("video_detail"))
    val s = HGSeries(
        title = J.firstNonEmpty(J.str(vd.opt("raw_book_name")), J.str(det.opt("series_title")), J.str(vd.opt("title"))),
        cover = J.str(vd.opt("cover")),
    )
    s.subtitle = J.str(vd.opt("sub_title")).ifEmpty { null }
    s.author = J.str(vd.opt("copyright")).ifEmpty { null }
    s.episodeCount = J.int(vd.opt("episode_cnt"))
    s.duration = J.int(vd.opt("duration"))
    s.playCount = J.firstPositive(vd.opt("series_play_cnt"), vd.opt("play_cnt"), vd.opt("read_count"), det.opt("series_play_cnt"), det.opt("play_count"))
    s.followCount = J.firstPositive(vd.opt("followed_cnt"), vd.opt("follow_cnt"), vd.opt("collect_cnt"), det.opt("followed_cnt"))
    s.onlineTime = J.unix(vd.opt("create_time")).let { if (it == 0L) J.unix(vd.opt("first_online_time")) else it }
    if (s.episodeCount == 0) s.episodeCount = J.int(det.opt("episode_cnt"))
    (vd.opt("category_schema") as? String)?.let { schema ->
        (J.parseAny(schema) as? org.json.JSONArray)?.let { arr ->
            s.tags = (0 until arr.length()).mapNotNull { i ->
                val m = arr.optJSONObject(i) ?: return@mapNotNull null
                J.firstNonEmpty(J.str(m.opt("name")), J.str(m.opt("category_name"))).ifEmpty { null }
            }
        }
    }
    val al = J.dict(vd.opt("album_info"))
    if (al.length() > 0) {
        if (s.title.isEmpty()) s.title = J.str(al.opt("title"))
        val n = J.int(al.opt("episode_cnt")); if (n > 0) s.episodeCount = n
        if (s.cover.isEmpty()) s.cover = J.str(al.opt("cover"))
        s.seriesId = firstID(al, "album_id_str", "album_id")
    }
    if (s.seriesId.isEmpty()) s.seriesId = firstID(vd, "series_id", "seriesId", "series_id_str", "recommend_group_id")
    return s
}

internal fun HongguoClient.celebritiesImpl(vd: JSONObject): List<String> {
    for (k in listOf("celebrities", "celebrity_list", "actors")) {
        val names = J.arr(vd.opt(k)).mapNotNull { e ->
            when (e) {
                is String -> e
                else -> {
                    val m = J.dict(e)
                    J.firstNonEmpty(J.str(m.opt("name")), J.str(m.opt("user_name")), J.str(m.opt("celebrity_name")), J.str(m.opt("role_name"))).ifEmpty { null }
                }
            }
        }
        if (names.isNotEmpty()) return names.distinct()
    }
    return emptyList()
}

internal fun HongguoClient.namesImpl(vararg vals: Any?): List<String> {
    val out = ArrayList<String>()
    for (v in vals) {
        when (v) {
            is org.json.JSONArray -> for (i in 0 until v.length()) {
                val e = v.opt(i)
                val n = (e as? String) ?: J.firstNonEmpty(J.str(J.dict(e).opt("name")), J.str(J.dict(e).opt("role_name")))
                if (n.isNotEmpty() && n !in out) out.add(n)
            }
            is String -> if (v.isNotEmpty()) {
                val cleaned = v.trim().trim('[', ']')
                for (p in cleaned.split(Regex("[,/、|]"))) {
                    val n = p.trim(' ', '"', '\'')
                    if (n.isNotEmpty() && n !in out) out.add(n)
                }
            }
        }
    }
    return out
}
