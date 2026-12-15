package app.iduanju.ui.tv.components

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.iduanju.ui.tv.focus.TvFocusScope
import app.iduanju.ui.tv.focus.TvFocusRegistry

/** 弹层种类：side = 右侧抽屉（菜单 / 简介），center = 居中（确认 / 文字输入）。 */
enum class TvOverlayVariant { Side, Center }

/** 一个弹层的描述。 */
@Stable
class TvOverlaySpec(
    val title: String,
    val subtitle: String? = null,
    val variant: TvOverlayVariant = TvOverlayVariant.Side,
    /** 打开后首先聚焦的 key；为 null 时聚焦第一个可聚焦元素。 */
    val autofocusKey: String? = null,
    /** 居中弹层的自定义宽度（例如带扫码面板的文字输入弹层）。 */
    val centerWidth: androidx.compose.ui.unit.Dp? = null,
    /** Draw directly over live video instead of recording a full-window transition layer. */
    val animateTransitions: Boolean = true,
    val returnFocusKey: String? = null,
    val managesOwnFocus: Boolean = false,
    val content: @androidx.compose.runtime.Composable () -> Unit,
)

/** 已打开的弹层。 */
@Stable
class TvOverlay(
    val spec: TvOverlaySpec,
    val scope: TvFocusScope,
    internal val returnKey: String?,
) {
    /** 弹层优先处理的按键（文字输入接收物理键盘）。 */
    var onKey: ((androidx.compose.ui.input.key.KeyEvent) -> Boolean)? = null
}

/** 菜单选项（原型 Overlay.menu）。 */
data class TvMenuOption(
    val key: String,
    val label: String,
    val detail: String? = null,
    val isSelected: Boolean = false,
    val onSelect: () -> Unit,
)

/**
 * 弹层栈：同一时刻只渲染最上层；打开后焦点只在弹层内移动，关闭后回到打开前的元素。
 * 对应原型 js/core/overlay.js。
 */
@Stable
class TvOverlayHost(private val registry: TvFocusRegistry) {
    private val stack = mutableStateListOf<TvOverlay>()
    /** 弹层打开前页面的分区记忆，关闭后挂回去。 */
    private var pageMemoryZones: MutableMap<String, String> = LinkedHashMap()
    internal var lastClosed: TvOverlay? by mutableStateOf(null)
        private set

    internal var pendingFocusRestore: TvOverlay? by mutableStateOf(null)
        private set

    internal fun restorePendingFocus(layer: TvOverlay) {
        if (pendingFocusRestore !== layer) return
        pendingFocusRestore = null
        restoreFocus(layer)
    }

    internal fun clearClosed(layer: TvOverlay) {
        if (lastClosed === layer) lastClosed = null
    }

    val top: TvOverlay? get() = stack.lastOrNull()
    val isShowing: Boolean get() = stack.isNotEmpty()

    fun open(spec: TvOverlaySpec): TvOverlay {
        val layer = TvOverlay(spec, TvFocusScope(), spec.returnFocusKey ?: registry.currentKey)
        pageMemoryZones = registry.zoneMemory
        lastClosed = null
        pendingFocusRestore = null
        stack.add(layer)
        registry.activeScope = layer.scope
        registry.zoneMemory = LinkedHashMap()
        return layer
    }

    fun close(layer: TvOverlay) {
        if (!stack.remove(layer)) return
        if (stack.isEmpty()) {
            lastClosed = layer.takeIf { it.spec.animateTransitions }
            registry.activeScope = registry.pageScope
            registry.zoneMemory = pageMemoryZones
        } else {
            registry.activeScope = stack.last().scope
        }
        if (layer.spec.returnFocusKey != null) pendingFocusRestore = layer else restoreFocus(layer)
    }

    private fun restoreFocus(layer: TvOverlay) {
        val restored = registry.activeScope != null && registry.requestFocus(layer.returnKey)
        if (registry.activeScope != null && !restored) {
            registry.liveNodes().firstOrNull()?.let { registry.requestFocus(it.key) }
        }
    }

    /** 关闭最上层弹层；没有弹层时返回 false。 */
    fun closeTop(): Boolean {
        val layer = top ?: return false
        close(layer)
        return true
    }

    /** 选项菜单：选中项带勾并首先聚焦。 */
    fun menu(title: String, subtitle: String?, options: List<TvMenuOption>) {
        val selected = options.firstOrNull { it.isSelected }?.key
        open(TvOverlaySpec(title, subtitle, autofocusKey = selected?.let { "menu:$it" }) { TvMenuList(title, options) })
    }

    /** 确认弹窗：首先聚焦「取消」。 */
    fun confirm(title: String, message: String, confirmLabel: String, onConfirm: () -> Unit) {
        open(TvOverlaySpec(title, null, TvOverlayVariant.Center) { TvConfirmBody(message, confirmLabel, onConfirm) })
    }
}
