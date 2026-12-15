package app.iduanju.ui.tv.detail

import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import app.iduanju.core.hongguo.HGEpisode
import app.iduanju.core.hongguo.HGSeriesDetail
import app.iduanju.ui.detail.EpisodeGroups
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.components.TvChip
import app.iduanju.ui.tv.components.TvChipRow
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens

/** 一条线路（多线路源）或默认线路。 */
data class TvEpisodeLine(val id: String, val name: String, val episodes: List<HGEpisode>)

/** 选集状态：线路 → 区间 → 正序 / 倒序；详情页与播放器选集面板各持一份。 */
@Stable
class TvEpisodePickerState(lineId: String? = null, rangeIndex: Int = 0, isDescending: Boolean = false) {
    var lineId by mutableStateOf(lineId)
    var rangeIndex by mutableIntStateOf(rangeIndex)
    var isDescending by mutableStateOf(isDescending)

    fun updated(lineId: String? = this.lineId, rangeIndex: Int = this.rangeIndex, isDescending: Boolean = this.isDescending) =
        TvEpisodePickerState(lineId, rangeIndex, isDescending)
}

const val DEFAULT_LINE_ID = "default"
private const val GRID_COLUMNS = 10
private const val LABEL_WIDTH_DP = 96
private const val CELL_HEIGHT_DP = 38

private val CellShape = RoundedCornerShape(TvDimens.cellRadius)

/** 详情的线路：有多线路就列出来，否则一条默认线路（[detail.episodes] 永远是默认线路）。 */
fun tvEpisodeLines(detail: HGSeriesDetail): List<TvEpisodeLine> {
    val lines = detail.lines.filter { it.episodes.isNotEmpty() }
    if (lines.isNotEmpty()) return lines.map { TvEpisodeLine(it.id, it.name, it.episodes) }
    return listOf(TvEpisodeLine(DEFAULT_LINE_ID, "默认线路", detail.episodes))
}

/** 默认选集状态：区间定位到当前集所在分组。 */
fun defaultPickerState(detail: HGSeriesDetail, currentEpisode: Int, lineId: String? = null): TvEpisodePickerState {
    val lines = tvEpisodeLines(detail)
    val line = lines.firstOrNull { it.id == lineId } ?: lines.firstOrNull()
    val eps = line?.episodes.orEmpty()
    val ranges = EpisodeGroups.ranges(eps.size)
    val index = ranges.indexOfFirst { r -> eps.subList(r.first, r.last + 1).any { it.ep == currentEpisode } }.coerceAtLeast(0)
    return TvEpisodePickerState(lineId = line?.id, rangeIndex = index)
}

/**
 * 选集区（原型 episodePicker）：线路行 → 区间 + 正序 / 倒序行 → 集数网格；当前集带标记。
 * @param keyPrefix detail 或 player-ep，与原型的焦点 key 前缀一致
 */
@Composable
fun TvEpisodePicker(
    lines: List<TvEpisodeLine>,
    state: TvEpisodePickerState,
    keyPrefix: String,
    currentEpisode: Int,
    onChange: (TvEpisodePickerState) -> Unit,
    onPick: (TvEpisodeLine, HGEpisode) -> Unit,
    modifier: Modifier = Modifier,
) {
    val line = lines.firstOrNull { it.id == state.lineId } ?: lines.firstOrNull()
    val eps = line?.episodes.orEmpty()
    Column(modifier, verticalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        if (lines.size > 1) PickerRow("线路 · 共 ${lines.size} 条") {
            lines.forEach { l ->
                TvChip("${keyPrefix}:line:${l.id}", l.name, { onChange(state.updated(lineId = l.id, rangeIndex = 0)) }, isSelected = l.id == line?.id, count = l.episodes.size, zone = "$keyPrefix:lines")
            }
        }
        PickerRow("") { RangeChips(keyPrefix, eps, state, onChange) }
        if (line != null) EpisodeCells(keyPrefix, eps, state, currentEpisode) { onPick(line, it) }
    }
}

@Composable
private fun PickerRow(label: String, content: @Composable () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        if (label.isNotEmpty()) Text(label, color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta, modifier = Modifier.width(LABEL_WIDTH_DP.dp))
        TvChipRow(Modifier.weight(1f), content = content)
    }
}

/** 区间 Chip（如 1-30）+ 正序 / 倒序切换；倒序时区间也倒排。 */
@Composable
private fun RangeChips(keyPrefix: String, eps: List<HGEpisode>, state: TvEpisodePickerState, onChange: (TvEpisodePickerState) -> Unit) {
    val zone = "$keyPrefix:ranges"
    val ranges = EpisodeGroups.ranges(eps.size)
    val selected = state.rangeIndex.coerceIn(0, ranges.lastIndex.coerceAtLeast(0))
    val ordered = if (state.isDescending) ranges.indices.reversed() else ranges.indices.toList()
    ordered.forEach { index ->
        TvChip("$keyPrefix:range:$index", EpisodeGroups.label(ranges[index], eps), { onChange(state.updated(rangeIndex = index)) }, isSelected = index == selected, zone = zone)
    }
    TvChip("$keyPrefix:order", if (state.isDescending) "倒序" else "正序", { onChange(state.updated(isDescending = !state.isDescending)) }, zone = zone)
}

/** 网格：当前区间内的集数，倒序时反排；每行 [GRID_COLUMNS] 格。 */
@Composable
private fun EpisodeCells(keyPrefix: String, eps: List<HGEpisode>, state: TvEpisodePickerState, currentEpisode: Int, onPick: (HGEpisode) -> Unit) {
    val ranges = EpisodeGroups.ranges(eps.size)
    val range = ranges.getOrNull(state.rangeIndex.coerceIn(0, (ranges.size - 1).coerceAtLeast(0))) ?: return
    val shown = eps.subList(range.first, range.last + 1).let { if (state.isDescending) it.reversed() else it }
    val zone = "$keyPrefix:grid"
    Column(Modifier.padding(top = TvDimens.spaceXs), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceSm)) {
        shown.chunked(GRID_COLUMNS).forEach { rowEpisodes ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceSm)) {
                rowEpisodes.forEach { ep -> EpisodeCell("$keyPrefix:ep:${ep.ep}", ep.ep, ep.ep == currentEpisode, zone, Modifier.weight(1f)) { onPick(ep) } }
                repeat(GRID_COLUMNS - rowEpisodes.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

/** 单集格：当前集带 accent 底与右上角圆点，聚焦时白底深字。 */
@Composable
private fun EpisodeCell(key: String, number: Int, isCurrent: Boolean, zone: String, modifier: Modifier, onClick: () -> Unit) {
    val focus = tvFocus(key = key, onClick = onClick, modifier = modifier, shape = CellShape, zone = zone, scaleOnFocus = false)
    val colors = cellColors(focus.focused, isCurrent)
    val cellModifier = focus.modifier.height(CELL_HEIGHT_DP.dp).background(colors.first, CellShape)
        .then(colors.third?.let { Modifier.border(TvDimens.focusRing, it, CellShape) } ?: Modifier)
    Box(cellModifier, contentAlignment = Alignment.Center) {
        Text(number.toString(), color = colors.second, fontSize = TvDimens.textBody, fontWeight = FontWeight.SemiBold)
        if (isCurrent) Box(Modifier.align(Alignment.TopEnd).padding(4.dp).size(5.dp).background(IdjThemeColors.accent, RoundedCornerShape(50)))
    }
}

@Composable
private fun cellColors(isFocused: Boolean, isCurrent: Boolean): Triple<Color, Color, Color?> {
    val c = IdjThemeColors
    return when {
        isFocused -> Triple(c.text, c.bg, c.accent)
        isCurrent -> Triple(c.accentSoft, c.accent, c.accentLine)
        else -> Triple(Color.White.copy(alpha = 0.07f), c.text, null)
    }
}
