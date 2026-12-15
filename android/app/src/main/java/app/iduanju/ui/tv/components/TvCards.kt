package app.iduanju.ui.tv.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.data.WatchProgress
import app.iduanju.data.Catalog
import app.iduanju.ui.home.HomeFmt
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens
import coil.compose.AsyncImage
import coil.request.ImageRequest

private val PosterShape = RoundedCornerShape(TvDimens.posterRadius)
private val WideShape = RoundedCornerShape(TvDimens.cardRadius)

/**
 * 竖版海报卡（3:4）：封面、排名徽标、底部状态角标；标题与「题材 · N 集」在海报下方。
 * 聚焦时海报放大 1.08 倍并加 accent 焦点环，标题变 accent。
 */
@Composable
fun TvPosterCard(
    series: HGSeries,
    key: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    rank: Int = 0,
    meta: String? = null,
    zone: String? = null,
) {
    val focus = tvFocus(key = key, onClick = {
        Catalog.rememberPreview(series.seriesId, series.title, series.cover)
        onClick()
    }, shape = PosterShape, zone = zone)
    val c = IdjThemeColors
    Column(focus.modifier.then(modifier).width(TvDimens.posterWidth)) {
        Box(Modifier.fillMaxWidth().aspectRatio(3f / 4f).clip(PosterShape).background(c.elevated).border(1.dp, c.cardBorder, PosterShape)) {
            var unavailable by androidx.compose.runtime.remember(series.cover) { androidx.compose.runtime.mutableStateOf(false) }
            if (series.cover.isBlank() || unavailable) TvPosterPlaceholder(series.title)
            else {
                val ctx = LocalContext.current
                val req = androidx.compose.runtime.remember(series.cover) {
                    ImageRequest.Builder(ctx).data(series.cover).size(240, 320).build()
                }
                AsyncImage(req, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, onError = { unavailable = true })
            }
            HomeFmt.progress(series)?.let { TvPosterBadge(it, Modifier.align(Alignment.BottomStart).padding(5.dp)) }
            if (rank > 0) TvRankBadge(rank, Modifier.align(Alignment.TopStart).padding(4.dp))
        }
        Column(Modifier.padding(horizontal = TvDimens.spaceXs).padding(bottom = TvDimens.spaceXs)) {
            TvCardTitle(series.title, focus.focused)
            TvEllipsis(meta ?: HomeFmt.meta(series), color = IdjThemeColors.secondary, fontSize = TvDimens.textSmall, modifier = Modifier.padding(top = 1.dp))
        }
    }
}

/** 没有封面时的占位：黑曜石渐变底 + 微妙青柠高光 + 居中双字徽章，告别死板灰块。 */
@Composable
internal fun TvPosterPlaceholder(title: String, modifier: Modifier = Modifier) {
    val c = IdjThemeColors
    Box(
        modifier
            .fillMaxSize()
            .background(
                Brush.linearGradient(
                    colors = listOf(Color(0xFF1D1F28), Color(0xFF121319), Color(0xFF0E0F14)),
                ),
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.radialGradient(
                        colors = listOf(c.accent.copy(alpha = 0.12f), Color.Transparent),
                        radius = 220f,
                    ),
                ),
        )
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            TvIconView(TvIcon.Movie, tint = c.accent.copy(alpha = 0.55f), size = 20.dp)
            Text(
                title.take(2),
                color = c.text.copy(alpha = 0.78f),
                fontSize = TvDimens.textBody,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
            )
        }
    }
}

/** 原版角标：左下黑 62% 圆角块。 */
@Composable
fun TvPosterBadge(text: String, modifier: Modifier = Modifier) {
    Text(
        text, color = Color.White, fontSize = TvDimens.textSmall, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
        modifier = modifier.clip(RoundedCornerShape(4.dp)).background(Color.Black.copy(alpha = 0.62f)).padding(horizontal = 5.dp, vertical = 1.dp),
    )
}

/** 排名徽标：前三名用奖牌色。 */
@Composable
fun TvRankBadge(rank: Int, modifier: Modifier = Modifier) {
    val c = IdjThemeColors
    val medal: Color = when (rank) { 1 -> c.gold; 2 -> c.silver; 3 -> c.bronze; else -> Color.White }
    Box(
        modifier.size(26.dp).background(Color.Black.copy(alpha = 0.68f), CircleShape).border(1.5.dp, medal, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Text(rank.toString(), color = medal, fontSize = TvDimens.textSmall, fontWeight = FontWeight.ExtraBold, maxLines = 1)
    }
}

/** 进度条（原型 .progress）。 */
@Composable
fun TvProgressBar(ratio: Float, modifier: Modifier = Modifier) {
    val fraction = if (ratio.isFinite()) ratio.coerceIn(0f, 1f) else 0f
    Box(modifier.fillMaxWidth().height(3.dp).background(IdjThemeColors.glassBorder, CircleShape)) {
        if (fraction > 0f) Box(Modifier.fillMaxWidth(fraction).height(3.dp).background(IdjThemeColors.accent, CircleShape))
    }
}

/**
 * 继续观看卡（16:9）：封面底图 + 底部渐变 + 标题 / 「看到第N集 · m:ss」/ 进度条，聚焦时右上角出现播放钮。
 */
@Composable
fun TvContinueCard(progress: WatchProgress, key: String, onClick: () -> Unit, modifier: Modifier = Modifier, zone: String? = null) {
    val c = IdjThemeColors
    val focus = tvFocus(key = key, onClick = onClick, shape = WideShape, zone = zone)
    val ratio = progress.fraction
    Box(focus.modifier.then(modifier).width(TvDimens.wideCardWidth).aspectRatio(16f / 9f).clip(WideShape).background(c.elevated).border(1.dp, c.cardBorder, WideShape)) {
        val cover = progress.cover.ifEmpty { Catalog.peekCover(progress.seriesId) }
        val ctx = LocalContext.current
        val req = androidx.compose.runtime.remember(cover) {
            ImageRequest.Builder(ctx).data(cover).size(360, 202).build()
        }
        AsyncImage(req, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.25f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.88f))))
        Column(Modifier.align(Alignment.BottomStart).fillMaxSize().padding(horizontal = TvDimens.spaceLg, vertical = TvDimens.spaceMd), verticalArrangement = Arrangement.Bottom) {
            TvEllipsis(progress.title, color = Color.White, fontSize = TvDimens.textBody, fontWeight = FontWeight.Bold)
            TvEllipsis("看到第${progress.episodeNumber}集 · ${app.iduanju.ui.tv.formatSeconds(progress.seconds)}", color = Color.White.copy(alpha = 0.8f), fontSize = TvDimens.textSmall, modifier = Modifier.padding(top = 2.dp))
            TvProgressBar(ratio, Modifier.padding(top = 3.dp))
        }
        if (focus.focused) {
            Box(Modifier.align(Alignment.TopEnd).padding(TvDimens.spaceMd).size(28.dp).background(Brush.horizontalGradient(listOf(c.accent, Color(0xFFA8DF28))), CircleShape), contentAlignment = Alignment.Center) {
                TvIconView(TvIcon.Play, tint = c.onAccent, size = 18.dp)
            }
        }
    }
}

/** 行尾的「全部」卡片（原型 .shelf-more）。 */
@Composable
fun TvShelfMoreTile(
    key: String,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    zone: String? = null,
    tileHeight: Dp = TvDimens.posterWidth * 4f / 3f,
) {
    val c = IdjThemeColors
    val focus = tvFocus(key = key, onClick = onClick, shape = PosterShape, zone = zone)
    val bg = if (focus.focused) c.text else c.elevated
    val tint = if (focus.focused) c.bg else c.text
    Column(
        focus.modifier.then(modifier).width(TvDimens.shelfMoreWidth).height(tileHeight)
            .background(bg, PosterShape).border(1.dp, if (focus.focused) c.text else c.glassBorder, PosterShape),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Box(Modifier.size(32.dp).background(if (focus.focused) c.bg.copy(alpha = 0.12f) else c.accentSoft, CircleShape), contentAlignment = Alignment.Center) {
            TvIconView(TvIcon.ChevronRight, tint = if (focus.focused) tint else c.accent, size = 18.dp)
        }
        Spacer(Modifier.height(TvDimens.spaceSm))
        TvEllipsis(label, color = tint, fontSize = TvDimens.textBody, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(horizontal = TvDimens.spaceXs))
    }
}
