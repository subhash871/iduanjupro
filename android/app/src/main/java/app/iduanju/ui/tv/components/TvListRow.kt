package app.iduanju.ui.tv.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens

private val RowShape = RoundedCornerShape(11.dp)

/**
 * 设置 / 管理页的列表行（原型 .list-row）：聚焦时白底深字；危险行的标题用 danger 色。
 * @param trailing 行尾内容，默认右箭头
 */
@Composable
fun TvListRow(
    key: String,
    title: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: TvIcon? = null,
    trailing: (@Composable () -> Unit)? = { TvIconView(TvIcon.ChevronRight, tint = IdjThemeColors.secondary) },
    isDanger: Boolean = false,
    zone: String? = null,
    enabled: Boolean = true,
) {
    val c = IdjThemeColors
    val focus = tvFocus(key = key, onClick = onClick, shape = RowShape, zone = zone, enabled = enabled, scaleOnFocus = false)
    val bg = if (focus.focused) c.text else Color.Transparent
    val titleColor = when {
        focus.focused -> c.bg
        isDanger -> c.danger
        else -> c.text
    }
    val subColor = if (focus.focused) c.elevated else c.secondary
    val iconTint = if (focus.focused) c.elevated else c.secondary
    Row(
        focus.modifier.then(modifier).fillMaxWidth().background(bg, RowShape).padding(horizontal = TvDimens.spaceLg, vertical = TvDimens.spaceSm),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        icon?.let { TvIconView(it, tint = iconTint); Spacer(Modifier.width(TvDimens.spaceMd)) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = titleColor, fontSize = TvDimens.textBody, maxLines = 1, overflow = TextOverflow.Ellipsis)
            subtitle?.let { Text(it, color = subColor, fontSize = TvDimens.textMeta, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        }
        Spacer(Modifier.width(TvDimens.spaceMd))
        trailing?.invoke()
    }
}

/** 分组卡（原型 .list-group）：白 5.5% 底 + 虚线边，内含多行。 */
@Composable
fun TvListGroup(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val shape = RoundedCornerShape(TvDimens.cardRadius)
    Column(
        modifier.background(Color(0xFF14151B), shape)
            .border(1.dp, Color.White.copy(alpha = 0.09f), shape)
            .padding(TvDimens.spaceSm),
        verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs),
    ) { content() }
}

/** 开关外观（原型 .switch）：所在行负责聚焦与切换。 */
@Composable
fun TvToggleSwitch(isOn: Boolean, modifier: Modifier = Modifier, isHighlighted: Boolean = false) {
    val c = IdjThemeColors
    val track by animateColorAsState(when {
        isOn -> c.accent
        isHighlighted -> c.text.copy(alpha = 0.64f)
        else -> c.glassBorder
    }, tween(120), label = "tvSwitchTrack")
    val thumbOffset by animateDpAsState(if (isOn) 17.dp else 0.dp, tween(120), label = "tvSwitchOffset")
    val thumb by animateColorAsState(if (isOn) c.onAccent else c.text, tween(120), label = "tvSwitchThumb")
    Box(
        modifier.width(38.dp).height(22.dp).background(track, CircleShape).padding(2.dp),
        contentAlignment = Alignment.CenterStart,
    ) {
        Box(Modifier.size(17.dp).offset(x = thumbOffset).background(thumb, CircleShape))
    }
}

/** 分组标题 + 右侧操作（原型 .sources-group-header）。 */
@Composable
fun TvGroupHeader(title: String, modifier: Modifier = Modifier, actions: (@Composable () -> Unit)? = null) {
    Box(modifier.fillMaxWidth().padding(bottom = TvDimens.spaceSm), contentAlignment = Alignment.CenterStart) {
        Text(title, color = IdjThemeColors.text, fontSize = TvDimens.textTitle, fontWeight = FontWeight.ExtraBold)
        actions?.let { Row(Modifier.align(Alignment.CenterEnd), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) { it() } }
    }
}

/** 健康卡数值（原型 .health-card）。 */
@Composable
fun TvHealthCard(value: String, label: String, modifier: Modifier = Modifier) {
    val c = IdjThemeColors
    Column(
        modifier.background(Color.White.copy(alpha = 0.055f), RoundedCornerShape(TvDimens.cardRadius))
            .border(1.dp, Color.White.copy(alpha = 0.11f), RoundedCornerShape(TvDimens.cardRadius))
            .padding(TvDimens.spaceMd),
    ) {
        Text(value, color = c.text, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold)
        Text(label, color = c.secondary, fontSize = TvDimens.textSmall)
    }
}
