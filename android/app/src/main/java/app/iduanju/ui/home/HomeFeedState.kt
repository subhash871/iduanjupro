package app.iduanju.ui.home

import androidx.lifecycle.ViewModel
import app.iduanju.IdjApp
import app.iduanju.plugin.PluginStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** 一个首页子榜 Tab：它背后的榜单列表（手机端 SegmentedTabs / 电视端子榜 Chip 共用）。 */
data class HomeFeedTab(val id: String, val label: String, val boards: List<BoardSpec>, val isActorRank: Boolean, val pluginId: String?)

/**
 * 首页数据层（开发说明 §2 第 4 条允许的唯一重构）：页面列表、子榜 Tab 与插件首页引导，
 * 由手机端 HomeScreen 与电视端 TvHomeScreen 共用；缓存仍是原来的 BoardCache / PluginEditorialCache。
 */
class HomeFeedState : ViewModel() {
    /** 当前首页应显示的页面（原 homePages()）：读取插件、站点与设置的状态，组合时会随之刷新。 */
    internal fun pages(): List<HomePageRef> = homePages()

    internal fun topEntries(all: List<HomePageRef> = allManageableHomePages()): List<HomeTopEntry> = homeTopBarEntries(all)

    /** 页面的子榜：内置源用 HomeSource.subs()，插件用 buildPluginSubTabs()。 */
    internal fun tabs(page: HomePageRef): List<HomeFeedTab> = when (val target = page.target) {
        is HomeSource -> sourceTabs(target)
        is PluginStore.Installed -> pluginTabs(target)
        else -> emptyList()
    }

    private fun sourceTabs(source: HomeSource): List<HomeFeedTab> {
        val subs = source.subs()
        if (subs.isEmpty()) return listOf(HomeFeedTab(source.label, source.label, emptyList(), isActorRank = false, pluginId = null))
        return subs.map { sub -> HomeFeedTab(sub.subLabel, sub.subLabel, boardsOf(sub), sub == HomeTab.ActorRank, null) }
    }

    private fun boardsOf(tab: HomeTab): List<BoardSpec> =
        (tab as? HomeTab.Hongguo)?.g?.let { g -> g.subs.map { BoardSpec.Hongguo(g, it) } } ?: emptyList()

    private fun pluginTabs(p: PluginStore.Installed): List<HomeFeedTab> {
        val cats = PluginEditorialCache.categories[p.id].orEmpty()
        return buildPluginSubTabs(p, cats).map { tab ->
            when (tab) {
                is PluginSubTab.Group -> HomeFeedTab(tab.id, tab.label, tab.boards, isActorRank = false, pluginId = p.id)
                is PluginSubTab.ActorRank -> HomeFeedTab(tab.id, tab.label, emptyList(), isActorRank = true, pluginId = p.id)
            }
        }
    }

    /** 页面当前选中的子榜下标：沿用手机端的 HomeSubSel / PluginEditorialCache 状态。 */
    internal fun selectedTabIndex(page: HomePageRef, tabs: List<HomeFeedTab>): Int {
        val raw = when (val target = page.target) {
            is HomeSource -> HomeSubSel.map[target.label]
            is PluginStore.Installed -> PluginEditorialCache.selectedTab[target.id]
            else -> null
        }
        return (raw ?: 0).coerceIn(0, (tabs.size - 1).coerceAtLeast(0))
    }

    internal fun selectTab(page: HomePageRef, tabs: List<HomeFeedTab>, index: Int) {
        val safe = index.coerceIn(0, (tabs.size - 1).coerceAtLeast(0))
        when (val target = page.target) {
            is HomeSource -> HomeSubSel.map[target.label] = safe
            is PluginStore.Installed -> PluginEditorialCache.selectedTab[target.id] = safe
            else -> Unit
        }
    }

    /** 插件首页引导（原 PluginEditorialPage.bootstrap）：拉首页与分类，用首页内容给首个榜单做种子；返回失败原因。 */
    suspend fun bootstrap(p: PluginStore.Installed, force: Boolean): String? {
        if (!force && PluginEditorialCache.categories[p.id] != null) return null
        return try {
            seedFromHome(p)
            null
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            if (PluginEditorialCache.categories[p.id] == null) (e as? app.iduanju.core.plugin.PluginException)?.friendly ?: (e.message ?: "加载失败") else null
        }
    }

    private suspend fun seedFromHome(p: PluginStore.Installed) {
        // 与手机端原实现一致：先拉首页（会填充分类），再读分类
        val (cats, homePage) = withContext(Dispatchers.IO) {
            val video = IdjApp.instance.plugins.video(p.id)
            val first = video.list("", 1)
            video.categories to first
        }
        PluginEditorialCache.categories[p.id] = cats
        val first = (buildPluginSubTabs(p, cats).firstOrNull() as? PluginSubTab.Group)?.boards?.firstOrNull()
        if (first != null && homePage.items.isNotEmpty()) BoardCache.seed(first.id, homePage.items)
    }

    /** 榜单首页数据（原 BoardCache.load），返回进行中的任务。 */
    fun loadBoard(board: BoardSpec, force: Boolean = false) = BoardCache.load(board, force)
}
