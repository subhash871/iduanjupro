package app.iduanju.ui.tv.detail

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import app.iduanju.core.hongguo.HGSeriesDetail
import app.iduanju.core.hongguo.SeasonParser
import app.iduanju.data.Catalog
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.components.TvClipRow
import app.iduanju.ui.tv.components.TvPosterCard
import app.iduanju.ui.tv.components.TvSectionTitle
import app.iduanju.ui.tv.focus.TvMemory
import app.iduanju.ui.tv.focus.TvPageMemory
import app.iduanju.ui.tv.theme.TvDimens

private const val SEASONS_ZONE = "detail:seasons"

@Composable
internal fun TvDetailSeasons(detail: HGSeriesDetail, memory: TvPageMemory, onOpen: (String) -> Unit) {
    val seasons = remember(detail.relatedSeries) {
        detail.relatedSeries.filter { it.seriesId.isNotBlank() }.distinctBy { it.seriesId }
    }
    val alternatives = seasons.filter { it.seriesId != detail.seriesId }
    if (alternatives.isEmpty()) return

    val current = seasons.firstOrNull { it.seriesId == detail.seriesId }
    val currentLabel = current?.let { SeasonParser.label(it, seasons) }
    val scroll = TvMemory.stateOf(memory, "seasons:scroll") { ScrollState(0) }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceSm)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            TvSectionTitle("系列", Modifier.weight(1f))
            val count = alternatives.size + 1
            val summary = currentLabel?.takeIf { it.isNotBlank() }?.let { "当前：$it，共 $count 季" } ?: "共 $count 季"
            Text(summary, color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta)
        }
        TvClipRow(scroll, contentPadding = PaddingValues(horizontal = TvDimens.spaceSm, vertical = TvDimens.spaceMd)) {
            alternatives.forEach { season ->
                key(season.seriesId) {
                    val cover = season.cover.ifBlank { Catalog.peekCover(season.seriesId) }
                    val meta = listOfNotNull(
                        SeasonParser.label(season, seasons),
                        season.episodeCount.takeIf { it > 0 }?.let { "$it 集" },
                    ).joinToString(" · ")
                    TvPosterCard(
                        series = season.copy(cover = cover),
                        key = "$SEASONS_ZONE:${season.seriesId}",
                        zone = SEASONS_ZONE,
                        meta = meta,
                        onClick = { onOpen(season.seriesId) },
                    )
                }
            }
        }
    }
}
