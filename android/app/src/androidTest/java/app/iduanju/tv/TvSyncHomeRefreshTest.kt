package app.iduanju.tv

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.iduanju.IdjApp
import app.iduanju.core.cms.CMSCategory
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.data.AppBackup
import app.iduanju.ui.home.BoardCache
import app.iduanju.ui.home.BoardSpec
import app.iduanju.ui.home.HomeCacheRevision
import app.iduanju.ui.home.HomeFeedState
import app.iduanju.ui.home.PluginEditorialCache
import app.iduanju.ui.tv.home.HomeBoardLoaders
import app.iduanju.ui.tv.home.TvHomeBoard
import app.iduanju.ui.tv.home.TvHomeContext
import app.iduanju.ui.tv.home.TvHomeEntry
import app.iduanju.ui.tv.home.TvHomePage
import app.iduanju.ui.tv.home.TvHomeTab
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

private const val REPRO_PLUGIN_ID = "sync-home-repro"
private const val REPRO_CATEGORY_ID = "cat-1"
private const val REPRO_BOARD_TITLE = "复现榜"
private const val REPRO_SERIES_ID = "repro-series-1"
private const val SETTLED_ITEM_COUNT = 1
/** 首页排序键：同步改它等同于「云端把首页结构改了」。 */
private const val REPRO_ORDER_KEY = "pl-sync-home-repro"
private const val LOAD_TIMEOUT_MS = 10_000L
private const val UI_TIMEOUT_MS = 10_000L

/** 只带 magic 与空 portable 的归档：解析得动、合并无副作用，等价于「云端与本机一模一样」。 */
private fun archiveWithoutChanges(): ByteArray = JSONObject()
    .put("magic", AppBackup.MAGIC_STRING)
    .put("version", 1)
    .put("portable", JSONObject())
    .toString().toByteArray(Charsets.UTF_8)

/** 云端改了首页排序：属于「首页结构真的变了」，首页必须重建。 */
private fun archiveWithReorderedHome(): ByteArray = JSONObject()
    .put("magic", AppBackup.MAGIC_STRING)
    .put("version", 1)
    .put("portable", JSONObject().put("homePrefs", JSONObject().put("homeOrder", JSONArray(listOf(REPRO_ORDER_KEY)))))
    .toString().toByteArray(Charsets.UTF_8)

/**
 * 同步恢复后的首页状态（手机端与电视端共用同一份首页缓存 [BoardCache]，加载副作用都以 [HomeCacheRevision] 为 key）：
 * 没有实际变更时不得清首页缓存、不得推进修订号；有变更时清缓存、推进修订号并把 loading / error 都复位。
 */
@RunWith(AndroidJUnit4::class)
class TvSyncHomeRefreshTest {
    private val ctx get() = IdjApp.instance
    private val board get() = BoardSpec.Plugin(REPRO_PLUGIN_ID, REPRO_CATEGORY_ID, REPRO_BOARD_TITLE)
    private lateinit var originalOrder: List<String>

    @Before fun setUp() {
        originalOrder = onMain { IdjApp.instance.settings.homeOrder }
        BoardCache.clearAll()
        onMain {
            BoardCache.items[board.id] = listOf(seededSeries())
            PluginEditorialCache.categories[REPRO_PLUGIN_ID] = listOf(CMSCategory(REPRO_CATEGORY_ID, "复现分类"))
        }
    }

    @After fun tearDown() {
        onMain {
            val settings = IdjApp.instance.settings
            settings.resetHomeOrder()
            if (originalOrder.isNotEmpty()) settings.updateHomeOrder(originalOrder)
        }
        BoardCache.clearAll()
        onMain { PluginEditorialCache.invalidate(REPRO_PLUGIN_ID) }
    }

    @Test fun syncWithoutRealChangesKeepsHomeCache() {
        val revisionBefore = HomeCacheRevision.value
        restore(archiveWithoutChanges())
        assertEquals("同步没有实际变更时不得清空首页已加载的榜单", SETTLED_ITEM_COUNT, cachedCount())
        assertEquals("同步没有实际变更时不得推进首页修订号", revisionBefore, HomeCacheRevision.value)
        assertTrue("同步没有实际变更时不得清插件首页分类", hasEditorialCategories())
    }

    @Test fun syncWithHomeChangeClearsCacheAndReloads() {
        val revisionBefore = HomeCacheRevision.value
        restore(archiveWithReorderedHome())
        assertNull("首页结构变了必须清掉旧榜单", onMain { BoardCache.items[board.id] })
        assertTrue("首页结构变了必须推进修订号，首页才会重载", HomeCacheRevision.value > revisionBefore)
        assertFalse("首页结构变了必须清掉插件首页分类", hasEditorialCategories())
        assertReloads()
    }

    /** 加载态与错误态都必须复位：同一个榜单能重新发起加载，失败后点重试还能再发起。 */
    private fun assertReloads() {
        val reload = BoardCache.load(board)
        assertNotNull("清缓存后加载态必须复位：同一个榜单要能重新发起加载", reload)
        runBlocking { withTimeout(LOAD_TIMEOUT_MS) { reload?.join() } }
        assertTrue("首页重载必须真的发出请求（插件不存在时会记下失败原因）", hasLoadOutcome())
        val retry = BoardCache.load(board, force = true)
        assertNotNull("加载失败后重试必须能再次发起，错误态不能卡住", retry)
        runBlocking { withTimeout(LOAD_TIMEOUT_MS) { retry?.join() } }
        assertTrue("重试之后仍必须留下加载结果", hasLoadOutcome())
    }

    private fun seededSeries() = HGSeries(seriesId = REPRO_SERIES_ID, title = "复现剧集", cover = "")

    private fun cachedCount(): Int = onMain { BoardCache.items[board.id]?.size ?: 0 }

    private fun hasEditorialCategories(): Boolean = onMain { PluginEditorialCache.categories[REPRO_PLUGIN_ID] != null }

    private fun hasLoadOutcome(): Boolean = onMain { BoardCache.failed.containsKey(board.id) || BoardCache.items.containsKey(board.id) }

    private fun restore(archive: ByteArray) {
        runBlocking { AppBackup.restore(ctx, archive) }
    }

    private fun <T> onMain(block: () -> T): T {
        var out: T? = null
        InstrumentationRegistry.getInstrumentation().runOnMainSync { out = block() }
        @Suppress("UNCHECKED_CAST")
        return out as T
    }
}

/**
 * 电视端首页加载入口 [HomeBoardLoaders] 必须以首页修订号为 key：
 * 同步清掉缓存后，同一个榜单要能重新发起加载，货架不会空着、加载态不会卡住。
 */
@RunWith(AndroidJUnit4::class)
class TvHomeRevisionReloadTest {
    @get:Rule val compose = createComposeRule()

    private val board get() = BoardSpec.Plugin(REPRO_PLUGIN_ID, REPRO_CATEGORY_ID, REPRO_BOARD_TITLE)

    @Before fun setUp() {
        BoardCache.clearAll()
    }

    @After fun tearDown() {
        BoardCache.clearAll()
    }

    @Test fun tvHomeLoaderReloadsAfterCacheReset() {
        val context = tvContextOf(board)
        compose.setContent { HomeBoardLoaders(HomeFeedState(), context) }
        compose.waitUntil(UI_TIMEOUT_MS) { hasLoadOutcome() }
        compose.runOnUiThread { BoardCache.clearAll() }
        compose.waitForIdle()
        assertFalse("清缓存必须把失败态与加载态一起复位", hasLoadOutcome())
        compose.runOnUiThread { HomeCacheRevision.bump() }
        compose.waitUntil(UI_TIMEOUT_MS) { hasLoadOutcome() }
        assertTrue("修订号变化后电视首页必须重新发起榜单加载", hasLoadOutcome())
    }

    /** 插件不存在，加载必然以 failed[id] 收尾：用它当「这次加载真的跑过」的证据。 */
    private fun hasLoadOutcome(): Boolean = BoardCache.failed.containsKey(board.id) || BoardCache.items.containsKey(board.id)

    private fun tvContextOf(board: BoardSpec): TvHomeContext {
        val tab = TvHomeTab("tab-1", "榜单", listOf(TvHomeBoard(board.id, board.title, board)))
        val page = TvHomePage("page-1", "复现片源", listOf(tab))
        return TvHomeContext(listOf(TvHomeEntry("page-1", "复现片源", listOf(page), isFolder = false)), page, listOf(tab), tab)
    }
}
