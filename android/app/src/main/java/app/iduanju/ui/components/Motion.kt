package app.iduanju.ui.components

import android.database.ContentObserver
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.animation.AnimatedVisibilityScope
import androidx.compose.animation.BoundsTransform
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.ExperimentalSharedTransitionApi
import androidx.compose.animation.SharedTransitionScope
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.iduanju.ui.theme.IdjThemeColors
import kotlinx.coroutines.launch

/**
 * True when the user enabled system "Remove animations" (`ANIMATOR_DURATION_SCALE == 0f`).
 * When true, continuity transitions remove all displacement/scale and degrade cleanly to 150ms opacity fades.
 */
val LocalReduceMotion = compositionLocalOf { false }

@Composable
fun rememberSystemReduceMotion(): Boolean {
    val ctx = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    fun readScale(): Boolean = runCatching {
        Settings.Global.getFloat(
            ctx.contentResolver,
            Settings.Global.ANIMATOR_DURATION_SCALE,
            1f,
        ) == 0f
    }.getOrDefault(false)

    var reduced by remember(ctx) { mutableStateOf(readScale()) }
    DisposableEffect(ctx, lifecycleOwner) {
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) {
                reduced = readScale()
            }
        }
        val uri = Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE)
        runCatching { ctx.contentResolver.registerContentObserver(uri, false, observer) }
        val lifeObs = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) reduced = readScale()
        }
        lifecycleOwner.lifecycle.addObserver(lifeObs)
        onDispose {
            runCatching { ctx.contentResolver.unregisterContentObserver(observer) }
            lifecycleOwner.lifecycle.removeObserver(lifeObs)
        }
    }
    return reduced
}

/**
 * Wall-clock 150ms opacity fade that ignores system `ANIMATOR_DURATION_SCALE == 0f` so Reduced Motion
 * still produces a smooth 150ms opacity transition instead of snapping to 0ms.
 */
@Composable
fun rememberWallClockFadeAlpha(visible: Boolean, durationMs: Int = Motion.REDUCED_FADE): Float {
    var alpha by remember { mutableFloatStateOf(if (visible) 1f else 0f) }
    LaunchedEffect(visible, durationMs) {
        val target = if (visible) 1f else 0f
        val start = alpha
        if (start == target || durationMs <= 0) {
            alpha = target
            return@LaunchedEffect
        }
        val startNs = System.nanoTime()
        val durNs = durationMs * 1_000_000L
        while (true) {
            val fraction = withFrameNanos {
                ((System.nanoTime() - startNs).toFloat() / durNs.toFloat()).coerceIn(0f, 1f)
            }
            alpha = start + (target - start) * fraction
            if (fraction >= 1f) break
        }
        alpha = target
    }
    return alpha
}

/** Shared transition scopes provided by [app.iduanju.ui.RootScreen] so screens attach shared elements safely. */
@OptIn(ExperimentalSharedTransitionApi::class)
val LocalSharedTransitionScope = compositionLocalOf<SharedTransitionScope?> { null }

val LocalAnimatedVisibilityScope = compositionLocalOf<AnimatedVisibilityScope?> { null }

/**
 * Every duration / easing / transition of the app in one place. Selection, panel and press springs stay in [DS];
 * this adds continuity curves, reduced-motion fallbacks, and page/overlay transitions so no screen invents its own.
 */
object Motion {
    const val QUICK = 120
    const val SHORT = 180
    const val MEDIUM = 240
    const val LONG = 320

    // Continuity motion duration tokens (mobile)
    const val EXPAND_FULL = 520
    const val MENU_DRAWER = 380
    const val CAPSULE = 420
    const val REDUCED_FADE = 150
    const val STAGGER_STEP = 25

    val ContinuityEase = CubicBezierEasing(0.32f, 0.72f, 0f, 1f)
    val Emphasized = CubicBezierEasing(0.2f, 0f, 0f, 1f)
    val Decelerate = CubicBezierEasing(0.05f, 0.7f, 0.1f, 1f)
    val Accelerate = CubicBezierEasing(0.3f, 0f, 0.8f, 0.15f)

    @OptIn(ExperimentalSharedTransitionApi::class)
    val continuityBoundsTransform = BoundsTransform { _, _ ->
        tween(durationMillis = EXPAND_FULL, easing = ContinuityEase)
    }

    @OptIn(ExperimentalSharedTransitionApi::class)
    val searchBoundsTransform = BoundsTransform { _, _ ->
        tween(durationMillis = MENU_DRAWER, easing = ContinuityEase)
    }

    fun <T> fade(ms: Int = SHORT) = tween<T>(ms)

    /** Outgoing-only content fades out in the first 25-35% of the transition. */
    fun outgoingFade(totalMs: Int = EXPAND_FULL, reduceMotion: Boolean = false): ExitTransition =
        if (reduceMotion) fadeOut(tween(REDUCED_FADE))
        else fadeOut(tween((totalMs * 0.30f).toInt().coerceAtLeast(80), easing = ContinuityEase))

    /** Incoming-only content fades in after 45-55% of the transition completes. */
    fun incomingFade(totalMs: Int = EXPAND_FULL, reduceMotion: Boolean = false): EnterTransition =
        if (reduceMotion) fadeIn(tween(REDUCED_FADE))
        else fadeIn(
            tween(
                durationMillis = (totalMs * 0.50f).toInt().coerceAtLeast(120),
                delayMillis = (totalMs * 0.48f).toInt(),
                easing = ContinuityEase,
            ),
        )

    /** Centred modal panels (dialogs, countdown cards, tablet sheets). */
    val modalEnter: EnterTransition get() = fadeIn(tween(SHORT)) + scaleIn(DS.panel(), initialScale = 0.94f)
    val modalExit: ExitTransition get() = fadeOut(tween(QUICK)) + scaleOut(tween(SHORT), targetScale = 0.96f)

    fun modalEnter(reduceMotion: Boolean): EnterTransition =
        if (reduceMotion) fadeIn(tween(REDUCED_FADE))
        else fadeIn(tween((MENU_DRAWER * 0.45f).toInt(), easing = ContinuityEase)) +
            scaleIn(tween(MENU_DRAWER, easing = ContinuityEase), initialScale = 0.94f)

    fun modalExit(reduceMotion: Boolean): ExitTransition =
        if (reduceMotion) fadeOut(tween(REDUCED_FADE))
        else outgoingFade(MENU_DRAWER) + scaleOut(tween((MENU_DRAWER * 0.7f).toInt(), easing = ContinuityEase), targetScale = 0.96f)

    /** Panels rising from the bottom edge (player sheets, play bars, toasts). */
    val riseEnter: EnterTransition get() = fadeIn(tween(SHORT)) + slideInVertically(DS.panel()) { it / 6 }
    val riseExit: ExitTransition get() = fadeOut(tween(QUICK)) + slideOutVertically(tween(SHORT, easing = Accelerate)) { it / 8 }

    fun riseEnter(reduceMotion: Boolean): EnterTransition =
        if (reduceMotion) fadeIn(tween(REDUCED_FADE))
        else fadeIn(tween((MENU_DRAWER * 0.45f).toInt(), easing = ContinuityEase)) +
            slideInVertically(tween(MENU_DRAWER, easing = ContinuityEase)) { it / 5 }

    fun riseExit(reduceMotion: Boolean): ExitTransition =
        if (reduceMotion) fadeOut(tween(REDUCED_FADE))
        else outgoingFade(MENU_DRAWER) +
            slideOutVertically(tween((MENU_DRAWER * 0.72f).toInt(), easing = ContinuityEase)) { it / 7 }

    /** Side drawers (landscape channel list, danmaku settings). */
    val sideEnter: EnterTransition get() = fadeIn(tween(SHORT)) + slideInHorizontally(DS.panel()) { it / 4 }
    val sideExit: ExitTransition get() = fadeOut(tween(QUICK)) + slideOutHorizontally(tween(SHORT, easing = Accelerate)) { it / 4 }

    fun sideEnter(reduceMotion: Boolean): EnterTransition =
        if (reduceMotion) fadeIn(tween(REDUCED_FADE))
        else fadeIn(tween((MENU_DRAWER * 0.45f).toInt(), easing = ContinuityEase)) +
            slideInHorizontally(tween(MENU_DRAWER, easing = ContinuityEase)) { it / 4 }

    fun sideExit(reduceMotion: Boolean): ExitTransition =
        if (reduceMotion) fadeOut(tween(REDUCED_FADE))
        else outgoingFade(MENU_DRAWER) +
            slideOutHorizontally(tween((MENU_DRAWER * 0.72f).toInt(), easing = ContinuityEase)) { it / 4 }

    /** Corner-origin menu/panel expand transition (transform-only). */
    fun cornerEnter(origin: TransformOrigin, reduceMotion: Boolean): EnterTransition =
        if (reduceMotion) fadeIn(tween(REDUCED_FADE))
        else fadeIn(tween((MENU_DRAWER * 0.35f).toInt(), easing = ContinuityEase)) +
            scaleIn(tween(MENU_DRAWER, easing = ContinuityEase), initialScale = 0.84f, transformOrigin = origin)

    fun cornerExit(origin: TransformOrigin, reduceMotion: Boolean): ExitTransition =
        if (reduceMotion) fadeOut(tween(REDUCED_FADE))
        else outgoingFade(MENU_DRAWER) +
            scaleOut(tween((MENU_DRAWER * 0.65f).toInt(), easing = ContinuityEase), targetScale = 0.88f, transformOrigin = origin)

    // ── Page transitions ────────────────────────────────────────────────────────────────────────────────
    val pagePushEnter: EnterTransition get() =
        slideInHorizontally(tween(LONG, easing = ContinuityEase)) { it / 5 } + fadeIn(tween(SHORT))
    val pagePushExit: ExitTransition get() =
        slideOutHorizontally(tween(LONG, easing = ContinuityEase)) { -it / 10 } + fadeOut(tween(SHORT))
    val pagePopEnter: EnterTransition get() =
        slideInHorizontally(tween(LONG, easing = ContinuityEase)) { -it / 10 } + fadeIn(tween(SHORT))
    val pagePopExit: ExitTransition get() =
        slideOutHorizontally(tween(MEDIUM, easing = ContinuityEase)) { it / 5 } + fadeOut(tween(SHORT))

    fun pagePushEnter(reduceMotion: Boolean): EnterTransition =
        if (reduceMotion) fadeIn(tween(REDUCED_FADE))
        else slideInHorizontally(tween(EXPAND_FULL, easing = ContinuityEase)) { it / 5 } + incomingFade(EXPAND_FULL)

    fun pagePushExit(reduceMotion: Boolean): ExitTransition =
        if (reduceMotion) fadeOut(tween(REDUCED_FADE))
        else slideOutHorizontally(tween(EXPAND_FULL, easing = ContinuityEase)) { -it / 12 } + outgoingFade(EXPAND_FULL)

    fun pagePopEnter(reduceMotion: Boolean): EnterTransition =
        if (reduceMotion) fadeIn(tween(REDUCED_FADE))
        else slideInHorizontally(tween(MENU_DRAWER, easing = ContinuityEase)) { -it / 12 } + incomingFade(MENU_DRAWER)

    fun pagePopExit(reduceMotion: Boolean): ExitTransition =
        if (reduceMotion) fadeOut(tween(REDUCED_FADE))
        else slideOutHorizontally(tween(MENU_DRAWER, easing = ContinuityEase)) { it / 5 } + outgoingFade(MENU_DRAWER)

    val tabEnter: EnterTransition get() = fadeIn(tween(SHORT))
    val tabExit: ExitTransition get() = fadeOut(tween(QUICK))

    /** Directional tab transition: new content enters from the side of the newly selected tab. */
    fun tabEnter(direction: Int, reduceMotion: Boolean): EnterTransition =
        if (reduceMotion || direction == 0) fadeIn(tween(REDUCED_FADE))
        else slideInHorizontally(tween(CAPSULE, easing = ContinuityEase)) { w ->
            (w * 0.10f).toInt() * if (direction > 0) 1 else -1
        } + incomingFade(CAPSULE)

    fun tabExit(direction: Int, reduceMotion: Boolean): ExitTransition =
        if (reduceMotion || direction == 0) fadeOut(tween(REDUCED_FADE))
        else slideOutHorizontally(tween(CAPSULE, easing = ContinuityEase)) { w ->
            (w * 0.06f).toInt() * if (direction > 0) -1 else 1
        } + outgoingFade(CAPSULE)
}

/**
 * Shared element modifier that degrades cleanly to a no-op when [LocalReduceMotion] is enabled
 * or when no [SharedTransitionScope]/[AnimatedVisibilityScope] is present in the composition.
 */
@OptIn(ExperimentalSharedTransitionApi::class)
fun Modifier.continuitySharedElement(
    key: Any,
    durationMs: Int = Motion.EXPAND_FULL,
): Modifier = composed {
    if (LocalReduceMotion.current) return@composed this
    val sharedScope = LocalSharedTransitionScope.current ?: return@composed this
    val animScope = LocalAnimatedVisibilityScope.current ?: return@composed this
    val bt = remember(durationMs) {
        BoundsTransform { _, _ -> tween(durationMillis = durationMs, easing = Motion.ContinuityEase) }
    }
    with(sharedScope) {
        this@composed.sharedElement(
            sharedContentState = rememberSharedContentState(key = key),
            animatedVisibilityScope = animScope,
            boundsTransform = bt,
        )
    }
}

/**
 * Shared bounds modifier with asymmetric fade choreography (outgoing 0-30%, incoming 48-98%)
 * and safe reduced-motion / missing-scope fallback.
 */
@OptIn(ExperimentalSharedTransitionApi::class)
fun Modifier.continuitySharedBounds(
    key: Any,
    durationMs: Int = Motion.EXPAND_FULL,
    enter: EnterTransition = Motion.incomingFade(Motion.EXPAND_FULL),
    exit: ExitTransition = Motion.outgoingFade(Motion.EXPAND_FULL),
): Modifier = composed {
    if (LocalReduceMotion.current) return@composed this
    val sharedScope = LocalSharedTransitionScope.current ?: return@composed this
    val animScope = LocalAnimatedVisibilityScope.current ?: return@composed this
    val bt = remember(durationMs) {
        BoundsTransform { _, _ -> tween(durationMillis = durationMs, easing = Motion.ContinuityEase) }
    }
    with(sharedScope) {
        this@composed.sharedBounds(
            sharedContentState = rememberSharedContentState(key = key),
            animatedVisibilityScope = animScope,
            enter = enter,
            exit = exit,
            boundsTransform = bt,
            resizeMode = SharedTransitionScope.ResizeMode.ScaleToBounds(ContentScale.FillBounds, Alignment.Center),
        )
    }
}

/**
 * Mode g — Shared sliding capsule tabs: leading edge moves first and trailing edge follows,
 * stretching in flight with ~15% mid-flight height compression (transform-only via [graphicsLayer]).
 * Degrades cleanly to instant/fade state change under [LocalReduceMotion].
 */
@Composable
fun <T> ContinuityCapsuleTabs(
    items: List<T>,
    selected: T,
    label: (T) -> String,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (items.isEmpty()) return
    val c = IdjThemeColors
    val haptics = rememberHaptics()
    val reduceMotion = LocalReduceMotion.current
    val selectedIdx = items.indexOf(selected).coerceAtLeast(0)

    val leftEdge = remember { Animatable(selectedIdx.toFloat()) }
    val rightEdge = remember { Animatable((selectedIdx + 1).toFloat()) }

    LaunchedEffect(selectedIdx, reduceMotion) {
        val targetLeft = selectedIdx.toFloat()
        val targetRight = (selectedIdx + 1).toFloat()
        if (reduceMotion) {
            leftEdge.snapTo(targetLeft)
            rightEdge.snapTo(targetRight)
        } else {
            val movingRight = targetLeft >= leftEdge.value
            val leadDuration = (Motion.CAPSULE * 0.62f).toInt()
            val trailDuration = Motion.CAPSULE
            if (movingRight) {
                launch { rightEdge.animateTo(targetRight, tween(leadDuration, easing = Motion.ContinuityEase)) }
                launch { leftEdge.animateTo(targetLeft, tween(trailDuration, easing = Motion.ContinuityEase)) }
            } else {
                launch { leftEdge.animateTo(targetLeft, tween(leadDuration, easing = Motion.ContinuityEase)) }
                launch { rightEdge.animateTo(targetRight, tween(trailDuration, easing = Motion.ContinuityEase)) }
            }
        }
    }

    BoxWithConstraints(
        modifier
            .fillMaxWidth()
            .height(38.dp)
            .clip(CircleShape)
            .background(if (c.dark) Color.White.copy(alpha = 0.08f) else Color.Black.copy(alpha = 0.06f))
            .padding(3.dp),
    ) {
        val count = items.size.coerceAtLeast(1)
        val slotWidth = maxWidth / count
        val slotWidthPx = with(LocalDensity.current) { slotWidth.toPx() }.coerceAtLeast(1f)

        Box(
            Modifier
                .width(slotWidth)
                .fillMaxHeight()
                .graphicsLayer {
                    val l = leftEdge.value.coerceIn(0f, count.toFloat())
                    val r = rightEdge.value.coerceIn(l + 0.5f, count.toFloat())
                    val span = (r - l).coerceAtLeast(1f)
                    val extraStretch = (span - 1f).coerceIn(0f, 1.5f)
                    val squeezeY = (1f - 0.15f * (extraStretch / 0.85f).coerceIn(0f, 1f)).coerceIn(0.85f, 1f)
                    transformOrigin = TransformOrigin(0f, 0.5f)
                    translationX = l * slotWidthPx
                    scaleX = span
                    scaleY = squeezeY
                }
                .clip(CircleShape)
                .background(if (c.dark) Color.White.copy(alpha = 0.18f) else c.surface),
        )

        Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
            items.forEachIndexed { idx, item ->
                val isSelected = idx == selectedIdx
                val src = remember { MutableInteractionSource() }
                Box(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .semantics { this.selected = isSelected }
                        .clickable(src, null, role = Role.Tab) {
                            if (!isSelected) {
                                haptics.select()
                                onSelect(item)
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = label(item),
                        color = if (isSelected) c.text else c.secondary,
                        fontSize = 13.5.sp,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/** Semantic haptics; devices without the richer constants fall back to a clock tick. */
@Stable
class Haptics(private val feedback: HapticFeedback) {
    /** A value moved past a notch (sliders, segmented scrubbing). */
    fun tick() = feedback.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
    /** A different option was chosen. */
    fun select() = feedback.performHapticFeedback(HapticFeedbackType.SegmentTick)
    fun toggle(on: Boolean) = feedback.performHapticFeedback(if (on) HapticFeedbackType.ToggleOn else HapticFeedbackType.ToggleOff)
    fun confirm() = feedback.performHapticFeedback(HapticFeedbackType.Confirm)
    fun reject() = feedback.performHapticFeedback(HapticFeedbackType.Reject)
    fun longPress() = feedback.performHapticFeedback(HapticFeedbackType.LongPress)
}

@Composable
fun rememberHaptics(): Haptics {
    val f = LocalHapticFeedback.current
    return remember(f) { Haptics(f) }
}

/**
 * Whole-element press feedback for an element that already owns an interaction source. Put it first in the chain, so
 * the surface scales together with its label; the animated value is read in the layer block only.
 */
@Composable
fun Modifier.pressScale(source: InteractionSource, scale: Float = 0.97f, dim: Float = 0.9f): Modifier {
    val reduceMotion = LocalReduceMotion.current
    val pressed by source.collectIsPressedAsState()
    val s = animateFloatAsState(
        targetValue = if (pressed && !reduceMotion) scale else 1f,
        animationSpec = DS.press(),
        label = "pressScale",
    )
    return this.graphicsLayer {
        scaleX = s.value
        scaleY = s.value
        alpha = when {
            reduceMotion -> if (pressed) dim else 1f
            scale >= 1f -> 1f
            else -> 1f - (1f - dim) * ((1f - s.value) / (1f - scale)).coerceIn(0f, 1f)
        }
    }
}

/** True when the platform can blur behind another window (dialogs and sheets). */
internal fun windowBlurSupported(wm: android.view.WindowManager): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && wm.isCrossWindowBlurEnabled
