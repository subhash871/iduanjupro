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
import app.iduanju.music.MusicProviderHub.QQPhoneLoginResult
import app.iduanju.music.MusicProviderHub.QQQRKind
import app.iduanju.music.MusicProviderHub.QQQRPoll
import app.iduanju.music.MusicProviderHub.QQQRSession
import app.iduanju.music.MusicProviderHub.QQSMSResult
import app.iduanju.music.MusicProviderHub.RecPlCacheEntry
import app.iduanju.music.MusicProviderHub.RecommendPlaylistsResult
import app.iduanju.music.MusicProviderHub.ResolvedAudio

fun MusicProviderHub.qqHash33(s: String, seed: Int = 0): Int {
    var h = seed.toLong() and 0x7fffffffL
    for (ch in s) {
        h = ((h shl 5) + h + ch.code.toLong()) and 0x7fffffffL
    }
    return h.toInt()
}

fun MusicProviderHub.qqZZCSign(payload: String): String {
    val digest = MessageDigest.getInstance("SHA-1").digest(payload.toByteArray(Charsets.UTF_8))
    val hex = digest.joinToString("") { "%02X".format(it) }
    val p1Idx = intArrayOf(23, 14, 6, 36, 16, 7, 19)
    val p2Idx = intArrayOf(16, 1, 32, 12, 19, 27, 8, 5)
    val scramble = intArrayOf(89, 39, 179, 150, 218, 82, 58, 252, 177, 52, 186, 123, 120, 64, 242, 133, 143, 161, 121, 179)
    val p1 = buildString { for (i in p1Idx) append(hex[i]) }
    val p2 = buildString { for (i in p2Idx) append(hex[i]) }
    val xored = ByteArray(20) { i -> (scramble[i] xor (digest[i].toInt() and 0xFF)).toByte() }
    val b64 = android.util.Base64.encodeToString(xored, android.util.Base64.NO_WRAP)
        .replace("/", "")
        .replace("+", "")
        .replace("=", "")
    return "zzc$p1$b64$p2".lowercase(Locale.ROOT)
}

internal fun MusicProviderHub.parseQQCookie(cookie: String): Triple<String, String, Int> {
    val map = LinkedHashMap<String, String>()
    for (seg in cookie.split(';')) {
        val t = seg.trim()
        val idx = t.indexOf('=')
        if (idx > 0) {
            val k = t.substring(0, idx).trim()
            val v = t.substring(idx + 1).trim()
            if (k.isNotEmpty() && v.isNotEmpty()) map[k] = v
        }
    }
    val uin = (map["qqmusic_uin"] ?: map["musicid"] ?: map["uin"].orEmpty()).filter(Char::isDigit)
    val key = map["musickey"] ?: map["qm_keyst"] ?: map["qqmusic_key"].orEmpty()
    val lt = map["tmeLoginType"]?.toIntOrNull()
        ?: when {
            key.startsWith("W_X") -> 1
            key.isNotEmpty() -> 2
            else -> 0
        }
    return Triple(uin, key, lt)
}


internal fun MusicProviderHub.ensureQQQimei(): String {
    val now = System.currentTimeMillis()
    cachedQimei36?.takeIf { now - it.second < 86400_000L }?.let { return it.first }
    val q36 = runCatching {
        val spki = android.util.Base64.decode(QQ_QIMEI_PUB_B64, android.util.Base64.DEFAULT)
        val pub = KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(spki))
        val aid = stableDeviceId.take(16)
        val cryptKey = md5Hex(UUID.randomUUID().toString()).take(16)
        val nonce = md5Hex("${UUID.randomUUID()}-n").take(16)
        val oz = android.util.Base64.encodeToString(
            aesCbcCrypt(aid.toByteArray(), "lvcwmSYVr2Axv1gn".toByteArray(), "Zs0ntDqG2jyhKN0c".toByteArray(), true),
            android.util.Base64.NO_WRAP,
        )
        val oo = android.util.Base64.encodeToString(
            aesCbcCrypt("Pixel 8".toByteArray(), "lvcwmSYVr2Axv1gn".toByteArray(), "Zs0ntDqG2jyhKN0c".toByteArray(), true),
            android.util.Base64.NO_WRAP,
        )
        val reserved = JSONObject().apply {
            put("harmony", "0"); put("clone", "0"); put("containe", ""); put("oz", oz); put("oo", oo)
            put("kelong", "0"); put("ip", "192.168.1.25"); put("uptimes", "2026-11-28 04:00:00")
            put("multiUser", "0"); put("bod", "shiba"); put("brd", "Google"); put("dv", "shiba")
            put("firstLevel", "34"); put("manufact", "Google"); put("name", "shiba"); put("host", "abfarm")
            put("kernel", "Linux"); put("pre", "0"); put("av", "20.9.0.8"); put("ch", "")
        }.toString()
        val payload = JSONObject().apply {
            put("androidId", aid); put("platformId", 1); put("appKey", "0AND0HD6FE4HY80F")
            put("appVersion", "20.9.0.8"); put("beaconIdSrc", "k1:2026-11-01123456.123456789;k3:0000000000000000;")
            put("brand", "Google"); put("channelId", "10003505"); put("cid", ""); put("imei", "861234567890123")
            put("imsi", ""); put("mac", ""); put("model", "Pixel 8"); put("networkType", "wifi"); put("oaid", "")
            put("osVersion", "Android 14,level 34"); put("qimei", ""); put("qimei36", ""); put("sdkVersion", "1.2.13.6")
            put("targetSdkVersion", "30"); put("audit", ""); put("userId", "{}"); put("packageId", "com.tencent.qqmusic")
            put("deviceType", "Phone"); put("sdkName", ""); put("reserved", reserved)
        }.toString()
        val rsaCipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
        rsaCipher.init(Cipher.ENCRYPT_MODE, pub)
        val keyB64 = android.util.Base64.encodeToString(rsaCipher.doFinal(cryptKey.toByteArray()), android.util.Base64.NO_WRAP)
        val ckBytes = cryptKey.toByteArray()
        val paramsB64 = android.util.Base64.encodeToString(aesCbcCrypt(payload.toByteArray(), ckBytes, ckBytes, true), android.util.Base64.NO_WRAP)
        val ts = now / 1000L
        val extra = """{"appKey":"0AND0HD6FE4HY80F"}"""
        val reqSign = md5Hex("$keyB64$paramsB64${ts * 1000L}${nonce}ZdJqM15EeO2zWc08$extra")
        val hdrSign = md5Hex("qimei_qq_androidpzAuCmaFAaFaHrdakPjLIEqKrGnSOOvH$ts")
        val qBody = JSONObject().apply {
            put("app", 0); put("os", 1)
            put("qimeiParams", JSONObject().apply {
                put("key", keyB64); put("params", paramsB64); put("time", ts.toString())
                put("nonce", nonce); put("sign", reqSign); put("extra", extra)
            })
        }.toString()
        val req = Request.Builder()
            .url("https://api.tencentmusic.com/tme/trpc/proxy")
            .post(qBody.toRequestBody("application/json; charset=utf-8".toMediaType()))
            .header("method", "GetQimei")
            .header("service", "trpc.tme_datasvr.qimeiproxy.QimeiProxy")
            .header("appid", "qimei_qq_android")
            .header("sign", hdrSign)
            .header("user-agent", "QQMusic")
            .header("timestamp", ts.toString())
            .build()
        client.newCall(req).execute().use { resp ->
            val inner = JSONObject(resp.body?.string().orEmpty()).optString("data")
            JSONObject(inner).optJSONObject("data")?.optString("q36").orEmpty()
        }
    }.getOrDefault("")
    if (q36.isNotEmpty()) cachedQimei36 = q36 to now
    return q36
}

internal fun MusicProviderHub.postQQMusicCGI(
    module: String,
    method: String,
    param: JSONObject,
    commExtra: Map<String, String> = emptyMap(),
    cookie: String? = null,
): Pair<Int, JSONObject>? {
    val q36 = ensureQQQimei()
    val comm = JSONObject().apply {
        put("ct", "11")
        put("cv", "20090008")
        put("v", "20090008")
        put("chid", "10003505")
        put("tmeAppID", "qqmusic")
        put("OpenUDID", stableDeviceId)
        put("udid", stableDeviceId)
        put("os_ver", "14")
        put("phonetype", "Android")
        if (q36.isNotEmpty()) put("QIMEI36", q36)
        if (!cookie.isNullOrBlank()) {
            val (uin, key, lt) = parseQQCookie(cookie)
            if (uin.isNotEmpty()) put("qq", uin)
            if (key.isNotEmpty()) put("authst", key)
            if (lt > 0) put("tmeLoginType", lt.toString())
        }
        commExtra.forEach { (k, v) -> put(k, v) }
    }
    val body = JSONObject().apply {
        put("comm", comm)
        put("req_0", JSONObject().apply {
            put("module", module)
            put("method", method)
            put("param", param)
        })
    }.toString()
    val sig = qqZZCSign(body)
    val b = Request.Builder()
        .url("https://u.y.qq.com/cgi-bin/musics.fcg?sign=$sig")
        .post(body.toRequestBody("application/json; charset=utf-8".toMediaType()))
        .header("User-Agent", "QQMusic 20090008(android 14)")
        .header("Referer", "https://y.qq.com/")
    if (!cookie.isNullOrBlank()) b.header("Cookie", cookie)
    return runCatching {
        client.newCall(b.build()).execute().use { resp ->
            if (!resp.isSuccessful) return null
            val txt = resp.body?.string().orEmpty()
            if (txt.isBlank()) return null
            val req0 = JSONObject(txt).optJSONObject("req_0") ?: return null
            req0.optInt("code", -1) to (req0.optJSONObject("data") ?: JSONObject())
        }
    }.getOrNull()
}

internal fun MusicProviderHub.buildQQCookie(data: JSONObject, defaultLoginType: Int): String? {
    val strId = data.optString("str_musicid").trim().takeIf { it.isNotEmpty() && it != "0" }
    val numId = data.optLong("musicid", 0L).takeIf { it > 0L }?.toString()
    val musicid = strId ?: numId ?: return null
    val musickey = data.optString("musickey").trim().takeIf { it.isNotEmpty() } ?: return null
    val lt = data.optInt("loginType", 0).takeIf { it > 0 }
        ?: if (musickey.startsWith("W_X")) 1 else defaultLoginType
    val parts = mutableListOf(
        "uin=$musicid",
        "qqmusic_uin=$musicid",
        "qm_keyst=$musickey",
        "qqmusic_key=$musickey",
        "musickey=$musickey",
        "tmeLoginType=$lt",
    )
    data.optString("openid").takeIf { it.isNotBlank() }?.let { parts += "openid=$it" }
    data.optString("unionid").takeIf { it.isNotBlank() }?.let { parts += "unionid=$it" }
    data.optString("encryptUin").takeIf { it.isNotBlank() }?.let { parts += "euin=$it" }
    data.optString("refresh_key").takeIf { it.isNotBlank() }?.let { parts += "refresh_key=$it" }
    data.optString("refresh_token").takeIf { it.isNotBlank() }?.let { parts += "refresh_token=$it" }
    return parts.joinToString("; ")
}

internal fun MusicProviderHub.qqLoginErrorMessage(code: Int, data: JSONObject): String = when (code) {
    20271 -> "验证码错误，请核对后重试"
    20272, 20274 -> "该手机号尚未绑定 QQ 音乐账号，请先使用 QQ / 微信扫码登录"
    20277, 20278, 20450 -> "账号受限或已封禁"
    20279 -> "登录设备数量已达上限"
    104604, 100001 -> "操作过于频繁，请稍后再试"
    1000, 104400, 104401 -> "验证码已过期或参数无效，请重新获取"
    else -> data.optString("errTip").trim()
        .ifBlank { data.optString("errMsg").trim() }
        .ifBlank { "登录失败（状态码 $code）" }
}

suspend fun MusicProviderHub.sendQQSMSCode(phone: String, countryCode: String = "86"): QQSMSResult = withContext(Dispatchers.IO) {
    val (cleanPhone, ct) = normalizePhone(phone, countryCode)
    if (cleanPhone.length < 6) return@withContext QQSMSResult.Failed("请输入有效的手机号")
    val res = postQQMusicCGI(
        module = "music.login.LoginServer",
        method = "SendPhoneAuthCode",
        param = JSONObject().apply {
            put("tmeAppid", "qqmusic")
            put("areaCode", ct)
            put("phoneNo", cleanPhone)
        },
        commExtra = mapOf("tmeLoginMethod" to "3"),
    ) ?: return@withContext QQSMSResult.Failed("无法直连 QQ 音乐短信接口，请检查网络或改用扫码登录")
    when (res.first) {
        0 -> QQSMSResult.Sent
        20276 -> QQSMSResult.CaptchaRequired(res.second.optString("securityURL").trim().takeIf { it.isNotEmpty() })
        100001 -> QQSMSResult.Failed("发送过于频繁，请稍后再试")
        else -> QQSMSResult.Failed(qqLoginErrorMessage(res.first, res.second))
    }
}

suspend fun MusicProviderHub.loginQQByPhone(phone: String, countryCode: String = "86", authCode: String): QQPhoneLoginResult = withContext(Dispatchers.IO) {
    val (cleanPhone, _) = normalizePhone(phone, countryCode)
    val cleanCode = authCode.trim()
    if (cleanPhone.length < 6) return@withContext QQPhoneLoginResult.Failed("请输入有效的手机号")
    if (cleanCode.isEmpty()) return@withContext QQPhoneLoginResult.Failed("请输入短信验证码")
    val res = postQQMusicCGI(
        module = "music.login.LoginServer",
        method = "Login",
        param = JSONObject().apply {
            put("code", cleanCode)
            put("loginMode", 1)
            put("phoneNo", cleanPhone)
        },
        commExtra = mapOf("tmeLoginMethod" to "3", "tmeLoginType" to "0"),
    ) ?: return@withContext QQPhoneLoginResult.Failed("无法直连 QQ 音乐登录接口，请检查网络后重试")
    if (res.first != 0) return@withContext QQPhoneLoginResult.Failed(qqLoginErrorMessage(res.first, res.second))
    val cookie = buildQQCookie(res.second, 0)
        ?: return@withContext QQPhoneLoginResult.Failed("登录成功但未收到凭证，请改用 QQ / 微信扫码登录")
    val acc = fetchQQAccount(cookie)
    QQPhoneLoginResult.Authorized(cookie, acc?.first, acc?.second)
}

suspend fun MusicProviderHub.createQQQR(kind: QQQRKind): QQQRSession? = withContext(Dispatchers.IO) {
    when (kind) {
        QQQRKind.QQ -> {
            val t = Math.random().toString()
            val req = Request.Builder()
                .url("https://ssl.ptlogin2.qq.com/ptqrshow?appid=716027609&e=2&l=M&s=3&d=72&v=4&t=$t&daid=383&pt_3rd_aid=100497308")
                .header("User-Agent", DESKTOP_UA)
                .header("Referer", "https://xui.ptlogin2.qq.com/")
                .build()
            runCatching {
                client.newCall(req).execute().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    val bytes = resp.body?.bytes() ?: return@use null
                    val qrsig = resp.headers("Set-Cookie")
                        .map { it.substringBefore(';').trim() }
                        .firstOrNull { it.startsWith("qrsig=") }
                        ?.substringAfter("qrsig=")
                        ?.takeIf { it.isNotBlank() } ?: return@use null
                    QQQRSession(QQQRKind.QQ, qrsig, bytes)
                }
            }.getOrNull()
        }
        QQQRKind.WECHAT -> {
            val redirect = enc("https://y.qq.com/portal/wx_redirect.html?login_type=2&surl=https://y.qq.com/")
            val href = enc("https://y.qq.com/mediastyle/music_v17/src/css/popup_wechat.css#wechat_redirect")
            val pageReq = Request.Builder()
                .url("https://open.weixin.qq.com/connect/qrconnect?appid=wx48db31d50e334801&redirect_uri=$redirect&response_type=code&scope=snsapi_login&state=STATE&href=$href")
                .header("User-Agent", DESKTOP_UA)
                .build()
            runCatching {
                val uuid = client.newCall(pageReq).execute().use { resp ->
                    val html = resp.body?.string().orEmpty()
                    Regex("""uuid=([^"&']+)""").find(html)?.groupValues?.getOrNull(1)
                } ?: return@runCatching null
                val imgReq = Request.Builder()
                    .url("https://open.weixin.qq.com/connect/qrcode/$uuid")
                    .header("User-Agent", DESKTOP_UA)
                    .header("Referer", "https://open.weixin.qq.com/connect/qrconnect")
                    .build()
                client.newCall(imgReq).execute().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    val bytes = resp.body?.bytes() ?: return@use null
                    QQQRSession(QQQRKind.WECHAT, uuid, bytes)
                }
            }.getOrNull()
        }
    }
}

suspend fun MusicProviderHub.pollQQQR(session: QQQRSession): QQQRPoll = withContext(Dispatchers.IO) {
    when (session.kind) {
        QQQRKind.QQ -> {
            val token = qqHash33(session.identifier)
            val url = "https://ssl.ptlogin2.qq.com/ptqrlogin?u1=https%3A%2F%2Fgraph.qq.com%2Foauth2.0%2Flogin_jump&ptqrtoken=$token&ptredirect=0&h=1&t=1&g=1&from_ui=1&ptlang=2052&action=0-0-${System.currentTimeMillis()}&js_ver=20102616&js_type=1&pt_uistyle=40&aid=716027609&daid=383&pt_3rd_aid=100497308&has_onekey=1"
            val req = Request.Builder()
                .url(url)
                .header("User-Agent", DESKTOP_UA)
                .header("Referer", "https://xui.ptlogin2.qq.com/")
                .header("Cookie", "qrsig=${session.identifier}")
                .build()
            runCatching {
                client.newCall(req).execute().use { resp ->
                    val txt = resp.body?.string().orEmpty()
                    val args = Regex("""'((?:\\.|[^'])*)'""").findAll(txt).map { it.groupValues[1] }.toList()
                    val code = args.firstOrNull()?.toIntOrNull() ?: return@use QQQRPoll.Failed("二维码状态解析失败")
                    when (code) {
                        66 -> QQQRPoll.Waiting
                        67 -> QQQRPoll.Scanned
                        65 -> QQQRPoll.Expired
                        68 -> QQQRPoll.Refused
                        0 -> {
                            val jump = args.getOrNull(2).orEmpty()
                            val uin = Regex("""(?:\?|&)uin=([^&]+)""").find(jump)?.groupValues?.getOrNull(1)
                            val sigx = Regex("""(?:\?|&)ptsigx=([^&]+)""").find(jump)?.groupValues?.getOrNull(1)
                            if (uin.isNullOrBlank() || sigx.isNullOrBlank()) {
                                QQQRPoll.Failed("无法解析 QQ 授权票据")
                            } else {
                                authorizeQQQR(uin, sigx)
                            }
                        }
                        else -> QQQRPoll.Failed(args.getOrNull(4).orEmpty().ifBlank { "等待扫码…" })
                    }
                }
            }.getOrElse { QQQRPoll.Failed("网络波动，等待重试…") }
        }
        QQQRKind.WECHAT -> {
            val url = "https://lp.open.weixin.qq.com/connect/l/qrconnect?uuid=${enc(session.identifier)}&_=${System.currentTimeMillis()}"
            val req = Request.Builder()
                .url(url)
                .header("User-Agent", DESKTOP_UA)
                .header("Referer", "https://open.weixin.qq.com/")
                .build()
            runCatching {
                longPollClient.newCall(req).execute().use { resp ->
                    val txt = resp.body?.string().orEmpty()
                    val code = Regex("""wx_errcode=(\d+)""").find(txt)?.groupValues?.getOrNull(1)?.toIntOrNull()
                        ?: return@use QQQRPoll.Waiting
                    when (code) {
                        408 -> QQQRPoll.Waiting
                        404 -> QQQRPoll.Scanned
                        402 -> QQQRPoll.Expired
                        403 -> QQQRPoll.Refused
                        405 -> {
                            val wxCode = Regex("""wx_code='([^']+)'""").find(txt)?.groupValues?.getOrNull(1)
                            if (wxCode.isNullOrBlank()) QQQRPoll.Failed("未获取到微信授权 code")
                            else authorizeWeChatQR(wxCode)
                        }
                        else -> QQQRPoll.Waiting
                    }
                }
            }.getOrElse { QQQRPoll.Waiting }
        }
    }
}

internal suspend fun MusicProviderHub.authorizeQQQR(uin: String, sigx: String): QQQRPoll {
    val checkUrl = "https://ssl.ptlogin2.graph.qq.com/check_sig?uin=${enc(uin)}&pttype=1&service=ptqrlogin&nodirect=0&ptsigx=${enc(sigx)}&s_url=https%3A%2F%2Fgraph.qq.com%2Foauth2.0%2Flogin_jump&ptlang=2052&ptredirect=100&aid=716027609&daid=383&j_later=0&low_login_hour=0&regmaster=0&pt_login_type=3&pt_aid=0&pt_aaid=16&pt_light=0&pt_3rd_aid=100497308"
    val checkReq = Request.Builder()
        .url(checkUrl)
        .header("User-Agent", DESKTOP_UA)
        .header("Referer", "https://xui.ptlogin2.qq.com/")
        .build()
    val cookieMap = LinkedHashMap<String, String>()
    runCatching {
        noRedirectClient.newCall(checkReq).execute().use { resp ->
            for (sc in resp.headers("Set-Cookie")) {
                val p = sc.substringBefore(';').trim()
                val idx = p.indexOf('=')
                if (idx > 0) {
                    val k = p.substring(0, idx).trim()
                    val v = p.substring(idx + 1).trim()
                    if (k.isNotEmpty() && v.isNotEmpty()) cookieMap[k] = v
                }
            }
        }
    }
    val pSkey = cookieMap["p_skey"] ?: return QQQRPoll.Failed("获取 p_skey 失败，请重试或改用桌面网页登录")
    val cookieHeader = cookieMap.entries.joinToString("; ") { "${it.key}=${it.value}" }
    val form = listOf(
        "response_type" to "code",
        "client_id" to "100497308",
        "redirect_uri" to "https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https://y.qq.com/",
        "scope" to "get_user_info,get_app_friends",
        "state" to "state",
        "switch" to "",
        "from_ptlogin" to "1",
        "src" to "1",
        "update_auth" to "1",
        "openapi" to "1010_1030",
        "g_tk" to qqHash33(pSkey, 5381).toString(),
        "auth_time" to System.currentTimeMillis().toString(),
        "ui" to UUID.randomUUID().toString(),
    ).joinToString("&") { "${it.first}=${enc(it.second)}" }
    val authReq = Request.Builder()
        .url("https://graph.qq.com/oauth2.0/authorize")
        .post(form.toRequestBody("application/x-www-form-urlencoded".toMediaType()))
        .header("User-Agent", DESKTOP_UA)
        .header("Cookie", cookieHeader)
        .build()
    val code = runCatching {
        noRedirectClient.newCall(authReq).execute().use { resp ->
            val loc = resp.header("Location").orEmpty()
            Regex("""(?:\?|&)code=([^&]+)""").find(loc)?.groupValues?.getOrNull(1)
        }
    }.getOrNull() ?: return QQQRPoll.Failed("QQ 授权未返回 code，请重试或改用桌面网页登录")
    val res = postQQMusicCGI(
        module = "QQConnectLogin.LoginServer",
        method = "QQLogin",
        param = JSONObject().apply { put("code", code) },
        commExtra = mapOf("tmeLoginType" to "2"),
    ) ?: return QQQRPoll.Failed("换取 QQ 音乐凭证失败，请重试")
    if (res.first != 0) return QQQRPoll.Failed(qqLoginErrorMessage(res.first, res.second))
    val cookie = buildQQCookie(res.second, 2) ?: return QQQRPoll.Failed("未收到 QQ 音乐凭证")
    val acc = fetchQQAccount(cookie)
    return QQQRPoll.Authorized(cookie, acc?.first, acc?.second)
}

internal suspend fun MusicProviderHub.authorizeWeChatQR(code: String): QQQRPoll {
    val res = postQQMusicCGI(
        module = "music.login.LoginServer",
        method = "Login",
        param = JSONObject().apply {
            put("code", code)
            put("strAppid", "wx48db31d50e334801")
        },
        commExtra = mapOf("tmeLoginType" to "1"),
    ) ?: return QQQRPoll.Failed("换取微信登录凭证失败，请重试")
    if (res.first != 0) return QQQRPoll.Failed(qqLoginErrorMessage(res.first, res.second))
    val cookie = buildQQCookie(res.second, 1) ?: return QQQRPoll.Failed("未收到 QQ 音乐凭证")
    val acc = fetchQQAccount(cookie)
    return QQQRPoll.Authorized(cookie, acc?.first, acc?.second)
}

suspend fun MusicProviderHub.fetchQQAccount(cookie: String): Pair<String, String>? = withContext(Dispatchers.IO) {
    val (uin, _, _) = parseQQCookie(cookie)
    val res = postQQMusicCGI(
        module = "music.UserInfo.userInfoServer",
        method = "GetLoginUserInfo",
        param = JSONObject(),
        cookie = cookie,
    )
    if (res != null && res.first == 0) {
        val info = res.second.optJSONObject("userInfo") ?: res.second
        val nick = info.optString("nick").trim()
            .ifBlank { info.optString("nickname").trim() }
            .ifBlank { res.second.optString("nick").trim() }
        val head = info.optString("headurl").ifBlank { info.optString("headpic") }.ifBlank { res.second.optString("headurl") }
        if (nick.isNotEmpty()) return@withContext nick to secureHttps(head)
    }
    if (uin.isNotEmpty()) ("QQ音乐 $uin" to "") else null
}

internal fun MusicProviderHub.refreshQQCookie(cookie: String): String? {
    val map = LinkedHashMap<String, String>()
    for (seg in cookie.split(';')) {
        val t = seg.trim()
        val idx = t.indexOf('=')
        if (idx > 0) {
            val k = t.substring(0, idx).trim()
            val v = t.substring(idx + 1).trim()
            if (k.isNotEmpty() && v.isNotEmpty()) map[k] = v
        }
    }
    val (uin, musickey, lt) = parseQQCookie(cookie)
    val rk = map["refresh_key"].orEmpty()
    val rt = map["refresh_token"].orEmpty()
    if (uin.isEmpty() || musickey.isEmpty() || (rk.isEmpty() && rt.isEmpty())) return null
    val res = postQQMusicCGI(
        module = "music.login.LoginServer",
        method = "Login",
        param = JSONObject().apply {
            put("openid", map["openid"].orEmpty())
            put("refresh_token", rt)
            put("str_musicid", uin)
            put("musicid", uin.toLongOrNull() ?: 0L)
            put("musickey", musickey)
            put("unionid", map["unionid"].orEmpty())
            put("refresh_key", rk)
            put("loginMode", 2)
        },
        commExtra = mapOf("tmeLoginType" to lt.toString()),
        cookie = cookie,
    ) ?: return null
    if (res.first != 0) return null
    val refreshed = buildQQCookie(res.second, lt) ?: return null
    runCatching {
        val store = app.iduanju.IdjApp.instance.musicStore
        store.sourcePrefs.firstOrNull { it.kind == MusicSourceKind.QQ }?.let { pref ->
            store.setSourceAccount(pref.id, refreshed, pref.accountNickname, pref.accountAvatarURL)
        }
    }
    return refreshed
}

internal fun MusicProviderHub.resolveQQStream(
    songMid: String,
    cookie: String,
    allowRefresh: Boolean = true,
    preferredQuality: MusicAudioQuality = MusicAudioQuality.HIRES,
): ResolvedAudio? {
    val (uin, musickey, _) = parseQQCookie(cookie)
    if (uin.isEmpty() || musickey.isEmpty() || songMid.isBlank()) return null
    val specs = when (preferredQuality) {
        MusicAudioQuality.HIRES, MusicAudioQuality.LOSSLESS -> listOf(
            Triple("F000", ".flac", "FLAC 无损"),
            Triple("M800", ".mp3", "MP3 320k"),
            Triple("M500", ".mp3", "MP3 128k"),
            Triple("C400", ".m4a", "AAC 96k"),
        )
        MusicAudioQuality.EXHIGH -> listOf(
            Triple("M800", ".mp3", "MP3 320k"),
            Triple("M500", ".mp3", "MP3 128k"),
            Triple("C400", ".m4a", "AAC 96k"),
        )
        MusicAudioQuality.STANDARD -> listOf(
            Triple("M500", ".mp3", "MP3 128k"),
            Triple("C400", ".m4a", "AAC 96k"),
        )
    }
    for ((prefix, ext, label) in specs) {
        val filename = "$prefix$songMid$songMid$ext"
        val res = postQQMusicCGI(
            module = "music.vkey.GetVkey",
            method = "UrlGetVkey",
            param = JSONObject().apply {
                put("uin", uin)
                put("filename", JSONArray().put(filename))
                put("guid", stableDeviceId)
                put("songmid", JSONArray().put(songMid))
                put("songtype", JSONArray().put(0))
                put("ctx", 0)
            },
            cookie = cookie,
        ) ?: continue
        if (allowRefresh && res.first in setOf(1000, 104400, 104401)) {
            val refreshed = refreshQQCookie(cookie)
            return if (refreshed != null) resolveQQStream(songMid, refreshed, allowRefresh = false, preferredQuality = preferredQuality) else null
        }
        if (res.first != 0) continue
        val purl = res.second.optJSONArray("midurlinfo")?.optJSONObject(0)?.optString("purl").orEmpty()
        if (purl.isBlank()) continue
        val sipArr = res.second.optJSONArray("sip")
        var hostBase = "https://ws.stream.qqmusic.qq.com/"
        if (sipArr != null) {
            for (i in 0 until sipArr.length()) {
                val s = sipArr.optString(i).trim()
                if (s.isNotEmpty()) {
                    hostBase = secureHttps(s)
                    break
                }
            }
        }
        val fullUrl = if (purl.startsWith("http")) secureHttps(purl)
        else if (hostBase.endsWith("/")) "$hostBase$purl" else "$hostBase/$purl"
        return ResolvedAudio(
            url = fullUrl,
            headers = mapOf("Referer" to "https://y.qq.com/"),
            actualSource = MusicSourceKind.QQ,
            qualityLabel = label,
            entitlement = MusicEntitlement.FULL,
            isCached = false,
        )
    }
    return null
}

