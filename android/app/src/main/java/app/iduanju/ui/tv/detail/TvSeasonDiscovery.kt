package app.iduanju.ui.tv.detail

import app.iduanju.IdjApp
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.core.hongguo.HGSeriesDetail
import app.iduanju.core.hongguo.SeasonParser
import app.iduanju.core.plugin.PluginType
import app.iduanju.core.plugin.PluginVideo
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** One optional same-provider lookup; does not delay rendering the playable detail. */
internal suspend fun discoverTvDetailSeasons(detail: HGSeriesDetail): List<HGSeries> {
    if (detail.relatedSeries.any { it.seriesId.isNotBlank() && it.seriesId != detail.seriesId }) return emptyList()
    if (detail.nestedItems.isNotEmpty() || detail.episodes.isEmpty()) return emptyList()
    val pid = PluginVideo.pluginId(detail.seriesId) ?: return emptyList()
    val base = seasonTitle(detail.title).base
    if (base.length < 4) return emptyList()
    return try {
        withContext(Dispatchers.IO) {
            val provider = IdjApp.instance.plugins.video(pid)
            if (provider.m.type != PluginType.shortdrama || !provider.hasExport("search")) return@withContext emptyList()
            matchTvDetailSeasons(detail, provider.search(base, 1).items)
        }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        emptyList() // A missing/failed optional shelf must not replace playable detail with an error.
    }
}

private val bareSequel = Regex("^(.{4,}[^\\d\\s])\\s*([2-9])$")

private fun seasonTitle(title: String): SeasonParser.Info {
    val parsed = SeasonParser.parse(title)
    if (parsed.explicit || SeasonParser.spinoffTag(title) != null) return parsed
    val match = bareSequel.matchEntire(parsed.base) ?: return parsed
    return SeasonParser.Info(match.groupValues[1], match.groupValues[2].toInt(), true)
}

internal fun matchTvDetailSeasons(detail: HGSeriesDetail, results: List<HGSeries>): List<HGSeries> {
    val pid = PluginVideo.pluginId(detail.seriesId) ?: return emptyList()
    val current = seasonTitle(detail.title)
    if (current.base.length < 4 || SeasonParser.spinoffTag(detail.title) != null) return emptyList()
    val self = detail.relatedSeries.firstOrNull { it.seriesId == detail.seriesId }
        ?: HGSeries(detail.seriesId, detail.title, detail.cover, episodeCount = detail.totalEps)
    // Do not treat same-title remakes, unrelated fuzzy search hits, or duplicates for one season as siblings.
    val siblings = results.asSequence()
        .filter { it.seriesId != detail.seriesId && PluginVideo.pluginId(it.seriesId) == pid }
        .distinctBy { it.seriesId }
        .filter { SeasonParser.spinoffTag(it.title) == null }
        .map { it to seasonTitle(it.title) }
        .filter { (_, parsed) -> parsed.base.equals(current.base, ignoreCase = true) && parsed.number != current.number }
        .groupBy { it.second.number }
        .values.mapNotNull { it.singleOrNull() }
    if (siblings.isEmpty()) return emptyList()
    return (siblings + (self to current)).sortedBy { it.second.number }.map { it.first }
}
