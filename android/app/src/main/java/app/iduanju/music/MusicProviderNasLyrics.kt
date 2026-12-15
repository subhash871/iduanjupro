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
import app.iduanju.music.MusicProviderHub.RecPlCacheEntry
import app.iduanju.music.MusicProviderHub.RecommendPlaylistsResult
import app.iduanju.music.MusicProviderHub.ResolvedAudio

// ── Lyrics (Installed Music Plugin -> LX JS -> LRCLIB -> Cross-Plugin Match) ────────────────────

suspend fun MusicProviderHub.fetchLyrics(
    track: MusicTrack,
    lrclibEnabled: Boolean,
    cookies: Map<MusicSourceKind, String>,
): List<MusicLyricLine> = withContext(Dispatchers.IO) {
    track.pluginId?.let { pid ->
        val own = if (pid.startsWith("mf:")) {
            app.iduanju.IdjApp.instance.musicFreeStore.plugin(pid)?.let { mf ->
                runCatching { MusicFreeRuntime.resolveLyrics(mf, track) }.getOrDefault(emptyList())
            }.orEmpty()
        } else {
            runCatching { PluginMusic(pid).lyrics(track) }.getOrDefault(emptyList())
        }
        if (own.isNotEmpty()) return@withContext own
    }
    for (mf in app.iduanju.IdjApp.instance.musicFreeStore.enabledPlugins("lyric")) {
        if (mf.pluginID == track.pluginId) continue
        val res = if (mf.supports("search")) {
            val hits = runCatching { MusicFreeRuntime.search(mf, "${track.title} ${track.primaryArtistName}", 1, 5) }.getOrDefault(emptyList())
            val match = bestMatch(track, hits) ?: continue
            runCatching { MusicFreeRuntime.resolveLyrics(mf, match) }.getOrDefault(emptyList())
        } else {
            runCatching { MusicFreeRuntime.resolveLyrics(mf, track) }.getOrDefault(emptyList())
        }
        if (res.isNotEmpty()) return@withContext res
    }
    val lxSources = runCatching { app.iduanju.IdjApp.instance.lxMusicStore.snapshotForResolver().first }.getOrDefault(emptyList())
    if (lxSources.isNotEmpty()) {
        val lxLyrics = LXMusicRuntime.resolveLyrics(track, lxSources)
        if (lxLyrics.isNotEmpty()) return@withContext lxLyrics
    }
    if (lrclibEnabled) {
        val lrc = fetchLRCLib(track.title, track.artist)
        if (lrc.isNotEmpty()) return@withContext lrc
    }
    for (rec in app.iduanju.IdjApp.instance.plugins.musicPlugins("lyrics")) {
        if (rec.id == track.pluginId) continue
        val prov = PluginMusic(rec.id)
        val hits = runCatching { prov.search("${track.title} ${track.primaryArtistName}", 5) }.getOrDefault(emptyList())
        val match = bestMatch(track, hits) ?: continue
        val res = runCatching { prov.lyrics(match) }.getOrDefault(emptyList())
        if (res.isNotEmpty()) return@withContext res
    }
    emptyList()
}

internal fun MusicProviderHub.fetchQQLyrics(songMid: String): List<MusicLyricLine> {
    val mid = songMid.trim()
    if (mid.isEmpty()) return emptyList()
    val url = "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=${enc(mid)}&nobase64=1&format=json&g_tk=5381"
    val json = getJson(url, mapOf("Referer" to "https://y.qq.com/", "User-Agent" to UA)) ?: return emptyList()
    val main = json.optString("lyric")
    if (main.isBlank()) return emptyList()
    val trans = json.optString("trans").takeIf { it.isNotBlank() }
    return MusicLyricsParser.parse(main, trans)
}

internal fun MusicProviderHub.fetchKugouLyrics(hash: String, title: String, artist: String, durationSec: Double): List<MusicLyricLine> {
    val cleanHash = hash.trim()
    val durMs = (durationSec * 1000.0).toLong().coerceAtLeast(1000L)
    val kw = enc("$artist-$title")
    val searchUrl = if (cleanHash.isNotEmpty()) {
        "https://lyrics.kugou.com/search?ver=1&man=yes&client=pc&hash=${enc(cleanHash)}&duration=$durMs&keyword=$kw"
    } else {
        "https://lyrics.kugou.com/search?ver=1&man=yes&client=pc&duration=$durMs&keyword=$kw"
    }
    val sJson = getJson(searchUrl, mapOf("User-Agent" to UA)) ?: return emptyList()
    val cand = sJson.optJSONArray("candidates")?.optJSONObject(0) ?: return emptyList()
    val cid = cand.optString("id").trim()
    val key = cand.optString("accesskey").trim()
    if (cid.isEmpty() || key.isEmpty()) return emptyList()
    val dlUrl = "https://lyrics.kugou.com/download?ver=1&client=pc&id=${enc(cid)}&accesskey=${enc(key)}&fmt=lrc&charset=utf8"
    val dJson = getJson(dlUrl, mapOf("User-Agent" to UA)) ?: return emptyList()
    val b64 = dJson.optString("content").trim()
    if (b64.isEmpty()) return emptyList()
    val lrc = runCatching {
        String(android.util.Base64.decode(b64, android.util.Base64.DEFAULT), Charsets.UTF_8)
    }.getOrNull().orEmpty()
    if (lrc.isBlank()) return emptyList()
    return MusicLyricsParser.parse(lrc)
}

internal fun MusicProviderHub.fetchNetEaseLyrics(songId: String, cookie: String?): List<MusicLyricLine> {
    val url = "https://music.163.com/api/song/lyric?id=$songId&lv=1&tv=1&rv=1"
    val hdrs = buildMap {
        put("Referer", "https://music.163.com/")
        put("User-Agent", UA)
        if (!cookie.isNullOrBlank()) put("Cookie", cookie)
    }
    val json = getJson(url, hdrs) ?: return emptyList()
    val main = json.optJSONObject("lrc")?.optString("lyric").orEmpty()
    if (main.isBlank()) return emptyList()
    val trans = json.optJSONObject("tlyric")?.optString("lyric")
    val roma = json.optJSONObject("romalrc")?.optString("lyric")
    return MusicLyricsParser.parse(main, trans, roma)
}

internal fun MusicProviderHub.fetchLRCLib(title: String, artist: String): List<MusicLyricLine> {
    val url = "https://lrclib.net/api/get?track_name=${enc(title)}&artist_name=${enc(artist)}"
    val json = getJson(url, mapOf("User-Agent" to "iDuanJu/1.6 (Android)")) ?: return emptyList()
    val synced = json.optString("syncedLyrics")
    if (synced.isBlank()) return emptyList()
    return MusicLyricsParser.parse(synced)
}

// ── Personal NAS Direct Clients (Navidrome / Emby / fnOS) ───────────────────────────────────────

suspend fun MusicProviderHub.fetchNASTracks(config: MusicNASConfig): List<MusicTrack> = withContext(Dispatchers.IO) {
    val base = config.serverURL.trim().trimEnd('/')
    if (base.isEmpty()) return@withContext emptyList()
    runCatching {
        when (config.kind) {
            MusicSourceKind.NAVIDROME -> fetchNavidrome(base, config)
            MusicSourceKind.EMBY -> fetchEmby(base, config)
            MusicSourceKind.FNOS -> fetchFnos(base, config)
            else -> emptyList()
        }
    }.getOrDefault(emptyList())
}


internal fun MusicProviderHub.fetchNavidrome(base: String, cfg: MusicNASConfig): List<MusicTrack> {
    val salt = "idj${(100000..999999).random()}"
    val token = md5Hex(cfg.passwordOrToken + salt)
    val auth = "u=${enc(cfg.username)}&t=$token&s=$salt&v=1.16.1&c=iDuanJu&f=json"

    fun parseSongs(songs: JSONArray?): List<MusicTrack> {
        if (songs == null) return emptyList()
        return buildList {
            for (i in 0 until songs.length()) {
                val s = songs.optJSONObject(i) ?: continue
                val id = s.optString("id").takeIf { it.isNotBlank() } ?: continue
                val coverId = s.optString("coverArt")
                val cover = if (coverId.isNotBlank()) "$base/rest/getCoverArt?$auth&id=${enc(coverId)}&size=500" else ""
                val stream = "$base/rest/stream?$auth&id=${enc(id)}&format=raw"
                val suffix = s.optString("suffix").uppercase(Locale.ROOT).ifBlank { "LOSSLESS" }
                val br = s.optInt("bitRate", 0)
                add(
                    MusicTrack(
                        id = "navidrome:${cfg.id}:$id",
                        title = s.optString("title").ifBlank { "未知曲目" },
                        artist = s.optString("artist").ifBlank { "未知艺人" },
                        album = s.optString("album"),
                        coverURL = cover,
                        duration = s.optDouble("duration", 0.0),
                        sourceId = MusicSourceKind.NAVIDROME.id,
                        sourceTrackId = id,
                        streamURL = stream,
                        qualityLabel = if (br > 0) "$suffix ${br}k" else suffix,
                        entitlementName = MusicEntitlement.FULL.name,
                        extraMeta = mapOf("sourceName" to cfg.name),
                    ),
                )
            }
        }
    }

    // OpenSubsonic full-library pagination via search3; fallback to getRandomSongs for legacy Subsonic servers.
    val collected = ArrayList<MusicTrack>()
    val seen = HashSet<String>()
    var offset = 0
    while (collected.size < NAS_MAX_TRACKS) {
        val json = getJson(
            "$base/rest/search3?$auth&query=&songCount=$NAS_PAGE_SIZE&songOffset=$offset&albumCount=0&artistCount=0",
            emptyMap(),
        ) ?: break
        val songs = json.optJSONObject("subsonic-response")?.optJSONObject("searchResult3")?.optJSONArray("song") ?: break
        if (songs.length() == 0) break
        var added = 0
        for (t in parseSongs(songs)) {
            if (seen.add(t.id)) {
                collected += t
                added++
            }
        }
        offset += songs.length()
        if (songs.length() < NAS_PAGE_SIZE || added == 0) break
    }
    if (collected.isNotEmpty()) return collected

    val fallback = getJson("$base/rest/getRandomSongs?$auth&size=200", emptyMap()) ?: return emptyList()
    val songs = fallback.optJSONObject("subsonic-response")?.optJSONObject("randomSongs")?.optJSONArray("song")
    return parseSongs(songs)
}

internal fun MusicProviderHub.fetchEmby(base: String, cfg: MusicNASConfig): List<MusicTrack> {
    val authHdr = "MediaBrowser Client=\"iDuanJu\", Device=\"Android\", DeviceId=\"idj-android\", Version=\"1.6\""
    val body = JSONObject().put("Username", cfg.username).put("Pw", cfg.passwordOrToken).toString()
    val login = if (cfg.username.isNotBlank()) {
        postJson("$base/Users/AuthenticateByName", body, mapOf("X-Emby-Authorization" to authHdr))
    } else null
    val accessToken = login?.optString("AccessToken").orEmpty().ifBlank { cfg.passwordOrToken.trim() }
    if (accessToken.isBlank()) return emptyList()
    val userId = login?.optJSONObject("User")?.optString("Id").orEmpty()
    val pathPrefix = if (userId.isNotBlank()) "$base/Users/$userId/Items" else "$base/Items"
    val encToken = enc(accessToken)
    val headers = mapOf("X-Emby-Token" to accessToken)

    val collected = ArrayList<MusicTrack>()
    val seen = HashSet<String>()
    var startIndex = 0
    var totalExpected = Int.MAX_VALUE
    while (collected.size < NAS_MAX_TRACKS && startIndex < totalExpected) {
        val url = "$pathPrefix?IncludeItemTypes=Audio&Recursive=true&SortBy=Album,ParentIndexNumber,IndexNumber,SortName&SortOrder=Ascending&StartIndex=$startIndex&Limit=$NAS_PAGE_SIZE&Fields=MediaSources&api_key=$encToken"
        val json = getJson(url, headers) ?: break
        val items = json.optJSONArray("Items") ?: break
        if (items.length() == 0) break
        val total = json.optInt("TotalRecordCount", 0)
        if (total > 0) totalExpected = minOf(total, NAS_MAX_TRACKS)
        var added = 0
        for (i in 0 until items.length()) {
            val it = items.optJSONObject(i) ?: continue
            val id = it.optString("Id").takeIf { s -> s.isNotBlank() } ?: continue
            val trackId = "emby:${cfg.id}:$id"
            if (!seen.add(trackId)) continue
            val artistsArr = it.optJSONArray("Artists")
            val artistNames = buildList {
                if (artistsArr != null) {
                    for (j in 0 until artistsArr.length()) {
                        artistsArr.optString(j).trim().takeIf { s -> s.isNotEmpty() }?.let { add(it) }
                    }
                }
            }
            val artist = artistNames.joinToString(" / ").ifBlank {
                it.optString("AlbumArtist").trim().ifBlank { "未知艺人" }
            }
            var qLabel = "NAS 原流"
            val firstSrc = it.optJSONArray("MediaSources")?.optJSONObject(0)
            if (firstSrc != null) {
                val container = firstSrc.optString("Container").uppercase(Locale.ROOT)
                val br = firstSrc.optInt("Bitrate", 0) / 1000
                qLabel = when {
                    container.isNotBlank() && br > 0 -> "$container ${br}k"
                    container.isNotBlank() -> "$container 原流"
                    else -> "NAS 原流"
                }
            }
            val cover = "$base/Items/$id/Images/Primary?maxWidth=500&api_key=$encToken"
            val stream = "$base/Audio/$id/stream?static=true&api_key=$encToken"
            val dur = it.optLong("RunTimeTicks", 0L).toDouble() / 10_000_000.0
            collected += MusicTrack(
                id = trackId,
                title = it.optString("Name").ifBlank { "未知曲目" },
                artist = artist,
                album = it.optString("Album"),
                coverURL = cover,
                duration = dur,
                sourceId = MusicSourceKind.EMBY.id,
                sourceTrackId = id,
                streamURL = stream,
                qualityLabel = qLabel,
                entitlementName = MusicEntitlement.FULL.name,
                extraMeta = mapOf("sourceName" to cfg.name, "header:X-Emby-Token" to accessToken),
            )
            added++
        }
        startIndex += items.length()
        if (items.length() < NAS_PAGE_SIZE && totalExpected == Int.MAX_VALUE) break
        if (added == 0) break
    }
    return collected
}

internal fun MusicProviderHub.fetchFnos(base: String, cfg: MusicNASConfig): List<MusicTrack> {
    // 1) Official fnOS Music v1 password-login + paginated track/list (parity with iOS)
    if (cfg.username.isNotBlank() && cfg.passwordOrToken.isNotBlank()) {
        val pwHash = MessageDigest.getInstance("SHA-256")
            .digest(cfg.passwordOrToken.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        val loginBody = JSONObject()
            .put("username", cfg.username)
            .put("password", pwHash)
            .put("deviceId", "iduanju0000000000000000000000001")
            .toString()
        val login = postJson("$base/music/api/v1/user/password-login", loginBody, mapOf("X-Music-API" to "v1"))
        val token = login?.optJSONObject("data")?.optString("userToken").orEmpty()
        if (token.isNotBlank()) {
            val hdrs = mapOf("Cookie" to "music-token=$token", "X-Music-API" to "v1")
            val collected = ArrayList<MusicTrack>()
            val seen = HashSet<String>()
            var page = 1
            while (collected.size < NAS_MAX_TRACKS) {
                val json = getJson("$base/music/api/v1/track/list?page=$page&pageSize=$NAS_PAGE_SIZE", hdrs) ?: break
                val d = json.optJSONObject("data") ?: break
                val list = d.optJSONArray("list") ?: d.optJSONArray("tracks") ?: break
                if (list.length() == 0) break
                var added = 0
                for (i in 0 until list.length()) {
                    val it = list.optJSONObject(i) ?: continue
                    val guid = it.optString("guid").takeIf { s -> s.isNotBlank() } ?: continue
                    val tid = "fnos:${cfg.id}:$guid"
                    if (!seen.add(tid)) continue
                    val artist = parseJoinedNames(it.optJSONArray("artists"), "name")
                        .ifBlank { it.optString("artist").ifBlank { "未知歌手" } }
                    val coverId = it.optString("coverId")
                    val cover = if (coverId.isNotBlank()) "$base/music/api/v1/static/cover?coverId=${enc(coverId)}&size=500" else ""
                    collected += MusicTrack(
                        id = tid,
                        title = it.optString("title").ifBlank { "未知曲目" },
                        artist = artist,
                        album = it.optString("albumTitle"),
                        coverURL = cover,
                        duration = it.optDouble("duration", 210.0),
                        sourceId = MusicSourceKind.FNOS.id,
                        sourceTrackId = guid,
                        streamURL = "$base/music/api/v1/track/stream?guid=${enc(guid)}",
                        qualityLabel = "飞牛无损",
                        entitlementName = MusicEntitlement.FULL.name,
                        extraMeta = mapOf(
                            "sourceName" to cfg.name,
                            "header:Cookie" to "music-token=$token",
                            "header:X-Music-API" to "v1",
                        ),
                    )
                    added++
                }
                val total = d.optInt("total", d.optInt("totalCount", 0))
                if (list.length() < NAS_PAGE_SIZE || (total > 0 && collected.size >= total) || added == 0) break
                page++
            }
            if (collected.isNotEmpty()) return collected
        }
    }

    // 2) Fallback bearer-token endpoint
    val hdrs = buildMap {
        put("User-Agent", UA)
        if (cfg.passwordOrToken.isNotBlank()) put("Authorization", "Bearer ${cfg.passwordOrToken}")
    }
    val collected = ArrayList<MusicTrack>()
    val seen = HashSet<String>()
    var page = 1
    while (collected.size < NAS_MAX_TRACKS) {
        val json = getJson("$base/api/music/tracks?page=$page&limit=$NAS_PAGE_SIZE", hdrs) ?: break
        val arr = json.optJSONArray("data") ?: json.optJSONArray("items") ?: break
        if (arr.length() == 0) break
        var added = 0
        for (i in 0 until arr.length()) {
            val it = arr.optJSONObject(i) ?: continue
            val id = it.optString("id").takeIf { s -> s.isNotBlank() } ?: continue
            val tid = "fnos:${cfg.id}:$id"
            if (!seen.add(tid)) continue
            val stream = it.optString("url").ifBlank { "$base/api/music/stream/$id" }
            collected += MusicTrack(
                id = tid,
                title = it.optString("title").ifBlank { "未知曲目" },
                artist = it.optString("artist").ifBlank { "未知艺人" },
                album = it.optString("album"),
                coverURL = it.optString("cover"),
                duration = it.optDouble("duration", 0.0),
                sourceId = MusicSourceKind.FNOS.id,
                sourceTrackId = id,
                streamURL = stream,
                qualityLabel = it.optString("format").ifBlank { "FLAC" },
                entitlementName = MusicEntitlement.FULL.name,
                extraMeta = mapOf("sourceName" to cfg.name),
            )
            added++
        }
        if (arr.length() < NAS_PAGE_SIZE || added == 0) break
        page++
    }
    return collected
}

// ── Matching & HTTP Utilities ───────────────────────────────────────────────────────────────────

fun MusicProviderHub.bestMatch(target: MusicTrack, candidates: List<MusicTrack>): MusicTrack? {
    val tNorm = normalize(target.title)
    val aNorm = normalize(target.artist)
    var best: MusicTrack? = null
    var bestScore = 0
    for (c in candidates) {
        val ct = normalize(c.title)
        val ca = normalize(c.artist)
        var score = 0
        if (ct == tNorm) score += 60 else if (ct.contains(tNorm) || tNorm.contains(ct)) score += 30
        if (ca == aNorm) score += 40 else if (ca.contains(aNorm) || aNorm.contains(ca)) score += 20
        if (ct.contains("live") && !tNorm.contains("live")) score -= 12
        if (ct.contains("翻唱") && !tNorm.contains("翻唱")) score -= 25
        if (score > bestScore) {
            bestScore = score
            best = c
        }
    }
    return if (bestScore >= 45) best else null
}

internal fun MusicProviderHub.normalize(s: String): String =
    s.lowercase(Locale.ROOT)
        .replace(Regex("""[（(].*?[）)]"""), "")
        .replace(Regex("""[\s\-_·.,，。'"`]+"""), "")

internal fun MusicProviderHub.getJson(url: String, headers: Map<String, String>): JSONObject? {
    val b = Request.Builder().url(url)
    headers.forEach { (k, v) -> b.header(k, v) }
    return runCatching {
        client.newCall(b.build()).execute().use { resp ->
            if (!resp.isSuccessful) return null
            val body = resp.body?.string().orEmpty()
            if (body.isBlank()) null else JSONObject(body)
        }
    }.getOrNull()
}

internal fun MusicProviderHub.postJson(url: String, jsonBody: String, headers: Map<String, String>): JSONObject? {
    val b = Request.Builder().url(url)
        .post(jsonBody.toRequestBody("application/json; charset=utf-8".toMediaType()))
    headers.forEach { (k, v) -> b.header(k, v) }
    return runCatching {
        client.newCall(b.build()).execute().use { resp ->
            if (!resp.isSuccessful) return null
            val body = resp.body?.string().orEmpty()
            if (body.isBlank()) null else JSONObject(body)
        }
    }.getOrNull()
}

internal fun MusicProviderHub.parseJoinedNames(arr: JSONArray?, key: String): String {
    if (arr == null) return ""
    val names = ArrayList<String>(arr.length())
    for (i in 0 until arr.length()) {
        arr.optJSONObject(i)?.optString(key)?.takeIf { it.isNotBlank() }?.let { names += it }
    }
    return names.joinToString(" / ")
}

internal fun MusicProviderHub.secureHttps(url: String): String =
    if (url.startsWith("http://")) "https://" + url.removePrefix("http://") else url

internal fun MusicProviderHub.enc(s: String): String = URLEncoder.encode(s, "UTF-8")

internal fun MusicProviderHub.md5Hex(s: String): String =
    MessageDigest.getInstance("MD5").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
