package app.iduanju.ui.tv.focus

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.TvKeys

/** 根节点持有的焦点注册表。 */
val LocalTvRegistry = compositionLocalOf<TvFocusRegistry> { error("TvFocusRegistry 未提供") }

/** 页面向根节点注册的按键与返回钩子。 */
val LocalTvHooks = compositionLocalOf<TvKeyHooks> { error("TvKeyHooks 未提供") }

/** 侧栏的 catch-all 标识；从侧栏按右键回到内容区上次停留的位置。 */
val RAIL_CATCH_ALL = TvCatchAll("rail")

/** 横向滚动容器上报自己的可视范围，供引擎判断卡片是否已被裁到屏幕外。 */
@Composable
fun Modifier.tvClipScope(): Modifier {
    val registry = LocalTvRegistry.current
    val id = androidx.compose.runtime.remember { android.view.View.generateViewId() }
    DisposableEffect(id) { onDispose { registry.removeClip(id) } }
    return this.onGloballyPositioned { registry.setClip(id, it.boundsInRoot()) }
}

/** 页面优先处理的按键（原型 Router.dispatchKey → onKey）：播放器分流、首页 Hero 切换等。返回 true 表示已消费。 */
@Composable
fun TvPageKeys(handler: (KeyEvent) -> Boolean) {
    val hooks = LocalTvHooks.current
    val latest by rememberUpdatedState(handler)
    DisposableEffect(Unit) {
        val registered: (KeyEvent) -> Boolean = { latest(it) }
        hooks.pageKeys = registered
        onDispose { if (hooks.pageKeys === registered) hooks.pageKeys = null }
    }
}

/** 页内优先消费的返回键（原型 Router.back → onBack）：播放器先收起控件。返回 true 表示已消费。 */
@Composable
fun TvPageBack(handler: () -> Boolean) {
    val hooks = LocalTvHooks.current
    val latest by rememberUpdatedState(handler)
    DisposableEffect(Unit) {
        val registered: () -> Boolean = { latest() }
        hooks.pageBack = registered
        onDispose { if (hooks.pageBack === registered) hooks.pageBack = null }
    }
}

/** 页面注册的按键与返回钩子；同一时刻只有栈顶页面生效。 */
@Stable
class TvKeyHooks {
    var pageKeys: ((KeyEvent) -> Boolean)? = null
    var pageBack: (() -> Boolean)? = null
    /** 系统输入法打开时为 true：方向键与 OK/Enter 完整事件序列交给输入框和输入法。 */
    var isTextInputActive: Boolean = false
}

/** 根节点的按键分发：弹层 → 页面 → 焦点移动 / OK → 返回。 */
@Stable
class TvKeyDispatcher(
    private val registry: TvFocusRegistry,
    private val hooks: TvKeyHooks,
    private val overlayKeys: () -> ((KeyEvent) -> Boolean)?,
    private val focusContent: () -> Boolean,
) {
    private val consumedPresses = mutableSetOf<Pair<Int, Int>>()

    /** 只吞掉已处理的按键释放，让子控件完整收到其余按键。 */
    fun preview(event: KeyEvent, onBack: () -> Unit): Boolean {
        val key = TvKeys.from(event) ?: return false
        val native = event.nativeKeyEvent
        val press = native.deviceId to native.keyCode
        if (!TvKeys.isKeyDown(event)) return consumedPresses.remove(press)
        if (native.repeatCount == 0) consumedPresses.remove(press)
        // 长按不能在打开弹层后又激活弹层内的选项。
        if (native.repeatCount > 0 && (key == TvKey.Ok || key == TvKey.Back)) return press in consumedPresses
        if (hooks.isTextInputActive && (key is TvKey.Move || key == TvKey.Ok)) return false
        val handled = dispatchDown(event, key, onBack)
        if (handled) consumedPresses.add(press)
        return handled
    }

    private fun dispatchDown(event: KeyEvent, key: TvKey, onBack: () -> Unit): Boolean {
        if (overlayKeys()?.invoke(event) == true) return true
        if (hooks.pageKeys?.invoke(event) == true) return true
        return when (key) {
            is TvKey.Move -> move(key)
            TvKey.Ok -> activate()
            TvKey.Back -> { onBack(); true }
            else -> false
        }
    }

    /** 焦点在可聚焦节点上时，方向键一律由引擎处理：行尾没有可达目标就停在原地（§4 第 3 条），不交给 Compose 默认搜索。 */
    private fun move(key: TvKey.Move): Boolean {
        if (hooks.isTextInputActive) return false
        val fromRail = key.direction == TvKey.Direction.Right && registry.current?.catchAll === RAIL_CATCH_ALL
        if (fromRail) return focusContent()
        val moved = TvFocusEngine.move(registry, key.direction)
        return moved || registry.current != null
    }

    private fun activate(): Boolean {
        val click = registry.current?.takeIf { it.scope === registry.activeScope }?.onClick ?: return false
        click()
        return true
    }
}
