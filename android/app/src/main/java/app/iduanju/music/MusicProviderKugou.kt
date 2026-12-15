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
import app.iduanju.music.MusicProviderHub.KugouQRKind
import app.iduanju.music.MusicProviderHub.KugouQRPoll
import app.iduanju.music.MusicProviderHub.KugouQRSession
import app.iduanju.music.MusicProviderHub.KugouWeChatQRSession
import app.iduanju.music.MusicProviderHub.NetEasePhoneLoginResult
import app.iduanju.music.MusicProviderHub.NetEaseSMSResult
import app.iduanju.music.MusicProviderHub.PersonalFMResult
import app.iduanju.music.MusicProviderHub.RecPlCacheEntry
import app.iduanju.music.MusicProviderHub.RecommendPlaylistsResult
import app.iduanju.music.MusicProviderHub.ResolvedAudio

internal fun MusicProviderHub.kugouSign(params: Map<String, String>, body: String = ""): String {
    val salt = "NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt"
    val joined = params.keys.sorted().joinToString("") { "$it=${params[it].orEmpty()}" }
    return md5Hex(salt + joined + body + salt).uppercase(Locale.ROOT)
}

internal fun MusicProviderHub.kugouQuery(params: Map<String, String>): String =
    params.keys.sorted().joinToString("&") { "$it=${enc(params[it].orEmpty())}" }

suspend fun MusicProviderHub.createKugouQR(): KugouQRSession? = withContext(Dispatchers.IO) {
    val mid = stableDeviceId
    val ts = System.currentTimeMillis().toString()
    val baseQR = "https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=1001&"
    val params = linkedMapOf(
        "appid" to "1001",
        "clienttime" to ts,
        "clientver" to "1000",
        "dfid" to "-",
        "mid" to mid,
        "plat" to "4",
        "qrcode_txt" to baseQR,
        "srcappid" to "2919",
        "type" to "1",
        "uuid" to mid,
    )
    params["signature"] = kugouSign(params)
    val json = getJson(
        "https://login-user.kugou.com/v2/qrcode?${kugouQuery(params)}",
        mapOf("Referer" to "https://www.kugou.com/", "User-Agent" to DESKTOP_UA),
    ) ?: return@withContext null
    val data = json.optJSONObject("data") ?: return@withContext null
    val key = data.optString("qrcode").takeIf { it.isNotBlank() } ?: return@withContext null
    val rawImg = data.optString("qrcode_img").takeIf { it.isNotBlank() }
    val b64 = rawImg?.substringAfter(',', rawImg)
    KugouQRSession(key = key, imageBase64 = b64, qrText = "${baseQR}qrcode=$key")
}

suspend fun MusicProviderHub.pollKugouQR(key: String): KugouQRPoll = withContext(Dispatchers.IO) {
    val mid = stableDeviceId
    val ts = System.currentTimeMillis().toString()
    val params = linkedMapOf(
        "appid" to "1001",
        "clienttime" to ts,
        "clientver" to "1000",
        "dfid" to "-",
        "mid" to mid,
        "plat" to "4",
        "qrcode" to key,
        "srcappid" to "2919",
        "uuid" to mid,
    )
    params["signature"] = kugouSign(params)
    val req = Request.Builder()
        .url("https://login-user.kugou.com/v2/get_userinfo_qrcode?${kugouQuery(params)}")
        .header("Referer", "https://www.kugou.com/")
        .header("User-Agent", DESKTOP_UA)
        .build()
    runCatching {
        client.newCall(req).execute().use { resp ->
            val body = resp.body?.string().orEmpty()
            val data = JSONObject(body).optJSONObject("data") ?: return@use KugouQRPoll.Failed("网络波动，等待重试…")
            when (data.optInt("status", -1)) {
                0 -> KugouQRPoll.Expired
                1 -> KugouQRPoll.Waiting
                2 -> KugouQRPoll.Scanned(data.optString("nickname").trim().takeIf { it.isNotEmpty() })
                4 -> {
                    val map = LinkedHashMap<String, String>()
                    val token = data.optString("token").trim()
                    val uid = data.opt("userid")?.toString()?.trim().orEmpty()
                    if (token.isNotEmpty()) {
                        map["t"] = token
                        map["token"] = token
                    }
                    if (uid.isNotEmpty()) map["KugooID"] = uid
                    for (sc in resp.headers("Set-Cookie")) {
                        val p = sc.substringBefore(';').trim()
                        val idx = p.indexOf('=')
                        if (idx > 0) {
                            val k = p.substring(0, idx).trim()
                            val v = p.substring(idx + 1).trim()
                            if (k.isNotEmpty() && v.isNotEmpty()) map[k] = v
                        }
                    }
                    val merged = map.entries.joinToString("; ") { "${it.key}=${it.value}" }
                    if (merged.isBlank()) return@use KugouQRPoll.Failed("未收到酷狗凭证，请改用桌面网页登录")
                    val nick = data.optString("nickname").trim().takeIf { it.isNotEmpty() }
                    val pic = data.optString("pic").takeIf { it.isNotBlank() }?.let(::secureHttps)
                    KugouQRPoll.Authorized(merged, nick, pic)
                }
                else -> KugouQRPoll.Failed("等待酷狗 App 扫码…")
            }
        }
    }.getOrElse { KugouQRPoll.Failed("网络波动，等待重试…") }
}

// ── Kugou Native Phone SMS, WeChat QR, Token Refresh & Direct /v5/url Playback ───────────────────

internal fun MusicProviderHub.kugouRawRsaEncryptHex(plain: ByteArray): String? = runCatching {
    val spki = android.util.Base64.decode(KUGOU_PUB_KEY_B64, android.util.Base64.DEFAULT)
    val pub = KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(spki)) as RSAPublicKey
    val keyLen = (pub.modulus.bitLength() + 7) / 8
    val padded = ByteArray(keyLen)
    System.arraycopy(plain, 0, padded, 0, minOf(plain.size, keyLen))
    val c = BigInteger(1, padded).modPow(pub.publicExponent, pub.modulus)
    c.toString(16).padStart(keyLen * 2, '0')
}.getOrNull()

internal fun MusicProviderHub.aesCbcCrypt(data: ByteArray, key: ByteArray, iv: ByteArray, encrypt: Boolean): ByteArray {
    val cipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
    cipher.init(if (encrypt) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), IvParameterSpec(iv))
    return cipher.doFinal(data)
}

internal fun MusicProviderHub.kugouAesEncrypt(obj: JSONObject, fixedKey: String? = null, fixedIv: String? = null): Pair<String, String> {
    val tempKey = fixedKey ?: md5Hex(UUID.randomUUID().toString()).take(16)
    val keyStr = if (fixedKey != null && fixedIv != null) fixedKey else md5Hex(tempKey).take(32)
    val ivStr = fixedIv ?: keyStr.takeLast(16)
    val ct = aesCbcCrypt(obj.toString().toByteArray(Charsets.UTF_8), keyStr.toByteArray(Charsets.UTF_8), ivStr.toByteArray(Charsets.UTF_8), true)
    return ct.joinToString("") { "%02x".format(it) } to tempKey
}

internal fun MusicProviderHub.kugouAesDecrypt(hex: String, tempKey: String): JSONObject? = runCatching {
    val keyStr = md5Hex(tempKey).take(32)
    val ivStr = keyStr.takeLast(16)
    val ct = ByteArray(hex.length / 2) { i -> hex.substring(i * 2, i * 2 + 2).toInt(16).toByte() }
    val plain = String(aesCbcCrypt(ct, keyStr.toByteArray(Charsets.UTF_8), ivStr.toByteArray(Charsets.UTF_8), false), Charsets.UTF_8)
    runCatching { JSONObject(plain) }.getOrElse { JSONObject().apply { put("token", plain) } }
}.getOrNull()

internal fun MusicProviderHub.kugouAndroidSign(params: Map<String, String>, body: String = ""): String {
    val joined = params.keys.sorted().joinToString("") { "$it=${params[it].orEmpty()}" }
    return md5Hex(KUGOU_ANDROID_SALT + joined + body + KUGOU_ANDROID_SALT)
}

internal fun MusicProviderHub.parseKugouCookie(cookie: String): List<String> {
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
    return listOf(
        map["token"] ?: map["t"].orEmpty(),
        map["userid"] ?: map["KugooID"] ?: "0",
        map["t1"].orEmpty(),
        map["dfid"] ?: "-",
    )
}

suspend fun MusicProviderHub.sendKugouSMSCode(phone: String, countryCode: String = "86"): NetEaseSMSResult = withContext(Dispatchers.IO) {
    val (cleanPhone, _) = normalizePhone(phone, countryCode)
    if (cleanPhone.length < 6) return@withContext NetEaseSMSResult.Failed("请输入有效的手机号")
    val ts = (System.currentTimeMillis() / 1000L).toString()
    val bodyStr = JSONObject().apply {
        put("businessid", 5)
        put("mobile", cleanPhone)
        put("plat", 3)
    }.toString()
    val qp = linkedMapOf(
        "dfid" to "-", "mid" to stableDeviceId, "uuid" to "-",
        "appid" to "1005", "clientver" to "20489", "clienttime" to ts,
    )
    qp["signature"] = kugouAndroidSign(qp, bodyStr)
    val req = Request.Builder()
        .url("https://login-user.kugou.com/v7/send_mobile_code?${kugouQuery(qp)}")
        .post(bodyStr.toRequestBody("application/json; charset=utf-8".toMediaType()))
        .header("User-Agent", "Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi")
        .header("dfid", "-")
        .header("mid", stableDeviceId)
        .header("clienttime", ts)
        .build()
    runCatching {
        client.newCall(req).execute().use { resp ->
            val json = JSONObject(resp.body?.string().orEmpty())
            if (json.optInt("status", 0) == 1) NetEaseSMSResult.Sent
            else NetEaseSMSResult.Failed(json.optString("data").ifBlank { json.optString("error") }.ifBlank { "发送失败" })
        }
    }.getOrElse { NetEaseSMSResult.Failed("无法直连酷狗短信接口，请检查网络或改用扫码") }
}

suspend fun MusicProviderHub.loginKugouByPhone(phone: String, countryCode: String = "86", code: String): NetEasePhoneLoginResult = withContext(Dispatchers.IO) {
    val (cleanPhone, _) = normalizePhone(phone, countryCode)
    val cleanCode = code.trim()
    if (cleanPhone.length < 6) return@withContext NetEasePhoneLoginResult.Failed("请输入有效的手机号")
    if (cleanCode.isEmpty()) return@withContext NetEasePhoneLoginResult.Failed("请输入短信验证码")
    val nowMs = System.currentTimeMillis()
    val ts = (nowMs / 1000L).toString()
    val (encHex, tempKey) = kugouAesEncrypt(JSONObject().apply {
        put("mobile", cleanPhone)
        put("code", cleanCode)
    })
    val pkPlain = JSONObject().apply {
        put("clienttime_ms", nowMs)
        put("key", tempKey)
    }.toString().toByteArray(Charsets.UTF_8)
    val pkHex = kugouRawRsaEncryptHex(pkPlain)?.uppercase(Locale.ROOT)
        ?: return@withContext NetEasePhoneLoginResult.Failed("加密初始化失败")
    val maskedMobile = if (cleanPhone.length >= 11) "${cleanPhone.take(2)}*****${cleanPhone.takeLast(1)}" else cleanPhone
    val signParamsKey = md5Hex("1005${KUGOU_ANDROID_SALT}20489$nowMs")
    val bodyStr = JSONObject().apply {
        put("plat", 1)
        put("support_multi", 1)
        put("t1", 0)
        put("t2", 0)
        put("t3", "MCwwLDAsMCwwLDAsMCwwLDA=")
        put("clienttime_ms", nowMs)
        put("mobile", maskedMobile)
        put("key", signParamsKey)
        put("pk", pkHex)
        put("params", encHex)
    }.toString()
    val qp = linkedMapOf(
        "dfid" to "-", "mid" to stableDeviceId, "uuid" to "-",
        "appid" to "1005", "clientver" to "20489", "clienttime" to ts,
    )
    qp["signature"] = kugouAndroidSign(qp, bodyStr)
    val req = Request.Builder()
        .url("https://loginserviceretry.kugou.com/v7/login_by_verifycode?${kugouQuery(qp)}")
        .post(bodyStr.toRequestBody("application/json; charset=utf-8".toMediaType()))
        .header("User-Agent", "Android16-1070-11440-130-0-LOGIN-wifi")
        .header("support-calm", "1")
        .header("dfid", "-")
        .header("mid", stableDeviceId)
        .header("clienttime", ts)
        .build()
    runCatching {
        client.newCall(req).execute().use { resp ->
            val root = JSONObject(resp.body?.string().orEmpty())
            if (root.optInt("status", 0) != 1) {
                val msg = root.optString("data").ifBlank { root.optString("error") }.ifBlank { "登录失败" }
                return@use if (msg.contains("验证") || root.optInt("error_code") == 20028) {
                    NetEasePhoneLoginResult.RequiresWebOrQR(msg)
                } else NetEasePhoneLoginResult.Failed(msg)
            }
            val d = root.optJSONObject("data") ?: return@use NetEasePhoneLoginResult.Failed("登录响应异常")
            val secu = d.optString("secu_params")
            if (secu.isNotBlank()) {
                kugouAesDecrypt(secu, tempKey)?.let { dec ->
                    dec.keys().forEach { k -> d.put(k, dec.opt(k)) }
                }
            }
            val token = d.optString("token").trim()
            if (token.isEmpty()) return@use NetEasePhoneLoginResult.RequiresWebOrQR("登录成功但未解析到 token，请改用酷狗扫码")
            val uid = d.opt("userid")?.toString()?.trim().orEmpty()
            val t1 = d.optString("t1").trim()
            val parts = mutableListOf("t=$token", "token=$token")
            if (uid.isNotEmpty() && uid != "0") {
                parts += "KugooID=$uid"
                parts += "userid=$uid"
            }
            if (t1.isNotEmpty()) parts += "t1=$t1"
            val nick = d.optString("nickname").ifBlank { d.optString("username") }.trim().takeIf { it.isNotEmpty() }
            val pic = d.optString("pic").takeIf { it.isNotBlank() }?.let(::secureHttps)
            NetEasePhoneLoginResult.Authorized(parts.joinToString("; "), nick, pic)
        }
    }.getOrElse { NetEasePhoneLoginResult.Failed("无法直连酷狗登录接口，请检查网络或改用扫码") }
}

suspend fun MusicProviderHub.createKugouWeChatQR(): KugouWeChatQRSession? = withContext(Dispatchers.IO) {
    val tokJson = getJson("https://api.weixin.qq.com/cgi-bin/token?appid=$KUGOU_WX_APPID&secret=$KUGOU_WX_SECRET&grant_type=client_credential", emptyMap())
        ?: return@withContext null
    val accessToken = tokJson.optString("access_token").takeIf { it.isNotBlank() } ?: return@withContext null
    val tickJson = getJson("https://api.weixin.qq.com/cgi-bin/ticket/getticket?access_token=${enc(accessToken)}&type=2", emptyMap())
        ?: return@withContext null
    val ticket = tickJson.optString("ticket").takeIf { it.isNotBlank() } ?: return@withContext null
    val ts = System.currentTimeMillis().toString()
    val nonce = md5Hex(UUID.randomUUID().toString())
    val sig = MessageDigest.getInstance("SHA-1")
        .digest("appid=$KUGOU_WX_APPID&noncestr=$nonce&sdk_ticket=$ticket&timestamp=$ts".toByteArray())
        .joinToString("") { "%02x".format(it) }
    val qrJson = getJson(
        "https://open.weixin.qq.com/connect/sdk/qrconnect?appid=$KUGOU_WX_APPID&noncestr=$nonce&timestamp=$ts&scope=snsapi_userinfo&signature=$sig",
        emptyMap(),
    ) ?: return@withContext null
    if (qrJson.optInt("errcode", -1) != 0) return@withContext null
    val uuid = qrJson.optString("uuid").takeIf { it.isNotBlank() } ?: return@withContext null
    val b64 = qrJson.optJSONObject("qrcode")?.optString("qrcodebase64")?.takeIf { it.isNotBlank() }
    KugouWeChatQRSession(uuid = uuid, imageBase64 = b64, qrText = "https://open.weixin.qq.com/connect/confirm?uuid=$uuid")
}

suspend fun MusicProviderHub.pollKugouWeChatQR(uuid: String): KugouQRPoll = withContext(Dispatchers.IO) {
    val req = Request.Builder()
        .url("https://long.open.weixin.qq.com/connect/l/qrconnect?f=json&uuid=${enc(uuid)}")
        .header("User-Agent", DESKTOP_UA)
        .build()
    runCatching {
        longPollClient.newCall(req).execute().use { resp ->
            val j = JSONObject(resp.body?.string().orEmpty())
            when (j.optInt("wx_errcode", 408)) {
                408 -> KugouQRPoll.Waiting
                404 -> KugouQRPoll.Scanned(null)
                402 -> KugouQRPoll.Expired
                403 -> KugouQRPoll.Failed("已取消微信授权，请刷新二维码重试")
                405 -> {
                    val code = j.optString("wx_code")
                    if (code.isBlank()) KugouQRPoll.Failed("未获取到微信授权 code") else authorizeKugouWeChat(code)
                }
                else -> KugouQRPoll.Waiting
            }
        }
    }.getOrElse { KugouQRPoll.Waiting }
}

internal fun MusicProviderHub.authorizeKugouWeChat(code: String): KugouQRPoll {
    val tokReq = Request.Builder()
        .url("https://api.weixin.qq.com/sns/oauth2/access_token?appid=$KUGOU_WX_APPID&secret=$KUGOU_WX_SECRET&code=${enc(code)}&grant_type=authorization_code")
        .post("".toRequestBody(null))
        .build()
    val tokJson = runCatching { client.newCall(tokReq).execute().use { JSONObject(it.body?.string().orEmpty()) } }.getOrNull()
        ?: return KugouQRPoll.Failed("微信授权换取 token 失败")
    val accessToken = tokJson.optString("access_token")
    val openid = tokJson.optString("openid")
    if (accessToken.isBlank() || openid.isBlank()) return KugouQRPoll.Failed("微信授权未返回 openid")
    val nowMs = System.currentTimeMillis()
    val ts = (nowMs / 1000L).toString()
    val (encHex, tempKey) = kugouAesEncrypt(JSONObject().apply { put("access_token", accessToken) })
    val pkHex = kugouRawRsaEncryptHex(
        JSONObject().apply { put("clienttime_ms", nowMs); put("key", tempKey) }.toString().toByteArray(Charsets.UTF_8),
    )?.uppercase(Locale.ROOT) ?: return KugouQRPoll.Failed("酷狗加密失败")
    val bodyStr = JSONObject().apply {
        put("force_login", 1)
        put("partnerid", 36)
        put("clienttime_ms", nowMs)
        put("t1", 0)
        put("t2", 0)
        put("t3", "MCwwLDAsMCwwLDAsMCwwLDA=")
        put("openid", openid)
        put("params", encHex)
        put("pk", pkHex)
    }.toString()
    val qp = linkedMapOf("dfid" to "-", "mid" to stableDeviceId, "uuid" to "-", "appid" to "1005", "clientver" to "20489", "clienttime" to ts)
    qp["signature"] = kugouAndroidSign(qp, bodyStr)
    val req = Request.Builder()
        .url("https://gateway.kugou.com/v6/login_by_openplat?${kugouQuery(qp)}")
        .post(bodyStr.toRequestBody("application/json; charset=utf-8".toMediaType()))
        .header("User-Agent", "Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi")
        .header("x-router", "login.user.kugou.com")
        .header("dfid", "-")
        .header("mid", stableDeviceId)
        .header("clienttime", ts)
        .build()
    return runCatching {
        client.newCall(req).execute().use { resp ->
            val root = JSONObject(resp.body?.string().orEmpty())
            if (root.optInt("status", 0) != 1) return@use KugouQRPoll.Failed("酷狗微信登录失败，请改用酷狗扫码或手机号")
            val d = root.optJSONObject("data") ?: return@use KugouQRPoll.Failed("登录数据异常")
            val secu = d.optString("secu_params")
            if (secu.isNotBlank()) kugouAesDecrypt(secu, tempKey)?.let { dec -> dec.keys().forEach { k -> d.put(k, dec.opt(k)) } }
            val token = d.optString("token").trim()
            if (token.isEmpty()) return@use KugouQRPoll.Failed("未收到酷狗 token")
            val uid = d.opt("userid")?.toString()?.trim().orEmpty()
            val t1 = d.optString("t1").trim()
            val parts = mutableListOf("t=$token", "token=$token")
            if (uid.isNotEmpty() && uid != "0") { parts += "KugooID=$uid"; parts += "userid=$uid" }
            if (t1.isNotEmpty()) parts += "t1=$t1"
            val nick = d.optString("nickname").ifBlank { d.optString("username") }.trim().takeIf { it.isNotEmpty() }
            val pic = d.optString("pic").takeIf { it.isNotBlank() }?.let(::secureHttps)
            KugouQRPoll.Authorized(parts.joinToString("; "), nick, pic)
        }
    }.getOrElse { KugouQRPoll.Failed("酷狗微信登录网络异常") }
}

internal fun MusicProviderHub.refreshKugouCookie(cookie: String): String? {
    val (token, userid, t1, dfid) = parseKugouCookie(cookie)
    if (token.isBlank() || userid.isBlank() || userid == "0") return null
    val nowMs = System.currentTimeMillis()
    val ts = nowMs / 1000L
    val (p3Hex, _) = kugouAesEncrypt(
        JSONObject().apply { put("clienttime", ts); put("token", token) },
        fixedKey = "90b8382a1bb4ccdcf063102053fd75b8",
        fixedIv = "f063102053fd75b8",
    )
    val (encHex, tempKey) = kugouAesEncrypt(JSONObject())
    val pkHex = kugouRawRsaEncryptHex(
        JSONObject().apply { put("clienttime_ms", nowMs); put("key", tempKey) }.toString().toByteArray(Charsets.UTF_8),
    ) ?: return null
    val bodyStr = JSONObject().apply {
        put("dfid", dfid); put("p3", p3Hex); put("plat", 1); put("t1", 0); put("t2", 0)
        put("t3", "MCwwLDAsMCwwLDAsMCwwLDA="); put("pk", pkHex); put("params", encHex)
        put("userid", userid); put("clienttime_ms", nowMs)
    }.toString()
    val qp = linkedMapOf(
        "dfid" to dfid, "mid" to stableDeviceId, "uuid" to "-",
        "appid" to "1005", "clientver" to "20489", "clienttime" to ts.toString(),
        "token" to token, "userid" to userid,
    )
    qp["signature"] = kugouAndroidSign(qp, bodyStr)
    val req = Request.Builder()
        .url("https://login-user.kugou.com/v5/login_by_token?${kugouQuery(qp)}")
        .post(bodyStr.toRequestBody("application/json; charset=utf-8".toMediaType()))
        .header("User-Agent", "Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi")
        .build()
    return runCatching {
        client.newCall(req).execute().use { resp ->
            val root = JSONObject(resp.body?.string().orEmpty())
            if (root.optInt("status", 0) != 1) return@use null
            val d = root.optJSONObject("data") ?: return@use null
            val secu = d.optString("secu_params")
            if (secu.isNotBlank()) kugouAesDecrypt(secu, tempKey)?.let { dec -> dec.keys().forEach { k -> d.put(k, dec.opt(k)) } }
            val newTok = d.optString("token").trim().ifBlank { return@use null }
            val uid = d.opt("userid")?.toString()?.trim()?.takeIf { it.isNotEmpty() && it != "0" } ?: userid
            val newT1 = d.optString("t1").trim().ifBlank { t1 }
            val parts = mutableListOf("t=$newTok", "token=$newTok", "KugooID=$uid", "userid=$uid")
            if (newT1.isNotEmpty()) parts += "t1=$newT1"
            if (dfid != "-") parts += "dfid=$dfid"
            val refreshed = parts.joinToString("; ")
            runCatching {
                val store = app.iduanju.IdjApp.instance.musicStore
                store.sourcePrefs.firstOrNull { it.kind == MusicSourceKind.KUGOU }?.let { pref ->
                    store.setSourceAccount(pref.id, refreshed, pref.accountNickname, pref.accountAvatarURL)
                }
            }
            refreshed
        }
    }.getOrNull()
}

internal fun MusicProviderHub.resolveKugouStream(
    hash: String,
    cookie: String,
    allowRefresh: Boolean = true,
    preferredQuality: MusicAudioQuality = MusicAudioQuality.HIRES,
    expectedDurationSec: Double = 0.0,
): ResolvedAudio? {
    val cleanHash = hash.trim().lowercase(Locale.ROOT)
    val (token, userid, _, dfid) = parseKugouCookie(cookie)
    if (cleanHash.isEmpty() || token.isBlank()) return null
    val ts = (System.currentTimeMillis() / 1000L).toString()
    val skey = md5Hex("${cleanHash}57ae12eb6890223e355ccfcb74edf70d1005${stableDeviceId}$userid")
    val specs = when (preferredQuality) {
        MusicAudioQuality.HIRES, MusicAudioQuality.LOSSLESS -> listOf("flac" to "FLAC 无损", "320" to "MP3 320k", "128" to "MP3 128k")
        MusicAudioQuality.EXHIGH -> listOf("320" to "MP3 320k", "128" to "MP3 128k")
        MusicAudioQuality.STANDARD -> listOf("128" to "MP3 128k")
    }
    for ((q, label) in specs) {
        val qp = linkedMapOf(
            "dfid" to dfid, "mid" to stableDeviceId, "uuid" to "-", "appid" to "1005",
            "clientver" to "11430", "clienttime" to ts, "token" to token, "userid" to userid,
            "album_id" to "0", "area_code" to "1", "hash" to cleanHash, "ssa_flag" to "is_fromtrack",
            "version" to "11430", "page_id" to "151369488", "quality" to q, "album_audio_id" to "0",
            "behavior" to "play", "pid" to "2", "cmd" to "26", "pidversion" to "3001",
            "IsFreePart" to "0", "ppage_id" to "463467626,350369493,788954147",
            "cdnBackup" to "1", "module" to "", "key" to skey,
        )
        qp["signature"] = kugouAndroidSign(qp)
        val json = getJson(
            "https://gateway.kugou.com/v5/url?${kugouQuery(qp)}",
            mapOf(
                "User-Agent" to "Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi",
                "x-router" to "trackercdn.kugou.com",
                "dfid" to dfid,
                "mid" to stableDeviceId,
                "clienttime" to ts,
            ),
        ) ?: continue
        val arr = json.optJSONArray("url")
        if (arr != null && arr.length() > 0) {
            val u = arr.optString(0).trim()
            if (u.isNotEmpty()) {
                val rawBr = json.optInt("bitRate", json.optInt("bitrate", 0))
                val kbps = if (rawBr > 2000) rawBr / 1000 else rawBr
                val ext = json.optString("extName", json.optString("extname", if (q == "flac") "flac" else "mp3")).uppercase(Locale.ROOT)
                val rawTime = json.optDouble("timeLength", json.optDouble("timelength", 0.0))
                val durSec = if (rawTime > 1000.0) rawTime / 1000.0 else rawTime
                val isPreview = json.optInt("is_free_part", 0) == 1 ||
                    (expectedDurationSec > 75.0 && durSec > 5.0 && durSec <= 65.0 && durSec < expectedDurationSec * 0.6)
                val baseLabel = when {
                    ext == "FLAC" || kbps >= 700 -> if (kbps > 0) "FLAC 无损 · ${kbps}k" else "FLAC 无损"
                    kbps > 0 -> "$ext ${kbps}k"
                    else -> label
                }
                val realLabel = if (isPreview) "$baseLabel · ${if (durSec > 5) kotlin.math.round(durSec).toInt() else 60}s试听" else baseLabel
                return ResolvedAudio(
                    url = secureHttps(u),
                    headers = emptyMap(),
                    actualSource = MusicSourceKind.KUGOU,
                    qualityLabel = realLabel,
                    entitlement = if (isPreview) MusicEntitlement.PREVIEW else MusicEntitlement.FULL,
                    isCached = false,
                )
            }
        }
        if (allowRefresh && (json.optInt("errcode") == 20010 || json.optInt("status") == 0)) {
            val refreshed = refreshKugouCookie(cookie)
            if (refreshed != null) return resolveKugouStream(cleanHash, refreshed, allowRefresh = false, preferredQuality = preferredQuality, expectedDurationSec = expectedDurationSec)
        }
    }
    return null
}

