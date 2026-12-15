package app.iduanju.tg

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.iduanju.core.tg.*
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.security.SecureRandom
import java.util.concurrent.ConcurrentHashMap

/**
 * App-facing TDLib session manager (1:1 port of iOS `TDLibService`).
 * Credentials and the local DB encryption key live in private SharedPreferences (`idj_tdlib`, never exported in backup),
 * and the persistent TDLib database lives under `filesDir/tdlib/{db,files}`.
 */
class TDLibService(
    private val ctx: Context,
    private val makeEngine: () -> TDEngine? = { TDEngineFactory.make() },
    val engineAvailable: Boolean = TDEngineFactory.available,
) {
    private val sp = ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val startMutex = Mutex()

    val baseDir: File = File(ctx.filesDir, "tdlib")

    var authState: TDAuthState by mutableStateOf(initialState())
        private set
    val chats = mutableStateListOf<TDChat>()
    var sensitiveCanChange by mutableStateOf(false)
        private set
    var sensitiveEnabled by mutableStateOf(false)
        private set

    @Volatile private var engine: TDEngine? = null
    @Volatile private var explicitLogout = false
    @Volatile private var restarts = 0

    private val resolvedChannels = ConcurrentHashMap<String, TDChannelInfo>()
    /** Bounded in-memory post cache for TDLib-backed playback (`td:<chatId>:<msgId>` and `tg:<channel>:<msgId>`). */
    private val postCache = ConcurrentHashMap<String, TGPost>()

    private fun initialState(): TDAuthState = when {
        !engineAvailable -> TDAuthState.Unavailable("本构建未内置 TDLib 引擎")
        credentials() == null -> TDAuthState.NeedsCredentials
        hasLocalSession && credentials()?.isValid == true -> TDAuthState.Starting
        else -> TDAuthState.Idle
    }

    private fun onMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else mainHandler.post(block)
    }

    private fun setAuth(next: TDAuthState) {
        onMain { authState = next }
    }

    fun credentials(): TDCredentials? {
        val id = sp.getString(KEY_API_ID, null)?.trim().orEmpty()
        val hash = sp.getString(KEY_API_HASH, null)?.trim().orEmpty()
        return if (id.isNotEmpty() && hash.isNotEmpty()) TDCredentials(id, hash) else null
    }

    fun saveCredentials(c: TDCredentials) {
        sp.edit()
            .putString(KEY_API_ID, c.apiId.trim())
            .putString(KEY_API_HASH, c.apiHash.trim().lowercase())
            .apply()
        if (authState is TDAuthState.NeedsCredentials) setAuth(TDAuthState.Idle)
    }

    fun clearCredentials() {
        sp.edit().remove(KEY_API_ID).remove(KEY_API_HASH).apply()
        if (!authState.isReady) setAuth(TDAuthState.NeedsCredentials)
    }

    private fun databaseKey(): String {
        sp.getString(KEY_DB_KEY, null)?.takeIf { it.isNotEmpty() }?.let { return it }
        val bytes = ByteArray(32)
        SecureRandom().nextBytes(bytes)
        val hex = bytes.joinToString("") { "%02x".format(it) }
        sp.edit().putString(KEY_DB_KEY, hex).apply()
        return hex
    }

    val hasLocalSession: Boolean
        get() = File(baseDir, "db/td.binlog").isFile ||
            File(baseDir, "db/td_test.binlog").isFile ||
            sp.getBoolean(KEY_LOGGED_IN, false)

    /** App launch: silently restore a saved session if one exists on disk. */
    fun bootstrapAsync() {
        scope.launch { bootstrap() }
    }

    suspend fun bootstrap() {
        if (!engineAvailable) return
        if (engine != null) return
        if (!hasLocalSession || credentials()?.isValid != true) {
            if (authState is TDAuthState.Starting) setAuth(if (credentials() == null) TDAuthState.NeedsCredentials else TDAuthState.Idle)
            return
        }
        start()
    }

    suspend fun start() = startMutex.withLock {
        val creds = credentials()?.takeIf { it.isValid }
        if (creds == null) {
            setAuth(TDAuthState.NeedsCredentials)
            return@withLock
        }
        if (engine != null) return@withLock
        val created = makeEngine()
        if (created == null) {
            setAuth(TDAuthState.Unavailable("本构建未内置 TDLib 引擎"))
            return@withLock
        }
        baseDir.mkdirs()
        File(baseDir, "db").mkdirs()
        File(baseDir, "files").mkdirs()
        explicitLogout = false
        created.onState = { st -> applyState(st) }
        engine = created
        setAuth(TDAuthState.Starting)
        try {
            withContext(Dispatchers.IO) { created.start(creds, baseDir, databaseKey()) }
        } catch (t: Throwable) {
            engine = null
            setAuth(TDAuthState.Failed(t.message ?: t.javaClass.simpleName))
        }
    }

    private fun applyState(s: TDAuthState) {
        when (s) {
            is TDAuthState.Ready -> {
                sp.edit().putBoolean(KEY_LOGGED_IN, true).apply()
                restarts = 0
                setAuth(s)
                scope.launch { refreshSensitive() }
            }
            TDAuthState.Closed -> {
                engine = null
                resolvedChannels.clear()
                if (explicitLogout || restarts >= 2) {
                    setAuth(if (credentials() == null) TDAuthState.NeedsCredentials else TDAuthState.Idle)
                } else {
                    restarts += 1
                    scope.launch { start() }
                }
            }
            TDAuthState.WaitPhone -> {
                sp.edit().putBoolean(KEY_LOGGED_IN, false).apply()
                setAuth(s)
            }
            else -> setAuth(s)
        }
    }

    /** Waits while a launch-time restore is in flight (<= timeoutMs). Returns whether TDLib is ready. */
    suspend fun waitUntilSettled(timeoutMs: Long = 12_000L): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (authState.isStarting && System.currentTimeMillis() < deadline) {
            delay(200)
        }
        return authState.isReady
    }

    suspend fun submitPhone(phone: String): String? = runAction { it.sendPhone(phone.trim()) }
    suspend fun submitCode(code: String): String? = runAction { it.sendCode(code.trim()) }
    suspend fun submitPassword(password: String): String? = runAction { it.sendPassword(password) }

    private suspend fun runAction(block: suspend (TDEngine) -> Unit): String? {
        val e = engine ?: return "TDLib 未启动"
        return try {
            withContext(Dispatchers.IO) { block(e) }
            null
        } catch (t: Throwable) {
            t.message ?: t.javaClass.simpleName
        }
    }

    suspend fun logOut() {
        explicitLogout = true
        setAuth(TDAuthState.LoggingOut)
        val e = engine
        if (e != null) runCatching { withContext(Dispatchers.IO) { e.logOut() } }
        engine = null
        resolvedChannels.clear()
        postCache.clear()
        onMain { chats.clear(); sensitiveCanChange = false; sensitiveEnabled = false }
        wipeLocal()
    }

    fun resetLocalSession() {
        explicitLogout = true
        engine = null
        resolvedChannels.clear()
        postCache.clear()
        onMain { chats.clear(); sensitiveCanChange = false; sensitiveEnabled = false }
        wipeLocal()
    }

    private fun wipeLocal() {
        runCatching { baseDir.deleteRecursively() }
        sp.edit().remove(KEY_DB_KEY).putBoolean(KEY_LOGGED_IN, false).apply()
        setAuth(if (credentials() == null) TDAuthState.NeedsCredentials else TDAuthState.Idle)
    }

    suspend fun loadChats() {
        val e = engine ?: return
        if (!authState.isReady) return
        val list = runCatching { withContext(Dispatchers.IO) { e.chats(200) } }.getOrNull() ?: return
        onMain {
            chats.clear()
            chats.addAll(list)
        }
    }

    suspend fun refreshSensitive() {
        val e = engine ?: return
        if (!authState.isReady) return
        val (canChange, enabled) = runCatching { withContext(Dispatchers.IO) { e.sensitiveContent() } }.getOrDefault(false to false)
        onMain {
            sensitiveCanChange = canChange
            sensitiveEnabled = enabled
        }
    }

    suspend fun setSensitive(enabled: Boolean) {
        val e = requireReady()
        withContext(Dispatchers.IO) { e.setSensitiveContent(enabled) }
        onMain { sensitiveEnabled = enabled }
    }

    private fun requireReady(): TDEngine {
        val e = engine
        if (e == null || !authState.isReady) throw TDException.NotLoggedIn()
        return e
    }

    suspend fun channel(username: String): TDChannelInfo {
        val key = username.lowercase()
        resolvedChannels[key]?.let { return it }
        val info = withContext(Dispatchers.IO) { requireReady().resolve(username) }
        resolvedChannels[key] = info
        return info
    }

    data class ChannelPageResult(val info: TDChannelInfo, val posts: List<TGPost>, val before: Int?)

    suspend fun channelPage(username: String, before: Int?, query: String? = null): ChannelPageResult {
        val info = channel(username)
        val e = requireReady()
        val fromId = before?.let { TDMsgId.td(it) } ?: 0L
        val list = withContext(Dispatchers.IO) {
            if (!query.isNullOrBlank()) e.search(info.chatId, username, query, fromId, 30)
            else e.history(info.chatId, username, fromId, 30)
        }
        cachePosts(list)
        if (list.isEmpty() && before == null && info.restriction.isNotEmpty()) {
            throw TDException.Restricted(username, info.restriction)
        }
        val nextBefore = list.minOfOrNull { it.msgId }
        return ChannelPageResult(info, list, nextBefore)
    }

    suspend fun history(chatId: Long, channel: String, before: Int = 0): List<TGPost> {
        val list = withContext(Dispatchers.IO) {
            requireReady().history(chatId, channel, if (before == 0) 0L else TDMsgId.td(before), 30)
        }
        cachePosts(list, chatId)
        return list
    }

    suspend fun search(chatId: Long, channel: String, query: String, before: Int = 0): List<TGPost> {
        val list = withContext(Dispatchers.IO) {
            requireReady().search(chatId, channel, query, if (before == 0) 0L else TDMsgId.td(before), 30)
        }
        cachePosts(list, chatId)
        return list
    }

    suspend fun startBot(link: TGBotLink): List<TGPost> {
        val list = withContext(Dispatchers.IO) { requireReady().startBot(link.bot, link.payload, 20_000L) }
        cachePosts(list)
        return list
    }

    suspend fun checkInvite(inviteLink: String): TDInviteInfo {
        if (authState.isStarting) waitUntilSettled()
        return withContext(Dispatchers.IO) { requireReady().checkInvite(inviteLink) }
    }

    suspend fun joinInvite(inviteLink: String): TDChat {
        if (authState.isStarting) waitUntilSettled()
        val chat = withContext(Dispatchers.IO) { requireReady().joinInvite(inviteLink) }
        onMain {
            val idx = chats.indexOfFirst { it.id == chat.id }
            if (idx >= 0) chats[idx] = chat else chats.add(0, chat)
        }
        return chat
    }

    suspend fun resolvePost(channel: String, msgId: Int): TGPost? {
        if (authState.isStarting) waitUntilSettled()
        val e = requireReady()
        val info = runCatching { channel(channel) }.getOrNull()
        val direct = withContext(Dispatchers.IO) {
            runCatching { e.getPost(info?.chatId ?: 0L, channel, msgId) }.getOrNull()
        }
        if (direct != null) {
            cachePosts(listOf(direct), info?.chatId)
            return direct
        }
        val page = runCatching { channelPage(channel, before = msgId + 1) }.getOrNull()
        val found = page?.posts?.firstOrNull { it.msgId == msgId }
            ?: runCatching { channelPage(channel, before = null) }.getOrNull()?.posts?.firstOrNull { it.msgId == msgId }
        if (found != null) cachePosts(listOf(found), info?.chatId)
        return found
    }

    /** Resolves either a public `tg:<channel>:<msgId>:<idx>` or private `td:<chatId>:<msgId>:<idx>` post via TDLib and caches it. */
    suspend fun resolvePost(sid: String): TGPost? {
        val parts = TGVideo.parseSid(sid) ?: return null
        if (!parts.isTd) return resolvePost(parts.target, parts.msgId)
        val chatId = parts.target.toLongOrNull() ?: return null
        if (authState.isStarting) waitUntilSettled()
        val e = requireReady()
        val channelTag = "td$chatId"
        val direct = withContext(Dispatchers.IO) {
            runCatching { e.getPost(chatId, channelTag, parts.msgId) }.getOrNull()
        }
        if (direct != null) {
            cachePosts(listOf(direct), chatId)
            return direct
        }
        val page = runCatching { history(chatId, channelTag, before = parts.msgId + 1) }.getOrNull()
        val found = page?.firstOrNull { it.msgId == parts.msgId }
            ?: runCatching { history(chatId, channelTag, before = 0) }.getOrNull()?.firstOrNull { it.msgId == parts.msgId }
        if (found != null) cachePosts(listOf(found), chatId)
        return found
    }

    suspend fun file(ref: String, userDownload: Boolean = false): File {
        if (authState.isStarting) waitUntilSettled()
        val parsed = TDFileRef.parse(ref) ?: throw IllegalArgumentException("无效的 TDLib 文件地址：$ref")
        val e = requireReady()
        if (userDownload) TDFullDownloads.begin(parsed.id)
        try {
            return withContext(Dispatchers.IO) { e.download(parsed.id) }
        } finally {
            if (userDownload) TDFullDownloads.end(parsed.id)
        }
    }

    suspend fun streamSource(): TDFileStreamSource {
        if (authState.isStarting) waitUntilSettled()
        return requireReady()
    }

    fun cachePosts(posts: List<TGPost>, chatId: Long? = null) {
        if (postCache.size > 1200) postCache.clear()
        for (p in posts) {
            postCache["tg:${p.channel.lowercase()}:${p.msgId}"] = p
            if (chatId != null) postCache["td:$chatId:${p.msgId}"] = p
        }
    }

    fun cachedPost(sid: String): TGPost? {
        val prefix = when {
            sid.startsWith("tg:") -> "tg:"
            sid.startsWith("td:") -> "td:"
            else -> return null
        }
        val parts = sid.removePrefix(prefix).split(":")
        if (parts.size < 2) return null
        val key = "$prefix${parts[0].lowercase()}:${parts[1]}"
        return postCache[key]
    }

    companion object {
        private const val PREFS_NAME = "idj_tdlib"
        private const val KEY_API_ID = "api_id"
        private const val KEY_API_HASH = "api_hash"
        private const val KEY_DB_KEY = "db_key"
        private const val KEY_LOGGED_IN = "logged_in"
    }
}
