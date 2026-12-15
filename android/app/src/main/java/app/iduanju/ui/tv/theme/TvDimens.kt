package app.iduanju.ui.tv.theme

import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * 电视端尺寸与字号（原型 css/tokens.css，舞台 1920px、1rem = 16px；电视 1080p 对应 960×540dp，所以 1rem = 8dp）。
 * 字号小于 Material for TV 正文层级（14sp）的以 14sp / 12sp 为准：正文 14sp、次要信息 12sp。
 */
object TvDimens {
    /** 原型 1rem 对应的 dp。 */
    val REM = 8.dp

    val safeX = 48.dp
    val safeY = 27.dp
    val pageBottom = 48.dp

    val railLeft = 18.dp
    val railWidth = 60.dp
    val railItemWidth = 48.dp
    val contentLeft = 96.dp

    val posterWidth = 114.dp
    val posterRadius = 12.dp
    val wideCardWidth = 216.dp
    val cardRadius = 14.dp
    val heroRadius = 18.dp
    val sheetRadius = 18.dp
    val cellRadius = 8.dp
    val tagRadius = 4.dp
    val shelfMoreWidth = 72.dp

    val controlHeight = 32.dp
    val chipHeight = 26.dp
    val iconSize = 16.dp
    val controlIconSize = 18.dp

    val focusRing = 2.5.dp
    const val FOCUS_SCALE = 1.05f

    val textDisplay = 28.sp
    val textHero = 22.sp
    val textTabActive = 20.sp
    val textTitle = 16.sp
    val textTab = 14.sp
    val textBody = 14.sp
    val textMeta = 12.sp
    val textSmall = 12.sp

    val spaceXs = 4.dp
    val spaceSm = 7.dp
    val spaceMd = 10.dp
    val spaceLg = 14.dp
    val spaceXl = 20.dp
    val spaceXxl = 28.dp

    /** 焦点移动时目标元素与滚动容器边缘保留的距离（原型 SCROLL_MARGIN_REM = 5）。 */
    val scrollMargin = 40.dp
}
