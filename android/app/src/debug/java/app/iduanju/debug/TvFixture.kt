package app.iduanju.debug

import app.iduanju.core.cms.CMSCategory
import app.iduanju.core.hongguo.HGEpisode
import app.iduanju.core.hongguo.HGFilterOption
import app.iduanju.core.hongguo.HGFilterRow
import app.iduanju.core.hongguo.HGPage
import app.iduanju.core.hongguo.HGPanel
import app.iduanju.core.hongguo.HGPlayLine
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.core.hongguo.HGSeriesDetail
import app.iduanju.ui.player.PlayerFixture
import app.iduanju.ui.tv.source.TvBoard
import app.iduanju.ui.tv.source.TvSource
import app.iduanju.ui.tv.source.TvSourceRepo

/**
 * Debug-only 电视端夹具片源「本地样例」：没有任何已安装插件时出现在首页、搜索与找剧，
 * 榜单、筛选、搜索全部固定；主线路 48 集，备用线路含独有集数，均播放本地彩条。不依赖线上片源。
 */
object TvFixture {
    const val SOURCE_ID = "ui-tv"
    const val SOURCE_NAME = "本地样例"
    const val EPISODE_COUNT = 48
    const val PRIMARY_LINE_ID = "fixture-main"
    const val BACKUP_LINE_ID = "fixture-backup"
    const val BACKUP_ONLY_EPISODE = 49
    private const val ALL_OPTION = "all"
    private const val BASELINE_VIDEO_ASSET = "player_landscape_baseline.mp4"

    private val titles = listOf("样例短剧·壹", "样例短剧·贰", "样例短剧·叁", "样例短剧·肆", "样例短剧·伍", "样例短剧·陆", "样例短剧·柒", "样例短剧·捌")
    private val genres = listOf("都市", "悬疑", "古装", "都市", "悬疑", "都市", "古装", "悬疑")
    private val years = listOf("2025", "2024", "2025", "2024", "2025", "2025", "2024", "2025")

    fun seriesId(index: Int): String = PlayerFixture.TV_PREFIX + (index + 1)

    fun shows(): List<HGSeries> = titles.indices.map { i ->
        HGSeries(
            seriesId = seriesId(i), title = titles[i], subtitle = "全${EPISODE_COUNT}集",
            episodeCount = EPISODE_COUNT, playCount = 9_000_000L - i * 700_000L, tags = listOf(genres[i], years[i]),
        )
    }

    fun detail(sid: String): HGSeriesDetail {
        val index = sid.removePrefix(PlayerFixture.TV_PREFIX).toIntOrNull()?.minus(1)?.coerceIn(0, titles.lastIndex) ?: 0
        val episodes = (1..EPISODE_COUNT).map { HGEpisode(it, "fixture-$it", 60, "第 $it 集") }
        // Keep the usual first range intact. A short, sparse backup has visibly different
        // episode numbers, so playing the default line by mistake cannot pass the regression.
        val backup = listOf(3, BACKUP_ONLY_EPISODE).map { HGEpisode(it, "fixture-backup-$it", 60, "第 $it 集") }
        return HGSeriesDetail(
            seriesId = sid, title = titles[index], desc = "本地样例简介：用于检查电视端详情、选集与续播的固定数据，不代表真实片源。",
            author = SOURCE_NAME, totalEps = BACKUP_ONLY_EPISODE, tags = listOf(genres[index], "本地样例"), source = SOURCE_NAME,
            episodes = episodes,
            lines = listOf(HGPlayLine(PRIMARY_LINE_ID, "主线路", episodes), HGPlayLine(BACKUP_LINE_ID, "备用线路", backup)),
        )
    }

    fun search(keyword: String): List<HGSeries> = shows().filter { keyword.isBlank() || it.title.contains(keyword) || it.tags.any { g -> g.contains(keyword) } }

    private fun filterRows(): List<HGFilterRow> = listOf(
        HGFilterRow("genre", "类型", 0, options(listOf("全部") + genres.distinct())),
        HGFilterRow("year", "年份", 0, options(listOf("全部") + years.distinct())),
    )

    private fun options(labels: List<String>): List<HGFilterOption> = labels.map { HGFilterOption(if (it == "全部") ALL_OPTION else it, it) }

    private fun filtered(filterIds: List<String>): List<HGSeries> {
        val picks = filterIds.filter { it.isNotEmpty() && it != ALL_OPTION }.toSet()
        return shows().filter { s -> picks.isEmpty() || s.tags.any { it in picks } }
    }

    fun install() {
        TvSourceRepo.installFixtureLoader { listOf(FixtureSource()) }
        PlayerFixture.detailProvider = ::detail
        // 电视端夹具用 Baseline Profile 的视频：Android 5/6 模拟器的软解（OMX.google.h264.decoder）不支持原片的 High Profile
        PlayerFixture.videoAsset = BASELINE_VIDEO_ASSET
    }

    private class FixtureSource : TvSource(SOURCE_ID, SOURCE_NAME) {
        override val categories = listOf(CMSCategory("hot", "热播榜", isRank = true), CMSCategory("new", "新剧榜", isRank = true))
        override val boards = listOf(TvBoard("hot", "热播榜"), TvBoard("new", "新剧榜"))

        override suspend fun rank(boardId: String, page: Int, offset: Int?, sessionId: String?, seenIds: List<String>): HGPage {
            val all = shows().sortedByDescending { it.playCount }
            val list = if (boardId == "new") all.filter { years[titles.indexOf(it.title)] == "2025" } else all
            return page(list, offset ?: 0)
        }

        override suspend fun filterPanel(genre: String): HGPanel = HGPanel(filterRows())

        override suspend fun filteredList(filterIds: List<String>, offset: Int, sessionId: String?, seenIds: List<String>): HGPage =
            page(filtered(filterIds), offset)

        override suspend fun search(keyword: String, page: Int): HGPage = HGPage(this@TvFixture.search(keyword), hasMore = false)

        override suspend fun suggestions(keyword: String): List<HGSeries> = this@TvFixture.search(keyword).take(8)

        private fun page(list: List<HGSeries>, offset: Int): HGPage {
            val end = (offset + PAGE_SIZE).coerceAtMost(list.size)
            return HGPage(list.subList(offset.coerceIn(0, list.size), end), hasMore = end < list.size, nextOffset = if (end < list.size) end else null)
        }
    }

    private const val PAGE_SIZE = 12
}
