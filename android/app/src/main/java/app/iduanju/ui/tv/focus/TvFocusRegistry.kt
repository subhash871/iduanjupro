package app.iduanju.ui.tv.focus

import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.focus.FocusRequester
import app.iduanju.BuildConfig
import app.iduanju.ui.UiEvidence
import app.iduanju.ui.tv.TvKey

/** 一个页面的作用域：页面与弹层各一个，同一时刻只有激活作用域内的节点参与焦点搜索。 */
@Stable
class TvFocusScope {
    var catchAll: TvCatchAll? = null
    internal var isPageFocusRestoreCancelled by mutableStateOf(false)
}

/** 全高入口容器（原型 data-nav-catch-all）：只能横向进入，内部上下移动不越界。 */
@Stable
class TvCatchAll(val id: String)

/** 当前页面作用域；弹层打开时由弹层覆盖。 */
val LocalTvFocusScope = staticCompositionLocalOf<TvFocusScope> { error("TvFocusScope 未提供") }

/** 当前 catch-all 容器；不在容器内时为 null。 */
val LocalTvCatchAll = compositionLocalOf<TvCatchAll?> { null }

/** 当前横向滚动容器的 id，用于判断卡片是否已滚出屏幕。 */
val LocalTvClipId = compositionLocalOf<Int?> { null }

/** 一个可聚焦元素在注册表里的记录；bounds 为未放大时在根坐标下的位置。 */
@Stable
class TvFocusNode(
    val key: String,
    val zone: String?,
    nav: Map<TvKey.Direction, String>,
    val requester: FocusRequester,
    scope: TvFocusScope,
    catchAll: TvCatchAll?,
) {
    /** 节点所属作用域与 catch-all 容器；侧栏这类跨页面复用的节点在页面切换时会变。 */
    var scope: TvFocusScope = scope
        internal set
    var catchAll: TvCatchAll? = catchAll
        internal set
    /** 显式方向目标；会随页面状态变化（如子榜行在 Hero 加载后才指向 Hero）。 */
    var nav: Map<TvKey.Direction, String> = nav
    var bounds: Rect by mutableStateOf(Rect.Zero)
        internal set
    var clipId: Int? = null
    var isAttached: Boolean = false
        internal set
    var onClick: (() -> Unit)? = null

    val isVisible: Boolean get() = isAttached && bounds.width > 0f && bounds.height > 0f
}

/**
 * 当前页面的焦点注册表：key → 节点、各分区上次停留的 key、横向滚动容器的可视范围。
 * 同一时刻只有一个作用域（scope）内的节点参与焦点搜索：弹层打开时只剩弹层。
 */
@Stable
class TvFocusRegistry {
    internal val memory = TvMemory()
    private val nodes = LinkedHashMap<String, TvFocusNode>()
    /** 注册表变更计数；snapshotFlow 读它才能在节点附加后重新评估。 */
    var nodesVersion by mutableIntStateOf(0)
        private set
    private val clips = HashMap<Int, Rect>()
    /** 当前页面的分区记忆；TvPage 直接把页面记忆的 map 挂到这里，页面切换时整体替换。 */
    var zoneMemory: MutableMap<String, String> = LinkedHashMap()
    var currentKey by mutableStateOf<String?>(null)
        private set
    var activeScope: TvFocusScope? = null
    /** 当前页面（弹层之下）的作用域，弹层关闭后恢复；侧栏用它注册自己的节点。 */
    var pageScope by mutableStateOf<TvFocusScope?>(null)
    /** 置位时下一次页面组合不恢复内容区焦点（切回首页后焦点应停在侧栏）。 */
    var skipInitialFocus: Boolean = false
    /** 内容区最后停留的 key，从侧栏按右键时回到这里。 */
    var contentFocusKey: String? = null
    /** 待定的侧栏聚焦请求（切回首页后焦点应停在侧栏的目标 Tab）。 */
    var pendingRailFocus: String? = null
    var onPageFocus: ((String?) -> Unit)? = null

    val current: TvFocusNode? get() = currentKey?.let { nodes[it] }

    fun register(node: TvFocusNode) {
        nodes[node.key] = node
        node.isAttached = true
        nodesVersion++
    }

    /** 页面切换时新旧页面会短暂共存，只移除自己的那条记录，不清掉同 key 的新节点。 */
    fun unregister(key: String, node: TvFocusNode) {
        if (nodes[key] !== node) return
        node.isAttached = false
        nodes.remove(key)
        nodesVersion++
        if (currentKey == key) currentKey = null
    }

    fun setClip(id: Int, bounds: Rect) { clips[id] = bounds }

    fun removeClip(id: Int) { clips.remove(id) }

    fun clipBounds(id: Int?): Rect? = id?.let { clips[it] }

    fun find(key: String?): TvFocusNode? = key?.let { nodes[it] }

    internal fun returnFocusToRail(key: String) {
        pageScope?.isPageFocusRestoreCancelled = true
        requestFocus(key)
    }

    /** 当前作用域内的全部可见节点。 */
    fun liveNodes(): List<TvFocusNode> {
        val scope = activeScope ?: return emptyList()
        return nodes.values.filter { it.isVisible && it.scope === scope }
    }

    fun noteFocused(key: String) {
        currentKey = key
        if (BuildConfig.DEBUG) UiEvidence.onTvFocus?.invoke(key)
        nodes[key]?.zone?.let { zoneMemory[it] = key }
        onPageFocus?.invoke(key)
    }

    fun noteFocusLost(key: String, node: TvFocusNode) {
        if (currentKey == key && nodes[key] === node) currentKey = null
    }

    /** 把 Compose 焦点移到指定 key；节点尚未附加或不在当前作用域时返回 false。 */
    fun requestFocus(key: String?): Boolean {
        val node = find(key) ?: return false
        if (!node.isAttached || node.scope !== activeScope) return false
        return runCatching { node.requester.requestFocus() }.getOrDefault(false)
    }
}
