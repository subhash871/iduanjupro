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
import app.iduanju.core.hongguo.HongguoClient.Companion.BYTEVC2
import app.iduanju.core.hongguo.HongguoClient.Companion.PURE_HOST
import app.iduanju.core.hongguo.HongguoClient.Companion.PURE_PATH
import app.iduanju.core.hongguo.HongguoClient.Companion.PURE_UA
import app.iduanju.core.hongguo.HongguoClient.Companion.PURE_VC
import app.iduanju.core.hongguo.HongguoClient.Companion.PURE_VN
import app.iduanju.core.hongguo.HongguoClient.Companion.RESOLVE_TTL_MS
import app.iduanju.core.hongguo.HongguoClient.Companion.SINGLE_V5_EXTRA_HOSTS
import app.iduanju.core.hongguo.HongguoClient.Companion.SINGLE_V5_PATH
import app.iduanju.core.hongguo.HongguoClient.Companion.UA
import app.iduanju.core.hongguo.HongguoClient.Companion.URL_BATCH
import app.iduanju.core.hongguo.HongguoClient.Companion.URL_BATCH_ABOFF
import app.iduanju.core.hongguo.HongguoClient.Companion.URL_VIDEO_MODEL
import app.iduanju.core.hongguo.HongguoClient.Companion.V5_UA
import app.iduanju.core.hongguo.HongguoClient.Companion.VIDEO_MODEL_UA
import app.iduanju.core.hongguo.HongguoClient.Companion.nowMs
import app.iduanju.core.hongguo.HongguoClient.Companion.preferredBatchABOff
import app.iduanju.core.hongguo.HongguoClient.Companion.qualityMap
import app.iduanju.core.hongguo.HongguoClient.PlayerEmptyBody

// ---- resolve ----
internal fun HongguoClient.resolveImpl(vid: String, force: Boolean = false): HGResolvedVideo {
    if (force) {
        synchronized(resolveCache) { resolveCache.remove(vid) }
    } else {
        synchronized(resolveCache) {
            resolveCache[vid]?.let { (v, at) ->
                val urlAlive = (v.expiresAt <= 0) || (v.expiresAt > System.currentTimeMillis() / 1000 + 60)
                if (System.currentTimeMillis() - at < RESOLVE_TTL_MS && urlAlive) return v
                resolveCache.remove(vid)
            }
        }
    }
    val r = resolveFresh(vid)
    if (r.err == null && r.streams.isNotEmpty()) {
        synchronized(resolveCache) { resolveCache[vid] = r to System.currentTimeMillis() }
    }
    return r
}

internal fun HongguoClient.resolveFreshImpl(vid: String): HGResolvedVideo = synchronized(resolveLocks.computeIfAbsent(vid) { Any() }) {
    require(vid.matches(Regex("[0-9]{1,30}"))) { "红果分集 ID 无效" }
    var lastErr: Exception = ProviderException.upstream("没有可用播放流")

    fun tryIdentity(identity: HGOneShotDevice.Identity, routeLabel: String): HGResolvedVideo? {
        var best: HGResolvedVideo? = null
        var sawEmpty = false

        fun attempt(work: () -> HGResolvedVideo) {
            try {
                val r = work()
                if (r.err == null && r.streams.isNotEmpty()) {
                    best = pickBetterResolved(best, r)
                } else if (r.err != null) {
                    lastErr = ProviderException.upstream(r.err)
                }
            } catch (_: PlayerEmptyBody) {
                sawEmpty = true
            } catch (e: Exception) {
                lastErr = e
            }
        }

        attempt { resolveSingleV5(vid, identity) }
        if (maxStreamHeight(best) >= 1080) {
            lastPureRoute = routeLabel
            return best
        }
        if (best == null && sawEmpty && identity.registeredAt > 0L && nowMs() - identity.registeredAt < 8_000L) {
            Thread.sleep(1_200L)
            attempt { resolveSingleV5(vid, identity) }
            if (maxStreamHeight(best) >= 1080) {
                lastPureRoute = routeLabel
                return best
            }
        }
        attempt { resolvePreloadV5(vid, identity) }
        if (maxStreamHeight(best) >= 1080) {
            lastPureRoute = routeLabel
            return best
        }
        attempt { resolveVideoTabV5(vid, identity) }
        best?.takeIf { it.streams.isNotEmpty() }?.let {
            lastPureRoute = routeLabel
            return it
        }
        if (sawEmpty) throw PlayerEmptyBody()
        return null
    }

    val primary = try { purePlayerIds() } catch (e: Exception) { lastErr = e; null }
    if (primary != null) {
        try {
            val label = when {
                hasPureOverride() -> "override-v5"
                primary.did == fallbackIdentity().did -> "verified-v5"
                else -> "registered-v5"
            }
            tryIdentity(primary, label)?.let { return@synchronized it }
        } catch (_: PlayerEmptyBody) {
            if (!hasPureOverride()) {
                synchronized(identityLock) {
                    // Never permanently ban the verified fallback identity on a transient empty burst.
                    if (primary.did != fallbackIdentity().did) {
                        playerRejected += primary.did
                        if (playerIdentity?.did == primary.did) {
                            playerIdentity = null
                            HGOneShotDevice.reset(dataDir)
                        }
                    }
                }
            }
        } catch (e: Exception) {
            lastErr = e
        }
    }

    if (!hasPureOverride()) {
        val secondary = if (primary?.did == fallbackIdentity().did) {
            runCatching { HGOneShotDevice.registerV5(playerHttp) }.getOrNull()
        } else {
            fallbackIdentity()
        }
        if (secondary != null && synchronized(identityLock) { secondary.did !in playerRejected }) {
            try {
                val label = if (secondary.did == fallbackIdentity().did) "verified-v5" else "registered-v5"
                tryIdentity(secondary, label)?.let {
                    synchronized(identityLock) {
                        playerIdentity = secondary
                        HGOneShotDevice.save(dataDir, secondary)
                    }
                    return@synchronized it
                }
            } catch (e: Exception) {
                lastErr = e
            }
        }
    }

    HGProtocol.refreshAsync(http, dataDir, force = true)
    resolveWebFallback(vid)?.let { web ->
        lastPureRoute = "web-fallback"
        return@synchronized web
    }
    if (lastErr is PlayerEmptyBody) {
        throw ProviderException.upstream("取流被上游空包拒绝，请稍后重试或在「我的」重置红果设备")
    }
    throw lastErr
}

private fun HongguoClient.fallbackIdentity(): HGOneShotDevice.Identity =
    HGProtocol.current.fallbackIdentity ?: HGOneShotDevice.FALLBACK_VERIFIED


private fun HongguoClient.orderedPreloadHosts(): List<String> {
    val hosts = HGProtocol.current.preloadHosts
    val first = preloadHostsCursor.get()?.takeIf { it in hosts } ?: return hosts
    return listOf(first) + hosts.filter { it != first }
}

private fun HongguoClient.orderedSingleHosts(): List<String> {
    val hosts = (HGProtocol.current.preloadHosts + SINGLE_V5_EXTRA_HOSTS).distinct()
    val first = singleHostsCursor.get()?.takeIf { it in hosts } ?: return hosts
    return listOf(first) + hosts.filter { it != first }
}

private fun HongguoClient.streamHeight(s: HGStream): Int {
    s.quality?.lowercase()?.replace("p", "")?.toIntOrNull()?.takeIf { it > 0 }?.let { return it }
    return if (s.width > 0 && s.height > 0) minOf(s.width, s.height) else 0
}

private fun HongguoClient.maxStreamHeight(r: HGResolvedVideo?): Int =
    r?.streams?.maxOfOrNull { streamHeight(it) } ?: 0

private fun HongguoClient.pickBetterResolved(a: HGResolvedVideo?, b: HGResolvedVideo?): HGResolvedVideo? {
    if (a == null || a.streams.isEmpty()) return b
    if (b == null || b.streams.isEmpty()) return a
    val ha = maxStreamHeight(a)
    val hb = maxStreamHeight(b)
    if (hb != ha) return if (hb > ha) b else a
    return if (b.streams.size > a.streams.size) b else a
}

private fun HongguoClient.v5BasePairs(identity: HGOneShotDevice.Identity): List<Pair<String, String>> =
    HGProtocol.current.appQuery + listOf(
        "iid" to identity.iid,
        "cdid" to identity.cdid,
        "device_id" to identity.did,
    )

private fun HongguoClient.resolveSingleV5(vid: String, identity: HGOneShotDevice.Identity): HGResolvedVideo {
    val cfg = HGProtocol.current
    val rawBody = J.encodeSorted(mapOf(
        "biz_param" to mapOf(
            "detail_page_version" to 0,
            "device_level" to cfg.preloadDeviceLevel,
            "disable_digg_stat" to false,
            "disable_video_relate_book" to false,
            "need_all_video_definition" to true,
            "need_mp4_align" to false,
            "use_os_player" to false,
            "use_server_dns" to false,
            "video_platform" to 1024,
        ),
        "video_id" to vid,
    ))
    val gz = gzip(rawBody)
    val pairs = v5BasePairs(identity)
    var sawEmpty = false
    var lastErr: Exception = PlayerEmptyBody()
    var best: HGResolvedVideo? = null
    for (host in orderedSingleHosts()) {
        val now = signingMillis()
        val (q, headers) = HGCurrentPlayer.signPlaybackV5(pairs, now, gz, includeBodyHeaders = true)
        val rb = Request.Builder()
            .url("https://$host$SINGLE_V5_PATH?$q")
            .post(gz.toRequestBody("application/json; charset=utf-8".toMediaType()))
            .header("User-Agent", V5_UA)
            .header("Accept", "application/json")
            .header("Content-Encoding", "gzip")
        for ((k, v) in headers) rb.header(k, v)
        try {
            playerHttp.newCall(rb.build()).execute().use { resp ->
                if (resp.code == 429 || resp.code >= 500) {
                    lastErr = ProviderException.upstream("video_model/v1 HTTP ${resp.code}")
                    return@use
                }
                if (resp.code != 200) throw ProviderException.upstream("video_model/v1 HTTP ${resp.code}")
                val bytes = resp.body?.bytes() ?: ByteArray(0)
                if (bytes.isEmpty()) {
                    sawEmpty = true
                    System.err.println("[HG] video_model/v1 HTTP 200 empty host=$host")
                    return@use
                }
                val j = J.parse(bytes)
                for (code in listOf(j.opt("code"), J.dict(j.opt("BaseResp")).opt("StatusCode"))) {
                    if (code != null && J.str(code) != "0") {
                        throw ProviderException.upstream("video_model/v1 code=${J.str(code)} ${J.str(j.opt("message"))}")
                    }
                }
                val data = J.dict(j.opt("data"))
                val model = videoModelJSON(data.opt("video_model")) ?: if (hasInlineList(data)) data else null
                    ?: throw ProviderException.upstream("video_model/v1 缺少请求的分集")
                val resolved = materialize(model, vid)
                best = pickBetterResolved(best, resolved)
                if (maxStreamHeight(best) >= 1080) {
                    singleHostsCursor.set(host)
                    return best!!
                }
            }
        } catch (e: ProviderException) {
            lastErr = e
        } catch (e: Exception) {
            lastErr = e
        }
    }
    best?.takeIf { it.streams.isNotEmpty() }?.let { return it }
    if (sawEmpty) throw PlayerEmptyBody()
    throw lastErr
}

private fun HongguoClient.resolvePreloadV5(vid: String, identity: HGOneShotDevice.Identity): HGResolvedVideo {
    val cfg = HGProtocol.current
    val rawBody = J.encodeSorted(mapOf(
        "biz_param" to mapOf(
            "detail_page_version" to 0,
            "device_level" to cfg.preloadDeviceLevel,
            "disable_digg_stat" to false,
            "disable_video_relate_book" to false,
            "need_all_video_definition" to true,
            "need_mp4_align" to false,
            "use_os_player" to false,
            "use_server_dns" to false,
            "video_platform" to 1024,
        ),
        "dr_scene" to cfg.preloadDrScene,
        "mixed_video_id_map" to mapOf("1004" to listOf(vid)),
    ))
    val gz = gzip(rawBody)
    val pairs = v5BasePairs(identity)
    var sawEmpty = false
    var lastErr: Exception = PlayerEmptyBody()
    for (host in orderedPreloadHosts()) {
        val now = signingMillis()
        val (q, headers) = HGCurrentPlayer.signPlaybackV5(pairs, now, gz, includeBodyHeaders = true)
        val rb = Request.Builder()
            .url("https://$host${cfg.preloadPath}?$q")
            .post(gz.toRequestBody("application/json; charset=utf-8".toMediaType()))
            .header("User-Agent", V5_UA)
            .header("Accept", "application/json")
            .header("Content-Encoding", "gzip")
        for ((k, v) in headers) rb.header(k, v)
        try {
            playerHttp.newCall(rb.build()).execute().use { resp ->
                if (resp.code == 429 || resp.code >= 500) {
                    lastErr = ProviderException.upstream("preload/v1 HTTP ${resp.code}")
                    return@use
                }
                if (resp.code != 200) throw ProviderException.upstream("preload/v1 HTTP ${resp.code}")
                val bytes = resp.body?.bytes() ?: ByteArray(0)
                if (bytes.isEmpty()) {
                    sawEmpty = true
                    System.err.println("[HG] preload/v1 HTTP 200 empty host=$host")
                    return@use
                }
                val j = J.parse(bytes)
                for (code in listOf(j.opt("code"), J.dict(j.opt("BaseResp")).opt("StatusCode"))) {
                    if (code != null && J.str(code) != "0") {
                        throw ProviderException.upstream("preload/v1 code=${J.str(code)} ${J.str(j.opt("message"))}")
                    }
                }
                val data = J.dict(j.opt("data"))
                val entries = data.optJSONObject("1004") ?: data
                val entry = J.dict(entries.opt(vid))
                val model = videoModelJSON(entry.opt("video_model"))
                    ?: throw ProviderException.upstream("preload/v1 缺少请求的分集")
                preloadHostsCursor.set(host)
                return materialize(model, vid)
            }
        } catch (e: ProviderException) {
            lastErr = e
        } catch (e: Exception) {
            lastErr = e
        }
    }
    if (sawEmpty) throw PlayerEmptyBody()
    throw lastErr
}

private fun HongguoClient.resolveVideoTabV5(vid: String, identity: HGOneShotDevice.Identity): HGResolvedVideo {
    val cfg = HGProtocol.current
    val pairs = v5BasePairs(identity) + listOf(
        "video_id" to vid,
        "video_id_type" to "0",
        "device_level" to cfg.tabDeviceLevel.toString(),
        "need_all_video_definition" to "1",
        "need_mp4_align" to "0",
        "use_os_player" to "0",
        "video_platform" to "1024",
        "source" to "0",
        "from_video_id" to "",
    )
    var sawEmpty = false
    var lastErr: Exception = PlayerEmptyBody()
    for (host in cfg.tabHosts) {
        val now = signingMillis()
        val (q, headers) = HGCurrentPlayer.signPlaybackV5(pairs, now, ByteArray(0), includeBodyHeaders = false)
        val rb = Request.Builder()
            .url("https://$host${cfg.tabPath}?$q")
            .get()
            .header("User-Agent", V5_UA)
            .header("Accept", "application/json; charset=utf-8")
            .header("Accept-Language", "zh-CN,zh;q=0.9")
        for ((k, v) in headers) rb.header(k, v)
        try {
            playerHttp.newCall(rb.build()).execute().use { resp ->
                if (resp.code != 200) {
                    lastErr = ProviderException.upstream("video_tab HTTP ${resp.code}")
                    return@use
                }
                val bytes = resp.body?.bytes() ?: ByteArray(0)
                if (bytes.isEmpty()) {
                    sawEmpty = true
                    System.err.println("[HG] video_tab HTTP 200 empty host=$host")
                    return@use
                }
                val j = J.parse(bytes)
                for (code in listOf(j.opt("code"), J.dict(j.opt("BaseResp")).opt("StatusCode"))) {
                    if (code != null && J.str(code) != "0") {
                        throw ProviderException.upstream("video_tab code=${J.str(code)} ${J.str(j.opt("message"))}")
                    }
                }
                val data = J.dict(j.opt("data"))
                val bucket = data.optJSONObject("video_model_data") ?: data.optJSONObject("1004") ?: data
                val model = videoModelJSON(J.dict(bucket.opt(vid)).opt("video_model"))
                    ?: throw ProviderException.upstream("video_tab 缺少请求的分集")
                return materialize(model, vid)
            }
        } catch (e: Exception) {
            lastErr = e
        }
    }
    if (sawEmpty) throw PlayerEmptyBody()
    throw lastErr
}

private fun HongguoClient.resolveWebFallback(vid: String): HGResolvedVideo? {
    return try {
        val body = J.encodeSorted(mapOf("item_id" to vid, "force_refresh" to false))
        val req = Request.Builder()
            .url("https://hongguoduanju.com/api/video/protected/fallback-play-info")
            .post(body.toRequestBody("application/json; charset=utf-8".toMediaType()))
            .header("User-Agent", "Mozilla/5.0 (Linux; Android 16; 25053RT47C) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36")
            .header("Accept", "application/json")
            .header("Origin", "https://hongguoduanju.com")
            .header("Referer", "https://hongguoduanju.com/")
            .build()
        playerHttp.newCall(req).execute().use { resp ->
            if (resp.code != 200) return null
            val raw = resp.body?.bytes() ?: return null
            if (raw.isEmpty()) return null
            val j = J.parse(raw)
            val data = J.dict(j.opt("data")).takeIf { it.length() > 0 } ?: j
            val url = J.firstNonEmpty(J.str(data.opt("play_url")), J.str(data.opt("main_url")), J.str(data.opt("url")))
            if (!url.startsWith("http")) return null
            val stream = HGStream(
                streamId = "web-$vid",
                quality = J.str(data.opt("definition")).ifEmpty { "360p" },
                url = url,
                key = "",
                kind = HGStreamKind.mp4Clear,
            )
            HGResolvedVideo(vid, url, null, J.double(data.opt("duration")), J.int64(data.opt("expire_time")), null, listOf(stream), note = "web")
        }
    } catch (_: Exception) { null }
}

/** Pure video_model level 3 then 4; an empty body means the device is rejected, so stop there. (result, softRejected) */
private fun HongguoClient.resolvePureLevels(vid: String, hasOverride: Boolean): Pair<HGResolvedVideo?, Boolean> {
    for (level in listOf(3, 4)) {
        try {
            val r = resolvePure(vid, level)
            if (r.err == BYTEVC2 && level == 3) continue
            lastPureRoute = if (hasOverride) "override" else if (device != null) "registered" else "mint"
            return r to false
        } catch (_: PlayerEmptyBody) {
            System.err.println("[HG] resolvePure empty level=$level"); return null to true
        } catch (e: Exception) {
            System.err.println("[HG] resolvePure error level=$level: $e")
        }
    }
    return null to false
}


internal fun HongguoClient.signingMillisImpl(): Long {
    val sent = nowMs()
    if (sent >= playerClockAfter) {
        playerClockAfter = sent + 60_000
        val clockHttp = playerHttp.newBuilder().callTimeout(5, TimeUnit.SECONDS).followRedirects(false).build()
        try {
            clockHttp.newCall(Request.Builder().url("https://$PURE_HOST$PURE_PATH").head().header("Cache-Control", "no-cache").header("User-Agent", PURE_UA).build()).execute().use { response ->
                val received = nowMs()
                val age = response.header("Age")
                if (response.code in 200..499 && received - sent in 0..10_000 && (age == null || age.toLongOrNull() == 0L)) {
                    val parser = java.text.SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss zzz", java.util.Locale.US)
                    parser.timeZone = java.util.TimeZone.getTimeZone("GMT")
                    response.header("Date")?.let { value -> parser.parse(value)?.let { server ->
                        playerTimeOffset = server.time + 500 - (sent + received) / 2
                        playerClockAfter = received + 300_000
                    } }
                }
            }
        } catch (_: java.io.IOException) { /* Keep the previous calibration and retry in one minute. */ }
        catch (_: java.text.ParseException) { /* Invalid Date is not a usable time sample. */ }
    }
    return nowMs() + playerTimeOffset
}

private fun HongguoClient.ensurePlayerIdentity(failedID: String = ""): HGOneShotDevice.Identity = synchronized(identityLock) {
    if (failedID.isNotEmpty()) {
        playerRejected += failedID
        if (playerIdentity?.did == failedID) playerIdentity = null
    }
    playerIdentity?.takeIf { it.isUsable && it.did !in playerRejected && it.did != failedID }?.let { return@synchronized it }
    HGOneShotDevice.load(dataDir)?.takeIf { it.did !in playerRejected && it.did != failedID }?.let { saved ->
        playerIdentity = saved
        playerRegisteredAt = saved.registeredAt
        return@synchronized saved
    }
    if (HGProtocol.current.preferFallbackIdentity) {
        val fb = fallbackIdentity()
        if (fb.isUsable && fb.did !in playerRejected && fb.did != failedID) {
            playerIdentity = fb
            playerRegisteredAt = 0L
            return@synchronized fb
        }
    }
    if (System.currentTimeMillis() < playerBlockedUntil) throw ProviderException.upstream("播放器设备注册冷却中，请稍后重试")
    val id = HGOneShotDevice.registerV5(playerHttp) ?: run {
        playerBlockedUntil = System.currentTimeMillis() + 20_000
        throw ProviderException.upstream("播放器设备注册失败")
    }
    HGOneShotDevice.save(dataDir, id)
    playerIdentity = id
    playerRegisteredAt = id.registeredAt
    id
}

/** Pure player device: override, else the player-profile registered identity. */
private fun HongguoClient.purePlayerIds(): HGOneShotDevice.Identity {
    HGPlayerDevice.overrideProvider?.invoke()?.let { if (it.first.isNotEmpty() && it.second.isNotEmpty()) return HGOneShotDevice.Identity(it.first, it.second, stableUUID("hongguo-player-cdid:" + it.first), Bytes.hex(MessageDigest.getInstance("SHA-256").digest(("hongguo-player-openudid:" + it.first).toByteArray()).copyOfRange(0, 8))) }
    return ensurePlayerIdentity()
}

private fun HongguoClient.stableUUID(seed: String): String {
    val h = MessageDigest.getInstance("SHA-256").digest(seed.toByteArray()).copyOfRange(0, 16)
    h[6] = ((h.u(6) and 0x0f) or 0x40).toByte()
    h[8] = ((h.u(8) and 0x3f) or 0x80).toByte()
    val hex = Bytes.hex(h)
    return "${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20, 32)}"
}

private fun HongguoClient.purePlayerPairs(did: String, iid: String, cdidIn: String? = null, openudidIn: String? = null): List<Pair<String, String>> {
    val cdid = cdidIn ?: stableUUID("hongguo-player-cdid:$did")
    val openudid = openudidIn ?: Bytes.hex(MessageDigest.getInstance("SHA-256").digest("hongguo-player-openudid:$did".toByteArray()).copyOfRange(0, 8))
    val vc = PURE_VC
    return listOf(
        "iid" to iid, "device_id" to did, "ac" to "wifi", "channel" to "xiaomi_8662_64", "aid" to "8662",
        "app_name" to "novelread", "cdid" to cdid, "version_code" to vc, "version_name" to PURE_VN,
        "device_platform" to "android", "os" to "android", "ssmix" to "a", "device_type" to "23127PN0CC",
        "device_brand" to "Xiaomi", "language" to "zh", "os_api" to "34", "os_version" to "14",
        "manifest_version_code" to vc, "resolution" to "1200*2670", "dpi" to "460", "update_version_code" to vc,
        "host_abi" to "arm64-v8a", "dragon_device_type" to "phone", "pv_player" to vc, "compliance_status" to "0",
        "need_personal_recommend" to "1", "player_so_load" to "1", "is_android_pad_screen" to "0", "openudid" to openudid,
    )
}

/** Current six-header player signature; category requests keep their separate 551 dialect. */
private fun HongguoClient.pureRequest(body: ByteArray, pairs: List<Pair<String, String>>, path: String = PURE_PATH): Request {
    val nowMs = signingMillis()
    val (q, headers) = HGCurrentPlayer.sign(pairs, nowMs, pairs.first { it.first == "device_id" }.second, PURE_VN, body)
    val rb = Request.Builder().url("https://$PURE_HOST$path?$q")
        .post(body.toRequestBody("application/json; charset=UTF-8".toMediaType()))
        .header("Content-Type", "application/json; charset=UTF-8").header("Accept", "application/json")
    for ((k, v) in headers) if (v.isNotEmpty()) rb.header(k, v)
    rb.header("User-Agent", PURE_UA).header("x-ss-dp", "8662").header("lc", "101")
        .header("x-reading-request", "${headers.getValue("x-ss-req-ticket")}-${(nowMs * 1_000_000L) and 0x7fffffff}")
    return rb.build()
}

private fun HongguoClient.resolveCurrentBatch(vid: String, level: Int, identity: HGOneShotDevice.Identity, path: String): HGResolvedVideo {
    val body = J.encodeSorted(mapOf("biz_param" to mapOf("detail_page_version" to 0, "device_level" to level, "disable_digg_stat" to false,
        "disable_video_relate_book" to false, "need_all_video_definition" to true, "need_mp4_align" to false, "use_os_player" to false,
        "use_server_dns" to true, "use_server_dns_scene" to "cold_start_stage", "video_platform" to 1024),
        "dr_scene" to "player", "mixed_video_id_map" to mapOf("1004" to listOf(vid))))
    val pairs = purePlayerPairs(identity.did, identity.iid, identity.cdid, identity.openudid)
    playerHttp.newCall(pureRequest(body, pairs, path)).execute().use { response ->
        if (response.code != 200) throw ProviderException.upstream("multi_video_model HTTP ${response.code}")
        val bytes = response.body?.bytes() ?: ByteArray(0)
        if (bytes.isEmpty()) throw PlayerEmptyBody()
        val j = J.parse(bytes)
        for (code in listOf(j.opt("code"), J.dict(j.opt("BaseResp")).opt("StatusCode")))
            if (code != null && J.str(code) != "0") throw ProviderException.upstream("multi_video_model code=${J.str(code)}")
        val entry = J.dict(J.dict(j.opt("data")).opt(vid))
        val model = videoModelJSON(entry.opt("video_model")) ?: throw ProviderException.upstream("multi_video_model 缺少请求的分集")
        return materialize(model, vid)
    }
}

/**
 * Diagnostics only (soft-reject research): one pure video_model request for an explicit identity.
 * Returns "P" (video_model present), "F" (HTTP 200 + 0 bytes soft reject), "C<code>", "H<status>" or "E".
 */
internal fun HongguoClient.probePureImpl(vid: String, level: Int, did: String, iid: String, cdid: String? = null, openudid: String? = null): String {
    val body = J.encodeSorted(mapOf("video_id" to vid, "biz_param" to mapOf(
        "video_id_type" to 0, "need_all_video_definition" to true, "video_platform" to 3, "device_level" to level)))
    return try {
        playerHttp.newCall(pureRequest(body, purePlayerPairs(did, iid, cdid, openudid))).execute().use { resp ->
            val data = resp.body?.bytes() ?: ByteArray(0)
            when {
                resp.code != 200 -> "H${resp.code}"
                data.isEmpty() -> "F"
                else -> {
                    val j = J.parse(data)
                    val code = J.str(j.opt("code"))
                    if (code.isNotEmpty() && code != "0") "C$code"
                    else if (videoModelJSON(J.dict(j.opt("data")).opt("video_model")) != null) "P" else "C?"
                }
            }
        }
    } catch (e: Exception) { "E" }
}

private fun HongguoClient.resolvePure(vid: String, level: Int, ids: HGOneShotDevice.Identity? = null): HGResolvedVideo {
    val bodyObj = mapOf(
        "video_id" to vid,
        "biz_param" to mapOf(
            "video_id_type" to 0, "need_all_video_definition" to true, "video_platform" to 3,
            "device_level" to if (level >= 4) 4 else 3,
        ),
    )
    val body = J.encodeSorted(bodyObj)
    var last: Exception = PlayerEmptyBody()
    for (attempt in 0 until (if (ids != null) 1 else 2)) {
        if (attempt > 0) Thread.sleep(500)
        val identity = ids ?: purePlayerIds()
        try {
            playerHttp.newCall(pureRequest(body, purePlayerPairs(identity.did, identity.iid, identity.cdid, identity.openudid))).execute().use { resp ->
                val status = resp.code
                val data = resp.body?.bytes() ?: ByteArray(0)
                if (status == 429 || status >= 500) { last = ProviderException.upstream("video_model HTTP $status"); return@use }
                if (status != 200) throw ProviderException.upstream("video_model HTTP $status")
                if (data.isEmpty()) {
                    System.err.println("[HG] resolvePure HTTP 200 empty level=$level bytes=0")
                    throw PlayerEmptyBody()
                }
                val j = J.parse(data)
                for (c in listOf(j.opt("code"), J.dict(j.opt("BaseResp")).opt("StatusCode"))) {
                    if (c != null && J.str(c) != "0") throw ProviderException.upstream("video_model code=${J.str(c)} ${J.str(j.opt("message"))}")
                }
                val raw = videoModelJSON(J.dict(j.opt("data")).opt("video_model"))
                    ?: throw ProviderException.upstream("video_model 缺失")
                val r = materialize(raw, vid)
                System.err.println("[HG] resolvePure ok level=$level streams=${r.streams.size}")
                return r
            }
        } catch (e: PlayerEmptyBody) { throw e }   // device rejected: retrying the same device only burns a request
        catch (e: Exception) { last = e }
    }
    throw last
}

private fun HongguoClient.playerBatchBases() = if (preferredBatchABOff) listOf(URL_BATCH_ABOFF, URL_BATCH) else listOf(URL_BATCH, URL_BATCH_ABOFF)

private fun HongguoClient.postPlayerBatch(base: String, query: String, body: ByteArray): JSONObject {
    var last: Exception = PlayerEmptyBody()
    for (i in 0..2) {
        if (i > 0) Thread.sleep(i * 1000L)
        val now = System.currentTimeMillis()
        val headers = if (base == URL_BATCH_ABOFF) HGSign.genericSessionHeaders(query, body, now)
        else HGSign.videoModelHeaders(query, body, now)
        val root = base.dropLast(1)
        val rb = Request.Builder().url("$root?$query")
            .post(body.toRequestBody("application/json; charset=utf-8".toMediaType()))
            .header("User-Agent", UA).header("Accept", "application/json")
            .header("X-XS-From-Web", "0").header("Sdk-Version", "2")
        for ((k, v) in headers) rb.header(k, v)
        try {
            val resp = playerHttp.newCall(rb.build()).execute()
            val data = try { resp.body?.bytes() ?: ByteArray(0) } finally { resp.close() }
            if (data.isEmpty()) {
                last = PlayerEmptyBody()
                System.err.println("[HG] player batch HTTP ${resp.code} empty form=${if (base == URL_BATCH_ABOFF) "ab_off" else "ab_on"} attempt=${i + 1}")
                continue
            }
            return J.parse(data)
        } catch (e: Exception) { last = e }
    }
    throw last
}

private fun HongguoClient.resolveBatch(vid: String, level: Int): HGResolvedVideo? {
    val body = mapOf(
        "biz_param" to mapOf(
            "detail_page_version" to 0, "device_level" to level, "disable_digg_stat" to false,
            "disable_video_relate_book" to false, "need_all_video_definition" to true, "need_mp4_align" to false,
            "use_os_player" to false, "use_server_dns" to true, "use_server_dns_scene" to "cold_start_stage",
            "video_platform" to 1024,
        ),
        "dr_scene" to "player", "mixed_video_id_map" to mapOf("1004" to listOf(vid)),
    )
    val bodyData = J.encodeSorted(body)
    val attempts = HGPlayerDevice.devicesForChunk()
    var lastEmpty: Exception? = null
    for (attempt in 0 until attempts) {
        for (base in playerBatchBases()) {
            try {
                val j = postPlayerBatch(base, playerQuery(nowMs()), bodyData)
                HongguoClient.preferredBatchABOff = (base == URL_BATCH_ABOFF)
                val ent = J.dict(J.dict(j.opt("data")).opt(vid))
                val raw = videoModelJSON(ent.opt("video_model")) ?: run {
                    System.err.println("[HG] player batch code=${J.str(j.opt("code"))} no video_model"); return null
                }
                val r = materialize(raw, vid)
                System.err.println("[HG] player batch ok form=${if (base == URL_BATCH_ABOFF) "ab_off" else "ab_on"} level=$level streams=${r.streams.size}")
                return r
            } catch (_: PlayerEmptyBody) { lastEmpty = PlayerEmptyBody(); continue }
            catch (e: Exception) { throw e }
        }
        if (attempt + 1 >= attempts) break
        val d = HGPlayerDevice.remint()
        System.err.println("[HG] player device remint after both forms empty -> ${d.deviceId}")
    }
    if (lastEmpty != null) throw PlayerEmptyBody()
    return null
}

private fun HongguoClient.resolveSingle(vid: String, level: Int): HGResolvedVideo {
    val bodyObj = mapOf(
        "video_id" to vid, "content_type" to 1,
        "biz_param" to mapOf("need_all_video_definition" to true, "video_platform" to 3, "device_level" to level),
    )
    val body = J.encodeSorted(bodyObj)
    val now = System.currentTimeMillis()
    val q = GoURL.encode(mapOf(
        "aid" to "8662", "app_name" to "novelread", "version_code" to "73532", "version_name" to "7.3.5.32",
        "manifest_version_code" to "73532", "update_version_code" to "73532", "channel" to "update_64",
        "device_platform" to "android", "os" to "android", "ssmix" to "a", "device_type" to "25053RT47C", "device_brand" to "Redmi",
        "language" to "zh", "os_api" to "36", "os_version" to "16", "resolution" to "1280*2772", "dpi" to "520", "ac" to "wifi",
        "device_id" to vmDeviceId, "iid" to vmInstallId, "_rticket" to now.toString(),
    ))
    val rb = Request.Builder().url("$URL_VIDEO_MODEL?$q")
        .post(body.toRequestBody("application/json; charset=utf-8".toMediaType()))
        .header("Accept", "application/json").header("User-Agent", VIDEO_MODEL_UA)
        .header("X-XS-From-Web", "0").header("Sdk-Version", "2")
    for ((k, v) in HGSign.videoModelHeaders(q, body, now)) rb.header(k, v)
    playerHttp.newCall(rb.build()).execute().use { resp ->
        val data = resp.body?.bytes() ?: ByteArray(0)
        if (data.isEmpty()) {
            System.err.println("[HG] resolveSingle HTTP ${resp.code} empty (soft reject)")
            throw ProviderException.upstream("HTTP ${resp.code} 空响应（上游软拒绝）")
        }
        val j = J.parse(data)
        for (c in listOf(j.opt("code"), J.dict(j.opt("BaseResp")).opt("StatusCode"))) {
            if (c != null && J.str(c) != "0") throw ProviderException.upstream("video_model code=${J.str(c)}")
        }
        val raw = videoModelJSON(J.dict(j.opt("data")).opt("video_model"))
            ?: throw ProviderException.upstream("video_model 缺失")
        return materialize(raw, vid)
    }
}

private fun HongguoClient.videoModelJSON(v: Any?): JSONObject? = when (v) {
    is JSONObject -> v
    is String -> try { JSONObject(v) } catch (_: Exception) { null }
    else -> null
}

internal fun HongguoClient.materializeImpl(vm: JSONObject, vid: String): HGResolvedVideo {
    val seed = keySeed(vm)
    val inlineResult = if (hasInlineList(vm)) parseVideoModel(vm, vid, seed) else null
    val inlineMaxH = maxStreamHeight(inlineResult)
    val needFallback = inlineResult == null || inlineResult.streams.isEmpty() ||
        (hasByteVC2(vm) && (inlineMaxH < 1080 || inlineResult.streams.size <= 1))
    if (inlineResult != null && !needFallback) return inlineResult

    val fb = fallbackAPI(vm.opt("fallback_api"))
    if (fb.isEmpty()) return inlineResult ?: parseVideoModel(vm, vid, seed)
    val parsed = fb.toHttpUrlOrNull() ?: throw ProviderException.upstream("fallback_api 地址无效")
    val host = parsed.host.lowercase()
    val trusted = listOf("fqnovel.com", "snssdk.com", "bytedanceapi.com", "byteimg.com", "pstatp.com")
        .any { host == it || host.endsWith(".$it") }
    if (!trusted) throw ProviderException.upstream("fallback_api 地址不受信任")

    val candidates = LinkedHashSet<String>()
    for (codec in listOf("1", "3")) {
        candidates.add(parsed.newBuilder().setQueryParameter("codec_type", codec).build().toString())
    }
    candidates.add(parsed.toString())

    var bestFallback: HGResolvedVideo? = null
    for (target in candidates) {
        val req = Request.Builder().url(target)
            .header("Accept", "application/json")
            .get()
            .build()
        try {
            playerHttp.newCall(req).execute().use { resp ->
                if (resp.code != 200) return@use
                val data = resp.body?.bytes() ?: return@use
                if (data.isEmpty()) return@use
                val outer = J.parse(data)
                val vi = J.dict(outer.opt("video_info"))
                for (c in listOf(outer.opt("code") ?: outer.opt("Code"), vi.opt("code") ?: vi.opt("Code"))) {
                    if (c != null && J.int(c) != 0) return@use
                }
                val info = J.dict(vi.opt("data"))
                if (info.length() == 0) return@use
                if (!info.has("video_duration") && vm.has("video_duration")) info.put("video_duration", vm.opt("video_duration"))
                if (!info.has("url_expire") && vm.has("url_expire")) info.put("url_expire", vm.opt("url_expire"))
                val r = parseVideoModel(info, vid, keySeed(info) ?: seed)
                if (r.streams.isNotEmpty()) {
                    bestFallback = pickBetterResolved(bestFallback, r)
                }
            }
        } catch (_: Exception) {}
        if (maxStreamHeight(bestFallback) >= 1080) break
    }
    bestFallback?.takeIf { it.streams.isNotEmpty() }?.let { fbRes ->
        if (inlineResult != null && inlineResult.streams.isNotEmpty()) {
            return mergeResolvedStreams(inlineResult, fbRes)
        }
        return fbRes.copy(note = "fallback_api")
    }
    return inlineResult ?: parseVideoModel(vm, vid, seed)
}

private fun HongguoClient.hasByteVC2(vm: JSONObject): Boolean {
    val entries = ArrayList<JSONObject>()
    when (val vl = vm.opt("video_list")) {
        is JSONObject -> { val it = vl.keys(); while (it.hasNext()) { (vl.opt(it.next()) as? JSONObject)?.let { entries.add(it) } } }
        is org.json.JSONArray -> for (i in 0 until vl.length()) (vl.opt(i) as? JSONObject)?.let { entries.add(it) }
    }
    for (v in entries) {
        val meta = J.dict(v.opt("video_meta"))
        val codec = J.firstNonEmpty(J.str(meta.opt("codec_type")), J.str(v.opt("codec_type"))).lowercase()
        if (codec == "bytevc2" || J.str(v.opt("gear_des_key")).lowercase().contains("bytevc2")) return true
    }
    return false
}

private fun HongguoClient.mergeResolvedStreams(a: HGResolvedVideo, b: HGResolvedVideo): HGResolvedVideo {
    val sorted = (a.streams + b.streams).sortedWith(
        compareByDescending<HGStream> { streamHeight(it) }
            .thenByDescending { it.codec == "h264" || it.codec == "avc1" }
            .thenByDescending { it.bitrate }
    )
    val seen = HashSet<String>()
    val streams = ArrayList<HGStream>()
    for (s in sorted) if (seen.add(s.id)) streams.add(s)
    val top = streams.firstOrNull() ?: return a
    return HGResolvedVideo(
        vid = a.vid, url = top.url, key = top.key.ifEmpty { null },
        duration = if (a.duration > 0.0) a.duration else b.duration,
        expiresAt = if (a.expiresAt > 0L) a.expiresAt else b.expiresAt,
        err = null, streams = streams, note = "fallback_api",
    )
}

private fun HongguoClient.fallbackAPI(v: Any?): String {
    return when (v) {
        is String -> {
            if (v.trim().startsWith("{")) {
                try { J.str(JSONObject(v).opt("fallback_api")) } catch (_: Exception) { v }
            } else v
        }
        is org.json.JSONArray -> J.str(v.opt(0))
        is JSONObject -> J.str(v.opt("fallback_api"))
        else -> ""
    }
}

private fun HongguoClient.hasInlineList(vm: JSONObject): Boolean {
    val vl = vm.opt("video_list")
    return when (vl) {
        is JSONObject -> vl.length() > 0
        is org.json.JSONArray -> vl.length() > 0
        else -> false
    }
}

private fun HongguoClient.keySeed(vm: JSONObject): ByteArray? {
    val s = J.str(vm.opt("key_seed")); if (s.isEmpty()) return null
    return Bytes.b64decode(s)
}

internal fun HongguoClient.parseVideoModelImpl(vm: JSONObject, vid: String, keySeed: ByteArray? = null): HGResolvedVideo {
    val duration = J.double(vm.opt("video_duration"))
    val expire = J.int64(vm.opt("url_expire"))
    val entries = ArrayList<JSONObject>()
    when (val vl = vm.opt("video_list")) {
        is JSONObject -> { val it = vl.keys(); while (it.hasNext()) { val k = it.next(); (vl.opt(k) as? JSONObject)?.let { entries.add(it) } } }
        is org.json.JSONArray -> for (i in 0 until vl.length()) (vl.opt(i) as? JSONObject)?.let { entries.add(it) }
    }
    data class Choice(val s: HGStream, val height: Int, val h264: Boolean)
    val choices = ArrayList<Choice>(); var vc2 = 0
    for (v in entries) {
        val meta = J.dict(v.opt("video_meta")); val enc = J.dict(v.opt("encrypt_info"))
        val codec = J.firstNonEmpty(J.str(meta.opt("codec_type")), J.str(v.opt("codec_type"))).lowercase()
        if (codec == "bytevc2" || J.str(v.opt("gear_des_key")).lowercase().contains("bytevc2")) { vc2++; continue }
        val alts = (listOf(v.opt("backup_url")) + J.arr(v.opt("backup_url_list"))).mapNotNull { mediaURL(it, keySeed) }
        val primary = mediaURL(v.opt("main_url"), keySeed) ?: alts.firstOrNull() ?: continue
        var key = ""
        val spade = J.firstNonEmpty(J.str(enc.opt("spade_a")), J.str(v.opt("spade_a")))
        if (spade.isNotEmpty() || J.bool(enc.opt("encrypt")) || J.str(enc.opt("encryption_method")) == "cenc-aes-ctr") {
            key = HGSign.contentKey(spade) ?: continue
        }
        val w = if (J.int(meta.opt("vwidth")) > 0) J.int(meta.opt("vwidth")) else J.int(v.opt("vwidth"))
        val h = if (J.int(meta.opt("vheight")) > 0) J.int(meta.opt("vheight")) else J.int(v.opt("vheight"))
        var height = J.firstNonEmpty(J.str(meta.opt("definition")), J.str(v.opt("definition"))).lowercase().replace("p", "").toIntOrNull() ?: 0
        if (height == 0 && w > 0 && h > 0) height = minOf(w, h)
        if (height == 0) height = qualityMap[J.int(v.opt("quality_type"))]?.replace("p", "")?.toIntOrNull() ?: 0
        val q = if (height > 0) "${height}p" else null
        val size = J.firstPositive(v.opt("size"), v.opt("file_size")).toInt()
        val s = HGStream(
            streamId = "${q ?: ""}|$codec", quality = q, url = primary, key = key, width = w, height = h,
            codec = codec, size = size, bitrate = J.int(v.opt("bitrate")),
            kind = if (key.isEmpty()) HGStreamKind.mp4Clear else HGStreamKind.mp4Cenc,
        )
        choices.add(Choice(s, height, codec == "h264" || codec == "avc1"))
    }
    choices.sortWith(compareByDescending<Choice> { it.height }.thenByDescending { it.h264 }.thenByDescending { it.s.bitrate })
    if (choices.isEmpty()) {
        return HGResolvedVideo(vid, null, null, duration, expire,
            if (entries.isNotEmpty() && vc2 == entries.size) BYTEVC2 else "没有可用的媒体/密钥", emptyList())
    }
    val seen = HashSet<String>(); val streams = ArrayList<HGStream>()
    for (c in choices) if (seen.add(c.s.id)) streams.add(c.s)
    val top = choices.first().s
    return HGResolvedVideo(vid, top.url, top.key.ifEmpty { null }, duration, expire, null, streams)
}

internal fun HongguoClient.mediaURLImpl(value: Any?, seed: ByteArray? = null): String? {
    val raw = J.str(value)
    if (raw.isEmpty()) return null
    if (seed != null) {
        decryptSpadeURL(raw, seed)?.takeIf { it.startsWith("http://") || it.startsWith("https://") }?.let { return it }
    }
    var address = raw
    if (!address.startsWith("http")) {
        Bytes.b64decode(address)?.let { address = String(it, Charsets.UTF_8) }
    }
    return if (address.startsWith("http://") || address.startsWith("https://")) address else null
}

internal fun HongguoClient.decryptSpadeURLImpl(value: String, seed: ByteArray): String? {
    if (value.isEmpty()) return null
    val b = Bytes.b64decode(value) ?: return null
    if (b.size < 5 || b.u(0) != 0xa8 || b.u(2) != 0x01 || b.u(3) != 0x00) return null
    val n = ((b.size - 4) / 16) * 16
    if (n <= 0) return null
    val h1 = Bytes.sha512(seed)
    val h2 = Bytes.sha512(h1 + HGOneShotDevice.KDF_SALT)
    val cipher = Cipher.getInstance("AES/CBC/NoPadding")
    cipher.init(
        Cipher.DECRYPT_MODE,
        SecretKeySpec(h2.copyOfRange(0, 16), "AES"),
        IvParameterSpec(h2.copyOfRange(16, 32)),
    )
    val plain = try { cipher.doFinal(b.copyOfRange(4, 4 + n)) } catch (_: Exception) { return null }
    var end = plain.size
    if (end > 0) {
        val pad = plain.u(end - 1)
        if (pad in 1..16 && pad <= end) end -= pad
    }
    while (end > 0 && plain[end - 1] == 0.toByte()) end--
    return String(plain, 0, end, Charsets.UTF_8)
}

