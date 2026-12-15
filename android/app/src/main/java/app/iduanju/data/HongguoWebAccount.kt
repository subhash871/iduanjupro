package app.iduanju.data

import android.content.Context
import android.util.Log
import android.webkit.CookieManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

class HongguoWebAccount(ctx: Context) {

    data class Profile(val nickname: String, val avatarUrl: String)

    sealed class QRPollResult {
        data object Waiting : QRPollResult()
        data object Scanned : QRPollResult()
        data class Confirmed(val redirectUrl: String?) : QRPollResult()
        data object Expired : QRPollResult()
        data object Failed : QRPollResult()
    }

    companion object {
        const val WEB_ORIGIN = "https://hongguoduanju.com"
        const val WEB_AID = "8662"
        const val PC_USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

        private const val PREF_NAME = "idj"
        private const val PREF_PROFILE_KEY = "stv.hg.web.profile"
        private const val PREF_UPDATED_AT_KEY = "stv.hg.web.updatedAt"
        private const val PREF_LOGGED_OUT_AT_KEY = "stv.hg.web.loggedOutAt"
        private const val TAG = "IDJ-HGWeb"
        private const val SESSION_TAG_TTL_MS = 15 * 60_000L
        private const val REPORT_THROTTLE_MS = 30_000L
        private const val CLOUD_PULL_THROTTLE_MS = 120_000L

        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()
        private val TAG_RE_PLAIN = Regex(""""pcHistorySessionTag"\s*:\s*"([^"]+)"""")
        private val TAG_RE_ESCAPED = Regex("""\\"pcHistorySessionTag\\"\s*:\s*\\"([^\\"]+)\\"""")

        fun buildCheckQrUrl(checkUrl: String?, token: String?): String? {
            val raw = checkUrl?.trim().orEmpty()
            if (raw.startsWith("https://") && raw.contains("hongguoduanju.com")) {
                return raw
            }
            val tok = token?.trim().orEmpty()
            if (tok.isEmpty()) return null
            val encodedNext = java.net.URLEncoder.encode("$WEB_ORIGIN/", "UTF-8")
            val encodedTok = java.net.URLEncoder.encode(tok, "UTF-8")
            return "$WEB_ORIGIN/passport/web/check_qrconnect/?next=$encodedNext&token=$encodedTok" +
                "&passport_jssdk_version=2.4.13&passport_jssdk_type=normal&is_from_ttaccountsdk=1" +
                "&aid=513755&language=zh&account_sdk_source=web"
        }

        fun parseQrConnectResponse(body: String): QRPollResult {
            val root = runCatching { JSONObject(body) }.getOrNull() ?: return QRPollResult.Failed
            val d = root.optJSONObject("data") ?: return QRPollResult.Failed
            val rawStatus = d.opt("status")?.toString()?.trim()?.lowercase().orEmpty()
            val redirect = d.optString("redirect_url").trim().takeIf { it.isNotEmpty() }
            return when (rawStatus) {
                "confirmed", "3" -> QRPollResult.Confirmed(redirect)
                "scanned", "2" -> QRPollResult.Scanned
                "expired", "5", "refuse", "refused", "cancel", "cancelled", "4" -> QRPollResult.Expired
                "new", "1" -> QRPollResult.Waiting
                else -> if (d.optInt("error_code", 0) != 0) QRPollResult.Expired else QRPollResult.Failed
            }
        }
    }

    private val sp = ctx.applicationContext.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
    private val http = OkHttpClient.Builder().callTimeout(15, TimeUnit.SECONDS).build()
    private val noRedirectHttp = OkHttpClient.Builder()
        .callTimeout(15, TimeUnit.SECONDS)
        .followRedirects(false)
        .followSslRedirects(false)
        .build()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val sessionTags = ConcurrentHashMap<String, Pair<String, Long>>()
    private val lastReportedAt = ConcurrentHashMap<String, Long>()
    @Volatile private var lastCloudPullAt: Long = 0L

    var profile by mutableStateOf<Profile?>(null)
        private set

    var syncing by mutableStateOf(false)
        private set

    var lastSyncNote by mutableStateOf<String?>(null)
        private set

    val isLoggedIn: Boolean get() = profile != null

    init {
        runCatching {
            val raw = sp.getString(PREF_PROFILE_KEY, null)
            if (!raw.isNullOrBlank()) {
                val j = JSONObject(raw)
                val nickname = j.optString("nickname").trim()
                val avatarUrl = j.optString("avatarUrl").trim()
                if (nickname.isNotEmpty()) {
                    profile = Profile(nickname, avatarUrl)
                }
            }
        }
    }

    fun cookies(): String? = runCatching {
        CookieManager.getInstance().getCookie(WEB_ORIGIN)
    }.getOrNull()?.takeIf { it.isNotBlank() }

    private fun extractCookieValue(cookieHeader: String?, name: String): String? {
        if (cookieHeader.isNullOrBlank()) return null
        return cookieHeader.split(";")
            .map { it.trim() }
            .firstOrNull { it.startsWith("$name=") }
            ?.substringAfter("=")
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
    }

    /**
     * Native `check_qrconnect` poll that survives Android background WebView throttling / SDK "Network Error"
     * when the user switches to Hongguo App to scan a saved/screenshotted QR code. Writes all `Set-Cookie`
     * headers (and follows `redirect_url` hops if present) directly into `CookieManager`.
     */
    suspend fun pollQRConnectNative(
        checkUrl: String?,
        token: String?,
        csrfToken: String? = null,
        traceId: String? = null,
    ): QRPollResult = withContext(Dispatchers.IO) {
        val targetUrl = buildCheckQrUrl(checkUrl, token) ?: return@withContext QRPollResult.Failed
        val cm = CookieManager.getInstance()
        runCatching { cm.flush() }
        val cookie = cm.getCookie(targetUrl) ?: cm.getCookie(WEB_ORIGIN)
        val resolvedCsrf = csrfToken?.takeIf { it.isNotBlank() }
            ?: extractCookieValue(cookie, "passport_csrf_token")
            ?: extractCookieValue(cookie, "passport_csrf_token_default")

        val reqBuilder = Request.Builder()
            .url(targetUrl)
            .header("User-Agent", PC_USER_AGENT)
            .header("Referer", "$WEB_ORIGIN/")
            .header("Accept", "application/json, text/javascript")
            .get()
        if (!cookie.isNullOrBlank()) reqBuilder.header("Cookie", cookie)
        if (!resolvedCsrf.isNullOrBlank()) reqBuilder.header("x-tt-passport-csrf-token", resolvedCsrf)
        if (!traceId.isNullOrBlank()) reqBuilder.header("x-tt-passport-trace-id", traceId)

        try {
            val (result, cookiesUpdated) = noRedirectHttp.newCall(reqBuilder.build()).execute().use { resp ->
                val setCookies = resp.headers("Set-Cookie")
                setCookies.forEach { sc -> cm.setCookie(targetUrl, sc) }
                val body = resp.body?.string().orEmpty()
                parseQrConnectResponse(body) to setCookies.isNotEmpty()
            }
            var dirty = cookiesUpdated
            if (result is QRPollResult.Confirmed && !result.redirectUrl.isNullOrBlank()) {
                var currentUrl: String? = result.redirectUrl
                var hops = 0
                while (!currentUrl.isNullOrBlank() && hops < 6) {
                    hops++
                    val hopUrl = currentUrl
                    val hopCookie = cm.getCookie(hopUrl) ?: cm.getCookie(WEB_ORIGIN)
                    val hopReq = Request.Builder()
                        .url(hopUrl)
                        .header("User-Agent", PC_USER_AGENT)
                        .header("Referer", "$WEB_ORIGIN/")
                        .apply { if (!hopCookie.isNullOrBlank()) header("Cookie", hopCookie) }
                        .get()
                        .build()
                    val nextLoc = runCatching {
                        noRedirectHttp.newCall(hopReq).execute().use { hopResp ->
                            val hopSetCookies = hopResp.headers("Set-Cookie")
                            hopSetCookies.forEach { sc -> cm.setCookie(hopUrl, sc) }
                            if (hopSetCookies.isNotEmpty()) dirty = true
                            if (hopResp.code in 300..399) {
                                val loc = hopResp.header("Location")
                                if (!loc.isNullOrBlank()) java.net.URI(hopUrl).resolve(loc).toString() else null
                            } else {
                                null
                            }
                        }
                    }.getOrNull()
                    currentUrl = nextLoc
                }
            }
            if (dirty) runCatching { cm.flush() }
            result
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "pollQRConnectNative failed", e)
            QRPollResult.Failed
        }
    }

    private suspend fun saveProfile(next: Profile?, stampLogin: Boolean = false) {
        if (next == null) {
            sp.edit().remove(PREF_PROFILE_KEY).apply()
        } else {
            val json = JSONObject()
                .put("nickname", next.nickname)
                .put("avatarUrl", next.avatarUrl)
                .toString()
            val ed = sp.edit().putString(PREF_PROFILE_KEY, json)
            if (stampLogin) {
                val prevOut = sp.getLong(PREF_LOGGED_OUT_AT_KEY, 0L)
                ed.putLong(PREF_UPDATED_AT_KEY, maxOf(System.currentTimeMillis(), prevOut + 1L))
            }
            ed.apply()
        }
        withContext(Dispatchers.Main + NonCancellable) {
            profile = next
        }
    }

    private fun authUpdatedAtMs(): Long {
        val v = sp.getLong(PREF_UPDATED_AT_KEY, 0L)
        return if (v > 0L) v else if (profile != null) 1L else 0L
    }

    private fun authLoggedOutAtMs(): Long = sp.getLong(PREF_LOGGED_OUT_AT_KEY, 0L)

    /** Exports Hongguo web login state + CookieManager session for cross-device WebDAV/.idjbackup sync. */
    fun exportPortableAuthJson(): JSONObject? {
        val upd = authUpdatedAtMs()
        val out = authLoggedOutAtMs()
        val prof = profile
        if (prof == null && out <= 0L) return null
        val cookieHeader = cookies()
        val cookiesArr = org.json.JSONArray()
        if (!cookieHeader.isNullOrBlank()) {
            cookieHeader.split(";").forEach { part ->
                val trimmed = part.trim()
                val eq = trimmed.indexOf('=')
                if (eq > 0) {
                    val name = trimmed.substring(0, eq).trim()
                    val value = trimmed.substring(eq + 1).trim()
                    if (name.isNotEmpty()) {
                        cookiesArr.put(
                            JSONObject()
                                .put("name", name)
                                .put("value", value)
                                .put("domain", ".hongguoduanju.com")
                                .put("path", "/")
                                .put("secure", true),
                        )
                    }
                }
            }
        }
        return JSONObject().apply {
            if (prof != null) {
                put("nickname", prof.nickname)
                put("avatarUrl", prof.avatarUrl)
            }
            if (!cookieHeader.isNullOrBlank()) put("cookieHeader", cookieHeader)
            if (cookiesArr.length() > 0) put("cookies", cookiesArr)
            put("updatedAtMs", upd)
            put("loggedOutAtMs", out)
        }
    }

    /** Applies cross-device Hongguo login/logout state using LWW timestamps and installs cookies into WebView CookieManager. */
    fun applyPortableAuthJson(incoming: JSONObject) {
        val locUpd = authUpdatedAtMs()
        val locOut = authLoggedOutAtMs()
        val incUpd = incoming.optLong("updatedAtMs", 0L)
        val incOut = incoming.optLong("loggedOutAtMs", 0L)

        val bestOut = maxOf(locOut, incOut)
        val bestUpd = maxOf(locUpd, incUpd)
        if (bestOut > bestUpd) {
            sp.edit().putLong(PREF_LOGGED_OUT_AT_KEY, bestOut).apply()
            if (isLoggedIn) logout(stampLogout = false)
            return
        }

        val nick = incoming.optString("nickname").trim()
        val avatar = incoming.optString("avatarUrl").trim()
        val cookiesArr = incoming.optJSONArray("cookies")
        val cookieHeader = incoming.optString("cookieHeader").trim()
        val hasIncCookies = (cookiesArr != null && cookiesArr.length() > 0) || cookieHeader.isNotEmpty()
        if (nick.isEmpty() || !hasIncCookies) return
        if (isLoggedIn && incUpd < locUpd) return

        runCatching {
            val cm = CookieManager.getInstance()
            cm.setAcceptCookie(true)
            val now = System.currentTimeMillis()
            if (cookiesArr != null && cookiesArr.length() > 0) {
                for (i in 0 until cookiesArr.length()) {
                    val c = cookiesArr.optJSONObject(i) ?: continue
                    val name = c.optString("name").trim()
                    val value = c.optString("value")
                    if (name.isEmpty()) continue
                    val exp = if (c.has("expiresMs") && !c.isNull("expiresMs")) c.optLong("expiresMs", 0L) else 0L
                    if (exp > 0L && exp <= now) continue
                    val dom = c.optString("domain", ".hongguoduanju.com").ifBlank { ".hongguoduanju.com" }
                    val path = c.optString("path", "/").ifBlank { "/" }
                    val secure = if (c.optBoolean("secure", true)) "; Secure" else ""
                    cm.setCookie(WEB_ORIGIN, "$name=$value; Domain=$dom; Path=$path$secure")
                    cm.setCookie(WEB_ORIGIN, "$name=$value; Path=$path$secure")
                }
            } else if (cookieHeader.isNotEmpty()) {
                cookieHeader.split(";").forEach { part ->
                    val trimmed = part.trim()
                    val eq = trimmed.indexOf('=')
                    if (eq > 0) {
                        val name = trimmed.substring(0, eq).trim()
                        val value = trimmed.substring(eq + 1).trim()
                        if (name.isNotEmpty()) {
                            cm.setCookie(WEB_ORIGIN, "$name=$value; Domain=.hongguoduanju.com; Path=/; Secure")
                            cm.setCookie(WEB_ORIGIN, "$name=$value; Path=/; Secure")
                        }
                    }
                }
            }
            cm.flush()
        }.onFailure {
            Log.w(TAG, "applyPortableAuthJson cookie install failed", it)
        }

        sessionTags.clear()
        val next = Profile(nick, avatar)
        val json = JSONObject().put("nickname", next.nickname).put("avatarUrl", next.avatarUrl).toString()
        sp.edit()
            .putString(PREF_PROFILE_KEY, json)
            .putLong(PREF_UPDATED_AT_KEY, maxOf(incUpd, 1L))
            .apply()
        profile = next
        lastSyncNote = "已同步红果账号登录态"
    }

    suspend fun refreshProfile(): Profile? = withContext(Dispatchers.IO) {
        withContext(Dispatchers.Main) { syncing = true }
        try {
            runCatching { CookieManager.getInstance().flush() }
            val cookie = cookies()
            if (cookie == null) {
                saveProfile(null)
                return@withContext null
            }

            val req = Request.Builder()
                .url("$WEB_ORIGIN/api/pc/profile?aid=$WEB_AID")
                .header("Cookie", cookie)
                .header("User-Agent", PC_USER_AGENT)
                .header("Referer", "$WEB_ORIGIN/")
                .header("Accept", "application/json")
                .header("X-Xs-From-Web", "1")
                .get()
                .build()

            http.newCall(req).execute().use { resp ->
                val body = resp.body?.string().orEmpty()
                if (resp.code == 200) {
                    val p = JSONObject(body).optJSONObject("profile")
                    if (p == null) {
                        saveProfile(null)
                        return@withContext null
                    }
                    val nickname = p.optString("nickname").ifBlank { p.optString("name") }.trim()
                    val avatarUrl = p.optString("avatarUrl").ifBlank { p.optString("avatar_url") }.trim()
                    if (nickname.isEmpty()) {
                        saveProfile(null)
                        return@withContext null
                    }
                    val next = Profile(nickname, avatarUrl)
                    saveProfile(next, stampLogin = true)
                    scope.launch { pullCloudHistory(force = false) }
                    return@withContext next
                }
            }
            profile
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "refreshProfile failed", e)
            profile
        } finally {
            withContext(Dispatchers.Main + NonCancellable) { syncing = false }
        }
    }

    fun logout(stampLogout: Boolean = true) {
        if (stampLogout) {
            val prevUpd = authUpdatedAtMs()
            sp.edit().putLong(PREF_LOGGED_OUT_AT_KEY, maxOf(System.currentTimeMillis(), prevUpd + 1L)).apply()
        }
        runCatching {
            val cm = CookieManager.getInstance()
            val raw = cm.getCookie(WEB_ORIGIN)
            if (!raw.isNullOrBlank()) {
                raw.split(";").forEach { pair ->
                    val name = pair.substringBefore("=").trim()
                    if (name.isNotEmpty()) {
                        cm.setCookie(WEB_ORIGIN, "$name=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/")
                        cm.setCookie(WEB_ORIGIN, "$name=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Domain=.hongguoduanju.com; Path=/")
                    }
                }
            }
            cm.flush()
        }.onFailure {
            Log.w(TAG, "logout cookie clear failed", it)
        }
        sessionTags.clear()
        lastReportedAt.clear()
        lastCloudPullAt = 0L
        profile = null
        lastSyncNote = null
        sp.edit().remove(PREF_PROFILE_KEY).apply()
    }

    private fun formatSyncReason(raw: String): String = when (raw.lowercase()) {
        "unauthenticated", "identity_mismatch", "http 401" -> "登录已失效，请重新扫码登录"
        "invalid_request", "http 400" -> "请求校验未通过，请重试"
        "session_invalid", "invalid_session", "http 403" -> "网页会话已过期，请稍后重试"
        "rate_limited", "http 429" -> "上报过于频繁，稍后自动重试"
        "upstream_failed", "unavailable" -> "红果服务端暂不可用，稍后自动重试"
        else -> raw
    }

    /** Pulls watch history from Hongguo cloud (`GET /api/pc/watch-history?aid=8662`) and merges into LibraryStore. */
    suspend fun pullCloudHistory(force: Boolean = false) = withContext(Dispatchers.IO) {
        if (!isLoggedIn) return@withContext
        val now = System.currentTimeMillis()
        if (!force && now - lastCloudPullAt < CLOUD_PULL_THROTTLE_MS) return@withContext
        lastCloudPullAt = now
        val cookie = cookies() ?: return@withContext
        val req = Request.Builder()
            .url("$WEB_ORIGIN/api/pc/watch-history?aid=$WEB_AID")
            .header("Cookie", cookie)
            .header("User-Agent", PC_USER_AGENT)
            .header("Referer", "$WEB_ORIGIN/")
            .header("Accept", "application/json")
            .header("X-Xs-From-Web", "1")
            .get()
            .build()
        val parsed = runCatching {
            http.newCall(req).execute().use { resp ->
                if (resp.code != 200) return@use emptyList<WatchProgress>()
                val body = resp.body?.string().orEmpty()
                parseCloudHistoryItems(body)
            }
        }.getOrDefault(emptyList())
        if (parsed.isNotEmpty()) {
            withContext(Dispatchers.Main + NonCancellable) {
                app.iduanju.IdjApp.instance.library.mergeCloudWatchHistory(parsed, restoreCleared = force)
            }
        }
    }

    internal fun parseCloudHistoryItems(raw: String): List<WatchProgress> {
        val root = runCatching { JSONObject(raw) }.getOrNull() ?: return emptyList()
        val dataObj = root.optJSONObject("data")
        val arr = root.optJSONArray("items")
            ?: root.optJSONArray("list")
            ?: root.optJSONArray("history")
            ?: dataObj?.optJSONArray("items")
            ?: dataObj?.optJSONArray("list")
            ?: dataObj?.optJSONArray("history")
            ?: return emptyList()
        val total = minOf(arr.length(), 200)
        val out = ArrayList<WatchProgress>()
        for (i in 0 until total) {
            val o = arr.optJSONObject(i) ?: continue
            val detail = o.optJSONObject("series_detail")
            val sid = listOf("seriesId", "series_id", "book_id", "bookId")
                .firstNotNullOfOrNull { o.optString(it).trim().takeIf { v -> v.isNotEmpty() } }
                ?: detail?.optString("series_id")?.trim()?.takeIf { it.isNotEmpty() }
                ?: continue
            if (!sid.all { it.isDigit() }) continue
            val title = listOf(
                detail?.optString("series_name"),
                detail?.optString("series_title"),
                o.optString("seriesTitle"),
                o.optString("series_name"),
                o.optString("book_name"),
                o.optString("title"),
            ).firstNotNullOfOrNull { it?.trim()?.takeIf { v -> v.isNotEmpty() } }.orEmpty()
            val cover = listOf(
                detail?.optString("series_cover"),
                detail?.optString("series_cover_url"),
                o.optString("seriesCover"),
                o.optString("series_cover"),
                o.optString("thumb_url"),
                o.optString("cover"),
            ).firstNotNullOfOrNull { it?.trim()?.takeIf { v -> v.isNotEmpty() } }.orEmpty().let { c ->
                when {
                    c.startsWith("//") -> "https:$c"
                    c.startsWith("http://", ignoreCase = true) -> "https://${c.substring(7)}"
                    else -> c
                }
            }
            val itemId = listOf("item_id", "vid")
                .firstNotNullOfOrNull { o.optString(it).trim().takeIf { v -> v.isNotEmpty() } }
                .orEmpty()
            val vidList = detail?.optJSONArray("vid_list")
            var epFromVidList = 0
            if (itemId.isNotEmpty() && vidList != null) {
                for (j in 0 until vidList.length()) {
                    if (vidList.optString(j).trim() == itemId) {
                        epFromVidList = j + 1
                        break
                    }
                }
            }
            val clamped = o.optBoolean("clamped_to_max_episode", false)
            val explicitEp = listOf("watched_episode", "episode", "vid_index", "episode_number", "ep")
                .firstNotNullOfOrNull { o.optString(it).toIntOrNull()?.takeIf { n -> n > 0 } } ?: 0
            val ep = maxOf(
                1,
                if (clamped) (if (explicitEp > 0) explicitEp else epFromVidList)
                else (if (epFromVidList > 0) epFromVidList else explicitEp),
            )
            val posRaw = listOf("positionMs", "current_play_position", "play_position", "progress_ms").firstNotNullOfOrNull { o.optString(it).toDoubleOrNull() } ?: 0.0
            val durRaw = listOf("durationMs", "current_total_time", "duration_ms", "duration").firstNotNullOfOrNull { o.optString(it).toDoubleOrNull() } ?: 0.0
            val updRaw = listOf("updatedAtMs", "read_timestamp_ms", "read_timestamp", "update_time_ms", "read_time").firstNotNullOfOrNull { o.optString(it).toLongOrNull() } ?: 0L
            val sec = if (posRaw > 1000.0) posRaw / 1000.0 else posRaw
            val dur = if (durRaw > 1000.0) durRaw / 1000.0 else durRaw
            val updatedAt = LibraryStore.cloudHistoryTimestampMs(updRaw, i, total)
            out += WatchProgress(sid, title, cover, (ep - 1).coerceAtLeast(0), ep, sec.coerceAtLeast(0.0), dur.coerceAtLeast(0.0), updatedAt)
        }
        return out
    }

    fun reportProgressAsync(
        seriesId: String,
        vid: String,
        episodeNumber: Int,
        positionMs: Long,
        accumulatedMs: Long,
        force: Boolean = false,
    ) {
        if (!isLoggedIn ||
            seriesId.isEmpty() || !seriesId.all { it.isDigit() } ||
            vid.isEmpty() || !vid.all { it.isDigit() } ||
            episodeNumber <= 0 || positionMs <= 0
        ) {
            return
        }

        val key = "$seriesId:$vid"
        val now = System.currentTimeMillis()
        if (!force && now - (lastReportedAt[key] ?: 0L) < REPORT_THROTTLE_MS) {
            return
        }
        lastReportedAt[key] = now

        scope.launch {
            try {
                val cookie = cookies() ?: return@launch
                val payload = JSONObject()
                    .put("book_id", seriesId)
                    .put("book_type", 2)
                    .put("is_delete", false)
                    .put("read_timestamp_ms", System.currentTimeMillis().toString())
                    .put("vid", vid)
                    .put("vid_index", episodeNumber.toString())
                    .put("current_play_position", positionMs.coerceAtLeast(1L).toString())
                    .put("player_accumulate_total_time", accumulatedMs.coerceAtLeast(1000L).toString())
                    .toString()

                var lastReason: String? = null
                for (attempt in 0..1) {
                    val sessionTag = fetchSessionTag(seriesId, vid, cookie, forceRefresh = attempt > 0)
                    if (sessionTag == null) {
                        Log.w(TAG, "reportProgressAsync: missing pcHistorySessionTag for $seriesId/$vid")
                        withContext(Dispatchers.Main + NonCancellable) { lastSyncNote = "未获取到网页同步会话，请尝试重新登录" }
                        return@launch
                    }

                    val req = Request.Builder()
                        .url("$WEB_ORIGIN/api/pc/watch-history?aid=$WEB_AID")
                        .header("Cookie", cookie)
                        .header("User-Agent", PC_USER_AGENT)
                        .header("Accept", "application/json")
                        .header("X-Xs-From-Web", "1")
                        .header("Origin", WEB_ORIGIN)
                        .header("Referer", "$WEB_ORIGIN/player/$seriesId/$vid")
                        .header("X-PC-History-Session", sessionTag)
                        .post(payload.toRequestBody(JSON_MEDIA_TYPE))
                        .build()

                    val succeeded = http.newCall(req).execute().use { resp ->
                        val respBody = resp.body?.string().orEmpty()
                        val json = runCatching { JSONObject(respBody) }.getOrNull()
                        val ok = json?.optBoolean("isSuccess") == true
                        Log.i(TAG, "watch-history attempt=$attempt HTTP ${resp.code} ok=$ok body=${respBody.take(160)}")
                        if (ok) {
                            withContext(Dispatchers.Main + NonCancellable) {
                                lastSyncNote = "已同步第 $episodeNumber 集到红果"
                            }
                            true
                        } else {
                            sessionTags.remove(key)
                            lastReason = json?.optString("reason")?.takeIf { it.isNotBlank() } ?: "HTTP ${resp.code}"
                            false
                        }
                    }
                    if (succeeded) return@launch
                }
                lastReason?.let { reason ->
                    withContext(Dispatchers.Main + NonCancellable) {
                        lastSyncNote = "同步未生效（${formatSyncReason(reason)}）"
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "reportProgressAsync failed", e)
            }
        }
    }

    private fun fetchSessionTag(seriesId: String, vid: String, cookie: String, forceRefresh: Boolean = false): String? {
        val key = "$seriesId:$vid"
        val now = System.currentTimeMillis()
        val cached = sessionTags[key]
        if (!forceRefresh && cached != null && now - cached.second < SESSION_TAG_TTL_MS) {
            return cached.first
        }

        for (pageUrl in listOf("$WEB_ORIGIN/player/$seriesId/$vid", "$WEB_ORIGIN/player/$seriesId")) {
            val req = Request.Builder()
                .url(pageUrl)
                .header("Cookie", cookie)
                .header("User-Agent", PC_USER_AGENT)
                .header("Referer", "$WEB_ORIGIN/")
                .get()
                .build()

            val tag = runCatching {
                http.newCall(req).execute().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    val html = resp.body?.string().orEmpty()
                    TAG_RE_PLAIN.find(html)?.groupValues?.getOrNull(1)
                        ?: TAG_RE_ESCAPED.find(html)?.groupValues?.getOrNull(1)
                }
            }.getOrNull()
            if (!tag.isNullOrBlank()) {
                sessionTags[key] = tag to System.currentTimeMillis()
                return tag
            }
        }
        return null
    }
}
