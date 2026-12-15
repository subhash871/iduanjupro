package app.iduanju.ui.tv

import app.iduanju.core.cms.CMSCategory
import app.iduanju.core.hongguo.HGPage
import app.iduanju.core.hongguo.HGPanel
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.ui.tv.discover.TvDiscoverState
import app.iduanju.ui.tv.search.TvSearchState
import app.iduanju.ui.tv.source.TvBoard
import app.iduanju.ui.tv.source.TvSource
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class TvDiscoverySearchStateTest {
    @Test fun multiSourceSearchRetainsFailuresAndPaginatesIndependently() = runBlocking {
        val calls = mutableListOf<Triple<String, Int, String?>>()
        var fail = true
        val a = Source("a").apply {
            searchPage = { p, cursor ->
                calls.add(Triple(id, p, cursor))
                if (p == 1) HGPage(listOf(show("a1")), true, nextCursor = "next")
                else HGPage(listOf(show("a1"), show("a2")), false)
            }
        }
        val b = Source("b").apply {
            searchPage = { p, cursor ->
                calls.add(Triple(id, p, cursor))
                if (fail) error("unavailable")
                HGPage(listOf(show("b1")), false)
            }
        }
        val vm = TvSearchState().apply { query = "drama" }
        vm.search(listOf(a, b))
        assertEquals(listOf("a1"), vm.items.map { it.seriesId })
        assertNotNull(vm.error)
        fail = false
        vm.search(listOf(a, b), more = true)
        assertEquals(listOf("a1", "a2", "b1"), vm.items.map { it.seriesId })
        assertEquals(listOf(Triple("a", 1, null), Triple("b", 1, null), Triple("a", 2, "next"), Triple("b", 1, null)), calls)
        assertNull(vm.error)
        assertFalse(vm.hasMore)
        vm.query = "new"
        assertFalse(vm.isCurrent(listOf(a, b)))
    }

    @Test fun failureIsDistinctFromAnEmptySuccessfulSearch() = runBlocking {
        val source = Source("a").apply { searchPage = { _, _ -> error("offline") } }
        val vm = TvSearchState().apply { query = "drama" }
        vm.search(listOf(source))
        assertNotNull(vm.error)
        assertTrue(vm.hasMore)
        source.searchPage = { _, _ -> HGPage(emptyList(), false) }
        vm.search(listOf(source), more = true)
        assertTrue(vm.items.isEmpty())
        assertNull(vm.error)
        assertFalse(vm.hasMore)
    }

    @Test fun filtersCarryOffsetSessionAndSeenIdsAndResetOnNewSelection() = runBlocking {
        val source = Source("a").apply {
            filterPage = { ids, offset, session, seen ->
                if (offset == 0) {
                    assertNull(session)
                    assertTrue(seen.isEmpty())
                    HGPage(listOf(show(ids.firstOrNull() ?: "first")), true, nextOffset = 12, sessionId = "session")
                } else {
                    assertEquals(12, offset)
                    assertEquals("session", session)
                    assertEquals(listOf("first"), seen)
                    HGPage(listOf(show("first"), show("second")), false)
                }
            }
        }
        val vm = TvDiscoverState()
        vm.loadFiltered(source)
        vm.loadFiltered(source, more = true)
        assertEquals(listOf("first", "second"), vm.filterItems.map { it.seriesId })
        assertFalse(vm.filterHasMore)
        vm.selectFilter("genre", "new")
        assertFalse(vm.filterIsCurrent(source))
        vm.loadFiltered(source)
        assertEquals(listOf("new"), vm.filterItems.map { it.seriesId })
    }

    @Test fun returningToSameFilterDoesNotAcceptOldLoadMore() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val source = Source("a").apply {
            filterPage = { _, offset, _, _ ->
                if (offset == 0) HGPage(listOf(show("fresh")), true, nextOffset = 12)
                else {
                    started.complete(Unit)
                    release.await()
                    HGPage(listOf(show("stale")), false)
                }
            }
        }
        val vm = TvDiscoverState()
        vm.loadFiltered(source)
        val oldPage = launch { vm.loadFiltered(source, more = true) }
        started.await()
        vm.selectFilter("genre", "new")
        vm.resetFilters()
        release.complete(Unit)
        oldPage.join()
        assertFalse(vm.filterIsCurrent(source))
        assertEquals(listOf("fresh"), vm.filterItems.map { it.seriesId })
        vm.loadFiltered(source)
        assertTrue(vm.filterHasMore)
    }

    @Test fun changingBoardDoesNotShowOldResultsOnFailure() = runBlocking {
        val vm = TvDiscoverState()
        val source = Source("a")
        vm.loadRank(source, "hot")
        assertFalse(vm.rankIsCurrent(source, "new"))
        vm.loadRank(source, "new")
        assertTrue(vm.rankItems.isEmpty())
        assertNotNull(vm.rankError)
    }

    @Test fun recreatedSourceInstanceWithSameIdPreservesSearchAndDiscoverState() = runBlocking {
        val searchVm = TvSearchState().apply { query = "短剧" }
        val first = Source("same-id").apply { searchPage = { _, _ -> HGPage(listOf(show("s1")), false) } }
        searchVm.search(listOf(first))
        val recreated = Source("same-id")
        assertTrue("返回页面重新构建同 id TvSource 实例时搜索结果应保持有效", searchVm.isCurrent(listOf(recreated)))

        val discoverVm = TvDiscoverState()
        discoverVm.loadRank(first, "hot")
        assertTrue("返回页面重新构建同 id TvSource 实例时榜单结果应保持有效", discoverVm.rankIsCurrent(recreated, "hot"))
    }

    private class Source(id: String) : TvSource(id, id) {
        var searchPage: (Int, String?) -> HGPage = { _, _ -> HGPage(emptyList(), false) }
        var filterPage: suspend (List<String>, Int, String?, List<String>) -> HGPage = { _, _, _, _ -> HGPage(emptyList(), false) }
        override val boards = listOf(TvBoard("hot", "Hot"), TvBoard("new", "New"))
        override val categories = emptyList<CMSCategory>()
        override suspend fun rank(boardId: String, page: Int, offset: Int?, sessionId: String?, seenIds: List<String>): HGPage =
            if (boardId == "hot") HGPage(listOf(show("first")), false) else error("offline")
        override suspend fun filterPanel(genre: String) = HGPanel(emptyList())
        override suspend fun filteredList(filterIds: List<String>, offset: Int, sessionId: String?, seenIds: List<String>) =
            filterPage(filterIds, offset, sessionId, seenIds)
        override suspend fun search(keyword: String, page: Int) = searchPage(page, null)
        override suspend fun search(keyword: String, page: Int, cursor: String?) = searchPage(page, cursor)
        override suspend fun suggestions(keyword: String) = emptyList<HGSeries>()
    }

    companion object {
        private fun show(id: String) = HGSeries(seriesId = id)
    }
}
