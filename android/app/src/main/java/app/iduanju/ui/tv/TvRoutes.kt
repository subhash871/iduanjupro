package app.iduanju.ui.tv

import android.net.Uri

/** 电视端路由：一级 Tab 用 saveState / restoreState 切换；detail / player 复用 ui/Routes.kt 的字符串格式。 */
object TvRoutes {
    const val HOME = "tv-home"
    const val SEARCH = "tv-search"
    const val DISCOVER = "tv-discover"
    const val MINE = "tv-mine"

    const val HISTORY = "history"
    const val FAVORITES = "favorites"
    const val SOURCES = "sources"
    const val SYNC = "sync"
    const val COLLECTION = "collection/{title}/{ids}"
    /** 与 ui/Routes.kt 的 detail / player 字符串格式一致。 */
    const val DETAIL = "detail/{sid}"
    const val PLAYER = "player/{sid}/{ep}"

    val TABS = listOf(HOME, SEARCH, DISCOVER, MINE)

    /** 首页货架「全部」的通用网格页。 */
    fun collection(title: String, ids: List<String>): String =
        "collection/${Uri.encode(title)}/${Uri.encode(ids.joinToString(","))}"
}
