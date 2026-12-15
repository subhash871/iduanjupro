package app.iduanju.ui.tv.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.focus.TvToast
import app.iduanju.ui.tv.theme.TvDimens
import kotlinx.coroutines.delay

private const val TOAST_DURATION_MS = 2_600L
private val ToastBackground = Color(0xC71C1E24)

/** 轻提示：底部居中，2.6 秒后消失（原型 .toast）。 */
@Composable
fun TvToastView(toast: TvToast, modifier: Modifier = Modifier) {
    val message by toast.message.collectAsState()
    LaunchedEffect(message) {
        if (message != null) {
            delay(TOAST_DURATION_MS)
            toast.show(null)
        }
    }
    TvTransientLayer(message != null, enterMs = 100, exitMs = 150, modifier = modifier.fillMaxSize()) {
        val text = message ?: return@TvTransientLayer
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
            Text(
                text, color = IdjThemeColors.text, fontSize = TvDimens.textBody,
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = TvDimens.spaceXxl)
                    .widthIn(max = 480.dp).background(ToastBackground, RoundedCornerShape(TvDimens.heroRadius))
                    .border(1.dp, IdjThemeColors.glassBorder, RoundedCornerShape(TvDimens.heroRadius))
                    .padding(horizontal = TvDimens.spaceXl, vertical = TvDimens.spaceSm)
                    .testTag("toast"),
            )
        }
    }
}
