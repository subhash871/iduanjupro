package app.iduanju.ui.tv

import app.iduanju.core.hongguo.HGSeries
import app.iduanju.core.hongguo.HGSeriesDetail
import app.iduanju.ui.tv.detail.matchTvDetailSeasons
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TvSeasonDiscoveryTest {
    private fun item(id: String, title: String, plugin: String = "test") =
        HGSeries(seriesId = "plugin:$plugin:$id", title = title)

    @Test fun findsBareNumberedSequelAndReverseLookupWithoutFuzzyMatches() {
        val first = item("one", "我真没想重生啊")
        val second = item("two", "我真没想重生啊2")
        val results = listOf(
            second, second, first,
            item("fuzzy", "真敢让我重生啊大学篇壹"),
            item("same", first.title),
            item("spinoff", "我真没想重生啊 第三季番外"),
            item("other", "我真没想重生啊第三季", plugin = "other"),
        )
        assertEquals(listOf(first, second), matchTvDetailSeasons(HGSeriesDetail(first.seriesId, first.title), results))
        assertEquals(listOf(first, second), matchTvDetailSeasons(HGSeriesDetail(second.seriesId, second.title), results.filterNot { it.seriesId == "plugin:test:same" }))
    }

    @Test fun explicitNumbersWorkButAmbiguousSameSeasonAndUnrelatedTitlesDoNot() {
        val first = item("one", "平凡人生第一季")
        val two = item("two", "平凡人生第二季")
        val ambiguous = item("duplicate", "平凡人生 Season 2")
        val detail = HGSeriesDetail(first.seriesId, first.title)
        assertEquals(listOf(first, two), matchTvDetailSeasons(detail, listOf(two)))
        assertTrue(matchTvDetailSeasons(detail, listOf(two, ambiguous, item("fuzzy", "平凡的一生第二季"))).isEmpty())
    }
}
