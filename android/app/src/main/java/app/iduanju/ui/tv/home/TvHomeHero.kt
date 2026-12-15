package app.iduanju.ui.tv.home

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.iduanju.core.hongguo.HGSeries
import app.iduanju.ui.home.HomeFmt
import app.iduanju.ui.theme.IdjThemeColors
import androidx.compose.ui.input.key.KeyEvent
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.TvKeys
import app.iduanju.ui.tv.components.TvButton
import app.iduanju.ui.tv.components.TvIcon
import app.iduanju.ui.tv.components.TvIconView
import app.iduanju.ui.tv.components.TvProgressBar
import app.iduanju.ui.tv.components.TvSkeletonBlock
import app.iduanju.ui.tv.components.TvTagRow
import app.iduanju.ui.tv.focus.TvFocusRegistry
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens
import app.iduanju.ui.tv.tvResumeTarget
import coil.compose.AsyncImage
import coil.request.ImageRequest
import kotlinx.coroutines.delay

internal const val HERO_PICKS = 5
internal const val HERO_KEY_DETAIL = "hero:detail"
internal const val HERO_KEY_PLAY = "hero:play"
private const val HERO_ZONE = "hero"
private const val HERO_AUTOPLAY_MS = 6_000L
private const val HERO_MOTION_MS = 260
private val HeroTravel = 18.dp
private val ObsidianBg = Color(0xFF0A0A0C)

/** Hero 切换方向：自动轮播只做淡入淡出，手动切上一部 / 下一部带短距离滑入。 */
internal enum class HeroMotion(val direction: Int) { Previous(-1), Next(1), Auto(0) }

/** 播放键按左切上一部，详情键按右切下一部；第一部按左留给侧栏。 */
internal fun handleHeroKey(event: KeyEvent, state: TvHomeState, registry: TvFocusRegistry, count: Int): Boolean {
    if (count <= 1 || !TvKeys.isKeyDown(event)) return false
    val key = TvKeys.from(event) ?: return false
    val current = registry.currentKey
    val isPrevious = key == TvKey.Move(TvKey.Direction.Left) && current == HERO_KEY_PLAY && state.heroIndex > 0
    val isNext = key == TvKey.Move(TvKey.Direction.Right) && current == HERO_KEY_DETAIL
    if (!isPrevious && !isNext) return false
    state.moveHero(count, if (isNext) HeroMotion.Next else HeroMotion.Previous)
    return true
}

/** 6 秒自动轮播：焦点在 Hero 内、页面不可见或有弹层时暂停。 */
@Composable
fun HeroAutoplay(state: TvHomeState, registry: TvFocusRegistry, count: Int, isPaused: Boolean, contentKey: Pair<String?, String?>) {
    val focus = registry.currentKey
    val inHero = focus?.startsWith("$HERO_ZONE:") == true
    LaunchedEffect(contentKey, count, state.heroIndex, inHero, isPaused) {
        if (count <= 1 || inHero || isPaused) return@LaunchedEffect
        delay(HERO_AUTOPLAY_MS)
        state.moveHero(count, HeroMotion.Auto)
    }
}

@Composable
internal fun HomeHeroSkeleton() {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(start = 92.dp, end = 40.dp, top = 28.dp, bottom = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(28.dp),
        verticalAlignment = Alignment.Bottom,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            TvSkeletonBlock(Modifier.width(110.dp).height(22.dp), 11.dp)
            TvSkeletonBlock(Modifier.width(260.dp).height(34.dp), 8.dp)
            TvSkeletonBlock(Modifier.width(180.dp).height(16.dp), 6.dp)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.padding(top = 6.dp)) {
                TvSkeletonBlock(Modifier.width(128.dp).height(38.dp), 19.dp)
                TvSkeletonBlock(Modifier.width(104.dp).height(38.dp), 19.dp)
            }
        }
        TvSkeletonBlock(Modifier.width(142.dp).height(206.dp), 14.dp)
    }
}

/**
 * PC 端同款 Full-bleed Ambient Cinema Hero Stage：
 * 顶栏无缝融入全幅环境光舞台；左侧杂志大排版 + 主按钮，右侧 2:3 错落层叠海报卡组。
 */
@Composable
internal fun TvHomeHeroStage(
    picks: List<HGSeries>,
    index: Int,
    motion: HeroMotion,
    contentKey: Pair<String, String>,
    boardTitle: String,
    sourceLabel: String,
    navUpKey: String,
    topBar: @Composable () -> Unit,
    onOpen: (String) -> Unit,
    onPlay: (String, Int) -> Unit,
) {
    val activeIndex = if (picks.isEmpty()) 0 else index.coerceIn(0, picks.lastIndex)
    val show = picks.getOrNull(activeIndex)
    val c = IdjThemeColors

    Box(Modifier.fillMaxWidth().height(if (show != null) 316.dp else 72.dp)) {
        // 1) 全幅电影感环境光背景（封面柔和铺底 + 四向渐隐融入 #0A0A0C）
        if (show != null) {
            HeroAmbientBackdrop(show)
        }

        Column(Modifier.fillMaxSize()) {
            // 2) 顶部一体通栏（品牌 + 胶囊片源栏 + 频道按钮）
            Box(Modifier.fillMaxWidth().padding(start = 24.dp, end = 40.dp, top = 16.dp)) {
                topBar()
            }

            // 3) 舞台主体：左侧杂志排版 + 右侧层叠海报卡组
            if (show != null) {
                val resume = tvResumeTarget(show.seriesId, show.episodeCount)
                val slides = picks.mapIndexed { i, item -> HeroSlide(item, i, boardTitle) }
                val slide = slides[activeIndex]
                BoxWithConstraints(
                    Modifier
                        .fillMaxWidth()
                        .weight(1f)
                        .padding(start = 92.dp, end = 40.dp, top = 10.dp, bottom = 18.dp),
                ) {
                    val showDeck = maxWidth >= 560.dp
                    val showThirdCard = maxWidth >= 700.dp && picks.size >= 3
                    Row(
                        Modifier.fillMaxSize(),
                        verticalAlignment = Alignment.Bottom,
                        horizontalArrangement = Arrangement.spacedBy(28.dp),
                    ) {
                        Column(
                            Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            // Kicker pill (对齐 PC 端焦点推荐胶囊)
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Row(
                                    Modifier
                                        .background(c.accent.copy(alpha = 0.16f), RoundedCornerShape(999.dp))
                                        .border(1.dp, c.accent.copy(alpha = 0.42f), RoundedCornerShape(999.dp))
                                        .padding(horizontal = 10.dp, vertical = 3.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                ) {
                                    HomeSparkle(c.accent)
                                    Text(
                                        "$boardTitle · #${activeIndex + 1}",
                                        color = c.accent,
                                        fontSize = 11.sp,
                                        fontWeight = FontWeight.ExtraBold,
                                        maxLines = 1,
                                    )
                                }
                                if (sourceLabel.isNotBlank()) {
                                    Text(
                                        sourceLabel,
                                        color = c.secondary,
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                    )
                                }
                            }

                            Text(
                                show.title,
                                color = c.text,
                                fontSize = 27.sp,
                                lineHeight = 32.sp,
                                fontWeight = FontWeight.Black,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )

                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                TvTagRow(show.tags, limit = 3)
                                val meta = HomeFmt.metaLine(show)
                                if (meta.isNotBlank()) {
                                    Text(
                                        meta,
                                        color = c.text.copy(alpha = 0.72f),
                                        fontSize = 12.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }

                            Spacer(Modifier.height(4.dp))

                            HeroActions(show, resume, navUpKey, onOpen, onPlay)

                            // 底部轮播进度指示条
                            if (picks.size > 1) {
                                Row(
                                    Modifier.padding(top = 6.dp),
                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    repeat(picks.size) { dot ->
                                        val active = dot == activeIndex
                                        Box(
                                            Modifier
                                                .width(if (active) 20.dp else 6.dp)
                                                .height(4.dp)
                                                .clip(CircleShape)
                                                .background(if (active) c.accent else Color.White.copy(alpha = 0.22f)),
                                        )
                                    }
                                    Spacer(Modifier.width(8.dp))
                                    Text("← / → 切换推荐", color = c.secondary.copy(alpha = 0.75f), fontSize = 11.sp)
                                }
                            }
                        }

                        // 右侧 PC 端同款 2:3 错落层叠海报卡组
                        if (showDeck) {
                            HeroSwitch(contentKey, slide, HeroSlide::index, motion, Modifier.width(if (showThirdCard) 232.dp else 188.dp).height(212.dp)) { active ->
                                HeroPosterDeck(
                                    picks = picks,
                                    activeIndex = active.index,
                                    showThird = showThirdCard,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun HeroAmbientBackdrop(show: HGSeries) {
    val c = IdjThemeColors
    // 单层轻量渐变，避免多层全屏 alpha overdraw 拖爆低端电视 GPU 管线
    Box(
        Modifier.fillMaxSize().background(
            Brush.verticalGradient(
                0.0f to Color(0xFF151912),
                0.55f to Color(0xFF0D0E12),
                1.0f to ObsidianBg,
            ),
        ),
    )
}

@Composable
private fun HeroPosterDeck(picks: List<HGSeries>, activeIndex: Int, showThird: Boolean) {
    val next1 = if (picks.size >= 2) picks[(activeIndex + 1) % picks.size] else null
    val current = picks[activeIndex]
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomStart) {
        if (next1 != null) {
            // 不使用 Modifier.alpha() 离屏合成层，改用前景暗罩避免 GPU SaveLayer 卡顿
            Box(
                Modifier
                    .width(126.dp)
                    .aspectRatio(2f / 3f)
                    .offset(x = 62.dp, y = (-8).dp),
            ) {
                HeroDeckCard(show = next1, modifier = Modifier.fillMaxSize(), borderAlpha = 0.12f)
                Box(Modifier.fillMaxSize().clip(RoundedCornerShape(14.dp)).background(Color.Black.copy(alpha = 0.45f)))
            }
        }
        HeroDeckCard(
            show = current,
            modifier = Modifier
                .width(142.dp)
                .aspectRatio(2f / 3f),
            borderAlpha = 0.24f,
        )
    }
}

@Composable
private fun HeroDeckCard(show: HGSeries, modifier: Modifier, borderAlpha: Float) {
    val shape = RoundedCornerShape(14.dp)
    Box(
        modifier
            .clip(shape)
            .background(Color(0xFF16171E), shape)
            .border(1.dp, Color.White.copy(alpha = borderAlpha), shape),
    ) {
        HeroArtwork(show)
    }
}

private data class HeroSlide(val show: HGSeries, val index: Int, val boardTitle: String)

@Composable
private fun <T> HeroSwitch(contentKey: Any, target: T, indexOf: (T) -> Int, motion: HeroMotion, modifier: Modifier, content: @Composable (T) -> Unit) = key(contentKey) {
    if (android.os.Build.VERSION.SDK_INT <= android.os.Build.VERSION_CODES.M) {
        Box(modifier) { content(target) }
    } else {
        val travel = with(LocalDensity.current) { HeroTravel.roundToPx() } * motion.direction
        AnimatedContent(
            targetState = target,
            contentKey = indexOf,
            modifier = modifier.clipToBounds(),
            transitionSpec = {
                val enter = fadeIn(tween(HERO_MOTION_MS))
                val exit = fadeOut(tween(HERO_MOTION_MS))
                if (travel == 0) (enter togetherWith exit).using(null)
                else ((enter + slideInHorizontally(tween(HERO_MOTION_MS)) { travel }) togetherWith
                    (exit + slideOutHorizontally(tween(HERO_MOTION_MS)) { -travel })).using(null)
            },
            label = "Hero content",
        ) { item ->
            Box(if (item == target) Modifier else Modifier.clearAndSetSemantics {}) { content(item) }
        }
    }
}

@Composable
private fun HeroArtwork(show: HGSeries) {
    val candidates = (listOf(show.cover) + app.iduanju.data.Catalog.knownCovers(show.seriesId) +
        app.iduanju.data.Catalog.peekCover(show.seriesId)).filter { it.isNotBlank() }.distinct()
    val index = androidx.compose.runtime.remember(show.seriesId, candidates) { androidx.compose.runtime.mutableIntStateOf(0) }
    val attempted = index.intValue
    val cover = candidates.getOrNull(attempted)
    if (cover == null) {
        app.iduanju.ui.tv.components.TvPosterPlaceholder(show.title)
    } else {
        val ctx = LocalContext.current
        val req = androidx.compose.runtime.remember(cover) {
            ImageRequest.Builder(ctx).data(cover).size(300, 450).build()
        }
        AsyncImage(
            req,
            null,
            Modifier.fillMaxSize(),
            contentScale = ContentScale.Crop,
            onError = { if (index.intValue == attempted) index.intValue++ },
        )
    }
}

/** 双按钮：开始播放（主按钮，有进度时嵌进度条）+ 查看详情；上移固定回到顶栏/子榜。 */
@Composable
private fun HeroActions(
    show: HGSeries,
    resume: app.iduanju.ui.tv.TvResumeTarget,
    navUpKey: String,
    onOpen: (String) -> Unit,
    onPlay: (String, Int) -> Unit,
) {
    val sid = show.seriesId
    val focus = tvFocus(
        key = HERO_KEY_PLAY,
        onClick = { onPlay(sid, resume.episode) },
        shape = RoundedCornerShape(50),
        zone = HERO_ZONE,
        nav = mapOf(TvKey.Direction.Up to navUpKey),
        focusScale = 1.04f,
    )
    val accent = Brush.horizontalGradient(listOf(IdjThemeColors.accent, Color(0xFFA8DF28)))
    Row(horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd), verticalAlignment = Alignment.CenterVertically) {
        Row(
            focus.modifier
                .height(36.dp)
                .widthIn(min = 132.dp)
                .background(accent, RoundedCornerShape(50))
                .padding(horizontal = TvDimens.spaceXl),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceSm),
        ) {
            TvIconView(TvIcon.Play, tint = IdjThemeColors.onAccent, size = 18.dp)
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    resume.label,
                    color = IdjThemeColors.onAccent,
                    fontSize = TvDimens.textBody,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (resume.progress != null) TvProgressBar(resume.progress?.fraction ?: 0f, Modifier.width(88.dp))
            }
        }
        TvButton(
            key = HERO_KEY_DETAIL,
            text = "查看详情",
            onClick = { onOpen(sid) },
            zone = HERO_ZONE,
            nav = mapOf(TvKey.Direction.Up to navUpKey),
        )
    }
}
