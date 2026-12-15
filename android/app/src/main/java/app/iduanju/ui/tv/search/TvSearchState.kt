package app.iduanju.ui.tv.search

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import app.iduanju.IdjApp
import app.iduanju.core.hongguo.HGSeries
import kotlinx.coroutines.CancellationException
import app.iduanju.ui.tv.source.TvSource
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope

/** 搜索页状态：查询串、秒选片源、联想、结果与热搜；返回时原样保留（开发说明 §4 第 8 条）。 */
class TvSearchState : ViewModel() {
    var query by mutableStateOf("")
    var sourceId by mutableStateOf<String?>(null)
    val items = mutableStateListOf<HGSeries>()
    var loading by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    var hot by mutableStateOf<List<HGSeries>>(emptyList())
    var suggestions by mutableStateOf<List<HGSeries>>(emptyList())
    var isEditing by mutableStateOf(false)
    var submitVersion by mutableStateOf(0)
        private set
    private var resultKey by mutableStateOf<SearchKey?>(null)
    private var suggestionKey by mutableStateOf<SearchKey?>(null)
    private var generation = 0
    private val pending = mutableStateListOf<Request>()
    val hasMore get() = pending.isNotEmpty()

    private data class SearchKey(val keyword: String, val sources: List<TvSource>, val submitted: Int)
    private data class Request(val sourceId: String, val page: Int = 1, val cursor: String? = null)

    fun activeSource(sources: List<TvSource>): TvSource? = sources.firstOrNull { it.id == sourceId }
    private fun targets(sources: List<TvSource>) = activeSource(sources)?.let(::listOf) ?: sources
    private fun key(sources: List<TvSource>) = SearchKey(query.trim(), targets(sources), submitVersion)
    fun isCurrent(sources: List<TvSource>) = resultKey == key(sources)
    fun currentSuggestions(sources: List<TvSource>) = if (suggestionKey == key(sources)) suggestions else emptyList()
    fun submit() { submitVersion++ }

    /** 搜索发现与实时排行仍取第一个有榜单的已启用片源。 */
    suspend fun loadHot(sources: List<TvSource>) {
        hot = emptyList()
        hot = try {
            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                val (source, boards) = sources.firstNotNullOfOrNull { src ->
                    val b = runCatching { src.loadBoards() }.getOrDefault(emptyList())
                    if (b.isNotEmpty()) src to b else null
                } ?: return@withContext emptyList()
                source.rank(boards.first().id).items.distinctBy { it.seriesId }.take(HOT_LIMIT)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            emptyList()
        }
    }

    suspend fun loadSuggestions(sources: List<TvSource>) {
        val request = key(sources)
        val source = targets(sources).firstOrNull() ?: return
        if (request.keyword.isEmpty()) return
        val fresh = try {
            source.suggestions(request.keyword).take(SUGGEST_LIMIT)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            emptyList()
        }
        if (request == key(sources)) {
            suggestions = fresh
            suggestionKey = request
        }
    }

    /** 各片源独立翻页；单站失败不吞掉其它片源的结果，可继续重试。 */
    suspend fun search(sources: List<TvSource>, more: Boolean = false) {
        val requestKey = key(sources)
        if (requestKey.keyword.isEmpty()) {
            resultKey = null
            pending.clear()
            items.clear()
            error = null
            return
        }
        if (more && (loading || !isCurrent(sources) || !hasMore)) return
        if (!more) {
            if (isCurrent(sources)) return
            items.clear()
            pending.clear()
            pending.addAll(requestKey.sources.map { Request(it.id) })
            resultKey = requestKey
        }
        val mine = ++generation
        error = null
        val active = targets(sources).associateBy { it.id }
        if (active.isEmpty()) {
            loading = false
            error = "没有启用的片源，请到片源管理启用片源"
            return
        }
        loading = true
        try {
            val results = coroutineScope {
                pending.toList().map { request -> async {
                    request to try {
                        active.getValue(request.sourceId).search(requestKey.keyword, request.page, request.cursor)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        null
                    }
                } }.awaitAll()
            }
            if (mine != generation || requestKey != key(sources)) return
            pending.clear()
            val seen = items.mapTo(HashSet()) { it.seriesId }
            var failures = 0
            for ((request, page) in results) {
                if (page == null) {
                    failures++
                    pending.add(request)
                    continue
                }
                items.addAll(page.items.filter { seen.add(it.seriesId) })
                val cursor = page.nextCursor?.takeIf { it.isNotBlank() }
                if (page.hasMore && (cursor?.let { it != request.cursor } ?: page.items.isNotEmpty())) {
                    pending.add(request.copy(page = request.page + 1, cursor = cursor))
                }
            }
            if (failures > 0) error = if (failures == results.size) "片源请求失败，请重试" else "$failures 个片源请求失败，可继续重试"
        } catch (e: CancellationException) {
            if (!more && mine == generation) resultKey = null
            throw e
        } finally {
            if (mine == generation) loading = false
        }
    }

    /** 从结果或历史进入详情时记入搜索历史（原型 openResult）。 */
    fun rememberQuery() { IdjApp.instance.library.addSearch(query) }

    fun selectSource(id: String?) { sourceId = id }

    private companion object {
        const val HOT_LIMIT = 23
        const val SUGGEST_LIMIT = 8
    }
}
