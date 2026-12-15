package app.iduanju.ui.tv.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.iduanju.ui.theme.IdjColors
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens

/** 按钮色调（原型 .btn.is-primary / is-glass / is-light / is-danger）。 */
enum class TvButtonTone { Primary, Glass, Light, Danger }

private val PillShape = RoundedCornerShape(50)
private val AccentDeep = Color(0xFFA8DF28)

private class TvButtonColors(val background: Brush, val content: Color)

/**
 * 胶囊按钮：高 32dp；玻璃按钮聚焦时白底深字，其余色调保持底色；聚焦都放大 1.08 倍并加 accent 焦点环。
 * @param key 焦点 key（testTag）
 */
@Composable
fun TvButton(
    key: String,
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    tone: TvButtonTone = TvButtonTone.Glass,
    enabled: Boolean = true,
    zone: String? = null,
    nav: Map<TvKey.Direction, String> = emptyMap(),
    icon: (@Composable () -> Unit)? = null,
    retainFocusWhenDisabled: Boolean = false,
) {
    val focus = tvFocus(key = key, onClick = onClick, shape = PillShape, zone = zone, nav = nav, enabled = enabled, retainFocusWhenDisabled = retainFocusWhenDisabled)
    val colors = buttonColors(tone, focus.focused, IdjThemeColors)
    val stroke = if (tone == TvButtonTone.Glass && !focus.focused) Modifier.border(1.dp, IdjThemeColors.glassBorder, PillShape) else Modifier
    Row(
        modifier.then(focus.modifier).height(TvDimens.controlHeight)
            .background(colors.background, PillShape).then(stroke)
            .padding(horizontal = TvDimens.spaceXl),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        icon?.invoke()
        Text(text, color = colors.content, fontSize = TvDimens.textBody, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

private fun buttonColors(tone: TvButtonTone, isFocused: Boolean, c: IdjColors): TvButtonColors = when (tone) {
        TvButtonTone.Primary -> if (isFocused) TvButtonColors(SolidColor(Color.White), c.bg)
        else TvButtonColors(Brush.horizontalGradient(listOf(c.accent, AccentDeep)), c.onAccent)
        TvButtonTone.Light -> TvButtonColors(SolidColor(c.text), c.bg)
        TvButtonTone.Danger -> if (isFocused) TvButtonColors(SolidColor(Color.White), c.danger)
        else TvButtonColors(SolidColor(c.danger), c.onAccent)
        TvButtonTone.Glass -> if (isFocused) TvButtonColors(SolidColor(c.text), c.bg)
        else TvButtonColors(SolidColor(Color.White.copy(alpha = 0.07f)), c.text)
    }
