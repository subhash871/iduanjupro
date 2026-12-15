package app.iduanju.ui.tv.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.theme.TvDimens

/** 区块标题（原型的 section-header / section-title）。 */
@Composable
fun TvSectionTitle(title: String, modifier: Modifier = Modifier, trailing: (@Composable () -> Unit)? = null) {
    Box(modifier.fillMaxWidth().padding(bottom = TvDimens.spaceSm), contentAlignment = Alignment.CenterStart) {
        Text(title, color = IdjThemeColors.text, fontSize = TvDimens.textTitle, fontWeight = FontWeight.ExtraBold)
        trailing?.let { Box(Modifier.align(Alignment.CenterEnd)) { it() } }
    }
}

/** 只读小标签（原型 .tag）。 */
@Composable
fun TvTag(text: String, modifier: Modifier = Modifier, color: Color = IdjThemeColors.secondary) {
    Text(
        text, color = color, fontSize = TvDimens.textSmall,
        modifier = modifier.background(Color.White.copy(alpha = 0.07f), RoundedCornerShape(TvDimens.tagRadius))
            .padding(horizontal = 7.dp, vertical = 2.dp),
    )
}

/** 一行标签，超出不换行。 */
@Composable
fun TvTagRow(tags: List<String>, modifier: Modifier = Modifier, limit: Int = 2) {
    androidx.compose.foundation.layout.Row(modifier, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
        tags.take(limit).forEach { TvTag(it) }
    }
}

/**
 * 空状态：图标圈 + 标题 + 说明 + 可选按钮（原型 emptyState）。
 * @param action 按钮文案、焦点 key 与回调
 */
@Composable
fun TvEmptyState(
    title: String,
    modifier: Modifier = Modifier,
    message: String? = null,
    action: Triple<String, String, () -> Unit>? = null,
    icon: TvIcon = TvIcon.Folder,
) {
    val c = IdjThemeColors
    Column(
        modifier.fillMaxWidth().padding(vertical = TvDimens.spaceXxl),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(TvDimens.spaceMd),
    ) {
        Box(Modifier.size(48.dp).background(Color.White.copy(alpha = 0.07f), CircleShape), contentAlignment = Alignment.Center) {
            TvIconView(icon, tint = c.secondary, size = 24.dp)
        }
        Text(title, color = c.text, fontSize = TvDimens.textTitle, fontWeight = FontWeight.Bold)
        message?.let { Text(it, color = c.secondary, fontSize = TvDimens.textBody) }
        action?.let { (label, key, onClick) ->
            TvButton(key = key, text = label, onClick = onClick, tone = TvButtonTone.Primary)
        }
    }
}

/** 单行省略文字。 */
@Composable
fun TvEllipsis(text: String, color: Color, fontSize: androidx.compose.ui.unit.TextUnit, fontWeight: FontWeight? = null, modifier: Modifier = Modifier) {
    Text(text, color = color, fontSize = fontSize, fontWeight = fontWeight, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = modifier)
}

/** 聚焦时高亮为 accent 的标题（海报卡标题）。 */
@Composable
fun TvCardTitle(text: String, isFocused: Boolean, modifier: Modifier = Modifier) {
    TvEllipsis(text, color = if (isFocused) IdjThemeColors.accent else IdjThemeColors.text, fontSize = TvDimens.textMeta, fontWeight = FontWeight.SemiBold, modifier = modifier.padding(top = 3.dp))
}
