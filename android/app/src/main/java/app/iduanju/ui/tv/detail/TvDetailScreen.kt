package app.iduanju.ui.tv.detail

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.iduanju.IdjApp
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.core.hongguo.HGSeriesDetail
import app.iduanju.data.Catalog
import app.iduanju.ui.player.PlayerFixture
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.focus.LocalTvNavigate
import app.iduanju.ui.tv.TvRoutes
import app.iduanju.ui.tv.components.rememberTvResultReveal
import app.iduanju.ui.tv.components.LocalTvOverlayHost
import app.iduanju.ui.tv.components.TvButton
import app.iduanju.ui.tv.components.TvIcon
import app.iduanju.ui.tv.components.TvIconButton
import app.iduanju.ui.tv.components.TvOverlayVariant
import app.iduanju.ui.tv.components.TvProgressBar
import app.iduanju.ui.tv.components.TvSectionTitle
import app.iduanju.ui.tv.components.TvSkeletonBlock
import app.iduanju.ui.tv.components.TvTagRow
import app.iduanju.ui.tv.focus.LocalTvToast
import app.iduanju.ui.tv.focus.LocalTvRegistry
import app.iduanju.ui.tv.focus.TvMemory
import app.iduanju.ui.tv.focus.TvPage
import app.iduanju.ui.tv.focus.TvPageShell
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens
import app.iduanju.ui.tv.tvPlayerRoute
import app.iduanju.ui.tv.tvResumeTarget
import coil.compose.AsyncImage
import kotlinx.coroutines.ensureActive

private const val RETRY_KEY = "detail:retry"
private const val PLAY_KEY = "detail:play"
private const val FAVORITE_KEY = "detail:favorite"
private const val INTRO_KEY = "detail:intro"
private const val ACTIONS_ZONE = "detail:actions"
private val DetailActionShape = RoundedCornerShape(50)
private val PosterShape = RoundedCornerShape(TvDimens.posterRadius)
private val ActionSize = 40.dp
private val PlayMinWidth = 168.dp
private const val DETAIL_TITLE_FRACTION = 0.62f
private const val DETAIL_DESC_FRACTION = 0.78f

/**
 * 详情页（原型 detail.js）：左海报右信息，主按钮三态 + 收藏 + 简介，下方直接是选集区。
 * 初始焦点在主按钮；下移进入选集区；简介用弹层显示全文。
 */
@Composable
fun TvDetailScreen(seriesId: String) {
    val navigate = LocalTvNavigate.current
    var detail by remember(seriesId) { mutableStateOf<HGSeriesDetail?>(null) }
    var error by remember(seriesId) { mutableStateOf<String?>(null) }
    var attempt by remember(seriesId) { mutableIntStateOf(0) }
    val registry = LocalTvRegistry.current
    LaunchedEffect(seriesId, attempt) { error = loadDetail(seriesId) { detail = it } }
    var discoveredSeasons by remember(seriesId, attempt) {
        mutableStateOf<List<HGSeries>>(emptyList())
    }
    LaunchedEffect(detail, attempt) {
        val base = detail ?: return@LaunchedEffect
        discoveredSeasons = discoverTvDetailSeasons(base)
    }
    TvPage(routeKey = "${TvRoutes.DETAIL}/$seriesId", initialFocus = { PLAY_KEY }) { memory ->
        val d = detail
        val failure = error
        LaunchedEffect(d, failure, attempt) {
            if (failure != null) registry.requestFocus(RETRY_KEY)
            else if (d != null && attempt > 0) registry.requestFocus(PLAY_KEY)
        }
        val reveal = rememberTvResultReveal(seriesId, ready = d != null)
        TvPageShell {
            if (d == null) {
                DetailLoading(failure) { error = null; attempt++ }
            } else {
                Column(reveal.fillMaxWidth()) {
                    DetailHero(d) { ep -> navigate(tvPlayerRoute(seriesId, ep, null)) }
                    DetailEpisodes(d, memory) { lineId, ep -> navigate(tvPlayerRoute(seriesId, ep, lineId)) }
                    val seasonDetail = remember(d, discoveredSeasons) {
                        if (discoveredSeasons.isEmpty()) d else d.copy(relatedSeries = discoveredSeasons)
                    }
                    TvDetailSeasons(seasonDetail, memory) { sid ->
                        navigate(app.iduanju.ui.Routes.detail(sid))
                    }
                }
            }
        }
    }
}

private suspend fun loadDetail(seriesId: String, set: (HGSeriesDetail) -> Unit): String? = try {
    val d = if (PlayerFixture.isFixture(seriesId)) {
        PlayerFixture.detailProvider?.invoke(seriesId) ?: Catalog.load(seriesId)
    } else Catalog.load(seriesId)
    kotlinx.coroutines.currentCoroutineContext().ensureActive()
    set(d)
    null
} catch (e: kotlinx.coroutines.CancellationException) {
    throw e
} catch (e: Exception) {
    e.message ?: "加载失败"
}

@Composable
private fun DetailLoading(error: String?, retry: () -> Unit) {
    if (error == null) {
        DetailSkeleton()
        return
    }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        app.iduanju.ui.tv.components.TvEmptyState(title = "加载失败", message = error, action = Triple("重试", RETRY_KEY, retry))
    }
}

@Composable
private fun DetailSkeleton() {
    Row(Modifier.padding(top = TvDimens.spaceXxl).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXxl)) {
        TvSkeletonBlock(Modifier.width(POSTER_WIDTH_DP.dp).aspectRatio(3f / 4f), TvDimens.posterRadius)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceSm)) {
            TvSkeletonBlock(Modifier.width(TvDimens.shelfMoreWidth).height(TvDimens.spaceLg))
            TvSkeletonBlock(Modifier.fillMaxWidth(DETAIL_TITLE_FRACTION).height(TvDimens.spaceXxl))
            TvSkeletonBlock(Modifier.width(TvDimens.wideCardWidth).height(TvDimens.spaceLg))
            TvSkeletonBlock(Modifier.width(PlayMinWidth).height(ActionSize), ActionSize / 2)
            TvSkeletonBlock(Modifier.fillMaxWidth(DETAIL_DESC_FRACTION).height(TvDimens.spaceLg))
        }
    }
}

@Composable
private fun DetailHero(d: HGSeriesDetail, onPlay: (Int) -> Unit) {
    val progress = IdjApp.instance.library.progress(d.seriesId)
    val c0 = IdjThemeColors
    Row(Modifier.padding(top = TvDimens.spaceXxl).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXxl)) {
        DetailPoster(d)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceSm)) {
            Text(d.source.ifEmpty { "本地样例" }, color = IdjThemeColors.text, fontSize = TvDimens.textSmall,
                modifier = Modifier.background(Color.Black.copy(alpha = 0.32f), RoundedCornerShape(TvDimens.tagRadius))
                    .border(1.dp, c0.glassBorder, RoundedCornerShape(TvDimens.tagRadius))
                    .padding(horizontal = 7.dp, vertical = 2.dp))
            Text(d.title, color = IdjThemeColors.text, fontSize = TvDimens.textDisplay, fontWeight = FontWeight.ExtraBold)
            DetailMeta(d)
            DetailActions(d, progress, onPlay)
            TvTagRow(d.tags)
            if (d.actors.isNotEmpty()) Text("主演：${castLabel(d)}", color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta)
            Text(d.desc, color = IdjThemeColors.secondary, fontSize = TvDimens.textBody, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 512.dp))
        }
    }
}

/** 主演文案：优先 cast 列表，否则用演员名字列表。 */
private fun castLabel(d: HGSeriesDetail): String =
    d.cast.takeIf { it.isNotEmpty() }?.joinToString(" / ") { it.name } ?: d.actors.joinToString(" / ")

@Composable
private fun DetailPoster(d: HGSeriesDetail) {
    Box(Modifier.width(POSTER_WIDTH_DP.dp).aspectRatio(3f / 4f).clip(PosterShape).background(IdjThemeColors.elevated)) {
        val knownCovers = Catalog.knownCovers(d.seriesId)
        val covers = remember(d.cover, knownCovers) { (listOf(d.cover) + knownCovers).filter { it.isNotBlank() }.distinct() }
        var coverIndex by remember(d.seriesId, covers) { mutableIntStateOf(0) }
        val candidate = coverIndex
        val cover = covers.getOrNull(candidate)
        if (cover != null) {
            AsyncImage(cover, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, onError = {
                if (coverIndex == candidate) coverIndex = candidate + 1
            })
        } else {
            Text(d.title.take(2), color = IdjThemeColors.secondary, fontSize = TvDimens.textHero, fontWeight = FontWeight.Bold, modifier = Modifier.align(Alignment.Center))
        }
    }
}

private const val POSTER_WIDTH_DP = 176

@Composable
private fun DetailMeta(d: HGSeriesDetail) {
    val parts = listOfNotNull("全${d.totalEps}集", d.author.takeIf { it.isNotBlank() }, d.hotText.takeIf { it.isNotBlank() })
    Text(parts.joinToString(" · "), color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta)
    val favorites = if (d.favoriteCount > 0) "${app.iduanju.ui.home.HomeFmt.count(d.favoriteCount)}收藏" else null
    val stats = listOfNotNull(d.episodeLabel.takeIf { it.isNotBlank() }, favorites)
    if (stats.isNotEmpty()) Text(stats.joinToString(" · "), color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta)
}

/** 主按钮三态 + 收藏 + 简介；按钮行是一个分区，从选集区上移时回到上次停留的按钮。 */
@Composable
private fun DetailActions(d: HGSeriesDetail, progress: app.iduanju.data.WatchProgress?, onPlay: (Int) -> Unit) {
    val resume = tvResumeTarget(d.seriesId, d.totalEps, progress)
    val lib = IdjApp.instance.library
    val toast = LocalTvToast.current
    val overlays = LocalTvOverlayHost.current
    var favoriteTick by remember { mutableStateOf(0) }
    val isFavorite = remember(favoriteTick) { lib.isFavorite(d.seriesId) }
    Row(Modifier.padding(vertical = TvDimens.spaceXs), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        PlayButton(resume.label, progress?.fraction ?: 0f) { onPlay(resume.episode) }
        TvIconButton(key = FAVORITE_KEY, icon = if (isFavorite) TvIcon.Heart else TvIcon.HeartOutline, isActive = isFavorite, size = ActionSize, zone = ACTIONS_ZONE, onClick = {
            lib.toggleFavorite(d.seriesId, d.title, d.cover)
            favoriteTick++
            toast.show(if (isFavorite) "已移出收藏" else "已收藏《${d.title}》")
        })
        TvButton(key = INTRO_KEY, text = "简介", zone = ACTIONS_ZONE, onClick = {
            overlays.open(app.iduanju.ui.tv.components.TvOverlaySpec(d.title, "主演：${castLabel(d)}", TvOverlayVariant.Center) { IntroBody(d.desc) })
        })
    }
}

@Composable
private fun PlayButton(label: String, fraction: Float, onClick: () -> Unit) {
    val focus = tvFocus(key = PLAY_KEY, onClick = onClick, shape = DetailActionShape, zone = ACTIONS_ZONE)
    val c = IdjThemeColors
    val bg = Brush.horizontalGradient(listOf(c.accent, Color(0xFFA8DF28)))
    Row(focus.modifier.height(ActionSize).widthIn(min = PlayMinWidth).background(bg, DetailActionShape).padding(horizontal = 22.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceSm)) {
        app.iduanju.ui.tv.components.TvIconView(TvIcon.Play, tint = c.onAccent, size = 18.dp)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(label, color = c.onAccent, fontSize = TvDimens.textBody, fontWeight = FontWeight.SemiBold)
            if (fraction > 0f) TvProgressBar(fraction, Modifier.width(96.dp))
        }
    }
}

@Composable
private fun IntroBody(desc: String) {
    val overlays = LocalTvOverlayHost.current
    Column(verticalArrangement = Arrangement.spacedBy(TvDimens.spaceLg)) {
        Text(desc.ifBlank { "暂无简介" }, color = IdjThemeColors.secondary, fontSize = TvDimens.textBody)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd, Alignment.End)) {
            TvButton(key = "intro:close", text = "关闭", onClick = { overlays.closeTop() })
        }
    }
}

/** 选集区：线路 → 区间 → 正序 / 倒序 → 网格；区间默认定位到当前集所在分组，状态按页面记忆保留。 */
@Composable
private fun DetailEpisodes(d: HGSeriesDetail, memory: app.iduanju.ui.tv.focus.TvPageMemory, onPlay: (String?, Int) -> Unit) {
    val progress = IdjApp.instance.library.progress(d.seriesId)
    val lines = remember(d) { tvEpisodeLines(d) }
    val picker = TvMemory.stateOf(memory, "picker") { androidx.compose.runtime.mutableStateOf(defaultPickerState(d, progress?.episodeNumber ?: 0, IdjApp.instance.library.preferredLine(d.seriesId))) }
    val total = lines.sumOf { it.episodes.size }.let { if (d.totalEps > 0) d.totalEps else it }
    Column(Modifier.padding(top = TvDimens.spaceXxl), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            TvSectionTitle("全部选集（$total）", Modifier.weight(1f))
            Text(progress?.let { "看到第 ${it.episodeNumber} 集 · " }.orEmpty() + "全${d.totalEps}集", color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta)
        }
        TvEpisodePicker(lines, picker.value, "detail", progress?.episodeNumber ?: 0, onChange = { picker.value = it }, onPick = { line, ep ->
            onPlay(line.id.takeIf { id -> d.lines.any { it.id == id && it.episodes.isNotEmpty() } }, ep.ep)
        })
        Spacer(Modifier.height(TvDimens.spaceXxl))
    }
}
