package app.iduanju.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

data class HomeFolder(
    val id: String,
    val name: String,
    val icon: String = "folder",
    val sourceKeys: List<String> = emptyList(),
    val lastActiveKey: String? = null,
    val locked: Boolean = false,
)

/** Public hygiene: optional player device override "did,iid" — never hard-coded. */
class SettingsStore(ctx: Context) {
    private val sp = ctx.getSharedPreferences("idj", Context.MODE_PRIVATE)

    var showChannelsTab by mutableStateOf(sp.getBoolean("stv.home.showChannels", true))
        private set
    var showMangaTab by mutableStateOf(sp.getBoolean("stv.home.showManga", true))
        private set
    var showNovelTab by mutableStateOf(sp.getBoolean("stv.home.showNovel", true))
        private set
    var showMusicTab by mutableStateOf(sp.getBoolean("stv.home.showMusic", true))
        private set
    var showTVBoxTab by mutableStateOf(sp.getBoolean("stv.home.showTVBox", false))
        private set
    var enableCMS by mutableStateOf(sp.getBoolean("stv.sources.enableCMS", false))
        private set
    /** Default OFF: prevents untrusted TVBox spider JARs from executing native code or writing .so files unless opted in. */
    var allowTVBoxJar by mutableStateOf(sp.getBoolean("stv.tvbox.allowJar", false))
        private set
    /** Default ON: blocks TVBox JAR archives that bundle native .so / ELF binaries. */
    var blockTVBoxJarSo by mutableStateOf(sp.getBoolean("stv.tvbox.blockJarSo", true))
        private set
    var homeOrder by mutableStateOf<List<String>>(readStringList(KEY_HOME_ORDER))
        private set
    var homeHidden by mutableStateOf<Set<String>>(readStringList(KEY_HOME_HIDDEN).toSet() - "hongguo")
        private set
    var homeFolders by mutableStateOf<List<HomeFolder>>(readFolders())
        private set
    var homeAliases by mutableStateOf<Map<String, String>>(readStringMap(KEY_HOME_ALIASES))
        private set
    var pinnedSearchSources by mutableStateOf<List<String>>(readStringList(KEY_PINNED_SEARCH))
        private set
    var unlockedFolderIds by mutableStateOf<Set<String>>(emptySet())
        private set

    fun updateShowChannelsTab(on: Boolean) { showChannelsTab = on; sp.edit().putBoolean("stv.home.showChannels", on).apply() }
    fun updateShowMangaTab(on: Boolean) { showMangaTab = on; sp.edit().putBoolean("stv.home.showManga", on).apply() }
    fun updateShowNovelTab(on: Boolean) { showNovelTab = on; sp.edit().putBoolean("stv.home.showNovel", on).apply() }
    fun updateShowMusicTab(on: Boolean) { showMusicTab = on; sp.edit().putBoolean("stv.home.showMusic", on).apply() }
    fun updateShowTVBoxTab(on: Boolean) { showTVBoxTab = on; sp.edit().putBoolean("stv.home.showTVBox", on).apply() }
    fun updateEnableCMS(on: Boolean) { enableCMS = on; sp.edit().putBoolean("stv.sources.enableCMS", on).apply() }
    fun updateAllowTVBoxJar(on: Boolean) { allowTVBoxJar = on; sp.edit().putBoolean("stv.tvbox.allowJar", on).apply() }
    fun updateBlockTVBoxJarSo(on: Boolean) { blockTVBoxJarSo = on; sp.edit().putBoolean("stv.tvbox.blockJarSo", on).apply() }

    fun isHiddenOnHome(key: String): Boolean = key != "hongguo" && key in homeHidden

    fun setHomeHidden(key: String, hidden: Boolean) {
        if (key == "hongguo") return
        val next = if (hidden) homeHidden + key else homeHidden - key
        if (next == homeHidden) return
        homeHidden = next
        writeStringList(KEY_HOME_HIDDEN, next.sorted())
    }

    fun setHomeHiddenBatch(keys: Collection<String>, hidden: Boolean) {
        val valid = keys.filter { it != "hongguo" }
        if (valid.isEmpty()) return
        val next = if (hidden) homeHidden + valid else homeHidden - valid.toSet()
        if (next == homeHidden) return
        homeHidden = next
        writeStringList(KEY_HOME_HIDDEN, next.sorted())
    }

    fun clearHomeHidden() {
        if (homeHidden.isEmpty()) return
        homeHidden = emptySet()
        sp.edit().remove(KEY_HOME_HIDDEN).apply()
    }

    fun orderedKeys(activeKeys: List<String>): List<String> {
        val order = homeOrder
        if (order.isEmpty()) return activeKeys
        val rank = HashMap<String, Int>(order.size)
        order.forEachIndexed { idx, k -> rank.putIfAbsent(k, idx) }
        val known = activeKeys.filter { it in rank }.sortedBy { rank[it]!! }
        val fresh = activeKeys.filter { it !in rank }
        return known + fresh
    }

    fun updateHomeOrder(orderedVisibleKeys: List<String>) {
        val visibleSet = orderedVisibleKeys.toHashSet()
        val hiddenSaved = homeOrder.filter { it !in visibleSet }
        val merged = orderedVisibleKeys + hiddenSaved
        if (merged == homeOrder) return
        homeOrder = merged
        writeStringList(KEY_HOME_ORDER, merged)
    }

    fun resetHomeOrder() {
        if (homeOrder.isEmpty()) return
        homeOrder = emptyList()
        sp.edit().remove(KEY_HOME_ORDER).apply()
    }

    private fun readStringList(key: String): List<String> = runCatching {
        val arr = org.json.JSONArray(sp.getString(key, "[]") ?: "[]")
        buildList { for (i in 0 until arr.length()) arr.optString(i).takeIf { it.isNotBlank() }?.let(::add) }
    }.getOrDefault(emptyList())

    private fun writeStringList(key: String, values: List<String>) {
        sp.edit().putString(key, org.json.JSONArray(values).toString()).apply()
    }

    fun reloadFromPrefs() {
        showChannelsTab = sp.getBoolean("stv.home.showChannels", true)
        showMangaTab = sp.getBoolean("stv.home.showManga", true)
        showNovelTab = sp.getBoolean("stv.home.showNovel", true)
        showMusicTab = sp.getBoolean("stv.home.showMusic", true)
        showTVBoxTab = sp.getBoolean("stv.home.showTVBox", false)
        enableCMS = sp.getBoolean("stv.sources.enableCMS", false)
        allowTVBoxJar = sp.getBoolean("stv.tvbox.allowJar", false)
        blockTVBoxJarSo = sp.getBoolean("stv.tvbox.blockJarSo", true)
        homeOrder = readStringList(KEY_HOME_ORDER)
        homeHidden = readStringList(KEY_HOME_HIDDEN).toSet() - "hongguo"
        homeFolders = readFolders()
        homeAliases = readStringMap(KEY_HOME_ALIASES)
        pinnedSearchSources = readStringList(KEY_PINNED_SEARCH)
    }

    fun displayLabel(key: String, fallback: String): String =
        homeAliases[key]?.takeIf { it.isNotBlank() } ?: fallback

    fun setSourceAlias(key: String, alias: String?) {
        val clean = alias?.trim().orEmpty().take(24)
        val next = LinkedHashMap(homeAliases)
        if (clean.isEmpty()) next.remove(key) else next[key] = clean
        homeAliases = next
        writeStringMap(KEY_HOME_ALIASES, next)
    }

    fun setHomeAliasesBulk(incoming: Map<String, String>) {
        if (incoming.isEmpty()) return
        val next = LinkedHashMap(homeAliases)
        incoming.forEach { (k, v) ->
            val nk = normalizeHomeKey(k)
            val cv = v.trim().take(24)
            if (nk.isNotEmpty() && cv.isNotEmpty()) next[nk] = cv
        }
        homeAliases = next
        writeStringMap(KEY_HOME_ALIASES, next)
    }

    fun createFolder(name: String, icon: String = "folder", sourceKeys: List<String>, locked: Boolean = false, insertNearKey: String? = null): HomeFolder {
        val cleanName = name.trim().take(20).ifEmpty { "新建文件夹" }
        val normKeys = sourceKeys.map(::normalizeHomeKey).filter { it.isNotBlank() }.distinct()
        val fid = "f_" + java.util.UUID.randomUUID().toString().replace("-", "").take(8)
        val cleanedExisting = homeFolders.map { f ->
            f.copy(sourceKeys = f.sourceKeys.filterNot { it in normKeys })
        }.filter { it.sourceKeys.isNotEmpty() }
        val folder = HomeFolder(id = fid, name = cleanName, icon = icon, sourceKeys = normKeys, lastActiveKey = normKeys.firstOrNull(), locked = locked)
        val nextFolders = cleanedExisting + folder
        homeFolders = nextFolders
        if (locked) unlockedFolderIds = unlockedFolderIds - fid
        writeFolders(nextFolders)
        setHomeHiddenBatch(normKeys, false)

        val token = "folder:$fid"
        val curOrder = homeOrder.toMutableList()
        val idx = insertNearKey?.let { curOrder.indexOf(it) } ?: -1
        if (idx >= 0) curOrder.add(idx, token) else curOrder.add(0, token)
        homeOrder = curOrder
        writeStringList(KEY_HOME_ORDER, curOrder)
        return folder
    }

    fun updateFolder(updated: HomeFolder) {
        val normKeys = updated.sourceKeys.map(::normalizeHomeKey).filter { it.isNotBlank() }.distinct()
        if (normKeys.isEmpty()) {
            dissolveFolder(updated.id, foldMembers = false)
            return
        }
        val cleanName = updated.name.trim().take(20).ifEmpty { "文件夹" }
        val resolvedLast = updated.lastActiveKey?.let(::normalizeHomeKey)?.takeIf { it in normKeys } ?: normKeys.first()
        val next = homeFolders.mapNotNull { f ->
            if (f.id == updated.id) {
                updated.copy(name = cleanName, sourceKeys = normKeys, lastActiveKey = resolvedLast)
            } else {
                val rem = f.sourceKeys.filterNot { it in normKeys }
                if (rem.isEmpty()) null else f.copy(sourceKeys = rem, lastActiveKey = f.lastActiveKey?.takeIf { it in rem } ?: rem.first())
            }
        }
        homeFolders = next
        if (updated.locked) unlockedFolderIds = unlockedFolderIds - updated.id
        writeFolders(next)
        setHomeHiddenBatch(normKeys, false)
    }

    fun replaceFoldersFromSync(folders: List<HomeFolder>) {
        val normalized = folders.mapNotNull { f ->
            val keys = f.sourceKeys.map(::normalizeHomeKey).filter { it.isNotBlank() }.distinct()
            if (keys.isEmpty()) null else f.copy(
                name = f.name.trim().take(20).ifEmpty { "文件夹" },
                sourceKeys = keys,
                lastActiveKey = f.lastActiveKey?.let(::normalizeHomeKey)?.takeIf { it in keys } ?: keys.first(),
            )
        }
        // 空列表也照写：同步结果里没有文件夹即表示全部删除
        homeFolders = normalized
        writeFolders(normalized)
    }

    fun moveSourceToFolder(sourceKey: String, folderId: String) {
        val norm = normalizeHomeKey(sourceKey)
        if (homeFolders.none { it.id == folderId }) return
        val next = homeFolders.mapNotNull { f ->
            if (f.id == folderId) {
                val keys = (f.sourceKeys.filterNot { it == norm } + norm).distinct()
                f.copy(sourceKeys = keys, lastActiveKey = norm)
            } else {
                val rem = f.sourceKeys.filterNot { it == norm }
                if (rem.isEmpty()) null else f.copy(sourceKeys = rem, lastActiveKey = f.lastActiveKey?.takeIf { it in rem } ?: rem.first())
            }
        }
        homeFolders = next
        writeFolders(next)
        setHomeHidden(norm, false)
    }

    fun removeSourceFromFolder(sourceKey: String) {
        val norm = normalizeHomeKey(sourceKey)
        val next = homeFolders.mapNotNull { f ->
            if (norm !in f.sourceKeys) f
            else {
                val rem = f.sourceKeys.filterNot { it == norm }
                if (rem.isEmpty()) null else f.copy(sourceKeys = rem, lastActiveKey = f.lastActiveKey?.takeIf { it in rem } ?: rem.first())
            }
        }
        if (next != homeFolders) {
            val aliveTokens = next.map { "folder:${it.id}" }.toSet()
            homeFolders = next
            writeFolders(next)
            val cleanedOrder = homeOrder.filter { !it.startsWith("folder:") || it in aliveTokens }
            if (cleanedOrder != homeOrder) {
                homeOrder = cleanedOrder
                writeStringList(KEY_HOME_ORDER, cleanedOrder)
            }
        }
    }

    fun setFolderLastActive(folderId: String, sourceKey: String) {
        val norm = normalizeHomeKey(sourceKey)
        val next = homeFolders.map { f ->
            if (f.id == folderId && f.lastActiveKey != norm) f.copy(lastActiveKey = norm) else f
        }
        if (next != homeFolders) {
            homeFolders = next
            writeFolders(next)
        }
    }

    fun dissolveFolder(folderId: String, foldMembers: Boolean = false) {
        val target = homeFolders.firstOrNull { it.id == folderId } ?: return
        val next = homeFolders.filterNot { it.id == folderId }
        homeFolders = next
        unlockedFolderIds = unlockedFolderIds - folderId
        writeFolders(next)
        val token = "folder:$folderId"
        val curOrder = homeOrder.toMutableList()
        val pos = curOrder.indexOf(token)
        if (pos >= 0) {
            curOrder.removeAt(pos)
            val toInsert = target.sourceKeys.filterNot { it in curOrder }
            curOrder.addAll(pos.coerceAtMost(curOrder.size), toInsert)
            homeOrder = curOrder
            writeStringList(KEY_HOME_ORDER, curOrder)
        }
        if (foldMembers) setHomeHiddenBatch(target.sourceKeys, true)
    }

    fun markFolderUnlocked(folderId: String, unlocked: Boolean = true) {
        unlockedFolderIds = if (unlocked) unlockedFolderIds + folderId else unlockedFolderIds - folderId
    }

    fun relockFolders() {
        if (unlockedFolderIds.isNotEmpty()) unlockedFolderIds = emptySet()
    }

    fun pinTopBarToken(token: String, visibleTokens: List<String>) {
        val next = listOf(token) + visibleTokens.filterNot { it == token }
        if (!token.startsWith("folder:")) setHomeHidden(token, false)
        updateHomeOrder(next)
    }

    fun isPinnedSearch(sourceKey: String): Boolean = sourceKey in pinnedSearchSources

    fun togglePinnedSearch(sourceKey: String) {
        val next = if (sourceKey in pinnedSearchSources) pinnedSearchSources - sourceKey else listOf(sourceKey) + pinnedSearchSources
        pinnedSearchSources = next
        writeStringList(KEY_PINNED_SEARCH, next)
    }

    fun setPinnedSearchSourcesBulk(list: List<String>) {
        pinnedSearchSources = list.distinct()
        writeStringList(KEY_PINNED_SEARCH, pinnedSearchSources)
    }

    private fun readFolders(): List<HomeFolder> = runCatching {
        val arr = org.json.JSONArray(sp.getString(KEY_HOME_FOLDERS, "[]") ?: "[]")
        buildList {
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                val id = o.optString("id").trim()
                val name = o.optString("name").trim()
                if (id.isEmpty() || name.isEmpty()) continue
                val ks = o.optJSONArray("sourceKeys")?.let { ka ->
                    (0 until ka.length()).mapNotNull { ka.optString(it).takeIf(String::isNotBlank)?.let(::normalizeHomeKey) }.distinct()
                }.orEmpty()
                if (ks.isEmpty()) continue
                val last = o.optString("lastActiveKey").takeIf { it.isNotBlank() }?.let(::normalizeHomeKey)
                add(HomeFolder(id = id, name = name, icon = o.optString("icon", "folder").ifBlank { "folder" }, sourceKeys = ks, lastActiveKey = last ?: ks.first(), locked = o.optBoolean("locked", false)))
            }
        }
    }.getOrDefault(emptyList())

    private fun writeFolders(list: List<HomeFolder>) {
        val arr = org.json.JSONArray()
        for (f in list) {
            arr.put(org.json.JSONObject()
                .put("id", f.id)
                .put("name", f.name)
                .put("icon", f.icon)
                .put("sourceKeys", org.json.JSONArray(f.sourceKeys))
                .put("lastActiveKey", f.lastActiveKey ?: "")
                .put("locked", f.locked))
        }
        sp.edit().putString(KEY_HOME_FOLDERS, arr.toString()).apply()
    }

    private fun readStringMap(key: String): Map<String, String> = runCatching {
        val obj = org.json.JSONObject(sp.getString(key, "{}") ?: "{}")
        val out = LinkedHashMap<String, String>()
        val iter = obj.keys()
        while (iter.hasNext()) {
            val k = iter.next()
            val v = obj.optString(k).trim()
            if (k.isNotBlank() && v.isNotBlank()) out[normalizeHomeKey(k)] = v
        }
        out
    }.getOrDefault(emptyMap())

    private fun writeStringMap(key: String, map: Map<String, String>) {
        val obj = org.json.JSONObject()
        map.forEach { (k, v) -> obj.put(k, v) }
        sp.edit().putString(key, obj.toString()).apply()
    }

    companion object {
        private const val KEY_HOME_ORDER = "stv.home.sourceOrder"
        private const val KEY_HOME_HIDDEN = "stv.home.hiddenSources"
        private const val KEY_HOME_FOLDERS = "stv.home.folders"
        private const val KEY_HOME_ALIASES = "stv.home.sourceAliases"
        private const val KEY_PINNED_SEARCH = "stv.search.pinnedSources"

        fun normalizeHomeKey(raw: String): String {
            val t = raw.trim()
            if (t.startsWith("folder:")) return t
            if (t.startsWith("site:")) return t.removePrefix("site:")
            if (t.startsWith("builtin:")) return t.removePrefix("builtin:")
            if (t.startsWith("plugin:") || t.startsWith("cms:")) return t
            if (t in setOf("hongguo", "channels", "manga", "novel", "music")) return t
            if (t.startsWith("cms_")) return "cms:$t"
            return "plugin:$t"
        }
    }

    fun playerDeviceOverride(): Pair<String, String>? {
        val s = sp.getString("hg.purePlayerDevice", null) ?: return null
        val p = s.split(",", limit = 2).map { it.trim() }
        return if (p.size == 2 && p[0].isNotEmpty() && p[1].isNotEmpty()) p[0] to p[1] else null
    }

    fun setPlayerDeviceOverride(did: String?, iid: String?) {
        if (did.isNullOrBlank() || iid.isNullOrBlank()) sp.edit().remove("hg.purePlayerDevice").apply()
        else sp.edit().putString("hg.purePlayerDevice", "$did,$iid").apply()
    }

    /** Developer option: let the player/media download follow the system proxy (default off = iOS parity). */
    var playerUsesSystemProxy: Boolean
        get() = sp.getBoolean("dev.playerSystemProxy", false)
        set(v) { sp.edit().putBoolean("dev.playerSystemProxy", v).apply(); app.iduanju.core.hongguo.HGNet.playerUsesSystemProxy = v }

    var adStripEnabled: Boolean
        get() = sp.getBoolean("stv.hls.adstrip", sp.getBoolean("adStrip", true))
        set(v) { sp.edit().putBoolean("stv.hls.adstrip", v).apply() }

    var prefetchEnabled: Boolean
        get() = sp.getBoolean("prefetchEnabled", true)
        set(v) { sp.edit().putBoolean("prefetchEnabled", v).apply() }

    var playbackCacheMB: Int
        get() = sp.getInt("playbackCacheMB", 600).coerceIn(100, 2000)
        set(v) { sp.edit().putInt("playbackCacheMB", v.coerceIn(100, 2000)).apply() }

    var danmakuArea: Float
        get() = sp.getFloat("danmakuArea", 1f / 3f)
        set(v) { sp.edit().putFloat("danmakuArea", v).apply() }
}
