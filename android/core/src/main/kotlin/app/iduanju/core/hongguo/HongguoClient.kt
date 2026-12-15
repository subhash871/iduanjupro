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

/**
 * Direct-to-upstream port of iOS HongguoClient (rank / detail / resolve).
 * Soft reject = HTTP 200 + 0 bytes. Player session uses Proxy.NO_PROXY.
 */
object HGNet {
    @Volatile var playerUsesSystemProxy: Boolean = false
    /** Optional test-only HTTP client override (e.g. binding to physical NIC when a host TUN VPN is active). */
    @Volatile var clientOverride: OkHttpClient? = null
}

class HongguoClient(
    val dataDir: File,
    internal val http: OkHttpClient = HGNet.clientOverride ?: HGDevice.defaultHttp(),
) {
    private val playerHttpDirect: OkHttpClient = OkHttpClient.Builder()
        .proxy(Proxy.NO_PROXY)
        .cookieJar(CookieJar.NO_COOKIES)
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()
    private val playerHttpSystem: OkHttpClient = playerHttpDirect.newBuilder().proxy(null).build()
    /** iOS parity: the player session bypasses proxies. [HGNet.playerUsesSystemProxy] is a developer escape hatch (emulator egress). */
    internal val playerHttp: OkHttpClient
        get() = HGNet.clientOverride ?: if (HGNet.playerUsesSystemProxy) playerHttpSystem else playerHttpDirect

    init { HGDetailExtras.parser = this }

    @Volatile internal var device: HGDevice? = null
    /** Diagnostics: which identity served the last successful pure resolve (override / registered / mint). */
    @Volatile var lastPureRoute: String = ""
    internal val vmDeviceId = vmID()
    internal val vmInstallId = vmID()
    internal val resolveCache = LinkedHashMap<String, Pair<HGResolvedVideo, Long>>()

    init {
        dataDir.mkdirs()
        HGPlayerDevice.storageDir = dataDir
        HGProtocol.load(dataDir)
        HGProtocol.refreshAsync(http, dataDir)
    }

    companion object {
        internal const val UA = HGDevice.ua
        internal const val URL_BATCH = "https://api5-normal-sinfonlinea.fqnovel.com/novel/player/multi_video_model/player/v1?"
        internal const val URL_BATCH_ABOFF = "https://api5-normal-sinfonlinea.fqnovel.com/novel/player/multi_video_model/v1?"
        internal const val URL_DETAIL = "https://api5-normal-sinfonlinea.fqnovel.com/novel/player/multi_video_detail/preload/v1?"
        internal const val URL_BOOK_DIR = "https://api5-normal-sinfonlinea.fqnovel.com/reading/bookapi/directory/all_items/v?"
        const val URL_RANK_CELL = "https://api5-normal-sinfonlinec.fqnovel.com/reading/bookapi/bookmall/cell/change/v:version/?"
        internal const val URL_PLAN = "https://api5-normal-sinfonlineb.fqnovel.com/reading/bookapi/plan/v?"
        internal const val URL_VIDEO_MODEL = "https://api5-normal-sinfonlineb.fqnovel.com/novel/player/video_model/v1/"
        internal const val VIDEO_MODEL_UA =
            "com.phoenix.read/73532 (Linux; U; Android 16; zh_CN; 25053RT47C; Build/BP2A.250605.031.A3; Cronet/TTNetVersion:04657795 2026-01-23 QuicVersion:c67e9834 2025-09-08)"
        internal const val PURE_HOST = "api5-normal-sinfonlinea.fqnovel.com"
        internal const val PURE_PATH = "/novel/player/video_model/v1/"
        internal const val PURE_VN = "7.3.9.32"
        internal const val PURE_VC = "73932"
        internal const val PURE_UA =
            "com.phoenix.read/73932 (Linux; U; Android 14; zh_CN; 23127PN0CC; Build/UKQ1.230804.001; Cronet/TTNetVersion:8d40f833 2026-03-03 QuicVersion:21ac1950 2025-11-18)"
        internal const val V5_UA =
            "com.phoenix.read/74732 (Linux; U; Android 16; zh_CN; 25053RT47C; Build/BP2A.250605.031.A3; Cronet/TTNetVersion:8d40f833 2026-03-03 QuicVersion:21ac1950 2025-11-18)"
        internal const val SINGLE_V5_PATH = "/novel/player/video_model/v1/"
        internal val SINGLE_V5_EXTRA_HOSTS = listOf("api5-normal-hl.fqnovel.com", "api5-normal-lf.fqnovel.com")
        internal const val BYTEVC2 = "该集仅返回 ByteVC2 编码，Android 无法解码"
        internal const val RESOLVE_TTL_MS = 180_000L
        @Volatile internal var preferredBatchABOff = true
        private fun vmID(): String { val r = java.util.concurrent.ThreadLocalRandom.current().nextLong(0, 8_000_000_000_000_000_000L); return (1_000_000_000_000_000_000L + kotlin.math.abs(r)).toString() }
        fun nowMs() = System.currentTimeMillis()

        internal val rankSelected = mapOf(
            HGRankGenre.all to "all", HGRankGenre.human to "human",
            HGRankGenre.comic to "comic_series_rank", HGRankGenre.ai to "ai_playlet",
        )
        internal val rankSubIds = mapOf(
            HGRankGenre.all to mapOf(
                HGRankSub.subscribe to "ranklist_subscribe", HGRankSub.recommend to "ranklist_hot_sc",
                HGRankSub.hot to "ranklist_hot_play_sc", HGRankSub.zhenguo to "ranklist_prestige",
                HGRankSub.new to "ranklist_new_rank_sc", HGRankSub.mustWatch to "ranklist_must_watch",
                HGRankSub.followed to "ranklist_followed", HGRankSub.hotSearch to "ranklist_hot_search_sc",
            ),
            HGRankGenre.human to mapOf(
                HGRankSub.recommend to "human_hot_sc", HGRankSub.hot to "human_hot_play",
                HGRankSub.new to "human_new_rank", HGRankSub.hotSearch to "human_hot_search",
                HGRankSub.mustWatch to "human_must_watch", HGRankSub.followed to "human_followed",
            ),
            HGRankGenre.comic to mapOf(
                HGRankSub.recommend to "comic_series_hot_rank", HGRankSub.hot to "comic_series_hot_play",
                HGRankSub.new to "comic_series_new_rank", HGRankSub.hotSearch to "comic_series_hot_search",
            ),
            HGRankGenre.ai to mapOf(
                HGRankSub.recommend to "ai_playlet_hot_sc", HGRankSub.hot to "ai_playlet_hot_play",
                HGRankSub.new to "ai_playlet_new_rank", HGRankSub.mustWatch to "ai_playlet_must_watch",
                HGRankSub.followed to "ai_playlet_followed", HGRankSub.hotSearch to "ai_playlet_hot_search",
            ),
        )
        internal val qualityMap = mapOf(1 to "1080p", 10 to "720p", 20 to "540p", 30 to "480p", 40 to "360p")
    }

    internal class PlayerEmptyBody : Exception("HTTP 200 empty (soft reject)")

    private val deviceLock = Any()

    /** Serialized: the player and next-episode prefetch run on different threads and must not register twice. */
    fun ensureDevice(): HGDevice {
        device?.let { return it }
        synchronized(deviceLock) {
            device?.let { return it }
            HGDevice.load(dataDir)?.let { device = it; return it }
            // device_register occasionally answers device_id 0 (seen right after a burst); one short retry.
            val d = try { HGDevice.register(http, dataDir) } catch (e: Exception) {
                Thread.sleep(2000); HGDevice.register(http, dataDir)
            }
            device = d
            return d
        }
    }

    fun resetDevice() {
        synchronized(deviceLock) { device = null; HGDevice.reset(dataDir) }
        synchronized(this) {
            playerIdentity = null
            playerRejected.clear()
            playerBlockedUntil = 0L
            HGOneShotDevice.reset(dataDir)
        }
        synchronized(resolveCache) { resolveCache.clear() }
    }

    @Volatile private var lastAutoReregisterMs = 0L
    private val autoReregisterMinIntervalMs = 30_000L

    internal fun hasPureOverride(): Boolean =
        HGPlayerDevice.overrideProvider?.invoke()?.let { it.first.isNotEmpty() && it.second.isNotEmpty() } == true

    /**
     * Proactive renewal before video_model: a registered device only plays for ~10 min after device_register, so a
     * device restored on a cold start (or kept across a long session) is already dead. Same as tapping 「重置」.
     */
    internal fun refreshDeviceIfStaleForPlayback() {
        if (hasPureOverride()) return
        val old: HGDevice
        synchronized(deviceLock) {
            old = (device ?: HGDevice.load(dataDir)) ?: return
            if (!old.isStaleForPlayback) return
            val now = System.currentTimeMillis()
            if (now - lastAutoReregisterMs < autoReregisterMinIntervalMs) return
            lastAutoReregisterMs = now
            device = null; HGDevice.reset(dataDir)
        }
        runCatching { ensureDevice() }.onSuccess {
            System.err.println("[HG] device …${old.deviceId.takeLast(4)} stale -> re-registered …${it.deviceId.takeLast(4)}")
        }
    }

    /**
     * Automatic 「重置红果设备注册」: video_model soft-rejects (HTTP 200 + 0 bytes) a registered device after it has
     * been used for a while, and nothing renewed it, so every later play came back empty until a manual reset.
     * Drops the device only if it is still the one that failed (prefetch may already have replaced it); throttled.
     * Returns true when a different, usable device is now in place.
     */
    internal fun reregisterAfterSoftReject(failedDid: String): Boolean {
        if (hasPureOverride()) return false                    // user-pinned device: never replace it
        synchronized(deviceLock) {
            val cur = device ?: HGDevice.load(dataDir)
            if (cur != null && cur.deviceId != failedDid) return true
            val now = System.currentTimeMillis()
            if (now - lastAutoReregisterMs < autoReregisterMinIntervalMs) return false
            lastAutoReregisterMs = now
            device = null; HGDevice.reset(dataDir)
        }
        return try {
            val d = ensureDevice()
            System.err.println("[HG] soft reject on device …${failedDid.takeLast(4)} -> re-registered …${d.deviceId.takeLast(4)}")
            d.deviceId != failedDid
        } catch (e: Exception) {
            System.err.println("[HG] auto re-register failed: $e"); false
        }
    }

    internal fun playerQuery(rt: Long): String =
        HGPlayerDevice.queryPart() +
            "&ac=wifi&channel=ry_hongguo_offlinestore_04&aid=8662&app_name=novelread" +
            "&version_code=72133&version_name=7.2.133&device_platform=android&os=android&ssmix=a&device_type=EML-AL00&device_brand=HUAWEI" +
            "&language=zh&os_api=29&os_version=10&manifest_version_code=72133&resolution=1080*2340&dpi=480&update_version_code=72133&_rticket=$rt"

    /** Which identity the detail preload carries: override > registered list device ("registered") or minted ("mint"). */
    @Volatile var detailIdentity: String = "registered"
    @Volatile var lastDetailRoute: String = ""

    private fun detailIdsPart(): String {
        HGPlayerDevice.overrideProvider?.invoke()?.let { (d, i) -> if (d.isNotEmpty() && i.isNotEmpty()) return "iid=$i&device_id=$d" }
        if (detailIdentity == "oneshot") HGOneShotDevice.register(http)?.let { return "iid=${it.iid}&device_id=${it.did}" }
        if (detailIdentity == "registered") {
            val d = try { ensureDevice() } catch (_: Exception) { null }
            if (d != null) return "iid=${d.iid}&device_id=${d.deviceId}"
        }
        return HGPlayerDevice.queryPart()
    }

    internal fun detailQuery(rt: Long): String =
        detailIdsPart() +
            "&ac=wifi&channel=ry_hongguo_offlinestore_04&aid=8662&app_name=novelread" +
            "&version_code=73332&version_name=7.3.3.32&device_platform=android&os=android&ssmix=a&device_type=sdk_gphone64_arm64&device_brand=google" +
            "&language=en&os_api=35&os_version=15&manifest_version_code=73332&resolution=1080*2400&dpi=420&update_version_code=73332" +
            "&_rticket=$rt&host_abi=arm64-v8a&dragon_device_type=phone&pv_player=73332&compliance_status=0&need_personal_recommend=1" +
            "&player_so_load=1&is_android_pad_screen=0&rom_version=sdk_gphone64_arm64-userdebug+15+AE3A.240806.043+12960925+dev-keys" +
            "&cdid=22daeba8-ef23-4742-abbe-c41bc3d6d4c8"

    fun listQuery(d: HGDevice, rt: Long): String {
        val vc = HGDevice.versionCode
        return "iid=${d.iid}&device_id=${d.deviceId}&ac=wifi&channel=ry_hongguo_offlinestore_04&aid=8662&app_name=novelread" +
            "&version_code=$vc&version_name=${HGDevice.appVersion}&device_platform=android&os=android&ssmix=a" +
            "&device_type=sdk_gphone64_arm64&device_brand=google&language=zh&os_api=35&os_version=15" +
            "&manifest_version_code=$vc&resolution=1080*2400&dpi=420&update_version_code=$vc&_rticket=$rt" +
            "&host_abi=arm64-v8a&dragon_device_type=phone&pv_player=$vc&compliance_status=0&need_personal_recommend=1&player_so_load=1" +
            "&is_android_pad_screen=0&rom_version=sdk_gphone64_arm64-userdebug+15+AE3A.240806.043+12960925+dev-keys&cdid=${d.cdid}"
    }

    internal fun commonHeaders(rb: Request.Builder) {
        rb.header("User-Agent", UA)
            .header("Accept", "application/json; charset=utf-8")
            .header("x-ss-dp", "8662").header("comment-source", "1506").header("lc", "101")
            .header("sdk-version", "2").header("passport-sdk-version", "5051452")
            .header("x-vc-bdturing-sdk-version", "4.0.3.cn")
            .header("x-tt-store-region", "cn-cq").header("x-tt-store-region-src", "did")
            .header("x-xs-from-web", "0")
            .header("x-reading-request", "${nowMs()}-${(100_000_000..999_999_999).random()}")
    }

    internal fun send(req: Request, retries: Int = 2): JSONObject {
        val tls = HGTlsAttempt()
        var last: Exception = ProviderException.upstream("请求失败")
        for (i in 0..retries) {
            if (i > 0) Thread.sleep(i * 800L)
            try {
                val resp = http.newCall(req).execute()
                val data = try { resp.body?.bytes() ?: ByteArray(0) } finally { resp.close() }
                if (data.isEmpty()) {
                    last = ProviderException.upstream("HTTP ${resp.code} 空响应（上游软拒绝）")
                    continue
                }
                return J.parse(data)
            } catch (e: Exception) {
                tls.record(e)
                last = e
            }
        }
        throw tls.failure() ?: last
    }

    fun list(url: String, method: String = "GET", signed: Boolean = false): JSONObject {
        val rb = Request.Builder().url(url)
        if (method == "POST") rb.post(ByteArray(0).toRequestBody(null)) else rb.get()
        commonHeaders(rb)
        if (signed) {
            val d = device ?: throw ProviderException.invalid("device")
            for ((k, v) in HGSign.fullHeaders(url, d)) rb.header(k, v)
        }
        return send(rb.build())
    }

    internal fun gzip(body: ByteArray): ByteArray {
        val bos = ByteArrayOutputStream()
        GZIPOutputStream(bos).use { it.write(body) }
        return bos.toByteArray()
    }

    internal fun postJSON(base: String, query: String, body: ByteArray, retries: Int = 2): JSONObject {
        val gz = gzip(body)
        val now = nowMs()
        val rb = Request.Builder().url(base + query)
            .post(gz.toRequestBody("application/json; charset=utf-8".toMediaType()))
        commonHeaders(rb)
        rb.header("Accept", "application/json; charset=utf-8,application/x-protobuf")
            .header("x-ss-req-ticket", now.toString())
            .header("Content-Encoding", "gzip")
            .header("x-ss-stub", Bytes.hex(Bytes.md5(gz)).uppercase())
        return send(rb.build(), retries)
    }

    internal fun ok(j: JSONObject, what: String): JSONObject {
        val code = J.str(j.opt("code"))
        if (code != "0") throw ProviderException.upstream("$what code=$code ${J.str(j.opt("message"))}")
        return J.dict(j.opt("data"))
    }


    // ---- catalog / detail / resolve state ----
    @Volatile internal var lastSearchQuery = ""
    @Volatile internal var lastSearchAt = 0L
    @Volatile internal var searchEntered = false
    internal val panelCache = java.util.concurrent.ConcurrentHashMap<String, Pair<Long, HGPanel>>()
    internal val categoryPath = "/reading/distribution/category/landpage/v:version/"
    internal val detailPool = java.util.concurrent.Executors.newCachedThreadPool { r ->
        Thread(r, "hg-detail").apply { isDaemon = true }
    }
    internal val resolveLocks = java.util.concurrent.ConcurrentHashMap<String, Any>()
    internal val identityLock = Any()
    internal val preloadHostsCursor = java.util.concurrent.atomic.AtomicReference<String?>(null)
    internal val singleHostsCursor = java.util.concurrent.atomic.AtomicReference<String?>(null)
    internal var playerIdentity: HGOneShotDevice.Identity? = null
    internal var playerRegisteredAt = 0L
    internal var playerRejected = mutableSetOf<String>()
    internal var playerBlockedUntil = 0L
    internal var playerTimeOffset = 0L
    internal var playerClockAfter = 0L

    @Synchronized internal fun signingMillis(): Long = signingMillisImpl()

    // ---- public / internal API delegators (preserving 100% caller compatibility) ----
    fun rank(sub: HGRankSub, genre: HGRankGenre, offset: Int = 0, seenIds: List<String> = emptyList()): HGPage =
        rankImpl(sub, genre, offset, seenIds)

    fun search(q: String, contentFilter: HGContentFilter = HGContentFilter.all, cursor: String? = null): HGPage =
        searchImpl(q, contentFilter, cursor)

    fun panel(genre: String = ""): HGPanel = panelImpl(genre)

    fun category(filterIds: List<String>, offset: Int = 0, sessionId: String? = null, seenIds: List<String> = emptyList()): HGPage =
        categoryImpl(filterIds, offset, sessionId, seenIds)

    internal fun categoryBody(selection: Map<String, List<String>>, offset: Int, session: String, seen: List<String>, panel: Boolean): ByteArray =
        categoryBodyImpl(selection, offset, session, seen, panel)

    internal fun categorySelection(panel: HGPanel, filterIds: List<String>): Map<String, List<String>> =
        categorySelectionImpl(panel, filterIds)

    fun detail(seriesId: String, web: Boolean = true): HGSeriesDetail = detailImpl(seriesId, web)

    internal fun normalizeSeasonEpisodes(raw: List<HGEpisode>): List<HGEpisode> = normalizeSeasonEpisodesImpl(raw)

    fun resolve(vid: String, force: Boolean = false): HGResolvedVideo = resolveImpl(vid, force)

    fun resolveFresh(vid: String): HGResolvedVideo = resolveFreshImpl(vid)

    fun probePure(vid: String, level: Int, did: String, iid: String, cdid: String? = null, openudid: String? = null): String =
        probePureImpl(vid, level, did, iid, cdid, openudid)

    fun materialize(vm: JSONObject, vid: String): HGResolvedVideo = materializeImpl(vm, vid)

    fun parseVideoModel(vm: JSONObject, vid: String, keySeed: ByteArray? = null): HGResolvedVideo =
        parseVideoModelImpl(vm, vid, keySeed)

    fun mediaURL(value: Any?, seed: ByteArray? = null): String? = mediaURLImpl(value, seed)

    internal fun decryptSpadeURL(value: String, seed: ByteArray): String? = decryptSpadeURLImpl(value, seed)

    fun celebrityProfile(id: String): HGActorProfile = celebrityProfileImpl(id)

    fun celebrityWorks(id: String): HGActorWorks = celebrityWorksImpl(id)

    fun looksSID(s: String): Boolean = s.length in 15..25 && s.all { it.isDigit() }

    fun firstID(m: JSONObject, vararg keys: String): String = firstIDImpl(m, *keys)

    fun parseVideoData(vd: JSONObject): HGSeries = parseVideoDataImpl(vd)

    fun celebrities(vd: JSONObject): List<String> = celebritiesImpl(vd)

    fun names(vararg vals: Any?): List<String> = namesImpl(*vals)
}
