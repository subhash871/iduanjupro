package app.iduanju.ui.tv.player

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.iduanju.ui.player.PlayerSession
import app.iduanju.ui.player.fmtClock
import app.iduanju.ui.player.speedText
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.components.TvIcon
import app.iduanju.ui.tv.components.TvIconView
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens
import kotlinx.coroutines.delay

private const val OSD_MS = 900L
private val Pill = RoundedCornerShape(50)
private val TopScrim = Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.72f), Color.Transparent))
private val BottomScrim = Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.5f), Color.Black.copy(alpha = 0.82f)))
private val TransportBg = Color.Black.copy(alpha = 0.28f)
private val PillBg = Color.Black.copy(alpha = 0.32f)
private val TrackColor = Color.White.copy(alpha = 0.22f)
private val PillBorder = Color.White.copy(alpha = 0.14f)

/** 控件行的回调：选集 / 倍速 / 画质与线路 / 弹幕 / 收藏，由播放页接到面板上。 */
class TvPlayerHandlers(
    val onEpisodes: () -> Unit,
    val onSpeed: () -> Unit,
    val onQuality: () -> Unit,
    val onFavorite: () -> Unit,
    val onDanmaku: () -> Unit = {},
    val onDanmakuSettings: () -> Unit = {},
)

/** 播放器控件层（原型 PlayerChrome）：顶栏徽标、中央状态与提示、底栏控件与进度条。 */
@Composable
fun TvPlayerChrome(session: PlayerSession, handlers: TvPlayerHandlers, danmakuEnabled: Boolean, hasOverlay: Boolean) {
    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().height(96.dp).background(TopScrim))
        TvPlayerBadges(session, Modifier.align(Alignment.TopStart).padding(horizontal = TvDimens.safeX, vertical = TvDimens.safeY))
        TvPlayerCenter(session, Modifier.align(Alignment.Center))
        Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(BottomScrim)) { TvPlayerBottom(session, handlers, danmakuEnabled, hasOverlay) }
    }
}

@Composable
private fun TvPlayerBadges(session: PlayerSession, modifier: Modifier) {
    val labels = listOfNotNull(session.quality?.uppercase(), session.tags.range ?: "SDR", session.tags.codec)
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
        labels.forEachIndexed { index, label -> TvBadge(label, solid = index == 0) }
    }
}

@Composable
private fun TvBadge(text: String, solid: Boolean) {
    val shape = RoundedCornerShape(4.dp)
    val bg = if (solid) IdjThemeColors.accent else Color.Black.copy(alpha = 0.46f)
    val stroke = if (solid) Modifier else Modifier.border(1.dp, PillBorder, shape)
    Text(
        text, color = if (solid) IdjThemeColors.onAccent else Color.White, fontSize = TvDimens.textSmall, fontWeight = FontWeight.SemiBold,
        modifier = Modifier.background(bg, shape).then(stroke).padding(horizontal = 6.dp, vertical = 2.dp),
    )
}

/** 中央状态：暂停时显示播放图标；短暂提示（如「+10 秒」）0.9 秒后消失。 */
@Composable
private fun TvPlayerCenter(session: PlayerSession, modifier: Modifier) {
    val hint = session.hint
    LaunchedEffect(hint) { if (hint != null) { delay(OSD_MS); if (session.hint == hint) session.hint = null } }
    Box(modifier, contentAlignment = Alignment.Center) {
        if (!session.playing && session.firstFrame) {
            Box(Modifier.size(56.dp).background(Color.Black.copy(alpha = 0.46f), CircleShape), contentAlignment = Alignment.Center) {
                TvIconView(TvIcon.Play, tint = Color.White, size = 28.dp)
            }
        }
        if (hint != null) {
            Text(
                hint, color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.align(Alignment.Center).padding(top = 96.dp).background(Color.Black.copy(alpha = 0.46f), Pill)
                    .padding(horizontal = 14.dp, vertical = 6.dp),
            )
        }
    }
}

@Composable
private fun TvPlayerBottom(session: PlayerSession, handlers: TvPlayerHandlers, danmakuEnabled: Boolean, hasOverlay: Boolean) {
    val detail = session.detail
    val total = session.episodes.size
    Column(Modifier.fillMaxWidth().padding(horizontal = TvDimens.safeX).padding(top = TvDimens.spaceMd, bottom = TvDimens.safeY)) {
        Text(
            listOfNotNull(detail?.source?.takeIf { it.isNotBlank() }, "第${session.episode?.ep ?: 0}集", "共 $total 集").joinToString(" · "),
            color = Color.White.copy(alpha = 0.8f), fontSize = TvDimens.textMeta,
        )
        Row(Modifier.fillMaxWidth().padding(top = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(detail?.title.orEmpty(), color = Color.White, fontSize = TvDimens.textHero, fontWeight = FontWeight.Bold, maxLines = 1, modifier = Modifier.weight(1f))
            TvTransportRow(session, handlers, danmakuEnabled)
        }
        TvSeekBar(session, Modifier.fillMaxWidth().padding(top = TvDimens.spaceSm), hasOverlay)
        TvTimes(session, hasOverlay)
    }
}

/** 圆钮：后退 10 秒 / 播放暂停 / 前进 10 秒；胶囊：选集 / 倍速 / 画质 / 收藏。 */
@Composable
private fun TvTransportRow(session: PlayerSession, handlers: TvPlayerHandlers, danmakuEnabled: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        TvTransportButton("player:back10", TvIcon.Replay, "后退 10 秒") { session.seekBy(-SEEK_STEP_MS) }
        TvTransportButton("player:toggle", if (session.playing) TvIcon.Pause else TvIcon.Play, "播放 / 暂停") { session.togglePlay() }
        TvTransportButton("player:forward10", TvIcon.Forward, "前进 10 秒") { session.seekBy(SEEK_STEP_MS) }
        Spacer(Modifier.width(TvDimens.spaceMd))
        TvPillButton("player:episodes", TvIcon.Episodes, "选集", handlers.onEpisodes)
        TvPillButton("player:speed", TvIcon.Speed, speedText(session.speed), handlers.onSpeed)
        TvPillButton("player:quality", TvIcon.Quality, session.quality?.uppercase() ?: "画质", handlers.onQuality)
        if (session.danmakuCapable && !session.channelList) {
            TvPillButton("player:danmaku", null, if (danmakuEnabled) "弹幕开" else "弹幕关", handlers.onDanmaku)
            TvPillButton("player:danmaku-settings", null, "弹幕设置", handlers.onDanmakuSettings)
        }
        val isFavorite = app.iduanju.IdjApp.instance.library.isFavorite(session.seriesId)
        TvPillButton("player:favorite", if (isFavorite) TvIcon.Heart else TvIcon.HeartOutline, if (isFavorite) "已收藏" else "收藏", handlers.onFavorite)
    }
}

@Composable
private fun TvTransportButton(key: String, icon: TvIcon, label: String, onClick: () -> Unit) {
    val focus = tvFocus(key = key, onClick = onClick, shape = CircleShape, zone = "player:controls")
    val bg = if (focus.focused) IdjThemeColors.text else TransportBg
    val tint = if (focus.focused) IdjThemeColors.bg else Color.White
    val stroke = if (focus.focused) Modifier else Modifier.border(1.dp, PillBorder, CircleShape)
    Box(focus.modifier.size(36.dp).background(bg, CircleShape).then(stroke).semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        TvIconView(icon, tint = tint, size = 20.dp)
    }
}

@Composable
private fun TvPillButton(key: String, icon: TvIcon?, label: String, onClick: () -> Unit) {
    val focus = tvFocus(key = key, onClick = onClick, shape = Pill, zone = "player:controls")
    val bg = if (focus.focused) IdjThemeColors.text else PillBg
    val tint = if (focus.focused) IdjThemeColors.bg else Color.White
    val stroke = if (focus.focused) Modifier else Modifier.border(1.dp, PillBorder, Pill)
    Row(
        focus.modifier.height(TvDimens.controlHeight).background(bg, Pill).then(stroke).padding(horizontal = TvDimens.spaceMd),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXs),
    ) {
        if (icon != null) TvIconView(icon, tint = tint)
        Text(label, color = tint, fontSize = TvDimens.textBody, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

/** 进度条：焦点在它上面时左右键拖动进度（由 TvPlayerKeys 分流）；读取会话时钟。 */
@Composable
private fun TvSeekBar(session: PlayerSession, modifier: Modifier, hasOverlay: Boolean) {
    val dur = session.clock.dur
    if (dur <= 0L) return
    val focus = tvFocus(key = SEEK_KEY, onClick = { session.togglePlay() }, shape = Pill, zone = "player:controls")
    val ratio = (chromePosition(session, hasOverlay).toFloat() / dur).coerceIn(0f, 1f)
    val trackHeight = if (focus.focused) 6.dp else 4.dp
    val thumbSize = if (focus.focused) 14.dp else 10.dp
    Box(focus.modifier.then(modifier).height(14.dp), contentAlignment = Alignment.CenterStart) {
        Box(Modifier.fillMaxWidth().height(trackHeight).background(TrackColor, Pill).align(Alignment.CenterStart))
        Box(Modifier.fillMaxWidth(ratio).height(trackHeight).background(IdjThemeColors.accent, Pill).align(Alignment.CenterStart))
        Box(Modifier.align(BiasAlignment(2f * ratio - 1f, 0f)).size(thumbSize).background(Color.White, CircleShape))
    }
}

@Composable
private fun TvTimes(session: PlayerSession, hasOverlay: Boolean) {
    val duration = session.clock.dur
    if (duration <= 0L) return
    val position = chromePosition(session, hasOverlay)
    val remain = (duration - position).coerceAtLeast(0L)
    Row(Modifier.fillMaxWidth().padding(top = 2.dp), horizontalArrangement = Arrangement.SpaceBetween) {
        Text(fmtClock(position), color = Color.White, fontSize = TvDimens.textSmall)
        Text("-${fmtClock(remain)}", color = Color.White, fontSize = TvDimens.textSmall)
    }
}

/** 弹层打开时保留底层控件和焦点目标，暂停刷新进度显示。 */
@Composable
private fun chromePosition(session: PlayerSession, hasOverlay: Boolean): Long =
    if (hasOverlay) remember(session) { session.clock.pos } else session.clock.pos
