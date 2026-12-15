package app.iduanju.tg

import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import android.content.Context
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import app.iduanju.core.tg.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import org.json.JSONArray

/** Subscribed public channels + cached pages + TDLib fallback (iOS TGStore, key stv.tg.channels). No channels are preset on Android. */
class TGStore(ctx: Context) {
    enum class Backend { web, tdlib }

    private val sp = ctx.getSharedPreferences("idj", Context.MODE_PRIVATE)
    val client = TGClient(base = sp.getString(BASE_URL, null)?.trim()?.trimEnd('/')?.ifEmpty { "https://t.me" } ?: "https://t.me")
    val channels = mutableStateListOf<TGChannel>()
    val posts = mutableStateMapOf<String, List<TGPost>>()
    val before = mutableStateMapOf<String, Int?>()
    val backend = mutableStateMapOf<String, Backend>()
    val errors = mutableStateMapOf<String, String>()
    val needsTDLogin = mutableStateListOf<String>()
    val tdRestricted = mutableStateListOf<String>()
    val loading = mutableStateListOf<String>()

    var baseUrl by androidx.compose.runtime.mutableStateOf(sp.getString(BASE_URL, "").orEmpty())
        private set

    fun updateBaseUrl(raw: String) {
        val cleaned = raw.trim().trimEnd('/')
        baseUrl = cleaned
        sp.edit().putString(BASE_URL, cleaned).apply()
        client.base = cleaned.ifEmpty { "https://t.me" }
    }

    init { runCatching { val a = JSONArray(sp.getString(KEY, "[]")); for (i in 0 until a.length()) channels.add(TGChannel.fromJSON(a.getJSONObject(i))) } }
    private fun save() = sp.edit().putString(KEY, JSONArray(channels.map { it.toJSON() }).toString()).apply()

    fun channel(name: String) = channels.firstOrNull { it.id == name.lowercase() }
    fun visible(adult: Boolean) = channels.filter { adult || !it.isAdult }
    fun add(raw: String, adult: Boolean = false): TGChannel? {
        val u = TGChannel.normalize(raw) ?: return null
        channel(u)?.let { return it }
        return TGChannel(u, isAdult = adult).also { channels.add(it); save() }
    }
    fun upsertMeta(info: TGChannel) {
        val idx = channels.indexOfFirst { it.id == info.id }
        if (idx >= 0) {
            val cur = channels[idx]
            val next = cur.copy(
                title = info.title.ifEmpty { cur.title },
                avatar = info.avatar.ifEmpty { cur.avatar },
                subscribers = info.subscribers.ifEmpty { cur.subscribers },
                about = info.about.ifEmpty { cur.about },
            )
            if (next != cur) {
                channels[idx] = next
                save()
            }
        }
    }
    fun remove(id: String) {
        channels.removeAll { it.id == id }
        posts.remove(id); before.remove(id); backend.remove(id); errors.remove(id)
        needsTDLogin.remove(id); tdRestricted.remove(id)
        save()
    }

    fun findPost(sid: String): TGPost? {
        if (!sid.startsWith("tg:")) return null
        val parts = sid.removePrefix("tg:").split(":")
        if (parts.size < 2) return null
        val chId = parts[0].lowercase()
        val msgId = parts[1].toIntOrNull() ?: return null
        return posts[chId]?.firstOrNull { it.msgId == msgId }
    }

    fun replacePost(p: TGPost) {
        val chId = p.channel.lowercase()
        val list = posts[chId] ?: return
        val idx = list.indexOfFirst { it.msgId == p.msgId }
        if (idx >= 0) {
            val old = list[idx]
            val next = if (p.channel != old.channel) p.copy(channel = old.channel) else p
            val copy = list.toMutableList()
            copy[idx] = next
            posts[chId] = copy
        }
    }

    /** Merged newest-first feed. */
    fun feed(only: String?, adult: Boolean): List<TGPost> =
        visible(adult).filter { only == null || it.id == only }.flatMap { posts[it.id].orEmpty() }.filter { !it.isService }.sortedByDescending { it.date }
    fun hasMore(only: String?, adult: Boolean) = visible(adult).any { (only == null || it.id == only) && before[it.id] != null }

    suspend fun refresh(only: String?, adult: Boolean) = load(only, adult, more = false)
    suspend fun loadMore(only: String?, adult: Boolean) = load(only, adult, more = true)

    private suspend fun load(only: String?, adult: Boolean, more: Boolean) = coroutineScope {
        val td = runCatching { app.iduanju.IdjApp.instance.tdlib }.getOrNull()
        visible(adult).filter { (only == null || it.id == only) && it.id !in loading && (!more || before[it.id] != null) }.map { c ->
            async {
                loading.add(c.id)
                try {
                    val cursor = if (more) before[c.id] else null
                    val tdReady = td != null && td.waitUntilSettled()
                    if (tdReady && td != null) {
                        val tdOk = loadViaTDLib(td, c, cursor, more)
                        if (!tdOk && c.previewUnavailable == null && c.id !in tdRestricted) {
                            loadViaWeb(c, cursor, more, tdFallbackError = errors[c.id])
                        }
                    } else {
                        loadViaWeb(c, cursor, more, tdFallbackError = null)
                    }
                } finally {
                    loading.remove(c.id)
                }
            }
        }.awaitAll()
    }

    private suspend fun loadViaWeb(c: TGChannel, cursor: Int?, more: Boolean, tdFallbackError: String?) {
        try {
            val p = withContext(Dispatchers.IO) { client.page(c.username, cursor) }
            p.info?.let { i ->
                val idx = channels.indexOfFirst { it.id == c.id }
                if (idx >= 0) {
                    channels[idx] = channels[idx].copy(
                        title = i.title, avatar = i.avatar, subscribers = i.subscribers, about = i.about,
                        previewUnavailable = null,
                    )
                    save()
                }
            }
            val old = if (more) posts[c.id].orEmpty() else emptyList()
            posts[c.id] = (old + p.posts).distinctBy { it.msgId }.sortedByDescending { it.msgId }
            before[c.id] = p.before
            backend[c.id] = Backend.web
            errors.remove(c.id)
            needsTDLogin.remove(c.id)
            tdRestricted.remove(c.id)
        } catch (webErr: Exception) {
            val msg = webErr.message ?: "加载失败"
            val previewBlocked = "网页预览不可用" in msg
            if (previewBlocked) {
                val idx = channels.indexOfFirst { it.id == c.id }
                if (idx >= 0 && channels[idx].previewUnavailable == null) {
                    channels[idx] = channels[idx].copy(previewUnavailable = msg)
                    save()
                }
            }
            if (tdFallbackError != null) {
                errors[c.id] = tdFallbackError
            } else {
                if (c.id !in needsTDLogin) needsTDLogin.add(c.id)
                errors[c.id] = if (previewBlocked) "$msg 登录 TDLib 后可直接在此读取。" else msg
            }
        }
    }

    /** Returns true when TDLib handled the request definitively (either succeeded, or returned a definite restriction/private error). */
    private suspend fun loadViaTDLib(td: TDLibService, c: TGChannel, cursor: Int?, more: Boolean): Boolean {
        return try {
            val r = td.channelPage(c.username, cursor)
            val old = if (more) posts[c.id].orEmpty() else emptyList()
            posts[c.id] = (old + r.posts).distinctBy { it.msgId }.sortedByDescending { it.msgId }
            before[c.id] = r.before
            backend[c.id] = Backend.tdlib
            errors.remove(c.id)
            needsTDLogin.remove(c.id)
            tdRestricted.remove(c.id)
            val idx = channels.indexOfFirst { it.id == c.id }
            if (idx >= 0) {
                val cur = channels[idx]
                val nextTitle = if (cur.title.isEmpty() || cur.title == cur.username) r.info.title else cur.title
                val nextSubs = if (cur.subscribers.isEmpty() && r.info.memberCount > 0) "${r.info.memberCount} subscribers" else cur.subscribers
                if (nextTitle != cur.title || nextSubs != cur.subscribers) {
                    channels[idx] = cur.copy(title = nextTitle, subscribers = nextSubs)
                    save()
                }
            }
            true
        } catch (e: TDException.Restricted) {
            errors[c.id] = e.message.orEmpty()
            if (c.id !in tdRestricted) tdRestricted.add(c.id)
            true
        } catch (e: TDException.PrivateChannel) {
            errors[c.id] = e.message.orEmpty()
            true
        } catch (e: TDException.NotFound) {
            errors[c.id] = e.message.orEmpty()
            true
        } catch (e: TDException.NotLoggedIn) {
            errors[c.id] = e.message.orEmpty()
            if (c.id !in needsTDLogin) needsTDLogin.add(c.id)
            false
        } catch (e: Exception) {
            errors[c.id] = "TDLib：${e.message ?: e.javaClass.simpleName}"
            false
        }
    }

    // MARK: blocklist (iOS TGFilter / TGRule)
    val rules = mutableStateListOf<TGRule>().also { l -> runCatching { val a = JSONArray(sp.getString(RULES, "[]")); for (i in 0 until a.length()) l.add(TGRule.fromJSON(a.getJSONObject(i))) } }
    var mode by androidx.compose.runtime.mutableStateOf(runCatching { TGFilterMode.valueOf(sp.getString(MODE, "fold")!!) }.getOrDefault(TGFilterMode.fold))
        private set
    var heuristics by androidx.compose.runtime.mutableStateOf(sp.getBoolean(HEUR, true))
        private set
    private fun saveRules() = sp.edit().putString(RULES, JSONArray(rules.map { it.toJSON() }).toString()).putString(MODE, mode.name).putBoolean(HEUR, heuristics).apply()
    fun addRule(r: TGRule) { if (r.pattern.isBlank() || rules.any { it.kind == r.kind && it.pattern.equals(r.pattern, true) && it.channel == r.channel }) return; rules.add(r); saveRules() }
    fun removeRule(id: String) { rules.removeAll { it.id == id }; saveRules() }
    fun toggleRule(id: String) { val i = rules.indexOfFirst { it.id == id }; if (i >= 0) { rules[i] = rules[i].copy(enabled = !rules[i].enabled); saveRules() } }
    fun chooseMode(m: TGFilterMode) { mode = m; saveRules() }
    fun enableHeuristics(on: Boolean) { heuristics = on; saveRules() }
    fun import(text: String): Int { val b = TGFilter.importRules(text) ?: return 0; val n = rules.size; b.rules.forEach(::addRule); mode = b.mode; heuristics = b.heuristics; saveRules(); return rules.size - n }
    fun export(): String = TGFilter.export(TGFilter.Bundle(mode, heuristics, rules.toList()))
    fun verdict(p: TGPost): TGVerdict = TGFilter.verdict(p, rules, heuristics)

    fun reloadFromPrefs() {
        channels.clear()
        runCatching { val a = JSONArray(sp.getString(KEY, "[]")); for (i in 0 until a.length()) channels.add(TGChannel.fromJSON(a.getJSONObject(i))) }
        rules.clear()
        runCatching { val a = JSONArray(sp.getString(RULES, "[]")); for (i in 0 until a.length()) rules.add(TGRule.fromJSON(a.getJSONObject(i))) }
        mode = runCatching { TGFilterMode.valueOf(sp.getString(MODE, "fold")!!) }.getOrDefault(TGFilterMode.fold)
        heuristics = sp.getBoolean(HEUR, true)
    }

    companion object { const val KEY = "stv.tg.channels"; const val RULES = "stv.tg.rules"; const val MODE = "stv.tg.filterMode"; const val HEUR = "stv.tg.heuristics"; const val BASE_URL = "stv.tg.baseUrl" }
}
