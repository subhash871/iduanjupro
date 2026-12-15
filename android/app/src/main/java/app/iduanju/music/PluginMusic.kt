package app.iduanju.music

import app.iduanju.IdjApp
import app.iduanju.core.plugin.DomainPolicy
import app.iduanju.core.plugin.PluginOut
import app.iduanju.core.util.NetGuard
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.Locale

/**
 * Generic `type: "music"` idj1 plugin bridge running inside the QuickJS sandbox.
 * Zero site-specific logic.
 */
class PluginMusic(private val pluginId: String) {
    private val plugins get() = IdjApp.instance.plugins

    private val pluginName: String
        get() = plugins.manifest(pluginId)?.name ?: pluginId

    private fun inst() = plugins.video(pluginId).inst

    private fun mediaPolicy(): DomainPolicy? {
        val m = plugins.manifest(pluginId) ?: return null
        return DomainPolicy(m.mediaDomains + m.httpDomains + plugins.extraDomains(pluginId))
    }

    private fun parseTrack(o: JSONObject): MusicTrack? {
        val songId = PluginOut.s(o.opt("id"), 200)
        val title = PluginOut.s(o.opt("title") ?: o.opt("name"), 200)
        if (songId.isEmpty() || title.isEmpty()) return null
        val artist = PluginOut.s(o.opt("artist"), 160).ifEmpty { "未知歌手" }
        val album = PluginOut.s(o.opt("album"), 160)
        val cover = PluginOut.url(o.opt("cover"))
        val rawDur = o.optDouble("duration", 0.0).let { if (it.isNaN()) 0.0 else it }
        val dur = if (rawDur > 10_000.0) rawDur / 1000.0 else rawDur
        val quality = PluginOut.s(o.opt("quality"), 40).ifEmpty { "标准" }
        val entRaw = PluginOut.s(o.opt("entitlement"), 20).lowercase(Locale.ROOT)
        val entitlement = when (entRaw) {
            "preview" -> MusicEntitlement.PREVIEW
            "unavailable" -> MusicEntitlement.UNKNOWN
            else -> MusicEntitlement.FULL
        }
        val directUrl = PluginOut.url(o.opt("url")).ifEmpty { null }
        val extra = LinkedHashMap<String, String>()
        extra["pluginId"] = pluginId
        extra["sourceName"] = pluginName
        val extraHash = PluginOut.s(o.opt("extraHash"), 200)
        if (extraHash.isNotEmpty()) extra["hash"] = extraHash
        val lxPlatform = PluginOut.s(o.opt("lxPlatform"), 20).lowercase(Locale.ROOT)
        if (lxPlatform.isNotEmpty()) extra["lxPlatform"] = lxPlatform
        val headers = PluginOut.headers(o.opt("headers"))
        if (headers.isNotEmpty()) {
            extra["headersJson"] = JSONObject(headers).toString()
        }
        return MusicTrack(
            id = "plugin:$pluginId:$songId",
            title = title,
            artist = artist,
            album = album,
            coverURL = cover,
            duration = dur,
            sourceId = MusicSourceKind.PLUGIN.id,
            sourceTrackId = songId,
            streamURL = directUrl,
            qualityLabel = quality,
            entitlementName = entitlement.name,
            extraMeta = extra,
            artistId = PluginOut.s(o.opt("artistId"), 120).ifEmpty { null },
            albumId = PluginOut.s(o.opt("albumId"), 120).ifEmpty { null },
        )
    }

    private fun parseTracks(raw: Any?, limit: Int = 200): List<MusicTrack> =
        PluginOut.objs(raw, limit).mapNotNull(::parseTrack).distinctBy { it.id }

    fun search(query: String, limit: Int = 20): List<MusicTrack> {
        if (!plugins.hasCapability(pluginId, "search")) return emptyList()
        val raw = runCatching {
            inst().call("search", JSONObject().put("keyword", query).put("page", 1).put("limit", limit), 15.0)
        }.getOrNull() ?: return emptyList()
        return when (raw) {
            is JSONObject -> parseTracks(raw.opt("items"), limit)
            is JSONArray -> parseTracks(raw, limit)
            else -> emptyList()
        }
    }

    fun charts(limit: Int = 10): List<MusicChart> {
        if (!plugins.hasCapability(pluginId, "charts")) return emptyList()
        val raw = runCatching {
            inst().call("charts", JSONObject().put("limit", limit), 20.0)
        }.getOrNull() ?: return emptyList()
        val arr = when (raw) {
            is JSONObject -> raw.opt("items")
            is JSONArray -> raw
            else -> null
        }
        return PluginOut.objs(arr, limit).mapNotNull { o ->
            val cid = PluginOut.s(o.opt("id"), 120)
            val name = PluginOut.s(o.opt("name"), 120)
            if (cid.isEmpty() || name.isEmpty()) return@mapNotNull null
            val tracks = parseTracks(o.opt("tracks"), 100)
            val covers = ArrayList<String>()
            val mainCover = PluginOut.url(o.opt("cover"))
            if (mainCover.isNotEmpty()) covers += mainCover
            for (t in tracks) {
                if (t.coverURL.isNotEmpty() && t.coverURL !in covers) {
                    covers += t.coverURL
                    if (covers.size >= 4) break
                }
            }
            MusicChart(
                id = "plugin:$pluginId:chart:$cid",
                name = name,
                subtitle = PluginOut.s(o.opt("subtitle") ?: o.opt("updateFrequency"), 60).ifEmpty { pluginName },
                sourceId = MusicSourceKind.PLUGIN.id,
                updatedLabel = PluginOut.s(o.opt("updatedLabel"), 60).ifEmpty { "实时更新" },
                coverURLs = covers,
                tracks = tracks,
                pluginId = pluginId,
            )
        }
    }

    private fun parsePlaylistItems(raw: Any?, limit: Int): List<MusicPlaylist> {
        return PluginOut.objs(raw, limit).mapNotNull { item ->
            val rid = PluginOut.s(item.opt("id"), 120)
            val name = PluginOut.s(item.opt("name"), 160)
            if (rid.isEmpty() || name.isEmpty()) return@mapNotNull null
            val tracks = parseTracks(item.opt("tracks"), 200)
            val cnt = maxOf(item.optInt("trackCount", 0), tracks.size)
            val playCount = PluginOut.s(item.opt("playCountText"), 40).ifEmpty { null }
            val sub = PluginOut.s(item.opt("subtitle"), 120)
                .ifEmpty { pluginName + (playCount?.let { " · $it" } ?: "") }
            MusicPlaylist(
                id = "plugin:$pluginId:pl:$rid",
                name = name,
                subtitle = sub,
                coverURL = PluginOut.url(item.opt("cover")),
                tracks = tracks,
                sourceId = MusicSourceKind.PLUGIN.id,
                remoteId = rid,
                trackCountHint = cnt,
                playCountText = playCount,
                isSubscribed = item.optBoolean("isSubscribed", false),
                pluginId = pluginId,
            )
        }
    }

    fun playlists(limit: Int = 12): Pair<List<MusicPlaylist>, Boolean> {
        if (!plugins.hasCapability(pluginId, "playlists")) return emptyList<MusicPlaylist>() to false
        val o = runCatching {
            inst().call("playlists", JSONObject().put("limit", limit), 20.0) as? JSONObject
        }.getOrNull() ?: return emptyList<MusicPlaylist>() to false
        val personalized = o.optBoolean("personalized", false)
        return parsePlaylistItems(o.opt("items"), limit) to personalized
    }

    fun searchPlaylists(keyword: String, page: Int = 1, limit: Int = 16): List<MusicPlaylist> {
        val q = keyword.trim()
        if (q.isEmpty() || !plugins.hasCapability(pluginId, "searchPlaylists")) return emptyList()
        val raw = runCatching {
            inst().call(
                "searchPlaylists",
                JSONObject().put("keyword", q).put("page", page).put("limit", limit),
                18.0,
            )
        }.getOrNull() ?: return emptyList()
        val items = when (raw) {
            is JSONObject -> raw.opt("items") ?: raw
            else -> raw
        }
        return parsePlaylistItems(items, limit)
    }

    fun playlistDetail(remoteId: String): List<MusicTrack> {
        if (!plugins.hasCapability(pluginId, "playlistDetail")) return emptyList()
        val raw = runCatching {
            inst().call("playlistDetail", JSONObject().put("id", remoteId), 20.0)
        }.getOrNull() ?: return emptyList()
        return when (raw) {
            is JSONObject -> parseTracks(raw.opt("tracks") ?: raw.opt("items"), 500)
            is JSONArray -> parseTracks(raw, 500)
            else -> emptyList()
        }
    }

    fun accountPlaylists(): List<MusicPlaylist> {
        if (!plugins.hasCapability(pluginId, "accountPlaylists")) return emptyList()
        val raw = runCatching {
            inst().call("accountPlaylists", JSONObject(), 20.0)
        }.getOrNull() ?: return emptyList()
        val arr = when (raw) {
            is JSONObject -> raw.opt("items")
            is JSONArray -> raw
            else -> null
        }
        return PluginOut.objs(arr, 100).mapNotNull { item ->
            val rid = PluginOut.s(item.opt("id"), 120)
            val name = PluginOut.s(item.opt("name"), 160)
            if (rid.isEmpty() || name.isEmpty()) return@mapNotNull null
            val tracks = parseTracks(item.opt("tracks"), 300)
            val cnt = maxOf(item.optInt("trackCount", 0), tracks.size)
            MusicPlaylist(
                id = "cloud:plugin:$pluginId:$rid",
                name = name,
                subtitle = PluginOut.s(item.opt("subtitle"), 120)
                    .ifEmpty { "$pluginName · 云端歌单" + if (cnt > 0) " · $cnt 首" else "" },
                coverURL = PluginOut.url(item.opt("cover")),
                tracks = tracks,
                sourceId = MusicSourceKind.PLUGIN.id,
                remoteId = rid,
                trackCountHint = cnt,
                isSubscribed = item.optBoolean("isSubscribed", false),
                pluginId = pluginId,
            )
        }
    }

    fun daily(limit: Int = 30): Pair<List<MusicTrack>, Boolean> {
        if (!plugins.hasCapability(pluginId, "daily")) return emptyList<MusicTrack>() to false
        val o = runCatching {
            inst().call("daily", JSONObject().put("limit", limit), 20.0) as? JSONObject
        }.getOrNull() ?: return emptyList<MusicTrack>() to false
        return parseTracks(o.opt("items"), limit) to o.optBoolean("personalized", false)
    }

    fun fm(limit: Int = 15): Triple<List<MusicTrack>, Boolean, String> {
        if (!plugins.hasCapability(pluginId, "fm")) return Triple(emptyList(), false, "私人 FM")
        val o = runCatching {
            inst().call("fm", JSONObject().put("limit", limit), 20.0) as? JSONObject
        }.getOrNull() ?: return Triple(emptyList(), false, "私人 FM")
        val label = PluginOut.s(o.opt("sourceLabel"), 60).ifEmpty { "$pluginName 私人 FM" }
        return Triple(parseTracks(o.opt("items"), limit), o.optBoolean("personalized", false), label)
    }

    fun lyrics(track: MusicTrack): List<MusicLyricLine> {
        if (!plugins.hasCapability(pluginId, "lyrics")) return emptyList()
        val arg = JSONObject()
            .put("id", track.sourceTrackId)
            .put("title", track.title)
            .put("artist", track.artist)
            .put("extraHash", track.extraMeta?.get("hash").orEmpty())
        val raw = runCatching { inst().call("lyrics", arg, 12.0) }.getOrNull() ?: return emptyList()
        if (raw is String && raw.isNotBlank()) return MusicLyricsParser.parse(raw)
        if (raw is JSONObject) {
            val lrc = raw.optString("lrc").ifEmpty { raw.optString("lyric") }
            val t = raw.optString("tlyric").trim().ifEmpty { null }
            val r = raw.optString("romalrc").trim().ifEmpty { null }
            if (lrc.isNotBlank()) return MusicLyricsParser.parse(lrc, t, r)
        }
        return emptyList()
    }

    fun artist(artistId: String?, name: String): MusicArtistDetail? {
        if (!plugins.hasCapability(pluginId, "artist")) return null
        val o = runCatching {
            inst().call("artist", JSONObject().put("id", artistId.orEmpty()).put("name", name), 18.0) as? JSONObject
        }.getOrNull() ?: return null
        val songs = parseTracks(o.opt("hotSongs") ?: o.opt("tracks"), 100)
        val albums = PluginOut.objs(o.opt("albums"), 50).mapNotNull { a ->
            val aname = PluginOut.s(a.opt("name"), 160)
            if (aname.isEmpty()) return@mapNotNull null
            MusicAlbumSummary(
                id = PluginOut.s(a.opt("id"), 120).ifEmpty { aname },
                name = aname,
                artist = PluginOut.s(a.opt("artist"), 120).ifEmpty { name },
                artistId = artistId,
                sourceId = MusicSourceKind.PLUGIN.id,
                coverURL = PluginOut.url(a.opt("cover")),
                yearText = PluginOut.s(a.opt("yearText"), 30).ifEmpty { null },
                trackCount = a.optInt("trackCount", 0),
            )
        }
        val bio = PluginOut.s(o.opt("bio"), 3000)
        if (songs.isEmpty() && albums.isEmpty() && bio.isEmpty()) return null
        return MusicArtistDetail(
            id = PluginOut.s(o.opt("id"), 120).ifEmpty { artistId ?: name },
            name = PluginOut.s(o.opt("name"), 160).ifEmpty { name },
            sourceId = MusicSourceKind.PLUGIN.id,
            coverURL = PluginOut.url(o.opt("cover")).ifEmpty { songs.firstOrNull()?.coverURL.orEmpty() },
            bio = bio,
            hotSongs = songs,
            albums = albums,
        )
    }

    fun album(albumId: String?, name: String, artist: String): MusicAlbumDetail? {
        if (!plugins.hasCapability(pluginId, "album")) return null
        val o = runCatching {
            inst().call("album", JSONObject().put("id", albumId.orEmpty()).put("name", name).put("artist", artist), 18.0) as? JSONObject
        }.getOrNull() ?: return null
        val songs = parseTracks(o.opt("tracks") ?: o.opt("items"), 200)
        if (songs.isEmpty()) return null
        return MusicAlbumDetail(
            id = PluginOut.s(o.opt("id"), 120).ifEmpty { albumId ?: name },
            name = PluginOut.s(o.opt("name"), 160).ifEmpty { name },
            artist = PluginOut.s(o.opt("artist"), 160).ifEmpty { artist },
            artistId = PluginOut.s(o.opt("artistId"), 120).ifEmpty { null },
            sourceId = MusicSourceKind.PLUGIN.id,
            coverURL = PluginOut.url(o.opt("cover")).ifEmpty { songs.firstOrNull()?.coverURL.orEmpty() },
            releaseDate = PluginOut.s(o.opt("releaseDate"), 40).ifEmpty { null },
            company = PluginOut.s(o.opt("company"), 120).ifEmpty { null },
            description = PluginOut.s(o.opt("description"), 3000),
            tracks = songs,
        )
    }

    fun play(track: MusicTrack, quality: MusicAudioQuality): MusicProviderHub.ResolvedAudio? {
        if (plugins.manifest(pluginId) == null) return null
        val arg = JSONObject()
            .put("id", track.sourceTrackId)
            .put("title", track.title)
            .put("artist", track.artist)
            .put("quality", quality.id)
            .put("extraHash", track.extraMeta?.get("hash").orEmpty())
        val o = runCatching { inst().call("play", arg, 20.0) as? JSONObject }.getOrNull() ?: return null

        data class Cand(val url: String, val headers: Map<String, String>, val q: String, val ent: MusicEntitlement)
        val cands = ArrayList<Cand>()
        val topUrl = PluginOut.url(o.opt("url"))
        if (topUrl.isNotEmpty()) {
            val ent = if (PluginOut.s(o.opt("entitlement"), 20).equals("preview", true)) MusicEntitlement.PREVIEW else MusicEntitlement.FULL
            cands += Cand(topUrl, PluginOut.headers(o.opt("headers")), PluginOut.s(o.opt("quality"), 40), ent)
        }
        for (st in PluginOut.objs(o.opt("streams"), 8)) {
            val u = PluginOut.url(st.opt("url"))
            if (u.isEmpty()) continue
            val ent = if (PluginOut.s(st.opt("entitlement"), 20).equals("preview", true)) MusicEntitlement.PREVIEW else MusicEntitlement.FULL
            cands += Cand(u, PluginOut.headers(st.opt("headers")), PluginOut.s(st.opt("quality") ?: st.opt("name"), 40), ent)
        }

        for (c in cands) {
            val uri = runCatching { URI(c.url) }.getOrNull() ?: continue
            val host = uri.host ?: continue
            val port = uri.port
            if ((uri.scheme != "https" && uri.scheme != "http") || uri.rawUserInfo != null || (port != -1 && port != 443 && port != 80) || NetGuard.isIPLiteral(host) || NetGuard.resolvesToBlocked(host)) {
                plugins.log(pluginId, "✕ 丢弃非法音乐流地址 $host")
                continue
            }
            val qLabel = if (c.q.isEmpty()) "${quality.label} · $pluginName" else "${c.q} · $pluginName"
            return MusicProviderHub.ResolvedAudio(
                url = c.url,
                headers = c.headers,
                actualSource = MusicSourceKind.PLUGIN,
                qualityLabel = qLabel,
                entitlement = c.ent,
                isCached = false,
            )
        }
        return null
    }
}
