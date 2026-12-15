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
import app.iduanju.music.MusicProviderHub.NetEasePhoneLoginResult
import app.iduanju.music.MusicProviderHub.NetEaseQRPoll
import app.iduanju.music.MusicProviderHub.NetEaseQRSession
import app.iduanju.music.MusicProviderHub.NetEaseSMSResult
import app.iduanju.music.MusicProviderHub.PersonalFMResult
import app.iduanju.music.MusicProviderHub.RecPlCacheEntry
import app.iduanju.music.MusicProviderHub.RecommendPlaylistsResult
import app.iduanju.music.MusicProviderHub.ResolvedAudio

internal fun MusicProviderHub.ensureNetEaseAnonCookie(): String? {
    val now = System.currentTimeMillis()
    cachedNetEaseAnonCookie?.takeIf { now - it.second < 12 * 3600_000L }?.let { return it.first }
    val devId = stableDeviceId
    val xorKey = "3go8&$8*3*3h0k(2)2".toByteArray(Charsets.UTF_8)
    val devBytes = devId.toByteArray(Charsets.UTF_8)
    val xored = ByteArray(devBytes.size) { i -> (devBytes[i].toInt() xor xorKey[i % xorKey.size].toInt()).toByte() }
    val md5B64 = android.util.Base64.encodeToString(MessageDigest.getInstance("MD5").digest(xored), android.util.Base64.NO_WRAP)
    val encId = android.util.Base64.encodeToString("$devId $md5B64".toByteArray(Charsets.UTF_8), android.util.Base64.NO_WRAP)
    val res = postNetEaseEAPI("/api/register/anonimous", JSONObject().apply { put("username", encId) }) ?: return null
    if (res.first.optInt("code", 0) != 200) return null
    val merged = res.second.mapNotNull { it.substringBefore(';').trim().takeIf { p -> p.contains('=') } }.joinToString("; ")
    if (merged.isBlank()) return null
    cachedNetEaseAnonCookie = merged to now
    return merged
}

internal fun MusicProviderHub.resolveNetEaseStream(
    songId: String,
    cookie: String?,
    preferredQuality: MusicAudioQuality = MusicAudioQuality.HIRES,
): ResolvedAudio? {
    val tiers = when (preferredQuality) {
        MusicAudioQuality.HIRES -> listOf("hires" to "flac", "lossless" to "flac", "exhigh" to "mp3", "standard" to "mp3")
        MusicAudioQuality.LOSSLESS -> listOf("lossless" to "flac", "exhigh" to "mp3", "standard" to "mp3")
        MusicAudioQuality.EXHIGH -> listOf("exhigh" to "mp3", "standard" to "mp3")
        MusicAudioQuality.STANDARD -> listOf("standard" to "mp3")
    }
    if (!cookie.isNullOrBlank()) {
        var trialCandidate: ResolvedAudio? = null
        for ((lvl, enc) in tiers) {
            val res = fetchNetEaseEnhance(songId, lvl, enc, cookie)
            if (res != null) {
                if (res.entitlement == MusicEntitlement.FULL) return res
                if (trialCandidate == null) trialCandidate = res
            }
        }
        if (trialCandidate != null) return trialCandidate
    }
    val anon = ensureNetEaseAnonCookie()
    val guestLevel = if (preferredQuality == MusicAudioQuality.STANDARD) "standard" else "exhigh"
    val freeEnhance = fetchNetEaseEnhance(songId, guestLevel, "mp3", anon)
    if (freeEnhance != null && freeEnhance.entitlement == MusicEntitlement.FULL) return freeEnhance
    resolveNetEaseOuter(songId)?.let { return it }
    return freeEnhance
}

internal fun MusicProviderHub.fetchNetEaseEnhance(songId: String, level: String, encodeType: String, cookie: String?): ResolvedAudio? {
    val eapiRes = postNetEaseEAPI(
        "/api/song/enhance/player/url/v1",
        JSONObject().apply {
            put("ids", "[$songId]")
            put("level", level)
            put("encodeType", encodeType)
        },
        extraCookie = cookie.orEmpty(),
    )?.first
    val firstEapi = eapiRes?.optJSONArray("data")?.optJSONObject(0)
    val eapiUrl = secureHttps(firstEapi?.optString("url").orEmpty())
    if (eapiUrl.isNotBlank() && firstEapi != null) {
        val br = (firstEapi.optInt("br", 0) / 1000).coerceAtLeast(0)
        val actualLevel = firstEapi.optString("level", level).lowercase(Locale.ROOT)
        val typeStr = firstEapi.optString("type", "mp3").uppercase(Locale.ROOT)
        val trialObj = firstEapi.optJSONObject("freeTrialInfo")
        val isTrial = trialObj != null
        val trialSec = if (trialObj != null) {
            val diff = kotlin.math.round(trialObj.optDouble("end", 30.0) - trialObj.optDouble("start", 0.0)).toInt()
            if (diff in 5..90) diff else 30
        } else 30
        val brText = if (br > 0) "${br}k" else "128k"
        val q = when {
            isTrial -> "$typeStr $brText · ${trialSec}s试听"
            actualLevel == "hires" || actualLevel == "jymaster" || br >= 1200 -> if (br > 0) "Hi-Res FLAC · ${br}k" else "Hi-Res 母带"
            actualLevel == "lossless" || typeStr == "FLAC" || br >= 700 -> if (br > 0) "FLAC 无损 · ${br}k" else "FLAC 无损"
            br >= 300 -> "$typeStr ${br}k"
            else -> "$typeStr $brText"
        }
        return ResolvedAudio(
            url = eapiUrl,
            headers = emptyMap(),
            actualSource = MusicSourceKind.NETEASE,
            qualityLabel = q,
            entitlement = if (isTrial) MusicEntitlement.PREVIEW else MusicEntitlement.FULL,
            isCached = false,
        )
    }
    val url = "https://music.163.com/api/song/enhance/player/url/v1?ids=%5B$songId%5D&level=$level&encodeType=$encodeType"
    val hdrs = buildMap {
        put("Referer", "https://music.163.com/")
        put("User-Agent", UA)
        if (!cookie.isNullOrBlank()) put("Cookie", cookie)
    }
    val json = getJson(url, hdrs) ?: return null
    val first = json.optJSONArray("data")?.optJSONObject(0) ?: return null
    val streamUrl = secureHttps(first.optString("url").orEmpty())
    if (streamUrl.isBlank()) return null
    val br = first.optInt("br", 0)
    val isTrial = first.optJSONObject("freeTrialInfo") != null
    val q = when {
        isTrial -> "30秒试听"
        br >= 700_000 -> "FLAC 无损"
        br >= 300_000 -> "HQ 320k"
        else -> "128k"
    }
    return ResolvedAudio(
        url = streamUrl,
        headers = emptyMap(),
        actualSource = MusicSourceKind.NETEASE,
        qualityLabel = q,
        entitlement = if (isTrial) MusicEntitlement.PREVIEW else MusicEntitlement.FULL,
        isCached = false,
    )
}

internal fun MusicProviderHub.resolveNetEaseOuter(songId: String): ResolvedAudio? {
    val outer = "https://music.163.com/song/media/outer/url?id=$songId.mp3"
    val req = Request.Builder().url(outer)
        .header("Referer", "https://music.163.com/")
        .header("User-Agent", UA)
        .build()
    return runCatching {
        noRedirectClient.newCall(req).execute().use { resp ->
            val loc = resp.header("Location").orEmpty()
            if (resp.code in 300..399 && loc.isNotBlank() && !loc.contains("/404")) {
                ResolvedAudio(
                    url = secureHttps(loc),
                    headers = emptyMap(),
                    actualSource = MusicSourceKind.NETEASE,
                    qualityLabel = "MP3 直连",
                    entitlement = MusicEntitlement.FULL,
                    isCached = false,
                )
            } else null
        }
    }.getOrNull()
}


fun MusicProviderHub.normalizePhone(raw: String, countryCode: String = "86"): Pair<String, String> {
    val ct = countryCode.filter(Char::isDigit).ifEmpty { "86" }
    var digits = raw.filter(Char::isDigit)
    if (ct == "86" && digits.startsWith("86") && digits.length > 11) {
        digits = digits.drop(2)
    } else if (digits.startsWith(ct) && digits.length > ct.length + 7) {
        digits = digits.drop(ct.length)
    }
    return digits to ct
}

fun MusicProviderHub.eapiEncrypt(apiPath: String, payload: JSONObject): String {
    val text = payload.toString()
    val digest = md5Hex("nobody${apiPath}use${text}md5forencrypt")
    val raw = "${apiPath}-36cd479b6b5-${text}-36cd479b6b5-${digest}"
    val cipher = Cipher.getInstance("AES/ECB/PKCS5Padding")
    cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec("e82ckenh8dichen8".toByteArray(Charsets.UTF_8), "AES"))
    return cipher.doFinal(raw.toByteArray(Charsets.UTF_8)).joinToString("") { "%02X".format(it) }
}


internal fun MusicProviderHub.randomHexUpper(length: Int): String {
    val hex = "0123456789ABCDEF"
    return buildString(length) {
        repeat(length) { append(hex[secureRandom.nextInt(hex.length)]) }
    }
}

internal fun MusicProviderHub.buildNetEaseEAPIHeaderMap(
    deviceId: String,
    musicU: String? = null,
    musicA: String? = null,
    csrf: String = "",
): LinkedHashMap<String, String> {
    val nowMs = System.currentTimeMillis()
    val m = linkedMapOf(
        "osver" to "Microsoft-Windows-10-Professional-build-19045-64bit",
        "deviceId" to deviceId,
        "appver" to NETEASE_PC_APPVER,
        "versioncode" to "140",
        "mobilename" to "",
        "buildver" to (nowMs / 1000L).toString(),
        "resolution" to "1920x1080",
        "__csrf" to csrf,
        "os" to "pc",
        "channel" to "netease",
        "requestId" to "${nowMs}_${String.format(Locale.US, "%04d", secureRandom.nextInt(10000))}",
    )
    if (!musicU.isNullOrBlank()) m["MUSIC_U"] = musicU
    if (!musicA.isNullOrBlank()) m["MUSIC_A"] = musicA
    return m
}

internal fun MusicProviderHub.postNetEaseEAPI(
    apiPath: String,
    payload: JSONObject,
    extraCookie: String = "",
    deviceId: String? = null,
    usePCDomain: Boolean = false,
): Pair<JSONObject, List<String>>? {
    val suffix = if (apiPath.startsWith("/api")) apiPath.removePrefix("/api") else apiPath
    val devId = deviceId ?: stableDeviceId.uppercase(Locale.ROOT)
    var musicU: String? = null
    var musicA: String? = null
    var csrf = ""
    for (seg in extraCookie.split(';')) {
        val t = seg.trim()
        when {
            t.startsWith("MUSIC_U=") -> musicU = t.removePrefix("MUSIC_U=")
            t.startsWith("MUSIC_A=") -> musicA = t.removePrefix("MUSIC_A=")
            t.startsWith("__csrf=") -> csrf = t.removePrefix("__csrf=")
        }
    }
    val hdrMap = buildNetEaseEAPIHeaderMap(devId, musicU, musicA, csrf)
    val hdrObj = JSONObject().apply { hdrMap.forEach { (k, v) -> put(k, v) } }
    payload.put("header", hdrObj)
    payload.put("e_r", false)
    val paramsHex = eapiEncrypt(apiPath, payload)
    val baseCookie = hdrMap.entries.sortedBy { it.key }.joinToString("; ") { "${enc(it.key)}=${enc(it.value)}" }
    val host = if (usePCDomain) "https://interfacepc.music.163.com" else "https://interface.music.163.com"
    val req = Request.Builder()
        .url("$host/eapi$suffix")
        .post("params=$paramsHex".toRequestBody("application/x-www-form-urlencoded".toMediaType()))
        .header("User-Agent", NETEASE_PC_UA)
        .header("Referer", "https://music.163.com/")
        .header("Cookie", if (extraCookie.isBlank()) baseCookie else "$baseCookie; $extraCookie")
        .build()
    return runCatching {
        client.newCall(req).execute().use { resp ->
            val body = resp.body?.string().orEmpty()
            if (body.isBlank()) null else JSONObject(body) to resp.headers("Set-Cookie")
        }
    }.getOrNull()
}

suspend fun MusicProviderHub.sendNetEaseSMSCode(phone: String, countryCode: String = "86"): NetEaseSMSResult = withContext(Dispatchers.IO) {
    val (cleanPhone, ct) = normalizePhone(phone, countryCode)
    if (cleanPhone.length < 6) return@withContext NetEaseSMSResult.Failed("请输入有效的手机号")
    val res = postNetEaseEAPI(
        "/api/sms/captcha/sent",
        JSONObject().apply {
            put("cellphone", cleanPhone)
            put("ctcode", ct)
            put("secrete", "music_middleuser_pclogin")
        },
    ) ?: return@withContext NetEaseSMSResult.Failed("无法直连网易云短信接口，请检查网络或改用扫码 / 桌面网页登录")
    val json = res.first
    val code = json.optInt("code", 0)
    if (code == 200) NetEaseSMSResult.Sent
    else NetEaseSMSResult.Failed(
        json.optString("message").ifBlank { json.optString("msg") }.ifBlank { "发送失败（状态码 $code）" },
    )
}

internal fun MusicProviderHub.parseNetEaseLoginResponse(res: Pair<JSONObject, List<String>>): NetEasePhoneLoginResult {
    val (json, setCookies) = res
    val code = json.optInt("code", 0)
    if (code == 200) {
        val map = LinkedHashMap<String, String>()
        val metaKeys = setOf("path", "domain", "expires", "max-age", "httponly", "secure", "samesite")
        for (sc in setCookies) {
            val first = sc.substringBefore(';').trim()
            val idx = first.indexOf('=')
            if (idx > 0) {
                val k = first.substring(0, idx).trim()
                val v = first.substring(idx + 1).trim()
                if (k.isNotEmpty() && v.isNotEmpty()) map[k] = v
            }
        }
        val rawCookie = json.optString("cookie").orEmpty()
        if (rawCookie.isNotBlank()) {
            for (seg in rawCookie.split(';')) {
                val t = seg.trim()
                val idx = t.indexOf('=')
                if (idx > 0) {
                    val k = t.substring(0, idx).trim()
                    val v = t.substring(idx + 1).trim()
                    if (k.isNotEmpty() && v.isNotEmpty() && k.lowercase(Locale.ROOT) !in metaKeys && !map.containsKey(k)) {
                        map[k] = v
                    }
                }
            }
        }
        val merged = map.entries.joinToString("; ") { "${it.key}=${it.value}" }
        if (merged.isBlank()) {
            return NetEasePhoneLoginResult.RequiresWebOrQR("登录已通过但未返回 Cookie，请改用扫码或桌面网页登录")
        }
        val profile = json.optJSONObject("profile")
        val nick = profile?.optString("nickname")?.trim()?.takeIf { it.isNotEmpty() }
        val avatar = profile?.optString("avatarUrl")?.takeIf { it.isNotBlank() }?.let(::secureHttps)
        return NetEasePhoneLoginResult.Authorized(merged, nick, avatar)
    }
    val msg = json.optString("message").ifBlank { json.optString("msg") }
        .ifBlank { if (code == 502) "账号或密码错误" else if (code == 501) "账号不存在" else "登录失败（状态码 $code）" }
    if (code == -460 || code == -462 || code == 509 || code == 8821 || msg.contains("风险") || msg.contains("安全验证") || msg.contains("滑块") || msg.contains("升级")) {
        return NetEasePhoneLoginResult.RequiresWebOrQR("$msg，建议改用「扫码」或「桌面网页」完成验证")
    }
    return NetEasePhoneLoginResult.Failed(msg)
}

suspend fun MusicProviderHub.loginNetEaseByPhone(
    phone: String,
    countryCode: String = "86",
    captcha: String? = null,
    password: String? = null,
): NetEasePhoneLoginResult = withContext(Dispatchers.IO) {
    val (cleanPhone, ct) = normalizePhone(phone, countryCode)
    if (cleanPhone.length < 6) return@withContext NetEasePhoneLoginResult.Failed("请输入有效的手机号")
    val payload = JSONObject().apply {
        put("type", "1")
        put("https", "true")
        put("phone", cleanPhone)
        put("countrycode", ct)
        put("remember", "true")
        put("rememberLogin", "true")
        val cap = captcha?.trim().orEmpty()
        if (cap.isNotEmpty()) {
            put("captcha", cap)
        } else if (!password.isNullOrEmpty()) {
            put("password", md5Hex(password))
        } else {
            return@withContext NetEasePhoneLoginResult.Failed("请输入验证码或密码")
        }
    }
    val res = postNetEaseEAPI("/api/w/login/cellphone", payload)
        ?: return@withContext NetEasePhoneLoginResult.Failed("无法直连网易云登录接口，请检查网络后重试")
    parseNetEaseLoginResponse(res)
}

suspend fun MusicProviderHub.loginNetEaseByEmail(email: String, password: String): NetEasePhoneLoginResult = withContext(Dispatchers.IO) {
    val cleanEmail = email.trim()
    if (!cleanEmail.contains("@") || password.isEmpty()) {
        return@withContext NetEasePhoneLoginResult.Failed("请输入有效的邮箱和密码")
    }
    val payload = JSONObject().apply {
        put("type", "0")
        put("https", "true")
        put("username", cleanEmail)
        put("password", md5Hex(password))
        put("rememberLogin", "true")
    }
    val res = postNetEaseEAPI("/api/w/login", payload)
        ?: return@withContext NetEasePhoneLoginResult.Failed("无法直连网易云邮箱登录接口，请检查网络后重试")
    parseNetEaseLoginResponse(res)
}

suspend fun MusicProviderHub.createNetEaseQRSession(): NetEaseQRSession? = withContext(Dispatchers.IO) {
    val device = randomHexUpper(32)
    val anon = ensureNetEaseAnonCookie().orEmpty()
    val res = postNetEaseEAPI(
        apiPath = "/api/login/qrcode/unikey",
        payload = JSONObject().put("type", 3),
        extraCookie = anon,
        deviceId = device,
        usePCDomain = true,
    ) ?: return@withContext null
    val key = res.first.optString("unikey").takeIf { it.isNotBlank() } ?: return@withContext null
    val chainId = "v1_${device}_pc_login_${System.currentTimeMillis()}"
    val url = "https://music.163.com/login?codekey=${enc(key)}&chainId=${enc(chainId)}"
    NetEaseQRSession(key = key, url = url, deviceId = device)
}

suspend fun MusicProviderHub.createNetEaseQRKey(): String? = createNetEaseQRSession()?.key

suspend fun MusicProviderHub.pollNetEaseQR(session: NetEaseQRSession): NetEaseQRPoll = withContext(Dispatchers.IO) {
    val anon = ensureNetEaseAnonCookie().orEmpty()
    val res = postNetEaseEAPI(
        apiPath = "/api/login/qrcode/client/login",
        payload = JSONObject().apply {
            put("key", session.key)
            put("type", 3)
        },
        extraCookie = anon,
        deviceId = session.deviceId,
        usePCDomain = true,
    ) ?: return@withContext NetEaseQRPoll.Failed("网络波动，等待重试…")
    val (json, setCookies) = res
    val code = json.optInt("code", 0)
    when (code) {
        800 -> NetEaseQRPoll.Expired
        801 -> NetEaseQRPoll.Waiting
        802 -> NetEaseQRPoll.Scanned(json.optString("nickname").takeIf { it.isNotBlank() })
        803 -> {
            val map = LinkedHashMap<String, String>()
            val metaKeys = setOf("path", "domain", "expires", "max-age", "httponly", "secure", "samesite")
            for (sc in setCookies) {
                val p = sc.substringBefore(';').trim()
                val idx = p.indexOf('=')
                if (idx > 0) {
                    val k = p.substring(0, idx).trim()
                    val v = p.substring(idx + 1).trim()
                    if (k.isNotEmpty() && v.isNotEmpty()) map[k] = v
                }
            }
            val rawCk = json.optString("cookie").orEmpty()
            if (rawCk.isNotBlank()) {
                for (seg in rawCk.split(';')) {
                    val t = seg.trim()
                    val idx = t.indexOf('=')
                    if (idx > 0) {
                        val k = t.substring(0, idx).trim()
                        val v = t.substring(idx + 1).trim()
                        if (k.isNotEmpty() && v.isNotEmpty() && k.lowercase(Locale.ROOT) !in metaKeys && !map.containsKey(k)) {
                            map[k] = v
                        }
                    }
                }
            }
            val merged = map.entries.joinToString("; ") { "${it.key}=${it.value}" }
            if (merged.isNotBlank()) NetEaseQRPoll.Authorized(merged)
            else NetEaseQRPoll.Failed("登录成功但未返回 Cookie，请切换桌面网页登录")
        }
        else -> {
            val msg = json.optString("message").ifBlank { json.optString("msg") }
            if (code == 8821 || code == -462 || code == -460 || msg.contains("升级") || msg.contains("风险") || msg.contains("验证")) {
                val reason = if (msg.isBlank()) "$code" else "$code：$msg"
                NetEaseQRPoll.Refused("网易云拒绝了本次扫码（$reason），请切换「桌面网页」或「手机号」登录")
            } else {
                NetEaseQRPoll.Failed(msg.ifBlank { "等待扫码" })
            }
        }
    }
}

suspend fun MusicProviderHub.pollNetEaseQR(key: String): NetEaseQRPoll =
    pollNetEaseQR(NetEaseQRSession(key, "https://music.163.com/login?codekey=$key", stableDeviceId.uppercase(Locale.ROOT)))

suspend fun MusicProviderHub.fetchNetEaseAccount(cookie: String): Pair<String, String>? = withContext(Dispatchers.IO) {
    val json = getJson(
        "https://music.163.com/api/nuser/account/get",
        mapOf("Referer" to "https://music.163.com/", "Cookie" to cookie, "User-Agent" to DESKTOP_UA),
    ) ?: return@withContext null
    val profile = json.optJSONObject("profile") ?: return@withContext null
    val nick = profile.optString("nickname").takeIf { it.isNotBlank() } ?: return@withContext null
    val avatar = secureHttps(profile.optString("avatarUrl").orEmpty())
    nick to avatar
}

