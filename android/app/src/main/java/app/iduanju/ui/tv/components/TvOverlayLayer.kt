package app.iduanju.ui.tv.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import app.iduanju.ui.components.LocalReduceMotion
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.focus.LocalTvFocusScope
import app.iduanju.ui.tv.focus.LocalTvRegistry
import app.iduanju.ui.tv.focus.TvFocusRegistry
import app.iduanju.ui.tv.focus.TvFocusScope
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens

/** 当前弹层宿主，弹层内容用它在选项被选中后关闭自己。 */
val LocalTvOverlayHost = staticCompositionLocalOf<TvOverlayHost> { error("TvOverlayHost 未提供") }

private val Scrim = Color.Black.copy(alpha = 0.45f)
private val SheetBackground = Color(0xF212131A)
private val SideSheetWidth = 344.dp
private val CenterSheetWidth = 384.dp

/** 渲染最上层弹层：右侧抽屉或居中面板；打开后焦点只在弹层内移动。 */
@Composable
fun TvOverlayLayer(host: TvOverlayHost) {
    val pending = host.pendingFocusRestore
    LaunchedEffect(pending) {
        if (pending != null) {
            androidx.compose.runtime.withFrameNanos { }
            host.restorePendingFocus(pending)
        }
    }
    val active = host.top
    val layer = active ?: host.lastClosed ?: return
    val registry = LocalTvRegistry.current
    val side = layer.spec.variant == TvOverlayVariant.Side
    key(layer) {
        TvTransientLayer(
            visible = active != null,
            enterMs = 150,
            exitMs = 150,
            modifier = Modifier.fillMaxSize(),
            onHidden = { host.clearClosed(layer) },
            backdrop = Scrim,
            slideFromEnd = side,
            animateTransitions = layer.spec.animateTransitions,
        ) {
            LaunchedEffect(layer) {
                if (layer.spec.managesOwnFocus || host.top !== layer || registry.activeScope !== layer.scope) {
                    return@LaunchedEffect
                }
                val target = waitForFocusable(registry, layer.scope, layer.spec.autofocusKey)
                androidx.compose.runtime.withFrameNanos { }
                if (host.top === layer && registry.activeScope === layer.scope) {
                    registry.requestFocus(target)
                }
            }
            CompositionLocalProvider(LocalTvFocusScope provides layer.scope) {
                Box(
                    Modifier.fillMaxSize().pointerInput(host, layer) {
                        detectTapGestures { if (host.top === layer) host.closeTop() }
                    },
                ) {
                    when (layer.spec.variant) {
                        TvOverlayVariant.Side -> TvSideSheet(layer.spec, Modifier.align(Alignment.CenterEnd))
                        TvOverlayVariant.Center -> TvCenterSheet(layer.spec, Modifier.align(Alignment.Center))
                    }
                }
            }
        }
    }
}

/** Retain only the recorded drawing during exit, not the live focus/semantics subtree. */
@Composable
internal fun TvTransientLayer(
    visible: Boolean,
    enterMs: Int,
    exitMs: Int,
    modifier: Modifier = Modifier,
    onHidden: () -> Unit = {},
    backdrop: Color = Color.Transparent,
    slideFromEnd: Boolean = false,
    animateTransitions: Boolean = true,
    content: @Composable () -> Unit,
) {
    if (!animateTransitions || android.os.Build.VERSION.SDK_INT <= android.os.Build.VERSION_CODES.M) {
        LaunchedEffect(visible) { if (!visible) onHidden() }
        if (visible) Box(modifier.drawWithContent {
            if (backdrop != Color.Transparent) drawRect(backdrop)
            drawContent()
        }) { content() }
        return
    }
    val drawing = rememberGraphicsLayer()
    val opacity = remember { Animatable(0f) }
    val reduceMotion = LocalReduceMotion.current
    LaunchedEffect(visible, reduceMotion, enterMs, exitMs) {
        val target = if (visible) 1f else 0f
        if (reduceMotion) {
            val start = opacity.value
            val startNs = System.nanoTime()
            while (opacity.value != target) {
                val progress = androidx.compose.runtime.withFrameNanos {
                    ((System.nanoTime() - startNs) / 150_000_000f).coerceIn(0f, 1f)
                }
                opacity.snapTo(if (progress == 1f) target else start + (target - start) * progress)
            }
        } else {
            opacity.animateTo(target, tween(if (visible) enterMs else exitMs))
        }
        if (!visible) onHidden()
    }
    Box(modifier.drawWithContent {
        if (visible) drawing.record { this@drawWithContent.drawContent() }
        val alpha = opacity.value
        if (alpha > 0f) {
            if (backdrop != Color.Transparent) drawRect(backdrop.copy(alpha = backdrop.alpha * alpha))
            drawing.alpha = alpha
            drawing.translationX = if (slideFromEnd && !reduceMotion) {
                val sign = if (layoutDirection == LayoutDirection.Ltr) 1f else -1f
                sign * 24.dp.toPx() * (1f - alpha)
            } else 0f
            drawLayer(drawing)
        }
    }) {
        if (visible) content()
    }
}

private const val FOCUS_WAIT_MS = 1_000L

private suspend fun waitForFocusable(registry: TvFocusRegistry, scope: TvFocusScope, autofocus: String?): String? {
    autofocus?.let { key ->
        val hit = kotlinx.coroutines.withTimeoutOrNull(FOCUS_WAIT_MS) {
            androidx.compose.runtime.snapshotFlow { registry.nodesVersion; registry.find(key)?.takeIf { it.scope === scope && it.isAttached }?.key }
                .filterNotNull().first()
        }
        if (hit != null) return hit
    }
    return kotlinx.coroutines.withTimeoutOrNull(FOCUS_WAIT_MS) {
        androidx.compose.runtime.snapshotFlow {
            registry.nodesVersion
            registry.liveNodes().firstOrNull { it.scope === scope }?.key
        }.filterNotNull().first()
    }
}

@Composable
private fun TvSheetHeader(title: String, subtitle: String?) {
    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(title, color = IdjThemeColors.text, fontSize = TvDimens.textTitle, fontWeight = FontWeight.Bold)
        subtitle?.let { Text(it, color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta) }
    }
}

@Composable
private fun TvSideSheet(spec: TvOverlaySpec, modifier: Modifier) {
    val sheetShape = RoundedCornerShape(topStart = TvDimens.sheetRadius, bottomStart = TvDimens.sheetRadius)
    Column(
        modifier.fillMaxHeight().width(SideSheetWidth)
            .pointerInput(Unit) { detectTapGestures {} }
            .verticalScroll(rememberScrollState())
            .background(SheetBackground, sheetShape).border(1.dp, IdjThemeColors.glassBorder, sheetShape)
            .padding(horizontal = TvDimens.spaceXl, vertical = TvDimens.safeY),
        verticalArrangement = Arrangement.spacedBy(TvDimens.spaceLg),
    ) {
        TvSheetHeader(spec.title, spec.subtitle)
        spec.content()
    }
}

@Composable
private fun TvCenterSheet(spec: TvOverlaySpec, modifier: Modifier) {
    Column(
        modifier.width(spec.centerWidth ?: CenterSheetWidth)
            .pointerInput(Unit) { detectTapGestures {} }
            .background(SheetBackground, RoundedCornerShape(TvDimens.sheetRadius))
            .border(1.dp, IdjThemeColors.glassBorder, RoundedCornerShape(TvDimens.sheetRadius))
            .padding(TvDimens.spaceXl),
        verticalArrangement = Arrangement.spacedBy(TvDimens.spaceLg),
    ) {
        TvSheetHeader(spec.title, spec.subtitle)
        spec.content()
    }
}

/** 选项菜单：勾选列 + 标题与说明上下排布（避免长说明挤压主标题成竖排）；选中项带勾并首先聚焦。 */
@Composable
fun TvMenuList(title: String, options: List<TvMenuOption>) {
    val host = LocalTvOverlayHost.current
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        options.forEach { option ->
            key(option.key) {
                val focus = tvFocus("menu:${option.key}", { host.closeTop(); option.onSelect() }, shape = MenuRowShape, scaleOnFocus = false)
                TvMenuRow(option, focus.focused, focus.modifier)
            }
        }
    }
}

private val MenuRowShape = RoundedCornerShape(12.dp)

@Composable
internal fun TvMenuRow(option: TvMenuOption, highlighted: Boolean, modifier: Modifier) {
    val c = IdjThemeColors
    val bg = when {
        highlighted -> c.text
        option.isSelected -> c.accent.copy(alpha = 0.12f)
        else -> Color.White.copy(alpha = 0.04f)
    }
    val label = if (highlighted) c.bg else c.text
    val detail = if (highlighted) c.elevated else c.secondary
    val shortDetail = option.detail?.takeIf { it.length <= 10 }
    val longDetail = option.detail?.takeIf { it.length > 10 }
    Row(
        modifier.fillMaxWidth().background(bg, MenuRowShape).padding(horizontal = TvDimens.spaceLg, vertical = TvDimens.spaceMd),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceSm),
    ) {
        Box(Modifier.width(16.dp)) {
            if (option.isSelected) TvIconView(TvIcon.Check, tint = if (highlighted) c.bg else c.accent)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                option.label,
                color = label,
                fontSize = TvDimens.textBody,
                fontWeight = if (highlighted || option.isSelected) FontWeight.SemiBold else FontWeight.Normal,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            longDetail?.let {
                Text(
                    it,
                    color = detail,
                    fontSize = TvDimens.textSmall,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        shortDetail?.let {
            Text(it, color = detail, fontSize = TvDimens.textSmall, maxLines = 1, softWrap = false)
        }
    }
}

/** 确认弹窗正文：说明 + 右下角「取消 / 确认」；「取消」首先聚焦。 */
@Composable
fun TvConfirmBody(message: String, confirmLabel: String, onConfirm: () -> Unit) {
    val host = LocalTvOverlayHost.current
    Column(verticalArrangement = Arrangement.spacedBy(TvDimens.spaceLg)) {
        Text(message, color = IdjThemeColors.secondary, fontSize = TvDimens.textBody)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd, Alignment.End)) {
            TvButton(key = "confirm:cancel", text = "取消", onClick = { host.closeTop() })
            TvButton(key = "confirm:ok", text = confirmLabel, onClick = { host.closeTop(); onConfirm() }, tone = TvButtonTone.Danger)
        }
    }
}
