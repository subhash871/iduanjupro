package app.iduanju.ui.tv.discover

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.iduanju.core.hongguo.HGPanel
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.ui.tv.source.TvSource
import kotlinx.coroutines.CancellationException

/** 找剧的两种模式（原型 MODES）。 */
enum class TvDiscoverMode(val id: String, val label: String) { Rank("rank", "榜单"), Filter("filter", "筛选找片") }

fun discoverTabKey(mode: TvDiscoverMode) = "discover:tab:${mode.id}"
fun discoverSourceKey(id: String) = "discover:source:$id"
fun discoverBoardKey(id: String) = "discover:board:$id"
fun discoverRankKey(sid: String) = "discover:rank:$sid"
fun discoverFilterKey(dimension: String, value: String) = "discover:filter:$dimension:${value.ifEmpty { "all" }}"
const val DISCOVER_FILTER_RESET_KEY = "discover:filter:reset"
const val DISCOVER_ALL_OPTION = "all"

/**
 * 找剧页状态：模式、片源、子榜、筛选条件与各面板的数据。返回时保留全部状态（开发说明 §4 第 8 条）。
 */
@Stable
class TvDiscoverState : androidx.lifecycle.ViewModel() {
    var mode by mutableStateOf(TvDiscoverMode.Rank)
    var sourceId by mutableStateOf<String?>(null)
    var boardId by mutableStateOf<String?>(null)
    private val selectedFilters = mutableStateMapOf<String, String>()
    val filters: Map<String, String> get() = selectedFilters
    var filterRevision by mutableStateOf(0)
        private set
    var rankItems by mutableStateOf<List<HGSeries>>(emptyList())
    var rankLoading by mutableStateOf(false)
    var rankHasMore by mutableStateOf(false)
        private set
    private var rankPage = 1
    private var rankOffset: Int? = null
    private var rankSession: String? = null
    private var rankGeneration = 0
    var rankError by mutableStateOf<String?>(null)
    var panel by mutableStateOf<HGPanel?>(null)
    var panelError by mutableStateOf<String?>(null)
    var filterItems by mutableStateOf<List<HGSeries>>(emptyList())
    var filterLoading by mutableStateOf(false)
    var filterError by mutableStateOf<String?>(null)
    private var rankKey by mutableStateOf<Pair<TvSource, String>?>(null)
    private var panelKey by mutableStateOf<Pair<TvSource, String>?>(null)
    private var filterKey by mutableStateOf<Pair<TvSource, List<String>>?>(null)
    private var filterOffset: Int? by mutableStateOf(null)
    private var filterSession: String? = null
    private var filterGeneration = 0
    var panelLoading by mutableStateOf(false)
        private set

    fun rankIsCurrent(source: TvSource, board: String?) = rankKey == (source to board)
    fun panelIsCurrent(source: TvSource) = panelKey == (source to filters["genre"].orEmpty())
    fun filterIsCurrent(source: TvSource) = filterKey == (source to filterIds())
    val filterHasMore get() = filterOffset != null

    private fun filterIds() = filters.toSortedMap().values.filter { it.isNotEmpty() && it != DISCOVER_ALL_OPTION }
    fun selectedBoard(boards: List<app.iduanju.ui.tv.source.TvBoard>) = boards.firstOrNull { it.id == boardId } ?: boards.firstOrNull()
    fun selectSource(source: TvSource) {
        if (sourceId == source.id) return
        sourceId = source.id
        boardId = null
        selectedFilters.clear()
        invalidateFiltered()
    }

    /** 当前片源与子榜；所选片源被停用或子榜不存在时回落到第一个。 */
    fun resolve(sources: List<TvSource>): TvSource? {
        return sources.firstOrNull { it.id == sourceId } ?: sources.firstOrNull()
    }

    suspend fun loadRank(source: TvSource, board: String, more: Boolean = false) {
        if (more && (!rankIsCurrent(source, board) || rankLoading || !rankHasMore)) return
        val generation = ++rankGeneration
        if (!more) {
            rankKey = source to board
            rankItems = emptyList()
            rankHasMore = false
            rankPage = 1
            rankOffset = null
            rankSession = null
        }
        rankLoading = true
        rankError = null
        try {
            val response = source.rank(board, rankPage, rankOffset, rankSession, rankItems.map { it.seriesId })
            if (generation != rankGeneration) return
            val seen = rankItems.mapTo(hashSetOf()) { it.seriesId }
            val fresh = response.items.filter { seen.add(it.seriesId) }
            rankItems = rankItems + fresh
            rankHasMore = response.hasMore && fresh.isNotEmpty()
            rankPage++
            rankOffset = response.nextOffset
            rankSession = response.sessionId ?: rankSession
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (generation == rankGeneration) rankError = "检查网络后重试，或更换片源"
        } finally {
            if (generation == rankGeneration) rankLoading = false
        }
    }

    suspend fun loadPanel(source: TvSource) {
        val genre = filters["genre"].orEmpty()
        panelKey = source to genre
        panel = null
        panelError = null
        panelLoading = true
        try {
            panel = source.filterPanel(genre)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            panelError = e.message ?: "加载筛选条件失败"
        } finally {
            panelLoading = false
        }
    }

    suspend fun loadFiltered(source: TvSource, more: Boolean = false) {
        val ids = filterIds()
        val requestKey = source to ids
        if (more && (filterLoading || filterKey != requestKey)) return
        if (!more) {
            filterKey = requestKey
            filterItems = emptyList()
            filterOffset = 0
            filterSession = null
        }
        val offset = filterOffset ?: return
        val generation = ++filterGeneration
        filterLoading = true
        filterError = null
        try {
            val page = source.filteredList(ids, offset, filterSession, filterItems.map { it.seriesId })
            if (generation != filterGeneration || filterIds() != ids) return
            filterItems = (filterItems + page.items).distinctBy { it.seriesId }
            val nextOffset = page.nextOffset ?: (offset + page.items.size)
            filterOffset = nextOffset.takeIf { page.hasMore && it > offset }
            filterSession = page.sessionId ?: filterSession
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (generation == filterGeneration) filterError = e.message ?: "加载筛选结果失败"
        } finally {
            if (generation == filterGeneration) filterLoading = false
        }
    }

    fun selectFilter(dimension: String, value: String) {
        val next = value.takeUnless { it == DISCOVER_ALL_OPTION }
        if (selectedFilters[dimension] == next) return
        if (next == null) selectedFilters.remove(dimension) else selectedFilters[dimension] = next
        invalidateFiltered()
    }

    fun resetFilters() {
        if (selectedFilters.isEmpty()) return
        selectedFilters.clear()
        invalidateFiltered()
    }

    private fun invalidateFiltered() {
        filterRevision++
        filterGeneration++
        filterKey = null
        filterLoading = false
    }

    /** 筛选面板的行；插件没有 filterPanel 时给一个空面板。 */
    fun rows(): List<app.iduanju.core.hongguo.HGFilterRow> = panel?.rows.orEmpty()

}
