package app.iduanju.ui.home

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue

/**
 * 首页缓存修订号：只负责「通知」，判定交给 [HomeRefreshGate]。
 *
 * 首页的加载副作用（手机端 FeedPage / PluginEditorialPage / BoardShelf，电视端 HomeBoardLoaders）
 * 都以它作为 key：缓存被同步重建时才推进，
 * 于是缓存被清空的首页会重新拉取、加载态随之复位；没有实际变更时它不动，首页保持原样不刷新。
 */
object HomeCacheRevision {
    /** 当前修订号；只能通过 [bump] 推进。 */
    var value by mutableIntStateOf(0)
        private set

    /** 首页缓存刚刚被重建：通知所有首页订阅者重新加载。 */
    fun bump() {
        value++
    }
}
