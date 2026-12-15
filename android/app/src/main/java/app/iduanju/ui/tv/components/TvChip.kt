package app.iduanju.ui.tv.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.iduanju.ui.theme.IdjColors
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.focus.LocalTvClipId
import app.iduanju.ui.tv.focus.LocalTvRegistry
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens

private val PillShape = RoundedCornerShape(50)
private val CircleShape = RoundedCornerShape(50)
private val AccentStrongLine = Color(0x8CC8F542)

/** 一组可横向滚动的 Chip 行；上报可视裁剪区给焦点引擎，避免选项较多时挤压溢出。 */
@Composable
fun TvChipRow(
    modifier: Modifier = Modifier,
    scroll: ScrollState = rememberScrollState(),
    content: @Composable () -> Unit,
) {
    val registry = LocalTvRegistry.current
    val clipId = remember { android.view.View.generateViewId() }
    DisposableEffect(clipId) { onDispose { registry.removeClip(clipId) } }
    CompositionLocalProvider(LocalTvClipId provides clipId) {
        Row(
            modifier
                .onGloballyPositioned { registry.setClip(clipId, it.boundsInRoot()) }
                .horizontalScroll(scroll)
                .padding(horizontal = 8.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceSm),
            verticalAlignment = Alignment.CenterVertically,
        ) { content() }
    }
}

/**
 * Chip：未选中为玻璃底 + hairline，选中为 accentSoft 底 + accent 描边 + accent 粗体；聚焦时白底深字。
 * @param count 可选的数量角标（线路的集数）
 */
@Composable
fun TvChip(
    key: String,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    isSelected: Boolean = false,
    count: Int? = null,
    zone: String? = null,
    nav: Map<TvKey.Direction, String> = emptyMap(),
) {
    val c = IdjThemeColors
    val focus = tvFocus(key = key, onClick = onClick, shape = PillShape, zone = zone, nav = nav)
    val bg = chipBackground(isSelected, focus.focused, c)
    val stroke = when {
        focus.focused -> Modifier
        isSelected -> Modifier.border(1.dp, AccentStrongLine, PillShape)
        else -> Modifier.border(1.dp, Color.White.copy(alpha = 0.1f), PillShape)
    }
    val content = if (focus.focused) c.bg else if (isSelected) c.accent else c.text
    Row(
        focus.modifier.then(modifier).height(TvDimens.chipHeight).background(bg, PillShape).then(stroke)
            .padding(horizontal = TvDimens.spaceLg),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXs),
    ) {
        Text(label, color = content, fontSize = TvDimens.textMeta, fontWeight = if (isSelected) FontWeight.Bold else FontWeight.Normal, maxLines = 1)
        count?.let {
            Text(
                it.toString(), color = content, fontSize = TvDimens.textSmall,
                modifier = Modifier.background(Color.White.copy(alpha = 0.13f), PillShape).padding(horizontal = 4.dp),
            )
        }
    }
}

private fun chipBackground(isSelected: Boolean, isFocused: Boolean, c: IdjColors): Color = when {
    isFocused -> c.text
    isSelected -> c.accentSoft
    else -> Color.White.copy(alpha = 0.07f)
}

/** 圆形图标按钮（原型 .icon-btn），例如详情页收藏、历史删除。 */
@Composable
fun TvIconButton(
    key: String,
    icon: TvIcon,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    isActive: Boolean = false,
    zone: String? = null,
    size: Dp = TvDimens.controlHeight,
) {
    val c = IdjThemeColors
    val focus = tvFocus(key = key, onClick = onClick, shape = CircleShape, zone = zone)
    val bg = if (focus.focused) c.text else Color.White.copy(alpha = 0.07f)
    val stroke = if (focus.focused) Modifier else Modifier.border(1.dp, c.glassBorder, CircleShape)
    val tint = when {
        isActive -> c.favorite
        focus.focused -> c.bg
        else -> c.text
    }
    Row(
        focus.modifier.then(modifier).size(size).background(bg, CircleShape).then(stroke),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) { TvIconView(icon, tint = tint, size = TvDimens.controlIconSize) }
}

/** 手绘感下划线（选中 Tab 下方）：一条倾斜的 accent 粗线。 */
@Composable
fun TvInkUnderline(modifier: Modifier = Modifier) {
    val accent = IdjThemeColors.accent
    Canvas(modifier.size(width = 34.dp, height = 7.dp)) {
        drawLine(
            color = accent,
            start = Offset(0f, size.height * 0.7f),
            end = Offset(size.width, size.height * 0.3f),
            strokeWidth = 2.5.dp.toPx(),
            cap = StrokeCap.Round,
        )
    }
}

/** 顶部胶囊 Tab（参考 PC 端滑动胶囊风格）：选中为青柠柔光胶囊 + 细描边，聚焦为高对比强调态。 */
@Composable
fun TvTopTab(
    key: String,
    label: String,
    isSelected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    zone: String? = null,
    nav: Map<TvKey.Direction, String> = emptyMap(),
) {
    val c = IdjThemeColors
    val focus = tvFocus(key = key, onClick = onClick, shape = PillShape, zone = zone, nav = nav, focusScale = 1.04f)
    val bg = when {
        focus.focused -> c.accent
        isSelected -> c.accentSoft
        else -> Color.White.copy(alpha = 0.05f)
    }
    val stroke = when {
        focus.focused -> Modifier
        isSelected -> Modifier.border(1.dp, AccentStrongLine, PillShape)
        else -> Modifier.border(1.dp, Color.White.copy(alpha = 0.08f), PillShape)
    }
    val color = when {
        focus.focused -> c.onAccent
        isSelected -> c.text
        else -> c.secondary
    }
    Row(
        focus.modifier
            .then(modifier)
            .height(32.dp)
            .background(bg, PillShape)
            .then(stroke)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        Text(
            label,
            color = color,
            maxLines = 1,
            fontSize = TvDimens.textBody,
            fontWeight = if (isSelected || focus.focused) FontWeight.Bold else FontWeight.Medium,
        )
    }
}
