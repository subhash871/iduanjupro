package app.iduanju.ui.tv.mine

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector2D
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import app.iduanju.IdjApp
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.data.Catalog
import app.iduanju.data.WatchProgress
import app.iduanju.ui.Routes
import app.iduanju.ui.home.BoardCache
import app.iduanju.ui.home.HomeFmt
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.TvRoutes
import app.iduanju.ui.tv.components.LocalTvOverlayHost
import app.iduanju.ui.tv.components.TvButton
import app.iduanju.ui.tv.components.TvIcon
import app.iduanju.ui.tv.components.TvIconButton
import app.iduanju.ui.tv.components.TvMenuOption
import app.iduanju.ui.tv.components.TvOverlayHost
import app.iduanju.ui.tv.components.TvPosterCard
import app.iduanju.ui.tv.components.TvProgressBar
import app.iduanju.ui.tv.focus.LocalTvNavigate
import app.iduanju.ui.tv.focus.LocalTvRegistry
import app.iduanju.ui.tv.focus.LocalTvToast
import app.iduanju.ui.tv.focus.TvPage
import app.iduanju.ui.tv.focus.TvPageShell
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.formatAgo
import app.iduanju.ui.tv.formatSeconds
import app.iduanju.ui.tv.source.TvSourceRepo
import app.iduanju.ui.tv.theme.TvDimens
import coil.compose.AsyncImage
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.floor

private const val GRID_COLUMNS = 8
private const val THUMB_WIDTH_DP = 40

/** 二级页标题区：左侧标题与说明，右侧操作按钮（返回由遥控器返回键负责）。 */
@Composable
private fun PageHeader(title: String, subtitle: String?, actions: (@Composable () -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().padding(bottom = TvDimens.spaceLg), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXl)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
            Text(title, color = IdjThemeColors.text, fontSize = TvDimens.textHero, fontWeight = FontWeight.ExtraBold)
            subtitle?.let { Text(it, color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta) }
        }
        actions?.invoke()
    }
}

/** 资料库空状态：带一个可聚焦按钮，保证页面上始终有焦点。 */
@Composable
private fun LibraryEmpty(key: String, title: String, message: String) {
    val navigate = LocalTvNavigate.current
    app.iduanju.ui.tv.components.TvEmptyState(title = title, message = message, action = Triple("去首页看看", key) {
        navigate(TvRoutes.HOME)
    })
}

/** 观看历史（原型 history 页）：确认键续播，右侧 ✕ 删除；删除 / 清空后焦点落到相邻项。 */
@Composable
fun TvHistoryScreen() {
    val navigate = LocalTvNavigate.current
    val host = LocalTvOverlayHost.current
    val toast = LocalTvToast.current
    val lib = IdjApp.instance.library
    val records = lib.continueWatching
    var focusTarget by remember { mutableStateOf<String?>(null) }
    var deletion by remember { mutableStateOf(0) }
    LibraryFocusAfterChange(focusTarget) { focusTarget = null }
    TvPage(routeKey = TvRoutes.HISTORY, initialFocus = { records.firstOrNull()?.let { "history:row:${it.seriesId}" } ?: "history:empty:home" }) {
        TvPageShell {
            PageHeader("观看历史", if (records.isEmpty()) null else "共 ${records.size} 部 · 右侧 ✕ 删除", actions = {
                if (records.isNotEmpty()) ClearHistoryButton(records.size, host, toast) { deletion++; focusTarget = "history:empty:home" }
            })
            if (records.isEmpty()) {
                LibraryEmptyFade(deletion) { LibraryEmpty("history:empty:home", "还没有观看记录", "看过的剧会按最近观看排在这里，可从上次的位置继续") }
                return@TvPageShell
            }
            HistoryList(records, deletion, onResume = {
                if (TvSourceRepo.isShowVisible(it.seriesId)) navigate(Routes.resume(it))
                else toast.show("片源当前不可用，请在片源管理中检查")
            }, onRemove = { p, neighbor ->
                lib.removeProgress(p.seriesId); deletion++; toast.show("已删除观看记录"); focusTarget = neighbor
            })
        }
    }
}

@Composable
private fun ClearHistoryButton(count: Int, host: app.iduanju.ui.tv.components.TvOverlayHost, toast: app.iduanju.ui.tv.focus.TvToast, onCleared: () -> Unit) {
    val onConfirm: () -> Unit = { app.iduanju.IdjApp.instance.library.clearHistory(); toast.show("已清空观看记录"); onCleared() }
    TvButton("history:clear", "清空", { host.confirm("清空全部观看记录？", "只删除本机的观看进度，收藏不受影响。", "清空 $count 条记录", onConfirm) },
        icon = { app.iduanju.ui.tv.components.TvIconView(TvIcon.Delete, tint = IdjThemeColors.secondary) })
}

/** 历史列表：每行右侧单独的 ✕；删除后焦点落到相邻的那一行（原型 neighborOf）。 */
@Composable
private fun HistoryList(records: List<WatchProgress>, deletion: Int, onResume: (WatchProgress) -> Unit, onRemove: (WatchProgress, String) -> Unit) {
    val ids = records.map { it.seriesId }
    Column(verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
        records.forEach { p ->
            val neighbor = neighborKey(ids, p.seriesId)?.let { "history:row:$it" } ?: "history:empty:home"
            key(p.seriesId) {
                LibraryDeletionItem(deletion) { HistoryItem(p, onResume = { onResume(p) }, onRemove = { onRemove(p, neighbor) }) }
            }
        }
    }
}

/** 删除某项后应聚焦的相邻项：优先后一项，没有则前一项（原型 neighborOf）。 */
internal fun neighborKey(ids: List<String>, removedId: String): String? {
    val index = ids.indexOf(removedId)
    if (index < 0) return null
    return ids.getOrNull(index + 1) ?: ids.getOrNull(index - 1)
}

/** 原版 HistoryRow：小海报、标题、「看到第N集 · m:ss」、进度条，右侧单独的 ✕。 */
@Composable
private fun HistoryItem(p: WatchProgress, onResume: () -> Unit, onRemove: () -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        val focus = tvFocus(key = "history:row:${p.seriesId}", onClick = onResume, shape = RoundedCornerShape(TvDimens.cardRadius), zone = "history:list")
        val c = IdjThemeColors
        val bg = if (focus.focused) c.text else Color.Transparent
        val tint = if (focus.focused) c.bg else c.text
        val sub = if (focus.focused) c.elevated else c.secondary
        Row(focus.modifier.weight(1f).background(bg, RoundedCornerShape(TvDimens.cardRadius)).padding(horizontal = TvDimens.spaceMd, vertical = TvDimens.spaceSm), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceLg)) {
            Thumb(p.cover.ifEmpty { Catalog.peekCover(p.seriesId) }, p.title, THUMB_WIDTH_DP)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(p.title, color = tint, fontSize = TvDimens.textBody, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val status = when {
                    !TvSourceRepo.isShowVisible(p.seriesId) -> "片源不可用，可删除记录"
                    p.isLive -> p.resumeLabel
                    else -> "${p.resumeLabel} · ${formatSeconds(p.seconds)}"
                }
                Text(status, color = sub, fontSize = TvDimens.textSmall)
                TvProgressBar(p.fraction, Modifier.width(160.dp))
            }
            Text(formatAgo(p.updatedAt), color = sub, fontSize = TvDimens.textSmall)
        }
        TvIconButton(key = "history:remove:${p.seriesId}", icon = TvIcon.Close, onClick = onRemove, zone = "history:list")
    }
}

@Composable
private fun Thumb(cover: String, title: String, widthDp: Int) {
    val shape = RoundedCornerShape(TvDimens.cellRadius)
    Box(Modifier.width(widthDp.dp).aspectRatio(3f / 4f).clip(shape).background(IdjThemeColors.elevated), contentAlignment = Alignment.Center) {
        if (cover.isNotBlank()) AsyncImage(cover, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Text(title.take(1), color = IdjThemeColors.secondary, fontSize = TvDimens.textBody)
    }
}

/** 我的收藏（原型 favorites 页）：按收藏时间排列，OK 打开操作菜单（立即播放 / 查看详情 / 移出收藏）。 */
@Composable
fun TvFavoritesScreen() {
    val navigate = LocalTvNavigate.current
    val host = LocalTvOverlayHost.current
    val toast = LocalTvToast.current
    val lib = IdjApp.instance.library
    val shows = visibleTvFavorites(lib)
    var focusTarget by remember { mutableStateOf<String?>(null) }
    var deletion by remember { mutableStateOf(0) }
    LibraryFocusAfterChange(focusTarget) { focusTarget = null }
    TvPage(routeKey = TvRoutes.FAVORITES, initialFocus = { shows.firstOrNull()?.let { "favorites:${it.seriesId}" } ?: "favorites:empty:home" }) {
        TvPageShell {
            PageHeader("我的收藏 · ${shows.size}", if (shows.isEmpty()) null else "按收藏时间排列 · OK 键打开操作菜单")
            if (shows.isEmpty()) {
                LibraryEmptyFade(deletion) { LibraryEmpty("favorites:empty:home", "还没有可显示的收藏", "在详情页收藏喜欢的剧，或在片源管理中重新启用片源") }
                return@TvPageShell
            }
            FavoriteGrid(shows, deletion) { show ->
                val sid = show.seriesId
                openTvFavoriteMenu(host, navigate, show) {
                    val neighbor = neighborKey(shows.map { it.seriesId }, sid)
                    lib.removeFavorite(sid)
                    deletion++
                    toast.show("已移出收藏")
                    focusTarget = neighbor?.let { "favorites:$it" } ?: "favorites:empty:home"
                }
            }
        }
    }
}

internal fun visibleTvFavorites(lib: app.iduanju.data.LibraryStore): List<HGSeries> = lib.favorites.entries
    .sortedByDescending { it.value.third }
    .filter { TvSourceRepo.isShowVisible(it.key) }
    .map { (sid, v) -> HGSeries(seriesId = sid, title = v.first.ifBlank { Catalog.peekTitle(sid).ifBlank { sid } }, cover = v.second.ifBlank { Catalog.peekCover(sid) }) }

internal fun openTvFavoriteMenu(host: TvOverlayHost, navigate: (String) -> Unit, show: HGSeries, onRemove: () -> Unit) {
    val sid = show.seriesId
    val progress = IdjApp.instance.library.progress(sid)
    host.menu(show.title, "收藏操作", listOf(
        TvMenuOption("play", "立即播放", detail = progress?.let { if (it.isLive) it.resumeLabel else "续播第 ${it.episodeNumber} 集" } ?: "从第 1 集开始") {
            navigate(progress?.let { Routes.resume(it) } ?: Routes.player(sid, 1))
        },
        TvMenuOption("detail", "查看详情") { navigate(Routes.detail(sid)) },
        TvMenuOption("remove", "移出收藏", onSelect = onRemove),
    ))
}

/** Wait until the new row or empty-state button has been composed and attached. */
@Composable
internal fun LibraryFocusAfterChange(target: String?, onHandled: () -> Unit) {
    val registry = LocalTvRegistry.current
    LaunchedEffect(target) {
        if (target == null) return@LaunchedEffect
        repeat(8) {
            if (registry.requestFocus(target) && registry.currentKey == target) {
                onHandled()
                return@LaunchedEffect
            }
            withFrameNanos { }
        }
        onHandled()
    }
}

/** 首页货架「全部」的通用网格页（原型 collection 页）。 */
@Composable
fun TvCollectionScreen(title: String, ids: List<String>) {
    val navigate = LocalTvNavigate.current
    val visibleIds = ids.distinct().filter { TvSourceRepo.isShowVisible(it) }
    val wanted = visibleIds.toHashSet()
    val cached = BoardCache.items.values.asSequence().flatten().filter { it.seriesId in wanted }.associateBy { it.seriesId }
    val shows = visibleIds.map { sid ->
        cached[sid] ?: HGSeries(seriesId = sid, title = Catalog.peekTitle(sid).ifBlank { sid }, cover = Catalog.peekCover(sid))
    }
    TvPage(routeKey = "collection/$title") {
        TvPageShell {
            PageHeader(title, "共 ${shows.size} 部")
            if (shows.isEmpty()) { LibraryEmpty("collection:empty:home", "暂时没有内容", "对应片源可能已停用，可在「我的 › 片源管理」中重新开启"); return@TvPageShell }
            PosterCards(shows, "collection") { navigate(Routes.detail(it)) }
        }
    }
}

/** 海报网格：按可用宽度自适应列数（上限 [GRID_COLUMNS]），按前缀生成焦点 key。 */
@Composable
private fun PosterCards(shows: List<HGSeries>, prefix: String, onOpen: (String) -> Unit) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val gap = TvDimens.spaceLg
        val columns = floor((maxWidth + gap) / (TvDimens.posterWidth + gap)).toInt().coerceIn(1, GRID_COLUMNS)
        Column(verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXl)) {
            shows.chunked(columns).forEach { rowItems ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(gap)) {
                    rowItems.forEach { s -> TvPosterCard(s, key = "$prefix:${s.seriesId}", onClick = { Catalog.rememberPreview(s.seriesId, s.title, s.cover); onOpen(s.seriesId) }, meta = HomeFmt.meta(s), zone = "$prefix:grid") }
                }
            }
        }
    }
}


private const val DELETION_MOVE_MS = 180
private const val EMPTY_FADE_MS = 150

private class DeletionPlacement(initialDeletion: Int) {
    var deletion = initialDeletion
    var position: Offset? = null
    var move: Job? = null
    val offset: Animatable<Offset, AnimationVector2D> = Animatable(Offset.Zero, Offset.VectorConverter)
}

/** Keep one real node per item, at its new layout slot immediately; only its drawing slides. */
@Composable
internal fun LibraryDeletionItem(deletion: Int, content: @Composable () -> Unit) {
    val placement = remember { DeletionPlacement(deletion) }
    val scope = rememberCoroutineScope()
    Box(Modifier.onPlaced { coordinates ->
        val next = coordinates.positionInParent()
        val previous = placement.position
        placement.position = next
        if (placement.deletion != deletion) {
            placement.deletion = deletion
            if (previous != null && previous != next) {
                val start = previous - next + placement.offset.value
                placement.move?.cancel()
                placement.move = scope.launch(start = CoroutineStart.UNDISPATCHED) {
                    placement.offset.snapTo(start)
                    placement.offset.animateTo(Offset.Zero, tween(DELETION_MOVE_MS))
                }
            }
        }
    }.drawWithContent {
        // A layer translation also moves descendant focus coordinates. Translate the canvas only.
        val offset = placement.offset.value
        translate(offset.x, offset.y) { this@drawWithContent.drawContent() }
    }) { content() }
}

/** A deletion replaces the list immediately; this layer does not gate the empty action's focus. */
@Composable
internal fun LibraryEmptyFade(deletion: Int, content: @Composable () -> Unit) {
    val opacity = remember { Animatable(if (deletion == 0) 1f else 0.25f) }
    LaunchedEffect(Unit) { if (opacity.value < 1f) opacity.animateTo(1f, tween(EMPTY_FADE_MS)) }
    Box(Modifier.graphicsLayer { alpha = opacity.value }) { content() }
}

/** One keyed parent lets cards retain identity and slide across row boundaries after deletion. */
@Composable
private fun FavoriteGrid(shows: List<HGSeries>, deletion: Int, onOpen: (HGSeries) -> Unit) {
    Layout(modifier = Modifier.fillMaxWidth(), content = {
        shows.forEach { show ->
            key(show.seriesId) {
                LibraryDeletionItem(deletion) {
                    TvPosterCard(show, key = "favorites:${show.seriesId}", onClick = {
                        Catalog.rememberPreview(show.seriesId, show.title, show.cover)
                        onOpen(show)
                    }, meta = HomeFmt.meta(show), zone = "favorites:grid")
                }
            }
        }
    }) { measurables, constraints ->
        val horizontalGap = TvDimens.spaceLg.roundToPx()
        val verticalGap = TvDimens.spaceXl.roundToPx()
        val posterPx = TvDimens.posterWidth.roundToPx()
        val columns = ((constraints.maxWidth + horizontalGap) / (posterPx + horizontalGap).coerceAtLeast(1)).coerceIn(1, GRID_COLUMNS)
        var x = 0
        var y = 0
        var rowHeight = 0
        val positions = measurables.mapIndexed { index, measurable ->
            if (index > 0 && index % columns == 0) {
                x = 0
                y += rowHeight + verticalGap
                rowHeight = 0
            }
            val child = measurable.measure(Constraints(maxWidth = (constraints.maxWidth - x).coerceAtLeast(0)))
            Triple(child, x, y).also {
                x += child.width + horizontalGap
                rowHeight = maxOf(rowHeight, child.height)
            }
        }
        layout(constraints.maxWidth, (y + rowHeight).coerceIn(constraints.minHeight, constraints.maxHeight)) {
            positions.forEach { (child, left, top) -> child.placeRelative(left, top) }
        }
    }
}
