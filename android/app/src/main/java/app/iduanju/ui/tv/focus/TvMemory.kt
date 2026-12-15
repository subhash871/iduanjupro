package app.iduanju.ui.tv.focus

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.withTimeoutOrNull

/** 一个页面（或路由实例）的记忆：最后停留的焦点、各分区的停留位置、页面级状态对象。 */
@Stable
class TvPageMemory(val routeKey: String) {
    var focusKey: String? = null
    var visited: Boolean = false
    val zones: LinkedHashMap<String, String> = LinkedHashMap()
    /** 页面级状态对象（LazyListState、选中项等），键由页面自定。 */
    val states: LinkedHashMap<String, Any> = LinkedHashMap()
}

/** Activity 作用域的页面记忆；一级 Tab 切换与二级页返回都从这里恢复。 */
internal class TvMemory {
    private val pages = LinkedHashMap<String, TvPageMemory>()

    fun page(key: String): TvPageMemory = pages.getOrPut(key) { TvPageMemory(key) }

    companion object {
        /** 页面级状态：不存在时用 [create] 创建并记住。 */
        @Suppress("UNCHECKED_CAST")
        fun <T : Any> stateOf(memory: TvPageMemory, key: String, create: () -> T): T =
            memory.states.getOrPut(key) { create() } as T
    }
}

/** 全局轻提示（原型 Toast）。 */
@Stable
class TvToast {
    internal val message = MutableStateFlow<String?>(null)

    fun show(text: String?) { message.value = text }
}

val LocalTvToast = compositionLocalOf<TvToast> { error("TvToast 未提供") }

/** 当前页面的记忆（TvPage 提供），页面级滚动状态等按 key 存在这里。 */
val LocalTvPageMemory = compositionLocalOf<TvPageMemory> { error("TvPageMemory 未提供") }

/**
 * 页面容器：建立焦点作用域、恢复分区记忆，并在组合完成后把焦点放回上次停留的 key（首次进入用 [initialFocus]）。
 * 离开时快照焦点与各分区停留位置。
 */
@Composable
fun TvPage(
    routeKey: String,
    modifier: Modifier = Modifier,
    initialFocus: () -> String? = { null },
    content: @Composable (TvPageMemory) -> Unit,
) {
    val registry = LocalTvRegistry.current
    val memory = remember(registry, routeKey) { registry.memory.page(routeKey) }
    val scope = remember(routeKey) { TvFocusScope() }
    DisposableEffect(scope) {
        registry.pageScope = scope
        registry.activeScope = scope
        registry.zoneMemory = memory.zones
        // 侧栏保留焦点时，仍记录右键或 OK 进入内容区应使用的默认位置。
        registry.contentFocusKey = memory.focusKey ?: if (registry.skipInitialFocus) initialFocus() else null
        registry.onPageFocus = { key ->
            if (key != null && registry.find(key)?.let { it.scope === scope && it.catchAll !== RAIL_CATCH_ALL } == true) {
                memory.focusKey = key
                registry.contentFocusKey = key
            }
        }
        onDispose {
            // 页面切换时新页面已接管注册表（NavHost 过渡期间新旧页面共存），此时只收走自己的作用域引用
            if (registry.pageScope !== scope) return@onDispose
            registry.onPageFocus = null
            registry.contentFocusKey = null
            registry.pageScope = null
            if (registry.activeScope === scope) registry.activeScope = null
        }
    }
    LaunchedEffect(scope, scope.isPageFocusRestoreCancelled) {
        if (scope.isPageFocusRestoreCancelled) return@LaunchedEffect
        val visitedBefore = memory.visited
        memory.visited = true
        if (registry.skipInitialFocus) {
            registry.skipInitialFocus = false
            return@LaunchedEffect
        }
        val wanted = memory.focusKey?.takeIf { visitedBefore } ?: initialFocus()
        val target = waitForTarget(registry, scope, wanted, initialFocus)
        if (scope.isPageFocusRestoreCancelled) return@LaunchedEffect
        val current = registry.current
        if (registry.activeScope === scope && (current?.scope !== scope || current.catchAll === RAIL_CATCH_ALL)) {
            registry.requestFocus(target)
        }
    }
    CompositionLocalProvider(LocalTvFocusScope provides scope, LocalTvPageMemory provides memory) {
        Box(modifier, content = { content(memory) })
    }
}

/** 等待目标节点附加；目标不存在或从未出现时退回作用域内第一个可见节点。 */
private suspend fun waitForTarget(registry: TvFocusRegistry, scope: TvFocusScope, wanted: String?, initialFocus: () -> String?): String {
    fun attachedContent(key: String?): String? = registry.find(key)
        ?.takeIf { it.isAttached && it.scope === scope && it.catchAll !== RAIL_CATCH_ALL }
        ?.key

    if (wanted != null) {
        withTimeoutOrNull(1_000L) {
            snapshotFlow { registry.nodesVersion; attachedContent(wanted) }.filterNotNull().first()
        }?.let { return it }
    }
    return snapshotFlow {
        registry.nodesVersion
        attachedContent(initialFocus())
            ?: registry.liveNodes().firstOrNull { it.scope === scope && it.catchAll !== RAIL_CATCH_ALL }?.key
    }.filterNotNull().first()
}
