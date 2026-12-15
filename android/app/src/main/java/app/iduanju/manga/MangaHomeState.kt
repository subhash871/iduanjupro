package app.iduanju.manga

import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import app.iduanju.core.manga.MangaCategory
import app.iduanju.core.manga.MangaItem
import app.iduanju.core.manga.MangaProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Owned by the home back-stack entry, not the transient MangaHomePage composition. */
class MangaHomeState : ViewModel() {
    val source = mutableStateOf("")
    val category = mutableStateOf<MangaCategory?>(null)
    val query = mutableStateOf("")
    val searching = mutableStateOf<String?>(null)

    private data class FeedKey(val source: String, val category: String, val query: String?)
    private val feeds = LinkedHashMap<FeedKey, MangaHomeFeed>()

    fun selectSource(next: String) {
        if (source.value == next) return
        source.value = next
        category.value = null
        query.value = ""
        searching.value = null
    }

    internal fun feed(source: String, category: MangaCategory, query: String?): MangaHomeFeed {
        val key = FeedKey(source, category.id, query)
        feeds.remove(key)?.let { feed ->
            feeds[key] = feed
            return feed
        }
        // Bound retained results when browsing many sources/categories/searches.
        if (feeds.size >= 6) {
            val oldest = feeds.keys.first()
            feeds.remove(oldest)?.job?.cancel()
        }
        return MangaHomeFeed().also { feeds[key] = it }
    }

    internal fun loadMore(feed: MangaHomeFeed, provider: MangaProvider, category: MangaCategory, query: String?) {
        if (feed.loading.value || !feed.hasMore.value) return
        feed.loading.value = true
        // Opening detail disposes the page composition. Let the request finish in the home VM,
        // otherwise returning can leave a cancelled page marked as loading indefinitely.
        feed.job = viewModelScope.launch {
            try {
                val nextPage = feed.page.intValue + 1
                val result = withContext(Dispatchers.IO) {
                    query?.let { provider.search(it, nextPage) } ?: provider.list(category, nextPage)
                }
                val seen = feed.items.mapTo(HashSet()) { it.id }
                feed.items.addAll(result.items.filter { seen.add(it.id) })
                feed.page.intValue = nextPage
                feed.hasMore.value = result.hasMore
                feed.error.value = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                feed.error.value = e.message ?: "加载失败"
                feed.hasMore.value = false
            } finally {
                feed.loading.value = false
            }
        }
    }
}

internal class MangaHomeFeed {
    val items = mutableStateListOf<MangaItem>()
    val page = mutableIntStateOf(0)
    val hasMore = mutableStateOf(true)
    val loading = mutableStateOf(false)
    val error = mutableStateOf<String?>(null)
    val grid = LazyGridState()
    var job: Job? = null
}
