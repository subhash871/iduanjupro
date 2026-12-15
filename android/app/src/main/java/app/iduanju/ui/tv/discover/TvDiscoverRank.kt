package app.iduanju.ui.tv.discover

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.components.TvChip
import app.iduanju.ui.tv.components.TvChipRow
import app.iduanju.ui.tv.components.TvEmptyState
import app.iduanju.ui.tv.components.TvIcon
import app.iduanju.ui.tv.components.TvIconView
import app.iduanju.ui.tv.components.TvRankBadge
import app.iduanju.ui.tv.components.TvSkeletonBlock
import app.iduanju.ui.tv.components.TvTagRow
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens
import coil.compose.AsyncImage

private const val PODIUM_SIZE = 3
private const val TAG_LIMIT = 2
private const val RANK_COLUMNS = 2
private const val PODIUM_POSTER_WIDTH_DP = 84
private const val RANK_THUMB_WIDTH_DP = 36
private val PodiumPosterHeight = (PODIUM_POSTER_WIDTH_DP * 4f / 3f).dp
private const val PODIUM_META_WIDTH = 0.6f

@Composable
internal fun DiscoverPodiumSkeleton() {
    Row(
        Modifier.padding(top = TvDimens.spaceXl).fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceLg),
    ) {
        repeat(PODIUM_SIZE) { PodiumSkeletonCard(Modifier.weight(1f)) }
    }
}

@Composable
private fun PodiumSkeletonCard(modifier: Modifier) {
    Row(
        modifier.background(Color.White.copy(alpha = 0.055f), RoundedCornerShape(TvDimens.cardRadius))
            .padding(TvDimens.spaceMd),
        horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceLg),
    ) {
        TvSkeletonBlock(Modifier.size(PODIUM_POSTER_WIDTH_DP.dp, PodiumPosterHeight), TvDimens.posterRadius)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
            TvSkeletonBlock(Modifier.fillMaxWidth().height(TvDimens.spaceLg))
            TvSkeletonBlock(Modifier.fillMaxWidth(PODIUM_META_WIDTH).height(TvDimens.spaceMd))
        }
    }
}

/** 榜单模式的片源行与子榜行（原型 chipLine）；选中项预置为分区记忆，从别的行进入时先落在选中项。 */
@Composable
fun DiscoverChipLine(label: String, zone: String, selectedKey: String?, options: List<Triple<String, String, () -> Unit>>) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        Text(label, color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta, modifier = Modifier.width(TvDimens.spaceXxl))
        TvChipRow(Modifier.weight(1f)) {
            options.forEach { (key, text, onClick) ->
                TvChip(key, text, onClick, isSelected = key == selectedKey, zone = zone)
            }
        }
    }
}

/** 前三名大海报 + 右侧信息（原型 podiumCard）。 */
@Composable
fun DiscoverPodiumCard(series: HGSeries, rank: Int, onOpen: (String) -> Unit, modifier: Modifier = Modifier) {
    val c = IdjThemeColors
    val focus = tvFocus(key = discoverRankKey(series.seriesId), onClick = { onOpen(series.seriesId) }, shape = RoundedCornerShape(TvDimens.cardRadius), zone = "discover:podium", focusScale = 1.03f)
    val bg = if (focus.focused) c.text else Color.White.copy(alpha = 0.055f)
    val tint = if (focus.focused) c.bg else c.text
    val sub = if (focus.focused) c.elevated else c.secondary
    Row(focus.modifier.then(modifier).fillMaxWidth().clip(RoundedCornerShape(TvDimens.cardRadius)).background(bg).padding(TvDimens.spaceMd), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceLg)) {
        Box(Modifier.width(PODIUM_POSTER_WIDTH_DP.dp).height(PodiumPosterHeight).clip(RoundedCornerShape(TvDimens.posterRadius)).background(c.elevated)) {
            TvIconView(TvIcon.Movie, Modifier.align(Alignment.Center), tint = c.secondary)
            AsyncImage(series.cover, null, Modifier.size(PODIUM_POSTER_WIDTH_DP.dp, PodiumPosterHeight), contentScale = ContentScale.Crop)
            TvRankBadge(rank, Modifier.align(Alignment.TopStart).padding(4.dp))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
            Text(series.title, color = tint, fontSize = TvDimens.textTitle, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            TvTagRow(series.tags, limit = TAG_LIMIT)
            if (series.playCount > 0) Text(heatLabel(series), color = if (focus.focused) sub else c.accentWarm, fontSize = TvDimens.textSmall)
            Text(series.subtitle ?: series.tags.firstOrNull().orEmpty(), color = sub, fontSize = TvDimens.textSmall, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** 第 4 名起的列表行（原型 rankRow）：名次 · 小海报 · 剧名 / 题材 / 状态与热度。 */
@Composable
fun DiscoverRankRow(series: HGSeries, rank: Int, onOpen: (String) -> Unit, modifier: Modifier = Modifier) {
    val c = IdjThemeColors
    val focus = tvFocus(key = discoverRankKey(series.seriesId), onClick = { onOpen(series.seriesId) }, shape = RoundedCornerShape(TvDimens.cardRadius), scaleOnFocus = false)
    val bg = if (focus.focused) c.text else Color.Transparent
    val tint = if (focus.focused) c.bg else c.text
    val sub = if (focus.focused) c.elevated else c.secondary
    Row(
        focus.modifier.then(modifier).fillMaxWidth().background(bg, RoundedCornerShape(TvDimens.cardRadius)).padding(horizontal = TvDimens.spaceMd, vertical = TvDimens.spaceSm),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd),
    ) {
        Text(rank.toString(), color = c.rankColor(rank), fontSize = TvDimens.textTitle, fontWeight = FontWeight.ExtraBold, modifier = Modifier.width(20.dp))
        Box(Modifier.width(RANK_THUMB_WIDTH_DP.dp).height((RANK_THUMB_WIDTH_DP * 4f / 3f).dp).clip(RoundedCornerShape(TvDimens.cellRadius)).background(c.elevated)) {
            TvIconView(TvIcon.Movie, Modifier.align(Alignment.Center), tint = c.secondary)
            AsyncImage(series.cover, null, Modifier.size(RANK_THUMB_WIDTH_DP.dp, (RANK_THUMB_WIDTH_DP * 4f / 3f).dp), contentScale = ContentScale.Crop)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(series.title, color = tint, fontSize = TvDimens.textBody, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            TvTagRow(series.tags, limit = TAG_LIMIT)
            Row(horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
                Text(series.subtitle.orEmpty(), color = sub, fontSize = TvDimens.textSmall)
                if (series.playCount > 0) Text(heatLabel(series), color = sub, fontSize = TvDimens.textSmall)
            }
        }
    }
}

/** 原型 formatHeat：万 / 亿。 */
fun heatLabel(series: HGSeries): String {
    val n = series.playCount
    val text = when {
        n >= 100_000_000 -> String.format(java.util.Locale.US, "%.1f亿", n / 100_000_000.0)
        n >= 10_000 -> String.format(java.util.Locale.US, "%.1f万", n / 10_000.0)
        else -> n.toString()
    }
    return "${text}热度"
}

/** 榜单内容：前三名一行三张，其余两列列表。 */
@Composable
fun DiscoverRankList(items: List<HGSeries>, onOpen: (String) -> Unit) {
    if (items.isEmpty()) {
        TvEmptyState(title = "这个榜单暂时没有内容", message = "换个子榜或片源看看")
        return
    }
    Row(Modifier.padding(top = TvDimens.spaceXl).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceLg)) {
        items.take(PODIUM_SIZE).forEachIndexed { index, s -> DiscoverPodiumCard(s, index + 1, onOpen, Modifier.weight(1f)) }
    }
    DiscoverRankRows(items.drop(PODIUM_SIZE), onOpen)
}

@Composable
private fun DiscoverRankRows(rest: List<HGSeries>, onOpen: (String) -> Unit) {
    val ranked = rest.mapIndexed { index, s -> s to (PODIUM_SIZE + index + 1) }
    Column(Modifier.padding(top = TvDimens.spaceXl), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
        ranked.chunked(RANK_COLUMNS).forEach { pair ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXl)) {
                pair.forEach { (s, rank) -> DiscoverRankRow(s, rank, onOpen, Modifier.weight(1f)) }
                if (pair.size < RANK_COLUMNS) Spacer(Modifier.weight(1f))
            }
        }
    }
}
