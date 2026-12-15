package app.iduanju.ui.tv.home

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.text.font.FontStyle
import app.iduanju.ui.tv.focus.LocalTvClipId
import app.iduanju.ui.tv.focus.LocalTvRegistry
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.unit.dp
import androidx.compose.ui.text.font.FontWeight
import app.iduanju.plugin.PluginStore
import app.iduanju.ui.home.BoardCache
import app.iduanju.ui.home.HomeCacheRevision
import app.iduanju.ui.home.HomeFeedState
import app.iduanju.ui.home.PluginEditorialCache
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.components.TvButton
import app.iduanju.ui.tv.components.TvChip
import app.iduanju.ui.tv.components.TvChipRow
import app.iduanju.ui.tv.components.TvEmptyState
import app.iduanju.ui.tv.components.TvIcon
import app.iduanju.ui.tv.components.TvIconView
import app.iduanju.ui.tv.components.TvTopTab
import app.iduanju.ui.tv.theme.TvDimens
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

fun homeTabKey(pageKey: String) = "home:tab:$pageKey"
fun homeBoardKey(tabId: String) = "home:board:$tabId"
const val HOME_CHANNELS_KEY = "home:channels"
private const val TAB_ZONE = "home:tabs"
private const val BOARD_ZONE = "home:boards"

/** 榜单首页数据：插件走 BoardCache（手机端共用），夹具片源拉榜单后种进同一个缓存。 */
@Composable
internal fun HomeBoardLoaders(feed: HomeFeedState, context: TvHomeContext): Boolean {
    val page = context.page ?: return false
    val plugin = page.ref?.target as? PluginStore.Installed
    val firstBoard = context.boards.firstOrNull()
    val rev = HomeCacheRevision.value
    var bootstrapComplete by remember(page.key, rev) { mutableStateOf(false) }
    var firstBoardLoadReturned by remember(page.key, context.boards, rev) { mutableStateOf(false) }
    LaunchedEffect(page.key, rev) {
        if (plugin != null) feed.bootstrap(plugin, force = false)
        bootstrapComplete = true
    }
    LaunchedEffect(page.key, context.boards, rev) {
        context.boards.forEachIndexed { index, board ->
            loadBoard(feed, page, board)
            if (index == 0) firstBoardLoadReturned = true
        }
    }
    if (firstBoard == null) return plugin != null && !bootstrapComplete && !PluginEditorialCache.categories.containsKey(plugin.id)
    if (BoardCache.items.containsKey(firstBoard.id) || BoardCache.failed.containsKey(firstBoard.id)) return false
    return firstBoard.spec != null || (firstBoard.fixtureId != null && !firstBoardLoadReturned)
}

private suspend fun loadBoard(feed: HomeFeedState, page: TvHomePage, board: TvHomeBoard) {
    board.spec?.let { feed.loadBoard(it); return }
    val source = page.fixture ?: return
    val fixtureId = board.fixtureId ?: return
    if (BoardCache.items.containsKey(board.id)) return
    val items = try {
        withContext(Dispatchers.IO) { source.rank(fixtureId).items }
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (_: Exception) {
        emptyList()
    }
    BoardCache.seed(board.id, items)
}

/** 顶栏（对齐 PC 端 Titlebar）：左上品牌标识 + 中间可横向滚动的胶囊片源栏 + 右侧「频道」按钮。 */
@Composable
internal fun HomeTopBar(context: TvHomeContext, state: TvHomeState, hasHero: Boolean, onChannels: () -> Unit) {
    val downKey = if (hasHero) HERO_KEY_PLAY else context.tab?.id?.let(::homeBoardKey)
    val nav = downKey?.let { mapOf(TvKey.Direction.Down to it) }.orEmpty()
    val c = IdjThemeColors
    val registry = LocalTvRegistry.current
    val scroll = rememberScrollState()
    val clipId = remember { android.view.View.generateViewId() }
    DisposableEffect(clipId) { onDispose { registry.removeClip(clipId) } }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        // PC 端同款左上角品牌标
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(
                Modifier
                    .size(26.dp)
                    .background(Brush.horizontalGradient(listOf(c.accent, Color(0xFFA8DF28))), RoundedCornerShape(8.dp)),
                contentAlignment = Alignment.Center,
            ) {
                Text("i", color = c.onAccent, fontSize = TvDimens.textBody, fontWeight = FontWeight.Black, fontStyle = FontStyle.Italic)
            }
            Text("i短剧", color = c.text, fontSize = TvDimens.textTitle, fontWeight = FontWeight.ExtraBold)
        }
        Spacer(Modifier.width(4.dp))
        CompositionLocalProvider(LocalTvClipId provides clipId) {
            Row(
                Modifier
                    .weight(1f)
                    .onGloballyPositioned { registry.setClip(clipId, it.boundsInRoot()) }
                    .horizontalScroll(scroll)
                    .padding(horizontal = 8.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceSm),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                context.entries.forEach { entry ->
                    val key = entry.pages.first().key
                    TvTopTab(homeTabKey(key), entry.label, isSelected = entry.pages.any { it.key == context.page?.key }, onClick = { state.selectPage(key) }, zone = TAB_ZONE, nav = nav)
                }
            }
        }
        TvButton(HOME_CHANNELS_KEY, "频道", onChannels, zone = TAB_ZONE, nav = nav, icon = { TvIconView(TvIcon.Filter, tint = IdjThemeColors.secondary) })
    }
}

/** 子榜 Chip 行：放在 Hero 舞台下方，上移回到播放主钮或片源栏。 */
@Composable
internal fun HomeBoardRow(context: TvHomeContext, state: TvHomeState, selectedTabKey: String, hasHero: Boolean) {
    val page = context.page ?: return
    if (page.tabs.isEmpty()) return
    val nav = buildMap {
        put(TvKey.Direction.Up, if (hasHero) HERO_KEY_PLAY else selectedTabKey)
    }
    TvChipRow(Modifier.fillMaxWidth().padding(top = TvDimens.spaceXs)) {
        page.tabs.forEach { tab -> TvChip(homeBoardKey(tab.id), tab.label, { state.selectTab(tab.id) }, isSelected = tab.id == context.tab?.id, zone = BOARD_ZONE, nav = nav) }
    }
}

/** 首页没有可展示的片源时的空状态（原型 emptyPage）。 */
@Composable
fun HomeEmptyState(onInstall: () -> Unit) {
    Box(Modifier.fillMaxWidth().padding(top = TvDimens.spaceXxl)) {
        TvEmptyState(
            title = "暂未安装片源插件",
            message = "App 保持纯净，不内置任何片源。请前往片源管理导入插件包或添加订阅。",
            action = Triple("前往安装插件", "home:empty:install", onInstall),
        )
    }
}

/** 采集站 / 黄果等暂无电视货架的页面。 */
@Composable
fun HomeUnsupportedPage(label: String) {
    Box(Modifier.fillMaxWidth().padding(top = TvDimens.spaceXxl)) {
        TvEmptyState(title = "「$label」暂无电视端首页货架", message = "请到「找剧」或「搜索」浏览这个片源")
    }
}

/** 区块标题：原版 SectionHeader2 的 ✦ 装饰。 */
@Composable
fun HomeShelfTitle(title: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXs), modifier = Modifier.padding(top = TvDimens.spaceXl, bottom = TvDimens.spaceXs)) {
        HomeSparkle(IdjThemeColors.accent)
        Text(title, color = IdjThemeColors.text, fontSize = TvDimens.textTitle, fontWeight = FontWeight.ExtraBold)
    }
}

/** Draw the four-point mark independently of the TV font's glyph coverage. */
@Composable
internal fun HomeSparkle(color: Color) {
    Canvas(Modifier.size(12.dp)) {
        val mid = size.width * .5f
        val inner = size.width * .16f
        drawPath(Path().apply {
            moveTo(mid, 0f)
            lineTo(mid + inner, mid - inner)
            lineTo(size.width, mid)
            lineTo(mid + inner, mid + inner)
            lineTo(mid, size.height)
            lineTo(mid - inner, mid + inner)
            lineTo(0f, mid)
            lineTo(mid - inner, mid - inner)
            close()
        }, color)
    }
}
