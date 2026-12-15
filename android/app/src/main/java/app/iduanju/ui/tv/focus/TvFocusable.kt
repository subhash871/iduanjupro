package app.iduanju.ui.tv.focus

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.dp
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.theme.TvDimens

/** tvFocus 的结果：要挂到节点上的 Modifier 与焦点状态（组件据此切换配色）。 */
@Stable
class TvFocusState internal constructor(
    val modifier: Modifier,
    val isFocused: State<Boolean>,
    internal val requester: FocusRequester,
) {
    val focused: Boolean get() = isFocused.value
}

/**
 * 可聚焦元素的统一入口：testTag 即焦点 key（与原型 data-focus 一致），
 * 聚焦时放大 1.08 倍并加 accent 焦点环；OK 键由根节点分派到 [onClick]。
 * @param nav 显式方向目标（原型 data-nav-*），值为目标 key 或 [TvFocusEngine.NONE]
 */
@Composable
fun tvFocus(
    key: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    shape: Shape = RoundedCornerShape(50),
    zone: String? = null,
    nav: Map<TvKey.Direction, String> = emptyMap(),
    enabled: Boolean = true,
    onFocused: (() -> Unit)? = null,
    retainFocusWhenDisabled: Boolean = false,
    showFocusRing: Boolean = true,
    scaleOnFocus: Boolean = true,
    focusScale: Float = TvDimens.FOCUS_SCALE,
): TvFocusState {
    val registry = LocalTvRegistry.current
    val scope = LocalTvFocusScope.current
    val catchAll = LocalTvCatchAll.current
    val clipId = LocalTvClipId.current
    val requester = remember(key) { FocusRequester() }
    val node = remember(key) { TvFocusNode(key, zone, nav, requester, scope, catchAll) }
    val latestOnClick by rememberUpdatedState(onClick)
    val latestEnabled by rememberUpdatedState(enabled)
    val latestOnFocused by rememberUpdatedState(onFocused)
    val focusState = remember(key) { mutableStateOf(false) }
    val focusObserver = remember(registry, node) {
        Modifier.onFocusChanged { state ->
            val focused = state.isFocused
            if (focusState.value != focused) {
                focusState.value = focused
                if (focused) {
                    registry.noteFocused(key)
                    latestOnFocused?.invoke()
                } else {
                    registry.noteFocusLost(key, node)
                }
            }
        }
    }
    DisposableEffect(key, scope, catchAll, nav) {
        node.scope = scope
        node.catchAll = catchAll
        node.nav = nav
        node.onClick = { if (latestEnabled) latestOnClick() }
        registry.register(node)
        onDispose { registry.unregister(key, node) }
    }
    val isFocused by focusState
    val legacy = android.os.Build.VERSION.SDK_INT <= android.os.Build.VERSION_CODES.M
    val scale = if (legacy || !scaleOnFocus) 1f else animateFloatAsState(if (isFocused) focusScale else 1f, tween(105), label = "tvFocusScale").value
    val ringAlpha = if (!showFocusRing) 0f else if (legacy) {
        if (isFocused) 1f else 0f
    } else animateFloatAsState(if (isFocused) 1f else 0f, tween(105), label = "tvFocusRing").value
    val accent = app.iduanju.ui.theme.IdjThemeColors.accent
    val ring = if (showFocusRing && ringAlpha > 0f) Modifier.tvFocusHalo(shape, accent, ringAlpha) else Modifier
    val tapModifier = if (enabled) {
        Modifier.pointerInput(key, registry) {
            detectTapGestures { registry.activateByTap(key, latestEnabled, latestOnClick) }
        }
    } else {
        Modifier
    }
    val focusModifier = modifier
        .testTag(key)
        .onGloballyPositioned { coords ->
            node.bounds = coords.boundsInRoot()
            node.clipId = clipId
        }
        .focusRequester(requester)
        .then(focusObserver)
        .focusable(enabled = enabled || retainFocusWhenDisabled)
        .then(tapModifier)
        .graphicsLayer { scaleX = scale; scaleY = scale }
        .then(ring)
        .semantics(mergeDescendants = true) {
            if (!enabled) disabled()
            onClick { if (latestEnabled) { latestOnClick(); true } else false }
        }
    return TvFocusState(focusModifier, focusState, requester)
}

/** 触摸点击时同步请求焦点并触发操作，保证手机误切电视模式后仍可正常点击与切回。 */
internal fun TvFocusRegistry.activateByTap(key: String, enabled: Boolean, onClick: () -> Unit): Boolean {
    if (!enabled) return false
    requestFocus(key)
    onClick()
    return true
}

/**
 * 远距离高对比三层焦点环（绘制在内容层之上，避免被内部 .clip / .background 遮挡或与同色主按钮融为一体）：
 * 外圈荧光强调色光晕 + 中圈纯白实线 + 内圈深黑分隔线，在深色背景、浅色海报、白色选中行与绿色主按钮上均清晰可辨。
 */
internal fun Modifier.tvFocusHalo(shape: Shape, accent: Color, alpha: Float = 1f): Modifier = drawWithContent {
    drawContent()
    val clamped = alpha.coerceIn(0f, 1f)
    if (clamped <= 0f) return@drawWithContent
    val outerPad = 2.dp.toPx()
    val outerStroke = 3.2.dp.toPx()
    val outerOutline = shape.createOutline(
        Size(size.width + outerPad * 2f, size.height + outerPad * 2f),
        layoutDirection,
        this,
    )
    translate(-outerPad, -outerPad) {
        drawOutline(outerOutline, color = accent.copy(alpha = accent.alpha * clamped), style = Stroke(width = outerStroke))
    }

    val mainOutline = shape.createOutline(size, layoutDirection, this)
    drawOutline(mainOutline, color = Color.White.copy(alpha = clamped), style = Stroke(width = 2.4.dp.toPx()))

    val innerPad = 1.6.dp.toPx()
    if (size.width > innerPad * 4f && size.height > innerPad * 4f) {
        val innerOutline = shape.createOutline(
            Size(size.width - innerPad * 2f, size.height - innerPad * 2f),
            layoutDirection,
            this,
        )
        translate(innerPad, innerPad) {
            drawOutline(innerOutline, color = Color.Black.copy(alpha = 0.82f * clamped), style = Stroke(width = 1.4.dp.toPx()))
        }
    }
}
