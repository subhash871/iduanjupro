package app.iduanju.manga

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ViewModelStoreOwner
import androidx.lifecycle.viewmodel.compose.LocalViewModelStoreOwner
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.compose.runtime.CompositionLocalProvider
import app.iduanju.core.manga.MangaCategory
import app.iduanju.core.manga.MangaChapter
import app.iduanju.core.manga.MangaDetail
import app.iduanju.core.manga.MangaItem
import app.iduanju.core.manga.MangaPage
import app.iduanju.core.manga.MangaProvider
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

/** Offline state regression: disposing/recreating the home composition must not select provider zero. */
class MangaHomeStateTest {
    @get:Rule val ui = createComposeRule()

    @Test fun detailReturnKeepsSourceCategoryPagesAndScroll() {
        val store = ViewModelStore()
        val owner = object : ViewModelStoreOwner { override val viewModelStore = store }
        val visible = mutableStateOf(true)
        var observed: MangaHomeState? = null
        val category = MangaCategory("portraits", "Portraits")
        ui.setContent {
            CompositionLocalProvider(LocalViewModelStoreOwner provides owner) {
                if (visible.value) {
                    val state = viewModel<MangaHomeState>()
                    observed = state
                    val currentFeed = state.feed("p.second", category, "saved query")
                    LazyVerticalGrid(columns = GridCells.Fixed(1), state = currentFeed.grid) {
                        items(60) { Spacer(Modifier.height(80.dp)) }
                    }
                }
            }
        }
        lateinit var before: MangaHomeState
        lateinit var feed: MangaHomeFeed
        try {
            ui.runOnIdle {
                before = observed!!
                before.selectSource("p.second")
                before.category.value = category
                before.query.value = "saved query"
                before.searching.value = "saved query"
                feed = before.feed("p.second", category, "saved query")
                feed.items.add(MangaItem("p.second", "book", "Book", ""))
                feed.page.intValue = 3
                feed.hasMore.value = false
                feed.grid.requestScrollToItem(17, 23)
            }
            ui.runOnIdle {
                assertEquals(17, feed.grid.firstVisibleItemIndex)
                assertEquals(23, feed.grid.firstVisibleItemScrollOffset)
                visible.value = false
            }
            ui.waitForIdle()
            ui.runOnIdle { observed = null; visible.value = true }
            ui.runOnIdle {
                val restored = observed!!
                assertSame(before, restored)
                assertEquals("p.second", restored.source.value)
                assertEquals(category, restored.category.value)
                assertEquals("saved query", restored.query.value)
                assertEquals("saved query", restored.searching.value)
                val result = restored.feed("p.second", category, restored.searching.value)
                assertSame(feed, result)
                assertEquals(3, result.page.intValue)
                assertEquals("book", result.items.single().mangaId)
                assertFalse(result.hasMore.value)
                assertEquals(17, result.grid.firstVisibleItemIndex)
                assertEquals(23, result.grid.firstVisibleItemScrollOffset)
                // A source/category change must not reuse another feed's pagination or scroll.
                restored.selectSource("p.first")
                assertNull(restored.category.value)
                assertNull(restored.searching.value)
                assertEquals("", restored.query.value)
                val first = restored.feed("p.first", category, null)
                assertNotSame(feed, first)
                assertEquals(0, first.page.intValue)
                assertTrue(first.items.isEmpty())
                assertSame(feed, restored.feed("p.second", category, "saved query"))
            }
        } finally {
            ui.runOnIdle { store.clear() }
        }
    }

    @Test fun loadMoreAppendsWithoutDuplicatesAndDoesNotReloadFinishedFeed() {
        val vm = MangaHomeState()
        val category = MangaCategory("all", "All")
        val calls = AtomicInteger()
        val provider = object : MangaProvider {
            override val source = "p.second"
            override val label = "Second source"
            override val note = "Offline fixture"
            override val categories = listOf(category)
            override val imageHeaders = emptyMap<String, String>()
            override fun list(c: MangaCategory, page: Int): MangaPage {
                calls.incrementAndGet()
                return MangaPage(listOf(MangaItem(source, "duplicate", "Book", ""),
                    MangaItem(source, "page$page", "Page $page", "")), page < 2)
            }
            override fun search(q: String, page: Int) = list(category, page)
            override fun detail(m: MangaItem): MangaDetail = error("Not needed")
            override fun pages(m: MangaItem, c: MangaChapter): List<String> = error("Not needed")
        }
        lateinit var feed: MangaHomeFeed
        ui.runOnIdle { feed = vm.feed(provider.source, category, null); vm.loadMore(feed, provider, category, null) }
        ui.waitUntil(5_000) { !feed.loading.value }
        ui.runOnIdle { vm.loadMore(feed, provider, category, null) }
        ui.waitUntil(5_000) { !feed.loading.value }
        ui.runOnIdle {
            assertEquals(2, feed.page.intValue)
            assertEquals(3, feed.items.size)
            assertFalse(feed.hasMore.value)
            vm.loadMore(feed, provider, category, null)
            assertEquals(2, calls.get())
        }
    }
}
