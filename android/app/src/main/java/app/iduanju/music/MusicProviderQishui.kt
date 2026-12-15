package app.iduanju.music

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigInteger
import java.net.Proxy
import java.net.URLEncoder
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.interfaces.RSAPublicKey
import java.security.spec.X509EncodedKeySpec
import java.util.Locale
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

import app.iduanju.music.MusicProviderHub.ChartCacheEntry
import app.iduanju.music.MusicProviderHub.DailyRecCacheEntry
import app.iduanju.music.MusicProviderHub.DailyRecResult
import app.iduanju.music.MusicProviderHub.PersonalFMResult
import app.iduanju.music.MusicProviderHub.QishuiQRParsedEvent
import app.iduanju.music.MusicProviderHub.QishuiQRPoll
import app.iduanju.music.MusicProviderHub.QishuiQRSession
import app.iduanju.music.MusicProviderHub.QishuiSEOResult
import app.iduanju.music.MusicProviderHub.RecPlCacheEntry
import app.iduanju.music.MusicProviderHub.RecommendPlaylistsResult
import app.iduanju.music.MusicProviderHub.ResolvedAudio

internal fun MusicProviderHub.qishuiCoverUrl(obj: Any?): String {
    if (obj is String) return secureHttps(obj)
    val dict = obj as? JSONObject ?: return ""
    val uri = dict.optString("uri").trim()
    val urls = dict.optJSONArray("urls")
    val first = urls?.optString(0)?.trim().orEmpty()
    if (first.isNotEmpty() && uri.isNotEmpty()) {
        val base = secureHttps(first + uri)
        return if (base.contains("~")) base else "$base~c5_500x500.jpeg"
    }
    return secureHttps(dict.optString("url"))
}

internal fun MusicProviderHub.parseQishuiTrack(tr: JSONObject): MusicTrack? {
    val tid = tr.opt("id")?.toString()?.trim().orEmpty()
    val title = tr.optString("name").trim()
    if (tid.isEmpty() || title.isEmpty()) return null
    val arArr = tr.optJSONArray("artists")
    val artists = buildList {
        if (arArr != null) {
            for (i in 0 until arArr.length()) {
                val a = arArr.optJSONObject(i) ?: continue
                val n = a.optString("name").trim().ifBlank { a.optJSONObject("user_info")?.optString("nickname")?.trim().orEmpty() }
                if (n.isNotEmpty()) add(n)
            }
        }
    }.joinToString(" / ").ifEmpty { "汽水音乐人" }
    val alb = tr.optJSONObject("album")
    val cover = qishuiCoverUrl(alb?.opt("url_cover") ?: tr.opt("url_cover"))
    val rawDur = tr.optDouble("duration", 210_000.0)
    val durSec = if (rawDur > 1000.0) rawDur / 1000.0 else rawDur
    val brArr = tr.optJSONArray("bit_rates")
    val qBadge = run {
        var hasLossless = false
        var maxBr = 0
        if (brArr != null) {
            for (i in 0 until brArr.length()) {
                val b = brArr.optJSONObject(i) ?: continue
                if (b.optString("quality").lowercase(Locale.ROOT).contains("lossless")) hasLossless = true
                val v = b.optInt("br", 0)
                if (v > maxBr) maxBr = v
            }
        }
        val kbps = if (maxBr > 2000) maxBr / 1000 else maxBr
        when {
            hasLossless -> "FLAC 无损"
            kbps >= 290 -> "AAC 320k"
            kbps >= 200 -> "AAC 256k"
            kbps >= 100 -> "AAC 128k"
            kbps > 0 -> "AAC ${kbps}k"
            else -> "AAC 256k"
        }
    }
    return MusicTrack(
        id = "qishui:$tid",
        title = title,
        artist = artists,
        album = alb?.optString("name").orEmpty(),
        coverURL = cover,
        duration = durSec.coerceAtLeast(20.0),
        sourceId = MusicSourceKind.QISHUI.id,
        sourceTrackId = tid,
        qualityLabel = qBadge,
        entitlementName = MusicEntitlement.FULL.name,
    )
}

internal suspend fun MusicProviderHub.fetchQishuiCharts(): List<MusicChart> = coroutineScope {
    val json = postJson(
        "https://beta-luna.douyin.com/luna/discover/mix",
        """{"count":10}""",
        mapOf("User-Agent" to "Luna/19.1.0 Android"),
    ) ?: return@coroutineScope emptyList()
    val blocks = json.optJSONArray("inner_block") ?: return@coroutineScope emptyList()
    val specs = mutableListOf<Triple<String, String, String>>()
    for (i in 0 until blocks.length()) {
        val b = blocks.optJSONObject(i) ?: continue
        val resArr = b.optJSONArray("resources") ?: continue
        for (j in 0 until resArr.length()) {
            val pl = resArr.optJSONObject(j)?.optJSONObject("entity")?.optJSONObject("playlist") ?: continue
            val pid = pl.opt("id")?.toString()?.trim().orEmpty()
            if (pid.isEmpty() || specs.any { it.first == pid }) continue
            val title = pl.optString("title").trim().ifBlank { b.optString("title").trim() }.ifBlank { "汽水精选" }
            specs += Triple(pid, title, qishuiCoverUrl(pl.opt("url_cover")))
            if (specs.size >= 4) break
        }
        if (specs.size >= 4) break
    }
    val charts = specs.map { (pid, title, cover) ->
        async {
            val detail = postJson(
                "https://beta-luna.douyin.com/luna/playlist/detail",
                JSONObject().apply { put("playlist_id", pid); put("count", 25) }.toString(),
                mapOf("User-Agent" to "Luna/19.1.0 Android"),
            ) ?: return@async null
            val mres = detail.optJSONArray("media_resources") ?: return@async null
            val tracks = buildList {
                for (k in 0 until mres.length()) {
                    val item = mres.optJSONObject(k) ?: continue
                    val ent = item.optJSONObject("entity")
                    val tr = ent?.optJSONObject("track_wrapper")?.optJSONObject("track")
                        ?: ent?.optJSONObject("track")
                        ?: item.optJSONObject("track")
                        ?: continue
                    parseQishuiTrack(tr)?.let(::add)
                }
            }
            if (tracks.isEmpty()) return@async null
            val covers = tracks.take(3).map { it.coverURL }.filter { it.isNotBlank() }.ifEmpty {
                if (cover.isNotBlank()) listOf(cover) else emptyList()
            }
            MusicChart(
                id = "qishui:$pid",
                name = title,
                subtitle = "汽水发现推荐",
                sourceId = MusicSourceKind.QISHUI.id,
                updatedLabel = "今日精选 · 汽水音乐",
                coverURLs = covers,
                tracks = tracks,
            )
        }
    }.awaitAll().filterNotNull()
    val all = charts.flatMap { it.tracks }
    if (all.isNotEmpty()) cachedQishuiDiscoverTracks = all
    charts
}

internal fun MusicProviderHub.searchQishui(query: String, cookie: String?): List<MusicTrack> {
    if (!cookie.isNullOrBlank()) {
        val devDigits = stableDeviceId.filter(Char::isDigit)
        val devId = if (devDigits.length >= 16) devDigits.take(16) else "7392817263541209"
        val params = linkedMapOf(
            "aid" to "386088", "app_name" to "luna_pc", "region" to "cn", "geo_region" to "cn", "os_region" to "cn",
            "device_id" to devId, "iid" to devId, "version_name" to "3.0.0", "version_code" to "30000000",
            "channel" to "official", "build_mode" to "master", "ac" to "wifi", "tz_name" to "Asia/Shanghai",
            "device_platform" to "windows", "device_type" to "Windows", "os_version" to "Windows 11",
            "fp" to devId, "q" to query, "cursor" to "0", "search_method" to "input",
        )
        val json = getJson(
            "https://api.qishui.com/luna/pc/search/track?${kugouQuery(params)}",
            mapOf("User-Agent" to "LunaPC/3.0.0(290101097)", "Cookie" to cookie),
        )
        val groups = json?.optJSONArray("result_groups")
        if (groups != null) {
            val out = mutableListOf<MusicTrack>()
            for (i in 0 until groups.length()) {
                val data = groups.optJSONObject(i)?.optJSONArray("data") ?: continue
                for (j in 0 until data.length()) {
                    val item = data.optJSONObject(j) ?: continue
                    val ent = item.optJSONObject("entity")
                    val tr = ent?.optJSONObject("track")
                        ?: ent?.optJSONObject("track_wrapper")?.optJSONObject("track")
                        ?: item.optJSONObject("track")
                        ?: continue
                    parseQishuiTrack(tr)?.let { out += it }
                }
            }
            if (out.isNotEmpty()) return out
        }
    }
    val lower = query.lowercase(Locale.ROOT)
    return cachedQishuiDiscoverTracks.filter {
        it.title.lowercase(Locale.ROOT).contains(lower) ||
            it.artist.lowercase(Locale.ROOT).contains(lower) ||
            it.album.lowercase(Locale.ROOT).contains(lower)
    }
}


internal fun MusicProviderHub.fetchQishuiSEOTrack(
    trackId: String,
    cookie: String?,
    preferredQuality: MusicAudioQuality = MusicAudioQuality.HIRES,
    expectedDurationSec: Double = 0.0,
): QishuiSEOResult? {
    val hdrs = buildMap {
        put("User-Agent", DESKTOP_UA)
        if (!cookie.isNullOrBlank()) put("Cookie", cookie)
    }
    val json = getJson("https://beta-luna.douyin.com/luna/h5/seo_track?track_id=${enc(trackId)}&device_platform=web", hdrs)
        ?: return null
    val lyric = json.optJSONObject("lyric")?.optString("content")?.takeIf { it.isNotBlank() }
    val trackObj = json.optJSONObject("seo_track")?.optJSONObject("track") ?: json.optJSONObject("track")
    val rawFullDur = trackObj?.optDouble("duration", 0.0) ?: 0.0
    val fullDur = if (rawFullDur > 1000.0) rawFullDur / 1000.0 else maxOf(rawFullDur, expectedDurationSec)
    val previewVid = trackObj?.optJSONObject("preview")?.optString("vid")?.takeIf { it.isNotBlank() }
        ?: trackObj?.optJSONObject("audition_info")?.optString("vid")?.takeIf { it.isNotBlank() }
        ?: ""

    val vmStr = json.optJSONObject("track_player")?.optString("video_model").orEmpty()
    if (vmStr.isNotBlank()) {
        val vm = runCatching { JSONObject(vmStr) }.getOrNull()
        val vlist = vm?.optJSONArray("video_list")
        if (vm != null && vlist != null && vlist.length() > 0) {
            data class Cand(val url: String, val qKey: String, val codec: String, val vtype: String, val kbps: Int, val sr: Int)
            val cands = buildList {
                for (i in 0 until vlist.length()) {
                    val item = vlist.optJSONObject(i) ?: continue
                    val u = item.optString("main_url").trim().ifBlank { item.optString("backup_url").trim() }
                    if (u.isEmpty()) continue
                    val meta = item.optJSONObject("video_meta")
                    val qKey = meta?.optString("quality").orEmpty().ifBlank { item.optString("quality") }.lowercase(Locale.ROOT)
                    val codec = meta?.optString("codec_type", "aac").orEmpty().uppercase(Locale.ROOT)
                    val vtype = meta?.optString("vtype", "m4a").orEmpty().uppercase(Locale.ROOT)
                    val rawBr = meta?.optInt("real_bitrate", meta.optInt("bitrate", 0)) ?: 0
                    val kbps = if (rawBr > 2000) kotlin.math.round(rawBr / 1000.0).toInt() else rawBr
                    val sr = meta?.optString("audio_sample_rate")?.toIntOrNull() ?: meta?.optInt("audio_sample_rate", 44100) ?: 44100
                    add(Cand(u, qKey, codec, vtype, kbps, sr))
                }
            }
            if (cands.isNotEmpty()) {
                fun pick(order: List<String>) = order.firstNotNullOfOrNull { k -> cands.firstOrNull { it.qKey == k } }
                val chosen = when (preferredQuality) {
                    MusicAudioQuality.HIRES, MusicAudioQuality.LOSSLESS ->
                        pick(listOf("spatial", "lossless", "highest", "higher", "medium")) ?: cands.maxBy { it.kbps }
                    MusicAudioQuality.EXHIGH ->
                        pick(listOf("highest", "higher", "medium")) ?: cands.maxBy { it.kbps }
                    MusicAudioQuality.STANDARD ->
                        pick(listOf("higher", "medium", "highest")) ?: cands.minBy { it.kbps }
                }
                val vmVid = vm.optString("video_id")
                val vmDur = vm.optDouble("video_duration", 0.0)
                val isPreview = (previewVid.isNotEmpty() && previewVid == vmVid) ||
                    (fullDur > 60.0 && vmDur > 1.0 && vmDur <= 65.0 && vmDur < fullDur * 0.65)
                val srText = if (chosen.sr >= 48000) {
                    if (chosen.sr % 1000 == 0) " · ${chosen.sr / 1000}kHz" else String.format(Locale.US, " · %.1fkHz", chosen.sr / 1000.0)
                } else ""
                val base = if (chosen.qKey.contains("lossless") || chosen.vtype == "FLAC" || chosen.codec == "FLAC" || chosen.kbps >= 700) {
                    if (chosen.kbps > 0) "FLAC 无损 · ${chosen.kbps}k$srText" else "FLAC 无损$srText"
                } else {
                    val cName = chosen.codec.ifBlank { chosen.vtype }
                    val brText = if (chosen.kbps > 0) "${chosen.kbps}k" else when (chosen.qKey) {
                        "highest" -> "256k"; "higher" -> "128k"; else -> "64k"
                    }
                    "$cName $brText$srText"
                }
                val finalLabel = if (isPreview) "$base · ${kotlin.math.round(if (vmDur > 1) vmDur else 30.0).toInt().coerceAtLeast(15)}s试听" else base
                return QishuiSEOResult(chosen.url, finalLabel, isPreview, vmDur, lyric)
            }
        }
    }
    return QishuiSEOResult(null, "AAC", false, 0.0, lyric)
}

internal fun MusicProviderHub.resolveQishuiStream(
    trackId: String,
    cookie: String?,
    preferredQuality: MusicAudioQuality = MusicAudioQuality.HIRES,
    expectedDurationSec: Double = 0.0,
): ResolvedAudio? {
    if (trackId.isBlank()) return null
    val seo = fetchQishuiSEOTrack(trackId, cookie, preferredQuality, expectedDurationSec)
    val u = seo?.audioUrl
    if (!u.isNullOrBlank()) {
        return ResolvedAudio(
            url = secureHttps(u),
            headers = emptyMap(),
            actualSource = MusicSourceKind.QISHUI,
            qualityLabel = seo.qualityLabel,
            entitlement = if (seo.isPreview) MusicEntitlement.PREVIEW else MusicEntitlement.FULL,
            isCached = false,
        )
    }
    return null
}

private const val QISHUI_PASSPORT_UA = "LunaPC/3.0.0(290101097)"
private const val QISHUI_PASSPORT_API_BASE = "https://api.qishui.com"
private val QISHUI_LOGIN_COOKIE_NAMES = setOf("sessionid", "sessionid_ss", "sid_guard", "sid_tt")
private val qishuiRandom = java.security.SecureRandom()
@Volatile private var cachedQishuiDeviceProfile: Pair<String, String>? = null

internal fun MusicProviderHub.qishuiDeviceProfile(): Pair<String, String> {
    cachedQishuiDeviceProfile?.let { return it }
    val prefs = runCatching {
        app.iduanju.IdjApp.instance.getSharedPreferences("idj_music_qishui", android.content.Context.MODE_PRIVATE)
    }.getOrNull()
    val savedDid = prefs?.getString("qr_device_id", null).orEmpty()
    val savedIid = prefs?.getString("qr_install_id", null).orEmpty()
    if (savedDid.length == 16 && savedDid.all { it.isDigit() } && !savedDid.startsWith('0') &&
        savedIid.length == 15 && savedIid.all { it.isDigit() } && !savedIid.startsWith('0')
    ) {
        return (savedDid to savedIid).also { cachedQishuiDeviceProfile = it }
    }
    fun digits(len: Int): String {
        val sb = StringBuilder(len)
        sb.append(1 + qishuiRandom.nextInt(8))
        repeat(len - 1) { sb.append(qishuiRandom.nextInt(10)) }
        return sb.toString()
    }
    val fresh = digits(16) to digits(15)
    prefs?.edit()?.putString("qr_device_id", fresh.first)?.putString("qr_install_id", fresh.second)?.apply()
    cachedQishuiDeviceProfile = fresh
    return fresh
}

internal fun MusicProviderHub.randomQishuiMsToken(): String {
    val bytes = ByteArray(88)
    qishuiRandom.nextBytes(bytes)
    val table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    val sb = StringBuilder((bytes.size + 2) / 3 * 4 + 2)
    var i = 0
    while (i < bytes.size) {
        val b0 = bytes[i].toInt() and 0xFF
        val b1 = if (i + 1 < bytes.size) bytes[i + 1].toInt() and 0xFF else 0
        val b2 = if (i + 2 < bytes.size) bytes[i + 2].toInt() and 0xFF else 0
        val triple = (b0 shl 16) or (b1 shl 8) or b2
        sb.append(table[(triple ushr 18) and 0x3F])
        sb.append(table[(triple ushr 12) and 0x3F])
        if (i + 1 < bytes.size) sb.append(table[(triple ushr 6) and 0x3F])
        if (i + 2 < bytes.size) sb.append(table[triple and 0x3F])
        i += 3
    }
    sb.append("==")
    return sb.toString()
}

internal fun MusicProviderHub.randomQishuiTraceId(): String {
    val bytes = ByteArray(4)
    qishuiRandom.nextBytes(bytes)
    return bytes.joinToString("") { "%02x".format(Locale.ROOT, it.toInt() and 0xFF) }
}

internal fun MusicProviderHub.qishuiMd5Upper(input: String): String {
    val digest = MessageDigest.getInstance("MD5").digest(input.toByteArray(Charsets.UTF_8))
    return digest.joinToString("") { "%02X".format(Locale.ROOT, it.toInt() and 0xFF) }
}

internal fun MusicProviderHub.qishuiPassportCommonParams(
    deviceId: String,
    installId: String,
    msToken: String,
    bizTraceId: String,
): LinkedHashMap<String, String> = linkedMapOf(
    "passport_jssdk_version" to "2.4.13",
    "passport_jssdk_type" to "normal",
    "is_from_ttaccountsdk" to "1",
    "aid" to "386088",
    "language" to "zh",
    "account_sdk_source" to "web",
    "p_js_v" to "2.4.13",
    "p_js_t" to "pro",
    "p_zt" to "3.3.5",
    "p_ver" to "1.0.29",
    "request_host" to "app://resources",
    "p_bd" to "1.0.0.41",
    "is_new_login" to "1",
    "is_from_iesaccountsaas" to "1",
    "device_platform" to "PC",
    "version_code" to "3.5.2",
    "account_sdk_source_info" to "00",
    "biz_trace_id" to bizTraceId,
    "device_id" to deviceId,
    "install_id" to installId,
    "did" to deviceId,
    "iid" to installId,
    "msToken" to msToken,
)

internal fun MusicProviderHub.normalizeQishuiQrBase64(raw: String?): String? {
    val trimmed = raw?.trim().orEmpty()
    if (trimmed.isEmpty()) return null
    val idx = trimmed.indexOf("base64,")
    val body = (if (idx >= 0) trimmed.substring(idx + 7) else trimmed)
        .replace("\r", "")
        .replace("\n", "")
        .replace(" ", "")
    if (body.isEmpty()) return null
    val pad = (4 - body.length % 4) % 4
    return if (pad == 0) body else body + "=".repeat(pad)
}

internal fun MusicProviderHub.hasQishuiLoginCookie(jar: Map<String, String>): Boolean =
    QISHUI_LOGIN_COOKIE_NAMES.any { !jar[it].isNullOrBlank() }

internal fun MusicProviderHub.parseQishuiQRPollPayload(root: JSONObject?): QishuiQRParsedEvent {
    val d = root?.optJSONObject("data") ?: return QishuiQRParsedEvent.Failed("汽水登录接口返回无效数据")
    val errCode = d.optInt("error_code", 0)
    val rawStatus = when (val raw = d.opt("status")) {
        null, JSONObject.NULL -> ""
        else -> raw.toString()
    }.trim().lowercase(Locale.ROOT)
    val desc = d.optString("description").trim()
    val confirmed = rawStatus in setOf("3", "confirmed", "success") ||
        d.optBoolean("logged_in", false) ||
        d.optString("session_cookie").isNotBlank() ||
        root.optString("session_cookie").isNotBlank()

    if (errCode == 2046) return QishuiQRParsedEvent.SecondVerifyRequired(desc)
    if (errCode == 2 || rawStatus in setOf("expired", "expire", "timeout", "5")) return QishuiQRParsedEvent.Expired
    if (errCode == 7 && !confirmed) return QishuiQRParsedEvent.RateLimited
    if (errCode != 0 && !confirmed && !desc.contains("访问太频繁") && !desc.contains("操作频繁")) {
        return QishuiQRParsedEvent.Failed(desc.ifBlank { "汽水扫码失败（$errCode）" })
    }
    if (confirmed) {
        val extra = LinkedHashMap<String, String>()
        listOf(
            d.optString("session_cookie"),
            d.optString("cookie"),
            root.optString("session_cookie"),
        ).filter { it.isNotBlank() }.forEach { extra.putAll(parseCookiePairs(it)) }
        listOf("sessionid", "session_id", "sessionid_ss").forEach { key ->
            val v = d.optString(key).trim()
            if (v.isNotEmpty()) extra[if (key == "session_id") "sessionid" else key] = v
        }
        d.optJSONObject("auth")?.let { auth ->
            listOf("sessionid", "session_id").forEach { key ->
                val v = auth.optString(key).trim()
                if (v.isNotEmpty()) extra["sessionid"] = v
            }
        }
        val redir = d.optString("redirect_url").ifBlank { d.optString("redirectUrl") }.trim()
        return QishuiQRParsedEvent.Confirmed(extra, redir)
    }
    if (rawStatus in setOf("refused", "canceled", "cancelled")) return QishuiQRParsedEvent.Refused
    if (rawStatus in setOf("1", "2", "scanned")) return QishuiQRParsedEvent.Scanned
    return QishuiQRParsedEvent.Waiting
}

suspend fun MusicProviderHub.createQishuiQR(): QishuiQRSession? = withContext(Dispatchers.IO) {
    val (deviceId, installId) = qishuiDeviceProfile()
    val msToken = randomQishuiMsToken()
    val verifyPortraitId = "${UUID.randomUUID().toString().lowercase(Locale.ROOT)}.login"
    val traceId = randomQishuiTraceId()
    val qp = qishuiPassportCommonParams(deviceId, installId, msToken, traceId).apply {
        put("next", QISHUI_PASSPORT_API_BASE)
        put("need_logo", "false")
        put("need_short_url", "false")
        put("is_new_login", "1")
    }
    val req = Request.Builder()
        .url("$QISHUI_PASSPORT_API_BASE/passport/web/get_qrcode/?${kugouQuery(qp)}")
        .header("User-Agent", QISHUI_PASSPORT_UA)
        .header("Accept", "application/json, text/javascript")
        .header("x-tt-passport-verify-portrait", verifyPortraitId)
        .header("x-tt-passport-trace-id", traceId)
        .build()
    runCatching {
        client.newCall(req).execute().use { resp ->
            val root = JSONObject(resp.body?.string().orEmpty())
            val data = root.optJSONObject("data") ?: return@use null
            val token = data.optString("token").trim().takeIf { it.isNotBlank() } ?: return@use null
            if (data.optInt("error_code", 0) != 0) return@use null
            // Keep the server's `qrcode_index_url` and PNG verbatim: rewriting to `light/invoke/scan_login`
            // only reports `scanned` and never reaches `confirmed`.
            val qrIdx = data.optString("qrcode_index_url").trim()
            val qrImg = normalizeQishuiQrBase64(data.optString("qrcode"))
            if (qrImg == null && qrIdx.isEmpty()) return@use null
            val isFrontier = data.optBoolean("is_frontier", false)
            val initCk = resp.headers("Set-Cookie")
                .mapNotNull { it.substringBefore(';').trim().takeIf { p -> p.contains('=') } }
                .joinToString("; ")
            QishuiQRSession(
                token = token,
                imageBase64 = qrImg,
                qrText = qrIdx,
                initialCookie = initCk,
                deviceId = deviceId,
                installId = installId,
                msToken = msToken,
                verifyPortraitId = verifyPortraitId,
                isFrontier = isFrontier,
            )
        }
    }.getOrNull()
}

internal fun MusicProviderHub.parseCookiePairs(raw: String): LinkedHashMap<String, String> {
    val out = LinkedHashMap<String, String>()
    val skipAttrs = setOf("path", "domain", "expires", "max-age", "samesite", "secure", "httponly")
    for (part in raw.split(';')) {
        val p = part.trim()
        val eq = p.indexOf('=')
        if (eq > 0) {
            val k = p.substring(0, eq).trim()
            val v = p.substring(eq + 1).trim()
            if (k.isNotEmpty() && v.isNotEmpty() && k.lowercase(Locale.ROOT) !in skipAttrs) out[k] = v
        }
    }
    return out
}

internal fun MusicProviderHub.followQishuiRedirectsCollectingCookies(startUrl: String, jar: LinkedHashMap<String, String>) {
    val noRedir = client.newBuilder().followRedirects(false).followSslRedirects(false).build()
    var current = startUrl.trim()
    val skipAttrs = setOf("path", "domain", "expires", "max-age", "samesite", "secure", "httponly")
    for (hop in 0 until 8) {
        if (current.isEmpty()) break
        val rb = Request.Builder()
            .url(current)
            .header("User-Agent", QISHUI_PASSPORT_UA)
            .header("Accept", "application/json, text/javascript")
        val ck = jar.entries.joinToString("; ") { "${it.key}=${it.value}" }
        if (ck.isNotEmpty()) rb.header("Cookie", ck)
        val next = runCatching {
            noRedir.newCall(rb.build()).execute().use { resp ->
                for (sc in resp.headers("Set-Cookie")) {
                    val p = sc.substringBefore(';').trim()
                    val eq = p.indexOf('=')
                    if (eq > 0) {
                        val k = p.substring(0, eq).trim()
                        val v = p.substring(eq + 1).trim()
                        if (k.isNotEmpty() && v.isNotEmpty() && k.lowercase(Locale.ROOT) !in skipAttrs) jar[k] = v
                    }
                }
                val loc = resp.header("Location")
                if (resp.code in 300..399 && !loc.isNullOrBlank()) {
                    java.net.URL(java.net.URL(current), loc).toString()
                } else null
            }
        }.getOrNull()
        if (next.isNullOrBlank()) break
        current = next
    }
}

suspend fun MusicProviderHub.pollQishuiQR(session: QishuiQRSession): QishuiQRPoll = withContext(Dispatchers.IO) {
    session.activeCooldownResult()?.let { return@withContext it }
    val traceId = randomQishuiTraceId()
    val qp = qishuiPassportCommonParams(session.deviceId, session.installId, session.msToken, traceId)
    val bodyMap = linkedMapOf(
        "need_logo" to "false",
        "need_short_url" to "false",
        "is_frontier" to if (session.isFrontier) "true" else "false",
        "token" to session.token,
        "is_new_login" to "1",
        "next" to QISHUI_PASSPORT_API_BASE,
    )
    val form = kugouQuery(bodyMap)
    val cookieHeader = session.currentCookieHeader()
    val postReq = Request.Builder()
        .url("$QISHUI_PASSPORT_API_BASE/passport/web/check_qrconnect/?${kugouQuery(qp)}")
        .post(form.toRequestBody("application/x-www-form-urlencoded".toMediaType()))
        .header("User-Agent", QISHUI_PASSPORT_UA)
        .header("Accept", "application/json, text/javascript")
        .header("x-ss-stub", qishuiMd5Upper(form))
        .header("x-tt-passport-verify-portrait", session.verifyPortraitId)
        .header("x-tt-passport-trace-id", traceId)
        .apply {
            session.csrfToken()?.takeIf { it.isNotBlank() }?.let { header("x-tt-passport-csrf-token", it) }
            if (cookieHeader.isNotBlank()) header("Cookie", cookieHeader)
        }
        .build()
    runCatching {
        val pair: Pair<JSONObject?, List<String>> = runCatching {
            client.newCall(postReq).execute().use { resp ->
                val bodyStr = resp.body?.string().orEmpty()
                val j = runCatching { JSONObject(bodyStr) }.getOrNull()
                if (resp.isSuccessful && j != null) j to resp.headers("Set-Cookie") else null to emptyList()
            }
        }.getOrDefault(null to emptyList()).let { firstTry ->
            if (firstTry.first != null) firstTry
            else {
                val getParams = LinkedHashMap(qp).apply { putAll(bodyMap) }
                val getReq = Request.Builder()
                    .url("$QISHUI_PASSPORT_API_BASE/passport/web/check_qrconnect/?${kugouQuery(getParams)}")
                    .header("User-Agent", QISHUI_PASSPORT_UA)
                    .header("Accept", "application/json, text/javascript")
                    .header("x-tt-passport-verify-portrait", session.verifyPortraitId)
                    .header("x-tt-passport-trace-id", traceId)
                    .apply { if (cookieHeader.isNotBlank()) header("Cookie", cookieHeader) }
                    .build()
                client.newCall(getReq).execute().use { resp ->
                    runCatching { JSONObject(resp.body?.string().orEmpty()) }.getOrNull() to resp.headers("Set-Cookie")
                }
            }
        }
        val root = pair.first ?: return@runCatching QishuiQRPoll.Failed("网络波动，等待重试…")
        session.mergeSetCookies(pair.second)
        when (val evt = parseQishuiQRPollPayload(root)) {
            is QishuiQRParsedEvent.Waiting -> QishuiQRPoll.Waiting.also { session.recordResult(it) }
            is QishuiQRParsedEvent.Scanned -> QishuiQRPoll.Scanned.also { session.recordResult(it) }
            is QishuiQRParsedEvent.Expired -> QishuiQRPoll.Expired
            is QishuiQRParsedEvent.Refused -> QishuiQRPoll.Refused
            is QishuiQRParsedEvent.RateLimited -> session.markCooldown(5_000L, QishuiQRPoll.Waiting)
            is QishuiQRParsedEvent.SecondVerifyRequired ->
                QishuiQRPoll.NeedWebFallback("汽水音乐触发账号安全二次验证，请点击下方切换「桌面网页」完成登录")
            is QishuiQRParsedEvent.Failed -> QishuiQRPoll.Failed(evt.message)
            is QishuiQRParsedEvent.Confirmed -> {
                session.mergeCookies(evt.extraCookies)
                val jar = session.snapshotCookies()
                if (!hasQishuiLoginCookie(jar) && evt.redirectUrl.isNotEmpty()) {
                    followQishuiRedirectsCollectingCookies(evt.redirectUrl, jar)
                    session.mergeCookies(jar)
                }
                if (jar["sessionid"].isNullOrBlank() && !jar["sessionid_ss"].isNullOrBlank()) {
                    jar["sessionid"] = jar["sessionid_ss"]!!
                }
                if (!hasQishuiLoginCookie(jar)) {
                    return@runCatching QishuiQRPoll.NeedWebFallback("已确认但未收到汽水登录凭证，请重新扫码或切换「桌面网页」登录")
                }
                val merged = jar.entries.joinToString("; ") { "${it.key}=${it.value}" }
                val acc = fetchQishuiAccount(merged)
                QishuiQRPoll.Authorized(merged, acc?.first, acc?.second)
            }
        }
    }.getOrElse { QishuiQRPoll.Failed("网络波动，等待重试…") }
}

suspend fun MusicProviderHub.fetchQishuiAccount(cookie: String): Pair<String, String>? = withContext(Dispatchers.IO) {
    val json = getJson(
        "https://api.qishui.com/luna/pc/me?aid=386088",
        mapOf("User-Agent" to "LunaPC/3.0.0(290101097)", "Cookie" to cookie),
    ) ?: return@withContext null
    val info = json.optJSONObject("my_info") ?: json.optJSONObject("user") ?: json
    val nick = info.optString("nickname").trim().ifBlank { info.optString("name").trim() }
    val avatar = qishuiCoverUrl(info.opt("avatar_url") ?: info.opt("medium_avatar_url") ?: info.opt("thumb_avatar_url"))
    if (nick.isNotEmpty()) nick to avatar else null
}

suspend fun MusicProviderHub.fetchArtistDetail(name: String, artistId: String?, sourceId: String, coverHint: String = ""): MusicArtistDetail = withContext(Dispatchers.IO) {
    for (rec in app.iduanju.IdjApp.instance.plugins.musicPlugins("artist")) {
        runCatching { PluginMusic(rec.id).artist(artistId, name) }.getOrNull()?.let { return@withContext it }
    }
    val fallback = searchAll(name, listOf(MusicSourceKind.PLUGIN), emptyList())
    MusicArtistDetail(artistId ?: name, name, sourceId, coverHint.ifBlank { fallback.firstOrNull()?.coverURL.orEmpty() }, "", fallback, emptyList())
}

suspend fun MusicProviderHub.fetchAlbumDetail(name: String, albumId: String?, artist: String, artistId: String?, sourceId: String, coverHint: String = ""): MusicAlbumDetail = withContext(Dispatchers.IO) {
    for (rec in app.iduanju.IdjApp.instance.plugins.musicPlugins("album")) {
        runCatching { PluginMusic(rec.id).album(albumId, name, artist) }.getOrNull()?.let { return@withContext it }
    }
    val fallback = searchAll("$name $artist", listOf(MusicSourceKind.PLUGIN), emptyList())
    MusicAlbumDetail(albumId ?: name, name, artist, artistId, sourceId, coverHint.ifBlank { fallback.firstOrNull()?.coverURL.orEmpty() }, null, null, "", fallback)
}

suspend fun MusicProviderHub.findAlternatives(
    track: MusicTrack,
    nasTracks: List<MusicTrack>,
    cookies: Map<MusicSourceKind, String>,
): List<MusicAlternative> = withContext(Dispatchers.IO) {
    val ia = app.iduanju.IdjApp.instance
    val prefQ = ia.musicStore.settings.preferredQuality
    val lxEnabled = runCatching { ia.lxMusicStore.snapshotForResolver().first }.getOrDefault(emptyList())
    val idjPlugins = ia.plugins.musicPlugins("search")
    val mfPlugins = ia.musicFreeStore.enabledPlugins("search")

    val found = coroutineScope {
        val jobs = ArrayList<kotlinx.coroutines.Deferred<MusicAlternative?>>()

        // 1. Personal NAS match
        bestMatch(track, nasTracks)?.let { m ->
            m.streamURL?.takeIf { it.isNotBlank() }?.let { u ->
                jobs += async {
                    MusicAlternative(
                        id = "alt-nas-${m.id}",
                        source = m.source,
                        track = m,
                        qualityLabel = "NAS 原声 · ${m.qualityLabel}",
                        entitlement = MusicEntitlement.FULL,
                        streamURL = u,
                        sourceLabel = m.sourceDisplayLabel.ifBlank { "个人 NAS" },
                    )
                }
            }
        }

        // 2. Each enabled LX Music custom source probed individually in parallel
        for (cfg in lxEnabled) {
            jobs += async {
                val res = runCatching { LXMusicRuntime.resolveFromSource(cfg, track, prefQ, requireEnabled = true) }.getOrNull()
                    ?: return@async null
                MusicAlternative(
                    id = "alt-lx-${cfg.id}-${track.id}",
                    source = track.source,
                    track = track,
                    qualityLabel = res.qualityLabel,
                    entitlement = res.entitlement,
                    streamURL = res.url,
                    headers = res.headers,
                    sourceLabel = "洛雪 · ${cfg.name}",
                    lxSourceId = cfg.id,
                )
            }
        }

        // 3. Enabled idj1 music plugins in parallel
        for (rec in idjPlugins) {
            jobs += async {
                val prov = PluginMusic(rec.id)
                val cand = if (track.pluginId == rec.id) track else {
                    bestMatch(track, runCatching { prov.search("${track.title} ${track.primaryArtistName}", 6) }.getOrDefault(emptyList()))
                } ?: return@async null
                val res = runCatching { prov.play(cand, prefQ) }.getOrNull() ?: return@async null
                MusicAlternative(
                    id = "alt-plg-${rec.id}-${cand.id}",
                    source = MusicSourceKind.fromPluginId(rec.id) ?: MusicSourceKind.PLUGIN,
                    track = cand,
                    qualityLabel = res.qualityLabel,
                    entitlement = res.entitlement,
                    streamURL = res.url,
                    headers = res.headers,
                    sourceLabel = rec.name,
                )
            }
        }

        // 4. Enabled MusicFree plugins in parallel
        for (mf in mfPlugins) {
            jobs += async {
                val cand = if (track.pluginId == mf.pluginID) track else {
                    bestMatch(track, runCatching { MusicFreeRuntime.search(mf, "${track.title} ${track.primaryArtistName}", 1, 6) }.getOrDefault(emptyList()))
                } ?: return@async null
                val res = runCatching { MusicFreeRuntime.resolveAudio(mf, cand, prefQ) }.getOrNull() ?: return@async null
                MusicAlternative(
                    id = "alt-mf-${mf.id}-${cand.id}",
                    source = MusicSourceKind.PLUGIN,
                    track = cand,
                    qualityLabel = res.qualityLabel,
                    entitlement = res.entitlement,
                    streamURL = res.url,
                    headers = res.headers,
                    sourceLabel = "MusicFree · ${mf.name}",
                )
            }
        }

        jobs.mapNotNull { runCatching { it.await() }.getOrNull() }
    }

    val seen = HashSet<String>()
    found
        .filter { it.streamURL.isNotBlank() && seen.add(it.streamURL) }
        .sortedWith(
            compareBy<MusicAlternative>(
                { if (it.entitlement == MusicEntitlement.FULL) 0 else 1 },
                { if (it.source.isNAS) 0 else if (it.lxSourceId != null) 1 else 2 },
            ),
        )
}

