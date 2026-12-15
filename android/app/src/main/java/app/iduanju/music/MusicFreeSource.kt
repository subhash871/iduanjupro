package app.iduanju.music

import android.content.Context
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import com.whl.quickjs.android.QuickJSLoader
import com.whl.quickjs.wrapper.JSCallFunction
import com.whl.quickjs.wrapper.JSObject
import com.whl.quickjs.wrapper.QuickJSContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File
import java.net.URI
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

// ── MusicFree Plugin Models (100% Serverless Local Sandbox) ────────────────

data class MusicFreePluginConfig(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val version: String = "1.0.0",
    val author: String = "",
    val srcUrl: String? = null,
    val sourceURL: String? = null,
    val script: String,
    val enabled: Boolean = true,
    val capabilities: List<String> = emptyList(),
    val supportedSearchType: List<String> = listOf("music"),
    val addedAt: Long = System.currentTimeMillis(),
) {
    val pluginID: String get() = "mf:$id"

    fun supports(cap: String): Boolean = cap in capabilities

    val capabilityBadges: List<String>
        get() {
            val map = listOf(
                "search" to "搜歌",
                "topLists" to "榜单",
                "recommendSheets" to "歌单",
                "mediaSource" to "播放",
                "lyric" to "歌词",
            )
            return map.mapNotNull { (k, label) -> if (k in capabilities) label else null }
        }
}

data class MusicFreeSubscription(
    val id: String = UUID.randomUUID().toString(),
    val url: String,
    val name: String,
    val updatedAt: Long = System.currentTimeMillis(),
    val pluginCount: Int = 0,
)

data class MusicFreeImportSummary(
    val plugins: List<MusicFreePluginConfig>,
    val subscription: MusicFreeSubscription?,
    val failedCount: Int,
)

// ── Store ──────────────────────────────────────────────────────────────────

class MusicFreePluginStore(private val context: Context) {
    private val gson = Gson()
    private val pluginsFile = File(context.filesDir, "MusicFreePlugins.json")
    private val subsFile = File(context.filesDir, "MusicFreeSubscriptions.json")

    var plugins by mutableStateOf<List<MusicFreePluginConfig>>(emptyList())
        private set
    var subscriptions by mutableStateOf<List<MusicFreeSubscription>>(emptyList())
        private set

    init {
        reloadFromDisk()
    }

    fun reloadFromDisk() {
        plugins = runCatching {
            if (!pluginsFile.exists()) emptyList()
            else gson.fromJson<List<MusicFreePluginConfig>>(pluginsFile.readText(), object : TypeToken<List<MusicFreePluginConfig>>() {}.type) ?: emptyList()
        }.getOrDefault(emptyList())
        subscriptions = runCatching {
            if (!subsFile.exists()) emptyList()
            else gson.fromJson<List<MusicFreeSubscription>>(subsFile.readText(), object : TypeToken<List<MusicFreeSubscription>>() {}.type) ?: emptyList()
        }.getOrDefault(emptyList())
    }

    fun mergeFromSync(incomingPlugins: List<MusicFreePluginConfig>, incomingSubs: List<MusicFreeSubscription>) {
        var changed = false
        val nextPlugins = plugins.toMutableList()
        for (inc in incomingPlugins) {
            if (inc.script.isBlank()) continue
            val effUrl = inc.sourceURL ?: inc.srcUrl
            val idx = nextPlugins.indexOfFirst {
                it.id == inc.id ||
                    (!effUrl.isNullOrBlank() && (it.sourceURL == effUrl || it.srcUrl == effUrl)) ||
                    it.name.equals(inc.name, ignoreCase = true)
            }
            if (idx >= 0) {
                if (inc.addedAt > nextPlugins[idx].addedAt) {
                    nextPlugins[idx] = inc
                    changed = true
                }
            } else {
                nextPlugins.add(inc)
                changed = true
            }
        }
        val nextSubs = subscriptions.toMutableList()
        for (sub in incomingSubs) {
            if (sub.url.isBlank()) continue
            val idx = nextSubs.indexOfFirst { it.url == sub.url }
            if (idx >= 0) {
                if (sub.updatedAt > nextSubs[idx].updatedAt) {
                    nextSubs[idx] = sub
                    changed = true
                }
            } else {
                nextSubs.add(sub)
                changed = true
            }
        }
        if (changed) {
            plugins = nextPlugins
            subscriptions = nextSubs
            persist()
        }
    }

    private fun persist() {
        runCatching { pluginsFile.writeText(gson.toJson(plugins)) }
        runCatching { subsFile.writeText(gson.toJson(subscriptions)) }
    }

    fun enabledPlugins(capability: String? = null): List<MusicFreePluginConfig> =
        plugins.filter { it.enabled && (capability == null || capability in it.capabilities) }

    fun plugin(forPluginID: String): MusicFreePluginConfig? {
        val rawId = if (forPluginID.startsWith("mf:")) forPluginID.removePrefix("mf:") else forPluginID
        return plugins.firstOrNull { it.id == rawId }
    }

    fun displayName(forPluginID: String): String? = plugin(forPluginID)?.name

    suspend fun importFromURL(urlStr: String): MusicFreeImportSummary = withContext(Dispatchers.IO) {
        val trimmed = urlStr.trim()
        val uri = runCatching { URI(trimmed) }.getOrNull()
        val scheme = uri?.scheme?.lowercase(Locale.ROOT).orEmpty()
        require(scheme == "http" || scheme == "https") { "请输入有效的 http/https 链接" }
        require(!LXMusicRuntime.isBlockedHost(uri?.host.orEmpty())) { "禁止从本机或内网地址导入插件" }

        val req = Request.Builder()
            .url(trimmed)
            .header("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36")
            .build()
        val bytes = MusicFreeRuntime.httpClient.newCall(req).execute().use { resp ->
            require(resp.isSuccessful) { "下载失败（HTTP ${resp.code}）" }
            val b = resp.body?.bytes() ?: ByteArray(0)
            require(b.size <= 4 * 1024 * 1024) { "文件过大（上限 4 MB）" }
            b
        }
        val text = String(bytes, Charsets.UTF_8).trim()

        // Smart auto-detect MusicFree `plugins.json` subscription
        if (text.startsWith("{") || text.startsWith("[")) {
            val parsed = runCatching { JSONTokener(text).nextValue() }.getOrNull()
            if (parsed is JSONObject && parsed.optJSONArray("plugins") != null) {
                val arr = parsed.getJSONArray("plugins")
                val name = parsed.optString("desc").trim().ifBlank { uri?.host ?: "MusicFree 订阅" }
                return@withContext importSubscriptionEntries(arr, trimmed, name)
            }
            if (parsed is JSONArray && parsed.length() > 0 && parsed.optJSONObject(0)?.optString("url")?.isNotBlank() == true) {
                return@withContext importSubscriptionEntries(parsed, trimmed, uri?.host ?: "MusicFree 订阅")
            }
        }

        val fallback = trimmed.substringAfterLast('/').substringBefore('?').substringBeforeLast('.').ifBlank { "MusicFree 插件" }
        val cfg = importScript(text, sourceURL = trimmed, fallbackName = fallback)
        MusicFreeImportSummary(listOf(cfg), null, 0)
    }

    private suspend fun importSubscriptionEntries(
        arr: JSONArray,
        subURL: String,
        subName: String,
    ): MusicFreeImportSummary = withContext(Dispatchers.IO) {
        val imported = mutableListOf<MusicFreePluginConfig>()
        var failed = 0
        val count = minOf(arr.length(), 30)
        for (i in 0 until count) {
            val item = arr.optJSONObject(i) ?: continue
            val rawUrl = item.optString("url").trim()
            val u = runCatching { URI(rawUrl) }.getOrNull()
            val sc = u?.scheme?.lowercase(Locale.ROOT).orEmpty()
            if ((sc != "http" && sc != "https") || LXMusicRuntime.isBlockedHost(u?.host.orEmpty())) {
                failed++
                continue
            }
            val fallbackName = item.optString("name").trim().ifBlank { "MusicFree 插件" }
            runCatching {
                val req = Request.Builder()
                    .url(rawUrl)
                    .header("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36")
                    .build()
                val script = MusicFreeRuntime.httpClient.newCall(req).execute().use { resp ->
                    require(resp.isSuccessful)
                    val b = resp.body?.bytes() ?: ByteArray(0)
                    require(b.size <= 2 * 1024 * 1024)
                    String(b, Charsets.UTF_8)
                }
                importScript(script, sourceURL = rawUrl, fallbackName = fallbackName)
            }.onSuccess { imported += it }.onFailure { failed++ }
        }
        require(imported.isNotEmpty()) { "订阅中未能成功导入任何有效 MusicFree 插件（失败 $failed 个）" }
        val existing = subscriptions.firstOrNull { it.url == subURL }
        val sub = MusicFreeSubscription(
            id = existing?.id ?: UUID.randomUUID().toString(),
            url = subURL,
            name = subName.take(40),
            updatedAt = System.currentTimeMillis(),
            pluginCount = imported.size,
        )
        withContext(Dispatchers.Main) {
            val next = subscriptions.toMutableList()
            val idx = next.indexOfFirst { it.url == subURL }
            if (idx >= 0) next[idx] = sub else next.add(0, sub)
            subscriptions = next
            persist()
        }
        MusicFreeImportSummary(imported, sub, failed)
    }

    suspend fun importScript(
        script: String,
        sourceURL: String? = null,
        fallbackName: String = "MusicFree 插件",
    ): MusicFreePluginConfig {
        val trimmed = script.trim()
        require(trimmed.isNotEmpty()) { "脚本内容为空" }
        require(trimmed.toByteArray(Charsets.UTF_8).size <= 2 * 1024 * 1024) { "脚本体积过大（上限 2 MB）" }
        val probe = MusicFreeRuntime.probe(trimmed, fallbackName)
        val effUrl = sourceURL ?: probe.srcUrl
        val existing = plugins.firstOrNull {
            (!effUrl.isNullOrBlank() && it.sourceURL == effUrl) || it.name.equals(probe.platform, ignoreCase = true)
        }
        val cfg = MusicFreePluginConfig(
            id = existing?.id ?: UUID.randomUUID().toString(),
            name = probe.platform,
            version = probe.version,
            author = probe.author,
            srcUrl = probe.srcUrl,
            sourceURL = effUrl,
            script = trimmed,
            enabled = existing?.enabled ?: true,
            capabilities = probe.capabilities,
            supportedSearchType = probe.supportedSearchType,
            addedAt = System.currentTimeMillis(),
        )
        withContext(Dispatchers.Main) {
            val next = plugins.toMutableList()
            val idx = next.indexOfFirst { it.id == cfg.id }
            if (idx >= 0) next[idx] = cfg else next.add(0, cfg)
            plugins = next
            persist()
        }
        return cfg
    }

    suspend fun refresh(cfg: MusicFreePluginConfig): MusicFreePluginConfig {
        val u = cfg.sourceURL ?: cfg.srcUrl
        require(!u.isNullOrBlank()) { "该插件为本地导入，没有可更新的源链接" }
        return importFromURL(u).plugins.firstOrNull() ?: error("更新失败")
    }

    suspend fun refreshSubscription(sub: MusicFreeSubscription): MusicFreeImportSummary = importFromURL(sub.url)

    fun setEnabled(id: String, on: Boolean) {
        plugins = plugins.map { if (it.id == id) it.copy(enabled = on) else it }
        persist()
    }

    fun promote(id: String) {
        val idx = plugins.indexOfFirst { it.id == id }
        if (idx <= 0) return
        val next = plugins.toMutableList()
        val item = next.removeAt(idx)
        next.add(0, item)
        plugins = next
        persist()
    }

    fun remove(id: String) {
        plugins = plugins.filterNot { it.id == id }
        persist()
    }

    fun removeSubscription(id: String) {
        subscriptions = subscriptions.filterNot { it.id == id }
        persist()
    }
}

// ── QuickJS Sandbox Runtime for MusicFree Plugins ──────────────────────────

object MusicFreeRuntime {
    @Volatile private var qjsLoaded = false

    val httpClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .writeTimeout(12, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    data class ProbeResult(
        val platform: String,
        val version: String,
        val author: String,
        val srcUrl: String?,
        val capabilities: List<String>,
        val supportedSearchType: List<String>,
    )

    fun inferLXPlatform(platformName: String): String? {
        val s = platformName.lowercase(Locale.ROOT)
        return when {
            "网易" in s || "netease" in s || s == "wy" -> "wy"
            "qq" in s || s == "tx" -> "tx"
            "酷狗" in s || "kugou" in s || s == "kg" -> "kg"
            "酷我" in s || "kuwo" in s || s == "kw" -> "kw"
            "咪咕" in s || "migu" in s || s == "mg" -> "mg"
            "汽水" in s || "qishui" in s || s == "qs" -> "qs"
            else -> null
        }
    }

    fun qualityCandidates(quality: MusicAudioQuality): List<String> = when (quality) {
        MusicAudioQuality.HIRES -> listOf("super", "high", "standard", "low")
        MusicAudioQuality.LOSSLESS -> listOf("super", "high", "standard", "low")
        MusicAudioQuality.EXHIGH -> listOf("high", "standard", "low")
        MusicAudioQuality.STANDARD -> listOf("standard", "low", "high")
    }

    fun qualityLabel(q: String, pluginName: String): String {
        val tier = when (q.lowercase(Locale.ROOT)) {
            "super" -> "无损 / 超高"
            "high" -> "高品 320k"
            "standard" -> "标准"
            "low" -> "流畅"
            else -> q
        }
        return "$tier · $pluginName"
    }

    suspend fun probe(script: String, fallbackName: String = "MusicFree 插件"): ProbeResult = withContext(Dispatchers.IO) {
        val raw = runJS(script, "globalThis.__mfProbe()", timeoutSec = 10)
        val obj = raw as? JSONObject ?: error("脚本未导出有效的 MusicFree 插件对象（需使用 module.exports = { platform, ... }）")
        val caps = mutableListOf<String>()
        obj.optJSONArray("capabilities")?.let { arr ->
            for (i in 0 until arr.length()) arr.optString(i).takeIf { it.isNotBlank() }?.let(caps::add)
        }
        require(caps.isNotEmpty()) {
            "未检测到标准 MusicFree 接口（至少需要 search / getMediaSource / getTopLists / getRecommendSheetsByTag / getLyric 之一）"
        }
        val platform = obj.optString("platform").trim().ifBlank { fallbackName }
        val version = obj.optString("version").trim().ifBlank { "1.0.0" }
        val author = obj.optString("author").trim()
        val srcUrl = obj.optString("srcUrl").trim().takeIf { it.isNotBlank() }
        val searchTypes = mutableListOf<String>()
        obj.optJSONArray("supportedSearchType")?.let { arr ->
            for (i in 0 until arr.length()) arr.optString(i).takeIf { it.isNotBlank() }?.let(searchTypes::add)
        }
        ProbeResult(platform, version, author, srcUrl, caps, searchTypes.ifEmpty { listOf("music") })
    }

    suspend fun search(cfg: MusicFreePluginConfig, query: String, page: Int = 1, limit: Int = 18): List<MusicTrack> =
        withContext(Dispatchers.IO) {
            if (!cfg.supports("search")) return@withContext emptyList()
            val raw = runCatching { runJS(cfg.script, "globalThis.__mfSearch(${JSONObject.quote(query)}, $page)", timeoutSec = 15) }.getOrNull()
            val arr = (raw as? JSONObject)?.optJSONArray("data") ?: return@withContext emptyList()
            val out = mutableListOf<MusicTrack>()
            for (i in 0 until minOf(arr.length(), limit)) {
                arr.optJSONObject(i)?.let { toTrack(it, cfg) }?.let(out::add)
            }
            out
        }

    suspend fun fetchCharts(cfg: MusicFreePluginConfig, maxBoards: Int = 4): List<MusicChart> = withContext(Dispatchers.IO) {
        if (!cfg.supports("topLists")) return@withContext emptyList()
        val raw = runCatching { runJS(cfg.script, "globalThis.__mfCharts($maxBoards)", timeoutSec = 22) }.getOrNull()
        val arr = raw as? JSONArray ?: return@withContext emptyList()
        val out = mutableListOf<MusicChart>()
        for (i in 0 until arr.length()) {
            val item = arr.optJSONObject(i) ?: continue
            val board = item.optJSONObject("board") ?: JSONObject()
            val name = board.optString("title").ifBlank { board.optString("name") }.trim()
            val tArr = item.optJSONArray("tracks") ?: continue
            val tracks = (0 until minOf(tArr.length(), 30)).mapNotNull { idx -> tArr.optJSONObject(idx)?.let { toTrack(it, cfg) } }
            if (name.isEmpty() || tracks.isEmpty()) continue
            val rawId = board.optString("id").ifBlank { name }
            val cover = httpsUrl(board.optString("coverImg").ifBlank { board.optString("artwork") })
            val covers = (listOf(cover) + tracks.take(3).map { it.coverURL }).filter { it.isNotBlank() }.take(3)
            val desc = board.optString("description").trim()
            out += MusicChart(
                id = "mf:${cfg.id}:$rawId",
                name = name,
                subtitle = desc.ifBlank { cfg.name },
                sourceId = MusicSourceKind.PLUGIN.id,
                updatedLabel = "${cfg.name} · 实时榜单",
                coverURLs = covers,
                tracks = tracks,
                pluginId = cfg.pluginID,
            )
        }
        out
    }

    suspend fun fetchRecommendedPlaylists(cfg: MusicFreePluginConfig, limit: Int = 10): List<MusicPlaylist> =
        withContext(Dispatchers.IO) {
            if (!cfg.supports("recommendSheets")) return@withContext emptyList()
            val raw = runCatching { runJS(cfg.script, "globalThis.__mfRecommendSheets($limit)", timeoutSec = 18) }.getOrNull()
            val arr = raw as? JSONArray ?: return@withContext emptyList()
            val out = mutableListOf<MusicPlaylist>()
            for (i in 0 until arr.length()) {
                val sheet = arr.optJSONObject(i) ?: continue
                val title = sheet.optString("title").ifBlank { sheet.optString("name") }.trim()
                if (title.isEmpty()) continue
                val rawId = sheet.optString("id").ifBlank { UUID.randomUUID().toString() }
                val cover = httpsUrl(sheet.optString("artwork").ifBlank { sheet.optString("coverImg") })
                val count = sheet.optInt("worksNum", sheet.optInt("worksNums", 0))
                val playCnt = sheet.optDouble("playCount", 0.0)
                val playText = if (playCnt >= 10000.0) "${(playCnt / 10000.0).toInt()}万" else null
                out += MusicPlaylist(
                    id = "mf:${cfg.id}:sheet:$rawId",
                    name = title,
                    subtitle = sheet.optString("artist").trim().ifBlank { "${cfg.name}推荐歌单" },
                    coverURL = cover,
                    tracks = emptyList(),
                    createdAtMs = System.currentTimeMillis(),
                    sourceId = MusicSourceKind.PLUGIN.id,
                    remoteId = sheet.toString(),
                    trackCountHint = count,
                    playCountText = playText,
                    pluginId = cfg.pluginID,
                )
            }
            out
        }

    suspend fun fetchPlaylistTracks(cfg: MusicFreePluginConfig, sheetPayload: String): List<MusicTrack> =
        withContext(Dispatchers.IO) {
            val raw = runCatching { runJS(cfg.script, "globalThis.__mfSheetInfo(${JSONObject.quote(sheetPayload)})", timeoutSec = 18) }.getOrNull()
            val arr = raw as? JSONArray ?: return@withContext emptyList()
            (0 until arr.length()).mapNotNull { i -> arr.optJSONObject(i)?.let { toTrack(it, cfg) } }
        }

    suspend fun resolveAudio(
        cfg: MusicFreePluginConfig,
        track: MusicTrack,
        preferredQuality: MusicAudioQuality,
    ): MusicProviderHub.ResolvedAudio? = withContext(Dispatchers.IO) {
        if (!cfg.supports("mediaSource")) return@withContext null
        val itemObj = rawMusicItemObject(track, cfg)
        val tiers = JSONArray(qualityCandidates(preferredQuality))
        val raw = runCatching {
            runJS(cfg.script, "globalThis.__mfMediaSource($itemObj, $tiers)", timeoutSec = 18)
        }.getOrNull() as? JSONObject ?: return@withContext null
        val urlStr = raw.optString("url").trim()
        if (!urlStr.startsWith("http://") && !urlStr.startsWith("https://")) return@withContext null
        val host = runCatching { URI(urlStr).host }.getOrNull().orEmpty()
        if (LXMusicRuntime.isBlockedHost(host)) return@withContext null
        val headers = LinkedHashMap<String, String>()
        raw.optJSONObject("headers")?.let { h ->
            val keys = h.keys()
            while (keys.hasNext()) { val k = keys.next(); headers[k] = h.optString(k) }
        }
        val ua = raw.optString("userAgent").trim()
        if (ua.isNotEmpty() && headers.keys.none { it.equals("User-Agent", true) }) {
            headers["User-Agent"] = ua
        }
        val q = raw.optString("quality", "standard").ifBlank { "standard" }
        MusicProviderHub.ResolvedAudio(
            url = urlStr,
            headers = headers,
            actualSource = MusicSourceKind.PLUGIN,
            qualityLabel = qualityLabel(q, cfg.name),
            entitlement = MusicEntitlement.FULL,
            isCached = false,
        )
    }

    suspend fun resolveLyrics(cfg: MusicFreePluginConfig, track: MusicTrack): List<MusicLyricLine> = withContext(Dispatchers.IO) {
        if (!cfg.supports("lyric")) return@withContext emptyList()
        val itemObj = rawMusicItemObject(track, cfg)
        val raw = runCatching { runJS(cfg.script, "globalThis.__mfLyric($itemObj)", timeoutSec = 12) }.getOrNull()
        when (raw) {
            is JSONObject -> {
                val main = raw.optString("rawLrc").ifBlank { raw.optString("lyric") }
                val trans = raw.optString("translation").ifBlank { raw.optString("tlyric") }.takeIf { it.isNotBlank() }
                if (main.isNotBlank()) MusicLyricsParser.parse(main, trans) else emptyList()
            }
            is String -> if (raw.isNotBlank()) MusicLyricsParser.parse(raw) else emptyList()
            else -> emptyList()
        }
    }

    private fun rawMusicItemObject(track: MusicTrack, cfg: MusicFreePluginConfig): JSONObject {
        val raw = track.extraMeta?.get("mfItem")
        if (!raw.isNullOrBlank()) {
            runCatching { JSONObject(raw) }.getOrNull()?.let { return it }
        }
        return JSONObject()
            .put("id", track.sourceTrackId)
            .put("platform", cfg.name)
            .put("title", track.title)
            .put("artist", track.artist)
            .put("album", track.album)
            .put("artwork", track.coverURL)
            .put("duration", track.duration.toInt())
    }

    private fun toTrack(item: JSONObject, cfg: MusicFreePluginConfig): MusicTrack? {
        val sid = item.optString("id").ifBlank { item.optString("bvid") }.trim()
        val title = item.optString("title").ifBlank { item.optString("name") }.trim()
        if (sid.isEmpty() || title.isEmpty()) return null
        val artist = item.optString("artist").ifBlank { item.optString("singer") }.trim().ifBlank { "未知歌手" }
        val album = item.optString("album").trim()
        val cover = httpsUrl(item.optString("artwork").ifBlank { item.optString("coverImg").ifBlank { item.optString("pic") } })
        val rawDur = item.optDouble("duration", 210.0)
        val durSec = if (rawDur > 36000.0) rawDur / 1000.0 else rawDur
        val directUrl = item.optString("url").trim().takeIf { it.startsWith("http://") || it.startsWith("https://") }
        val extra = LinkedHashMap<String, String>()
        extra["pluginId"] = cfg.pluginID
        extra["sourceName"] = cfg.name
        extra["mfItem"] = item.toString()
        inferLXPlatform(cfg.name)?.let { extra["lxPlatform"] = it }
        item.optString("hash").takeIf { it.isNotBlank() }?.let { extra["hash"] = it }
        item.optString("songmid").takeIf { it.isNotBlank() }?.let { extra["strMediaMid"] = it }
        return MusicTrack(
            id = "mf:${cfg.id}:$sid",
            title = title,
            artist = artist,
            album = album,
            coverURL = cover,
            duration = maxOf(15.0, durSec),
            sourceId = MusicSourceKind.PLUGIN.id,
            sourceTrackId = sid,
            streamURL = directUrl,
            qualityLabel = cfg.name,
            entitlementName = MusicEntitlement.FULL.name,
            extraMeta = extra,
        )
    }

    private fun httpsUrl(raw: String): String {
        val t = raw.trim()
        if (t.startsWith("//")) return "https:$t"
        if (t.startsWith("http://")) return "https://" + t.removePrefix("http://")
        return t
    }

    private fun handleHost(name: String, argsJson: String, counter: IntArray): String {
        return try {
            val a = runCatching { JSONObject(argsJson) }.getOrDefault(JSONObject())
            when (name) {
                "b64.enc" -> {
                    val bytes = decodeText(a.optString("text"), a.optString("enc", "utf8"))
                    JSONObject.quote(Base64.encodeToString(bytes, Base64.NO_WRAP))
                }
                "b64.dec" -> {
                    val bytes = Base64.decode(a.optString("b64"), Base64.DEFAULT)
                    JSONObject.quote(encodeBytes(bytes, a.optString("enc", "utf8")))
                }
                "crypto.hash" -> {
                    val alg = when (a.optString("alg").lowercase(Locale.ROOT)) {
                        "md5" -> "MD5"
                        "sha1" -> "SHA-1"
                        "sha256" -> "SHA-256"
                        "sha512" -> "SHA-512"
                        else -> error("不支持的哈希算法")
                    }
                    val input = decodeText(a.optString("data"), a.optString("inEnc", "base64"))
                    val out = MessageDigest.getInstance(alg).digest(input)
                    JSONObject.quote(Base64.encodeToString(out, Base64.NO_WRAP))
                }
                "crypto.hmac" -> {
                    val alg = when (a.optString("alg").lowercase(Locale.ROOT)) {
                        "md5" -> "HmacMD5"
                        "sha1" -> "HmacSHA1"
                        "sha256" -> "HmacSHA256"
                        "sha512" -> "HmacSHA512"
                        else -> error("不支持的 HMAC 算法")
                    }
                    val input = decodeText(a.optString("data"), a.optString("inEnc", "base64"))
                    val key = decodeText(a.optString("key"), a.optString("keyEnc", "base64"))
                    val mac = Mac.getInstance(alg)
                    mac.init(SecretKeySpec(key, alg))
                    JSONObject.quote(Base64.encodeToString(mac.doFinal(input), Base64.NO_WRAP))
                }
                "crypto.randomBytes" -> {
                    val size = a.optInt("size", 16).coerceIn(1, 4096)
                    val buf = ByteArray(size)
                    SecureRandom().nextBytes(buf)
                    JSONObject.quote(Base64.encodeToString(buf, Base64.NO_WRAP))
                }
                "crypto.aes" -> {
                    val enc = a.optString("op", "encrypt") != "decrypt"
                    val rawMode = a.optString("mode", "cbc").lowercase(Locale.ROOT)
                    val pad = if (a.optBoolean("padding", true)) "PKCS5Padding" else "NoPadding"
                    val xform = when {
                        "ecb" in rawMode -> "AES/ECB/$pad"
                        "ctr" in rawMode -> "AES/CTR/NoPadding"
                        else -> "AES/CBC/$pad"
                    }
                    val data = Base64.decode(a.optString("data"), Base64.DEFAULT)
                    val key = Base64.decode(a.optString("key"), Base64.DEFAULT)
                    val ivStr = a.optString("iv")
                    val cipher = Cipher.getInstance(xform)
                    val spec = SecretKeySpec(key, "AES")
                    if ("ecb" in rawMode) cipher.init(if (enc) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE, spec)
                    else cipher.init(if (enc) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE, spec, IvParameterSpec(Base64.decode(ivStr, Base64.DEFAULT)))
                    JSONObject.quote(Base64.encodeToString(cipher.doFinal(data), Base64.NO_WRAP))
                }
                "http" -> {
                    counter[0]++
                    if (counter[0] > 24) JSONObject().put("error", "单次调用网络请求次数超限").toString()
                    else performHttp(a).toString()
                }
                else -> "__ERR__不支持的 MusicFree 宿主能力: $name"
            }
        } catch (e: Throwable) {
            "__ERR__${e.message ?: e.toString()}"
        }
    }

    private fun decodeText(text: String, enc: String): ByteArray = when (enc.lowercase(Locale.ROOT)) {
        "hex" -> text.chunked(2).mapNotNull { it.toIntOrNull(16)?.toByte() }.toByteArray()
        "base64" -> Base64.decode(text, Base64.DEFAULT)
        "latin1", "binary" -> text.toByteArray(Charsets.ISO_8859_1)
        else -> text.toByteArray(Charsets.UTF_8)
    }

    private fun encodeBytes(bytes: ByteArray, enc: String): String = when (enc.lowercase(Locale.ROOT)) {
        "hex" -> bytes.joinToString("") { "%02x".format(it) }
        "base64" -> Base64.encodeToString(bytes, Base64.NO_WRAP)
        "latin1", "binary" -> String(bytes, Charsets.ISO_8859_1)
        else -> String(bytes, Charsets.UTF_8)
    }

    private fun performHttp(a: JSONObject): JSONObject {
        val url = a.optString("url").trim()
        val uri = runCatching { URI(url) }.getOrNull()
        val scheme = uri?.scheme?.lowercase(Locale.ROOT).orEmpty()
        if (scheme != "http" && scheme != "https") return JSONObject().put("error", "无效请求地址")
        if (LXMusicRuntime.isBlockedHost(uri?.host.orEmpty())) return JSONObject().put("error", "禁止访问本机或内网地址")

        val method = a.optString("method", "GET").uppercase(Locale.ROOT)
        val builder = Request.Builder().url(url)
        var hasUA = false
        var hasCT = false
        a.optJSONObject("headers")?.let { hdrs ->
            val keys = hdrs.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                if (hdrs.isNull(k)) continue
                val v = hdrs.optString(k)
                if (k.equals("User-Agent", true)) hasUA = true
                if (k.equals("Content-Type", true)) hasCT = true
                builder.header(k, v)
            }
        }
        if (!hasUA) builder.header("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36")

        val reqBody = when {
            !a.isNull("body") -> {
                val raw = a.opt("body")
                val str = if (raw is String) raw else raw.toString()
                val ct = if (hasCT) null else (if (raw is JSONObject || raw is JSONArray) "application/json; charset=utf-8" else "text/plain; charset=utf-8")
                str.toRequestBody(ct?.toMediaTypeOrNull())
            }
            method in setOf("POST", "PUT", "PATCH") -> ByteArray(0).toRequestBody(null)
            else -> null
        }
        builder.method(method, reqBody)

        val timeoutMs = a.optLong("timeout", 12000L).coerceIn(3000L, 20000L)
        val client = if (timeoutMs == 15000L) httpClient else httpClient.newBuilder()
            .connectTimeout(timeoutMs.coerceAtMost(10000L), TimeUnit.MILLISECONDS)
            .readTimeout(timeoutMs, TimeUnit.MILLISECONDS)
            .callTimeout(timeoutMs + 2000L, TimeUnit.MILLISECONDS)
            .build()

        return try {
            client.newCall(builder.build()).execute().use { resp ->
                if (LXMusicRuntime.isBlockedHost(resp.request.url.host)) {
                    return JSONObject().put("error", "重定向到受限地址")
                }
                val headersObj = JSONObject()
                resp.headers.names().forEach { name -> headersObj.put(name.lowercase(Locale.ROOT), resp.headers[name] ?: "") }
                JSONObject()
                    .put("status", resp.code)
                    .put("statusText", resp.message)
                    .put("headers", headersObj)
                    .put("body", resp.body?.string().orEmpty())
            }
        } catch (e: Throwable) {
            JSONObject().put("error", e.message ?: "网络请求失败")
        }
    }

    private fun runJS(script: String, invokeExpr: String, timeoutSec: Long): Any? {
        val exec = Executors.newSingleThreadExecutor { r -> Thread(r, "musicfree-qjs").apply { isDaemon = true } }
        val fut = exec.submit(Callable<Any?> {
            synchronized(MusicFreeRuntime::class.java) {
                if (!qjsLoaded) { QuickJSLoader.init(); qjsLoaded = true }
            }
            val ctx = QuickJSContext.create()
            try {
                ctx.setMemoryLimit(64 * 1024 * 1024)
                ctx.setMaxStackSize(2 * 1024 * 1024)
                val counter = intArrayOf(0)
                ctx.globalObject.setProperty("__mfHost", JSCallFunction { args ->
                    handleHost(args.getOrNull(0)?.toString().orEmpty(), args.getOrNull(1)?.toString() ?: "{}", counter)
                })
                releaseIfObject(ctx.evaluate(PRELUDE_JS, "mf-prelude.js"))
                val wrapped = "(function(module, exports, require, __filename, __dirname) {\n$script\n})(globalThis.module, globalThis.exports, globalThis.require, 'plugin.js', '/');"
                releaseIfObject(ctx.evaluate(wrapped, "mf-plugin.js"))
                releaseIfObject(ctx.evaluate("globalThis.__mfRun(() => ($invokeExpr))", "mf-invoke.js"))
                val state = evalString(ctx, "globalThis.__mfState")
                val out = evalString(ctx, "globalThis.__mfOut")
                when (state) {
                    "ok" -> if (out.isBlank() || out == "null") null else JSONTokener(out).nextValue()
                    "err" -> error(out.ifBlank { "MusicFree 插件执行失败" })
                    else -> error("MusicFree 插件异步调用未完成")
                }
            } finally {
                runCatching { ctx.destroy() }
            }
        })
        return try {
            fut.get(timeoutSec, TimeUnit.SECONDS)
        } finally {
            fut.cancel(true)
            exec.shutdownNow()
        }
    }

    private fun releaseIfObject(v: Any?) {
        if (v is JSObject) runCatching { v.release() }
    }

    private fun evalString(ctx: QuickJSContext, code: String): String {
        val r = ctx.evaluate(code, "mf-read.js")
        return if (r is JSObject) { val s = r.toString(); runCatching { r.release() }; s } else r?.toString().orEmpty()
    }

    private const val PRELUDE_JS = """
(function(g) {
  function mfCall(name, args) {
    const raw = g.__mfHost(name, JSON.stringify(args || {}));
    if (typeof raw === 'string' && raw.startsWith('__ERR__')) throw new Error(raw.slice(7));
    return raw ? JSON.parse(raw) : null;
  }
  function bytesFromAny(obj) {
    if (obj instanceof Uint8Array) return obj;
    if (ArrayBuffer.isView(obj)) return new Uint8Array(obj.buffer, obj.byteOffset, obj.byteLength);
    if (obj instanceof ArrayBuffer) return new Uint8Array(obj);
    if (Array.isArray(obj)) return new Uint8Array(obj);
    return new Uint8Array(0);
  }
  function toBase64(data) {
    if (typeof data === 'string') return mfCall('b64.enc', { text: data, enc: 'utf8' });
    const u8 = bytesFromAny(data);
    let bin = '';
    for (let i = 0; i < u8.length; i++) bin += String.fromCharCode(u8[i]);
    return mfCall('b64.enc', { text: bin, enc: 'latin1' });
  }
  function fromBase64(b64) {
    const bin = mfCall('b64.dec', { b64: String(b64 || ''), enc: 'latin1' });
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i) & 0xff;
    out.toString = (fmt) => bufToString(out, fmt);
    return out;
  }
  function bufFrom(data, encoding) {
    if (data instanceof Uint8Array || Array.isArray(data)) {
      const c = new Uint8Array(data);
      c.toString = (fmt) => bufToString(c, fmt);
      return c;
    }
    const enc = String(encoding || 'utf8').toLowerCase();
    return fromBase64(mfCall('b64.enc', { text: String(data || ''), enc: enc === 'utf-8' ? 'utf8' : enc }));
  }
  function bufToString(buf, format) {
    const enc = String(format || 'utf8').toLowerCase();
    const b64 = toBase64(buf);
    if (enc === 'base64') return b64;
    return mfCall('b64.dec', { b64: b64, enc: enc === 'utf-8' ? 'utf8' : enc });
  }
  if (typeof g.window === 'undefined') g.window = g;
  if (typeof g.self === 'undefined') g.self = g;
  if (typeof g.global === 'undefined') g.global = g;
  if (typeof g.process === 'undefined') g.process = { env: {}, platform: 'android', nextTick: (fn) => Promise.resolve().then(fn) };
  if (typeof g.Buffer === 'undefined') {
    g.Buffer = {
      from: (d, e) => bufFrom(d, e),
      alloc: (n, fill) => { const u = new Uint8Array(Number(n) || 0); if (fill !== undefined) u.fill(Number(fill) || 0); u.toString = (f) => bufToString(u, f); return u; },
      byteLength: (d, e) => bufFrom(d, e).length,
      isBuffer: (x) => x instanceof Uint8Array,
      concat: (list) => {
        const total = list.reduce((a, b) => a + b.length, 0);
        const out = new Uint8Array(total);
        let off = 0;
        for (const b of list) { out.set(b, off); off += b.length; }
        out.toString = (f) => bufToString(out, f);
        return out;
      },
    };
  }
  if (typeof g.atob === 'undefined') g.atob = (s) => mfCall('b64.dec', { b64: String(s || ''), enc: 'latin1' });
  if (typeof g.btoa === 'undefined') g.btoa = (s) => mfCall('b64.enc', { text: String(s || ''), enc: 'latin1' });
  if (typeof g.console === 'undefined') g.console = { log() {}, warn() {}, error() {}, info() {}, debug() {} };
  if (typeof g.setTimeout === 'undefined') {
    let tid = 1; const live = new Set();
    g.setTimeout = (fn, ms) => { const id = tid++; if ((Number(ms) || 0) < 1000) { live.add(id); Promise.resolve().then(() => { if (live.delete(id) && typeof fn === 'function') fn(); }); } return id; };
    g.clearTimeout = (id) => { live.delete(id); };
    g.setInterval = () => tid++;
    g.clearInterval = () => {};
  }
  if (typeof g.URLSearchParams === 'undefined') {
    g.URLSearchParams = function URLSearchParams(init) {
      this._p = [];
      if (typeof init === 'string') {
        const s = init.startsWith('?') ? init.slice(1) : init;
        if (s) for (const part of s.split('&')) {
          const i = part.indexOf('=');
          const k = decodeURIComponent((i >= 0 ? part.slice(0, i) : part).replace(/\+/g, ' '));
          const v = decodeURIComponent((i >= 0 ? part.slice(i + 1) : '').replace(/\+/g, ' '));
          this._p.push([k, v]);
        }
      } else if (init && typeof init === 'object') {
        for (const k of Object.keys(init)) if (init[k] !== undefined && init[k] !== null) this._p.push([k, String(init[k])]);
      }
    };
    g.URLSearchParams.prototype.append = function(k, v) { this._p.push([String(k), String(v)]); };
    g.URLSearchParams.prototype.set = function(k, v) { this.delete(k); this._p.push([String(k), String(v)]); };
    g.URLSearchParams.prototype.get = function(k) { const f = this._p.find((x) => x[0] === String(k)); return f ? f[1] : null; };
    g.URLSearchParams.prototype.delete = function(k) { this._p = this._p.filter((x) => x[0] !== String(k)); };
    g.URLSearchParams.prototype.toString = function() { return this._p.map(([k, v]) => encodeURIComponent(k) + '=' + encodeURIComponent(v)).join('&'); };
  }
  if (typeof g.URL === 'undefined') {
    g.URL = function URL(input) {
      const str = String(input || '');
      const m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(str);
      this.href = str; this.protocol = m ? m[1] : 'https:'; this.host = m ? m[2] : '';
      const hp = this.host.split(':'); this.hostname = hp[0] || ''; this.port = hp[1] || '';
      this.origin = this.protocol + '//' + this.host;
      this.pathname = m && m[3] ? m[3] : '/'; this.search = m && m[4] ? m[4] : ''; this.hash = m && m[5] ? m[5] : '';
      this.searchParams = new g.URLSearchParams(this.search);
    };
    g.URL.prototype.toString = function() { const q = this.searchParams.toString(); return this.origin + this.pathname + (q ? '?' + q : '') + this.hash; };
  }

  const NAMED_ENT = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', mdash: '—', ndash: '–', hellip: '…', middot: '·', copy: '©', reg: '®', trade: '™', laquo: '«', raquo: '»', lsquo: '‘', rsquo: '’', ldquo: '“', rdquo: '”' };
  const heMod = {
    decode(s) {
      return String(s == null ? '' : s).replace(/&(?:#x([0-9a-fA-F]+)|#([0-9]+)|([a-zA-Z]+));/g, (m, hex, dec, name) => {
        if (hex) return String.fromCodePoint(parseInt(hex, 16));
        if (dec) return String.fromCodePoint(parseInt(dec, 10));
        return Object.prototype.hasOwnProperty.call(NAMED_ENT, name) ? NAMED_ENT[name] : m;
      });
    },
    encode(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); },
  };
  heMod.unescape = heMod.decode; heMod.escape = heMod.encode; heMod.default = heMod;

  const qsMod = {
    stringify(obj, opts) {
      const enc = !(opts && opts.encode === false);
      const e = (x) => enc ? encodeURIComponent(String(x)) : String(x);
      const parts = [];
      function walk(prefix, val) {
        if (val === undefined || val === null) return;
        if (Array.isArray(val)) { val.forEach((v) => walk(prefix, v)); }
        else if (typeof val === 'object') { for (const k of Object.keys(val)) walk(prefix ? prefix + '[' + k + ']' : k, val[k]); }
        else { parts.push(e(prefix) + '=' + e(val)); }
      }
      if (obj && typeof obj === 'object') for (const k of Object.keys(obj)) walk(k, obj[k]);
      return parts.join('&');
    },
    parse(str) {
      const out = {};
      const s = String(str || '').replace(/^\?/, '');
      if (!s) return out;
      for (const p of s.split('&')) {
        const i = p.indexOf('=');
        const k = decodeURIComponent((i >= 0 ? p.slice(0, i) : p).replace(/\+/g, ' '));
        const v = decodeURIComponent((i >= 0 ? p.slice(i + 1) : '').replace(/\+/g, ' '));
        out[k] = v;
      }
      return out;
    },
  };
  qsMod.default = qsMod;

  function makeDayjs(d) {
    const dt = d instanceof Date ? new Date(d.getTime())
      : (d && d._d instanceof Date ? new Date(d._d.getTime())
      : (typeof d === 'number' || typeof d === 'string' ? new Date(d) : new Date()));
    const pad = (n, w) => String(n).padStart(w || 2, '0');
    const obj = {
      _d: dt,
      valueOf: () => dt.getTime(),
      unix: () => Math.floor(dt.getTime() / 1000),
      year: () => dt.getFullYear(),
      month: () => dt.getMonth(),
      date: () => dt.getDate(),
      hour: () => dt.getHours(),
      minute: () => dt.getMinutes(),
      second: () => dt.getSeconds(),
      toISOString: () => dt.toISOString(),
      add(n, unit) {
        const u = String(unit || 'ms').toLowerCase().replace(/s$/, '');
        const mult = { millisecond: 1, ms: 1, second: 1000, minute: 60000, hour: 3600000, day: 86400000, week: 604800000 }[u] || 1;
        return makeDayjs(new Date(dt.getTime() + Number(n) * mult));
      },
      subtract(n, unit) { return obj.add(-Number(n), unit); },
      format(fmt) {
        const f = String(fmt || 'YYYY-MM-DDTHH:mm:ss');
        return f
          .replace(/YYYY/g, String(dt.getFullYear()))
          .replace(/YY/g, String(dt.getFullYear()).slice(-2))
          .replace(/MM/g, pad(dt.getMonth() + 1))
          .replace(/DD/g, pad(dt.getDate()))
          .replace(/HH/g, pad(dt.getHours()))
          .replace(/mm/g, pad(dt.getMinutes()))
          .replace(/ss/g, pad(dt.getSeconds()))
          .replace(/M/g, String(dt.getMonth() + 1))
          .replace(/D/g, String(dt.getDate()))
          .replace(/H/g, String(dt.getHours()));
      },
    };
    return obj;
  }
  function dayjsFn(d) { return makeDayjs(d); }
  dayjsFn.unix = (sec) => makeDayjs(new Date(Number(sec || 0) * 1000));
  dayjsFn.default = dayjsFn;

  function wrapBI(n) {
    const v = typeof n === 'bigint' ? n : BigInt(n);
    return {
      _v: v,
      add: (x) => wrapBI(v + toBI(x)), plus: (x) => wrapBI(v + toBI(x)),
      subtract: (x) => wrapBI(v - toBI(x)), minus: (x) => wrapBI(v - toBI(x)),
      multiply: (x) => wrapBI(v * toBI(x)), times: (x) => wrapBI(v * toBI(x)),
      divide: (x) => wrapBI(v / toBI(x)), over: (x) => wrapBI(v / toBI(x)),
      mod: (x) => wrapBI(v % toBI(x)), remainder: (x) => wrapBI(v % toBI(x)),
      pow: (x) => wrapBI(v ** toBI(x)),
      modPow(exp, mod) {
        let e = toBI(exp), m = toBI(mod), base = ((v % m) + m) % m, res = 1n;
        while (e > 0n) { if (e & 1n) res = (res * base) % m; e >>= 1n; base = (base * base) % m; }
        return wrapBI(res);
      },
      and: (x) => wrapBI(v & toBI(x)), or: (x) => wrapBI(v | toBI(x)), xor: (x) => wrapBI(v ^ toBI(x)),
      shiftLeft: (x) => wrapBI(v << toBI(x)), shiftRight: (x) => wrapBI(v >> toBI(x)),
      abs: () => wrapBI(v < 0n ? -v : v), negate: () => wrapBI(-v),
      isZero: () => v === 0n, isPositive: () => v >= 0n, isNegative: () => v < 0n,
      isOdd: () => (v & 1n) === 1n, isEven: () => (v & 1n) === 0n,
      compare: (x) => { const o = toBI(x); return v < o ? -1 : v > o ? 1 : 0; },
      equals: (x) => v === toBI(x), eq: (x) => v === toBI(x),
      notEquals: (x) => v !== toBI(x), neq: (x) => v !== toBI(x),
      greater: (x) => v > toBI(x), gt: (x) => v > toBI(x),
      greaterOrEquals: (x) => v >= toBI(x), geq: (x) => v >= toBI(x),
      lesser: (x) => v < toBI(x), lt: (x) => v < toBI(x),
      lesserOrEquals: (x) => v <= toBI(x), leq: (x) => v <= toBI(x),
      toJSNumber: () => Number(v), valueOf: () => Number(v),
      toString: (radix) => v.toString(radix || 10),
    };
  }
  function toBI(x, radix) {
    if (x && typeof x._v === 'bigint') return x._v;
    if (typeof x === 'bigint') return x;
    if (typeof x === 'string') {
      const s = x.trim();
      if (radix === 16) return BigInt('0x' + s.replace(/^0x/i, ''));
      if (radix && radix !== 10) { let acc = 0n, r = BigInt(radix); for (const ch of s) acc = acc * r + BigInt(parseInt(ch, radix)); return acc; }
      return BigInt(s || '0');
    }
    return BigInt(Math.trunc(Number(x) || 0));
  }
  function bigIntFn(v, radix) { return wrapBI(toBI(v, radix)); }
  bigIntFn.zero = wrapBI(0n); bigIntFn.one = wrapBI(1n); bigIntFn.default = bigIntFn;

  function makeWA(b64) {
    return {
      _b64: String(b64 || ''),
      toString(enc) {
        if (!enc) return mfCall('b64.dec', { b64: this._b64, enc: 'hex' });
        if (typeof enc === 'function') return enc(this);
        if (enc && typeof enc.stringify === 'function') return enc.stringify(this);
        return mfCall('b64.dec', { b64: this._b64, enc: 'hex' });
      },
    };
  }
  function waB64(input) {
    if (input && typeof input._b64 === 'string') return input._b64;
    if (input instanceof Uint8Array) return toBase64(input);
    return mfCall('b64.enc', { text: String(input == null ? '' : input), enc: 'utf8' });
  }
  const encUtf8 = { parse: (s) => makeWA(mfCall('b64.enc', { text: String(s || ''), enc: 'utf8' })), stringify: (w) => mfCall('b64.dec', { b64: waB64(w), enc: 'utf8' }) };
  const encBase64 = { parse: (s) => makeWA(String(s || '')), stringify: (w) => waB64(w) };
  const encHex = { parse: (s) => makeWA(mfCall('b64.enc', { text: String(s || ''), enc: 'hex' })), stringify: (w) => mfCall('b64.dec', { b64: waB64(w), enc: 'hex' }) };
  const encLatin1 = { parse: (s) => makeWA(mfCall('b64.enc', { text: String(s || ''), enc: 'latin1' })), stringify: (w) => mfCall('b64.dec', { b64: waB64(w), enc: 'latin1' }) };
  const CryptoJS = {
    enc: { Utf8: encUtf8, UTF8: encUtf8, Base64: encBase64, Hex: encHex, Latin1: encLatin1 },
    mode: { CBC: 'cbc', ECB: 'ecb', CTR: 'ctr', CFB: 'cbc', OFB: 'cbc' },
    pad: { Pkcs7: true, NoPadding: false, ZeroPadding: false },
    lib: { WordArray: { random: (n) => makeWA(mfCall('crypto.randomBytes', { size: Number(n) || 16 })), create: (arr) => makeWA(toBase64(arr || [])) } },
    MD5: (m) => makeWA(mfCall('crypto.hash', { alg: 'md5', data: waB64(m), inEnc: 'base64' })),
    SHA1: (m) => makeWA(mfCall('crypto.hash', { alg: 'sha1', data: waB64(m), inEnc: 'base64' })),
    SHA256: (m) => makeWA(mfCall('crypto.hash', { alg: 'sha256', data: waB64(m), inEnc: 'base64' })),
    SHA512: (m) => makeWA(mfCall('crypto.hash', { alg: 'sha512', data: waB64(m), inEnc: 'base64' })),
    HmacMD5: (m, k) => makeWA(mfCall('crypto.hmac', { alg: 'md5', data: waB64(m), inEnc: 'base64', key: waB64(k), keyEnc: 'base64' })),
    HmacSHA1: (m, k) => makeWA(mfCall('crypto.hmac', { alg: 'sha1', data: waB64(m), inEnc: 'base64', key: waB64(k), keyEnc: 'base64' })),
    HmacSHA256: (m, k) => makeWA(mfCall('crypto.hmac', { alg: 'sha256', data: waB64(m), inEnc: 'base64', key: waB64(k), keyEnc: 'base64' })),
    AES: {
      encrypt(msg, key, cfg) {
        cfg = cfg || {};
        const ct = mfCall('crypto.aes', {
          op: 'encrypt', mode: String(cfg.mode || 'cbc'),
          data: waB64(msg), key: waB64(key), iv: cfg.iv ? waB64(cfg.iv) : '',
          padding: cfg.padding !== false,
        });
        const wa = makeWA(ct);
        return { ciphertext: wa, toString: (fmt) => fmt ? wa.toString(fmt) : ct };
      },
      decrypt(cipher, key, cfg) {
        cfg = cfg || {};
        const ctB64 = typeof cipher === 'string' ? cipher : (cipher && cipher.ciphertext ? waB64(cipher.ciphertext) : waB64(cipher));
        const pt = mfCall('crypto.aes', {
          op: 'decrypt', mode: String(cfg.mode || 'cbc'),
          data: ctB64, key: waB64(key), iv: cfg.iv ? waB64(cfg.iv) : '',
          padding: cfg.padding !== false,
        });
        return makeWA(pt);
      },
    },
  };
  CryptoJS.default = CryptoJS;

  const VOID_TAGS = new Set(['area','base','br','col','embed','hr','img','input','link','meta','param','source','track','wbr']);
  function parseHTML(html) {
    const root = { tag: '#root', attrs: {}, children: [], parent: null, text: '' };
    const stack = [root];
    const re = /<!--[\s\S]*?-->|<\/([a-zA-Z0-9:-]+)\s*>|<([a-zA-Z0-9:-]+)((?:\s+[^<>'"=]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+))?)*)\s*(\/?)>|([^<]+)/g;
    let m;
    while ((m = re.exec(String(html || '')))) {
      const top = stack[stack.length - 1];
      if (m[1]) {
        const closeTag = m[1].toLowerCase();
        for (let i = stack.length - 1; i >= 1; i--) { if (stack[i].tag === closeTag) { stack.length = i; break; } }
      } else if (m[2]) {
        const tag = m[2].toLowerCase();
        const attrs = {};
        if (m[3]) {
          const are = /([^\s=/>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
          let am;
          while ((am = are.exec(m[3]))) attrs[am[1].toLowerCase()] = heMod.decode(am[2] ?? am[3] ?? am[4] ?? '');
        }
        const node = { tag, attrs, children: [], parent: top, text: null };
        top.children.push(node);
        if (!m[4] && !VOID_TAGS.has(tag)) stack.push(node);
      } else if (m[5]) {
        top.children.push({ tag: '#text', attrs: {}, children: [], parent: top, text: heMod.decode(m[5]) });
      }
    }
    return root;
  }
  function nodeText(n) { return !n ? '' : n.tag === '#text' ? (n.text || '') : n.children.map(nodeText).join(''); }
  function nodeHtml(n) {
    if (!n) return '';
    if (n.tag === '#text') return n.text || '';
    return n.children.map((c) => {
      if (c.tag === '#text') return c.text || '';
      const a = Object.keys(c.attrs).map((k) => ' ' + k + '="' + heMod.encode(c.attrs[k]) + '"').join('');
      return '<' + c.tag + a + '>' + nodeHtml(c) + '</' + c.tag + '>';
    }).join('');
  }
  function matchSimple(node, sel) {
    if (!node || node.tag === '#text' || node.tag === '#root') return false;
    let s = sel.trim();
    if (!s || s === '*') return true;
    const attrChecks = [];
    s = s.replace(/\[([^\]=~*^$|]+)(?:([*^$|]?=)["']?([^"'\]]*)["']?)?\]/g, (_, k, op, v) => { attrChecks.push([k.trim().toLowerCase(), op || '', v || '']); return ''; });
    for (const p of s.split(/(?=[.#])/).filter(Boolean)) {
      if (p[0] === '#') { if (node.attrs.id !== p.slice(1)) return false; }
      else if (p[0] === '.') { if (!(node.attrs.class || '').split(/\s+/).includes(p.slice(1))) return false; }
      else { if (node.tag !== p.toLowerCase()) return false; }
    }
    for (const [k, op, v] of attrChecks) {
      const av = node.attrs[k];
      if (av === undefined) return false;
      if (op === '=' && av !== v) return false;
      if (op === '*=' && !av.includes(v)) return false;
      if (op === '^=' && !av.startsWith(v)) return false;
      if (op === '$=' && !av.endsWith(v)) return false;
    }
    return true;
  }
  function queryNodes(roots, selector) {
    const out = [], seen = new Set();
    for (const group of String(selector || '').split(',')) {
      const tokens = group.trim().replace(/\s*>\s*/g, ' > ').split(/\s+/).filter(Boolean);
      if (!tokens.length) continue;
      let cur = roots.slice(), directOnly = false;
      for (const tok of tokens) {
        if (tok === '>') { directOnly = true; continue; }
        let pseudo = null;
        let baseTok = tok.replace(/:(first|last|eq\(\d+\))$/i, (_, ps) => { pseudo = ps.toLowerCase(); return ''; });
        const next = [];
        const addMatches = (node) => {
          for (const ch of node.children || []) {
            if (ch.tag !== '#text') { if (matchSimple(ch, baseTok)) next.push(ch); if (!directOnly) addMatches(ch); }
          }
        };
        for (const r of cur) addMatches(r);
        directOnly = false;
        if (pseudo === 'first') cur = next.slice(0, 1);
        else if (pseudo === 'last') cur = next.slice(-1);
        else if (pseudo && pseudo.startsWith('eq(')) { const idx = parseInt(pseudo.slice(3, -1), 10); cur = idx >= 0 && idx < next.length ? [next[idx]] : []; }
        else cur = next;
      }
      for (const n of cur) if (!seen.has(n)) { seen.add(n); out.push(n); }
    }
    return out;
  }
  function makeCheerio(nodes) {
    const list = Array.isArray(nodes) ? nodes : (nodes ? [nodes] : []);
    const wrap = {
      length: list.length,
      text: () => list.map(nodeText).join(''),
      html: () => list.length ? nodeHtml(list[0]) : '',
      attr: (k) => list.length ? list[0].attrs[String(k || '').toLowerCase()] : undefined,
      prop: (k) => list.length ? list[0].attrs[String(k || '').toLowerCase()] : undefined,
      data: (k) => list.length ? list[0].attrs['data-' + String(k || '').toLowerCase()] : undefined,
      find: (sel) => makeCheerio(queryNodes(list, sel)),
      children: (sel) => {
        const ch = [];
        for (const n of list) for (const c of (n.children || [])) if (c.tag !== '#text' && (!sel || matchSimple(c, sel))) ch.push(c);
        return makeCheerio(ch);
      },
      parent: () => makeCheerio(list.map((n) => n.parent).filter((p) => p && p.tag !== '#root')),
      eq: (i) => makeCheerio(i >= 0 && i < list.length ? [list[i]] : []),
      first: () => makeCheerio(list.length ? [list[0]] : []),
      last: () => makeCheerio(list.length ? [list[list.length - 1]] : []),
      slice: (a, b) => makeCheerio(list.slice(a, b)),
      each: (fn) => { for (let i = 0; i < list.length; i++) { if (fn.call(list[i], i, list[i]) === false) break; } return wrap; },
      map: (fn) => {
        const mapped = [];
        for (let i = 0; i < list.length; i++) { const v = fn.call(list[i], i, list[i]); if (v !== undefined && v !== null) mapped.push(v); }
        return { get: () => mapped, toArray: () => mapped, length: mapped.length };
      },
      get: (i) => i === undefined ? list.slice() : list[i],
      toArray: () => list.slice(),
      filter: (sel) => makeCheerio(typeof sel === 'function' ? list.filter((n, i) => sel.call(n, i, n)) : list.filter((n) => matchSimple(n, sel))),
    };
    for (let i = 0; i < list.length; i++) wrap[i] = list[i];
    return wrap;
  }
  const cheerioMod = {
    load(html) {
      const root = parseHTML(html);
      const $ = function(sel, ctx) {
        if (!sel) return makeCheerio([]);
        if (typeof sel === 'object') return makeCheerio(sel.children ? [sel] : []);
        const roots = ctx ? (typeof ctx === 'string' ? queryNodes([root], ctx) : (ctx.get ? ctx.get() : [ctx])) : [root];
        return makeCheerio(queryNodes(roots, sel));
      };
      $.root = () => makeCheerio([root]); $.html = () => nodeHtml(root); $.text = () => nodeText(root);
      return $;
    },
  };
  cheerioMod.default = cheerioMod;

  function createAxios(baseDefaults) {
    const defaults = Object.assign({ headers: { common: {} }, timeout: 12000 }, baseDefaults || {});
    function doReq(configOrUrl, maybeCfg) {
      const cfg = typeof configOrUrl === 'string' ? Object.assign({}, maybeCfg || {}, { url: configOrUrl }) : Object.assign({}, configOrUrl || {});
      const method = String(cfg.method || defaults.method || 'GET').toUpperCase();
      let url = String(cfg.url || '');
      const base = cfg.baseURL || defaults.baseURL || '';
      if (base && !/^https?:\/\//i.test(url)) url = base.replace(/\/+$/, '') + '/' + url.replace(/^\/+/, '');
      if (cfg.params && typeof cfg.params === 'object') {
        const q = qsMod.stringify(cfg.params);
        if (q) url += (url.includes('?') ? '&' : '?') + q;
      }
      const hdrs = Object.assign({}, (defaults.headers && defaults.headers.common) || {}, defaults.headers || {}, cfg.headers || {});
      delete hdrs.common; delete hdrs.get; delete hdrs.post;
      const resp = mfCall('http', { url, method, headers: hdrs, body: cfg.data !== undefined ? cfg.data : null, timeout: Number(cfg.timeout || defaults.timeout || 12000) });
      if (resp && resp.error) return Promise.reject(new Error(resp.error));
      let data = resp ? (resp.body || '') : '';
      if (String(cfg.responseType || '').toLowerCase() !== 'text') {
        const t = typeof data === 'string' ? data.trim() : '';
        if (t && (t[0] === '{' || t[0] === '[')) { try { data = JSON.parse(t); } catch (_) {} }
      }
      const status = resp ? (resp.status || 0) : 0;
      const out = { status, statusText: (resp && resp.statusText) || '', headers: (resp && resp.headers) || {}, data, config: cfg };
      const ok = typeof cfg.validateStatus === 'function' ? cfg.validateStatus(status) : (status >= 200 && status < 400);
      if (!ok) { const e = new Error('Request failed with status code ' + status); e.response = out; return Promise.reject(e); }
      return Promise.resolve(out);
    }
    doReq.request = (c) => doReq(c);
    doReq.get = (u, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'GET' }));
    doReq.delete = (u, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'DELETE' }));
    doReq.head = (u, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'HEAD' }));
    doReq.post = (u, d, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'POST', data: d }));
    doReq.put = (u, d, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'PUT', data: d }));
    doReq.create = (d) => createAxios(d);
    doReq.defaults = defaults;
    doReq.default = doReq;
    return doReq;
  }
  const axiosMod = createAxios({});

  const MODULES = {
    axios: axiosMod, cheerio: cheerioMod,
    'crypto-js': CryptoJS, 'crypto-js/md5': CryptoJS.MD5, 'crypto-js/sha1': CryptoJS.SHA1,
    'crypto-js/sha256': CryptoJS.SHA256, 'crypto-js/hmac-sha256': CryptoJS.HmacSHA256,
    'crypto-js/aes': CryptoJS.AES, 'crypto-js/enc-utf8': CryptoJS.enc.Utf8,
    'crypto-js/enc-base64': CryptoJS.enc.Base64, 'crypto-js/enc-hex': CryptoJS.enc.Hex,
    dayjs: dayjsFn, he: heMod, qs: qsMod, 'big-integer': bigIntFn,
    buffer: { Buffer: g.Buffer, default: { Buffer: g.Buffer } },
    querystring: { stringify: qsMod.stringify, parse: qsMod.parse, encode: qsMod.stringify, decode: qsMod.parse },
    url: { URL: g.URL, URLSearchParams: g.URLSearchParams, parse: (u) => new g.URL(u) },
  };
  g.require = function(name) {
    const key = String(name || '').trim();
    if (Object.prototype.hasOwnProperty.call(MODULES, key)) return MODULES[key];
    const clean = key.replace(/^node:/, '');
    if (Object.prototype.hasOwnProperty.call(MODULES, clean)) return MODULES[clean];
    throw new Error('MusicFree 沙箱暂不支持模块: ' + key);
  };
  g.env = { getUserVariables: () => ({}), os: 'android', appVersion: '1.6' };
  g.module = { exports: {} };
  g.exports = g.module.exports;

  g.__mfResolvePlugin = () => {
    const ex = g.module && g.module.exports ? g.module.exports : {};
    return (ex && ex.__esModule && ex.default) ? ex.default : ex;
  };
  g.__mfProbe = () => {
    const p = g.__mfResolvePlugin();
    if (!p || typeof p !== 'object') return null;
    const caps = [];
    if (typeof p.search === 'function') caps.push('search');
    if (typeof p.getTopLists === 'function' && typeof p.getTopListDetail === 'function') caps.push('topLists');
    if (typeof p.getRecommendSheetsByTag === 'function') caps.push('recommendSheets');
    if (typeof p.getMediaSource === 'function') caps.push('mediaSource');
    if (typeof p.getLyric === 'function') caps.push('lyric');
    return {
      platform: String(p.platform || ''), version: String(p.version || ''),
      author: String(p.author || ''), srcUrl: p.srcUrl ? String(p.srcUrl) : '',
      capabilities: caps,
      supportedSearchType: Array.isArray(p.supportedSearchType) ? p.supportedSearchType.map(String) : ['music'],
    };
  };
  g.__mfSearch = async (query, page) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.search !== 'function') return { data: [] };
    const r = await p.search(query, page || 1, 'music');
    if (Array.isArray(r)) return { data: r };
    return { data: Array.isArray(r && r.data) ? r.data : [] };
  };
  g.__mfCharts = async (maxBoards) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getTopLists !== 'function' || typeof p.getTopListDetail !== 'function') return [];
    const groups = await p.getTopLists();
    const flat = [];
    for (const grp of (Array.isArray(groups) ? groups : [])) {
      if (grp && Array.isArray(grp.data)) { for (const item of grp.data) flat.push(item); }
      else if (grp && (grp.id || grp.title)) flat.push(grp);
    }
    const out = [];
    for (const board of flat.slice(0, maxBoards || 4)) {
      try {
        const det = await p.getTopListDetail(board, 1);
        const tracks = Array.isArray(det && det.musicList) ? det.musicList
          : (Array.isArray(det && det.data) ? det.data : (Array.isArray(det) ? det : []));
        if (tracks.length) out.push({ board: (det && det.topListItem) || board, tracks: tracks.slice(0, 30) });
      } catch (_) {}
    }
    return out;
  };
  g.__mfRecommendSheets = async (limit) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getRecommendSheetsByTag !== 'function') return [];
    let tag = { id: '', title: '默认' };
    if (typeof p.getRecommendSheetTags === 'function') {
      try {
        const tags = await p.getRecommendSheetTags();
        if (tags && Array.isArray(tags.pinned) && tags.pinned[0]) tag = tags.pinned[0];
        else if (tags && Array.isArray(tags.data) && tags.data[0] && Array.isArray(tags.data[0].data) && tags.data[0].data[0]) tag = tags.data[0].data[0];
      } catch (_) {}
    }
    const r = await p.getRecommendSheetsByTag(tag, 1);
    const list = Array.isArray(r && r.data) ? r.data : (Array.isArray(r) ? r : []);
    return list.slice(0, limit || 10);
  };
  g.__mfSheetInfo = async (sheetPayload) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getMusicSheetInfo !== 'function') return [];
    let sheetObj = { id: sheetPayload };
    try { const parsed = JSON.parse(sheetPayload); if (parsed && typeof parsed === 'object') sheetObj = parsed; } catch (_) {}
    const r = await p.getMusicSheetInfo(sheetObj, 1);
    return Array.isArray(r && r.musicList) ? r.musicList : (Array.isArray(r && r.data) ? r.data : []);
  };
  g.__mfMediaSource = async (musicItem, qualities) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getMediaSource !== 'function') return null;
    for (const q of (qualities || ['high', 'standard', 'low'])) {
      try {
        const r = await p.getMediaSource(musicItem, q);
        const u = r && typeof r.url === 'string' ? r.url.trim() : '';
        if (u.startsWith('http://') || u.startsWith('https://')) {
          return { url: u, headers: (r && r.headers) || {}, userAgent: (r && r.userAgent) || '', quality: q };
        }
      } catch (_) {}
    }
    return null;
  };
  g.__mfLyric = async (musicItem) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getLyric !== 'function') return null;
    return await p.getLyric(musicItem);
  };
  g.__mfRun = (fn) => {
    g.__mfState = 'pending';
    g.__mfOut = '';
    Promise.resolve().then(fn).then(
      (v) => { g.__mfState = 'ok'; g.__mfOut = JSON.stringify(v === undefined ? null : v); },
      (e) => { g.__mfState = 'err'; g.__mfOut = String(e && e.message ? e.message : e); }
    );
  };
})(globalThis);
"""
}
