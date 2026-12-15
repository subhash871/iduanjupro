package app.iduanju.music

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.media.AudioManager
import android.os.Build
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.CornerBasedShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeDown
import androidx.compose.material.icons.automirrored.rounded.VolumeMute
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Air
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.CenterFocusStrong
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.DirectionsCar
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.LibraryMusic
import androidx.compose.material.icons.rounded.LocalCafe
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicExternalOn
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.NightsStay
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Radio
import androidx.compose.material.icons.rounded.Spa
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.WaterDrop
import androidx.compose.material.icons.rounded.WbSunny
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import app.iduanju.ui.components.GlassBackdropState
import app.iduanju.ui.components.GlassRenderSafety
import app.iduanju.ui.components.GlassStylePref
import app.iduanju.ui.components.LocalReduceMotion
import app.iduanju.ui.components.liquidGlass
import app.iduanju.ui.theme.IdjThemeColors
import coil.compose.AsyncImage
import coil.request.ImageRequest
import coil.transform.Transformation
import kotlinx.coroutines.launch
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

// ==================== Coda × iDuanJu Fused Music Design System (1:1 Parity with iOS CodaMusicDesign.swift) ====================

/**
 * Exact geometric concentric-corner law enforced across all nested Music containers:
 *   R_outer = R_inner + inset   <=>   R_inner = max(minimum, R_outer - inset)
 */
object CodaConcentric {
    fun outer(inner: Dp, inset: Dp): Dp = inner + inset
    fun inner(outer: Dp, inset: Dp, minimum: Dp = 6.dp): Dp = (outer - inset).coerceAtLeast(minimum)
    fun outerForCircle(diameter: Dp, inset: Dp): Dp = diameter * 0.5f + inset
}

object CodaTheme {
    val dark: Boolean @Composable get() = IdjThemeColors.dark

    val accent: Color @Composable get() = if (dark) Color(0xFFC8F542) else Color(0xFF4F6B00)
    val accentDeep: Color @Composable get() = if (dark) Color(0xFF73B81F) else Color(0xFF385200)
    val heart: Color = Color(0xFFFF5FA8)

    val onAccent: Color @Composable get() = if (dark) Color(0xFF0A0A0D) else Color.White

    @Composable
    fun accentGradient(): Brush = Brush.linearGradient(
        colors = if (dark) {
            listOf(Color(0xFFC8F542), Color(0xFF61DB57))
        } else {
            listOf(Color(0xFF648A06), Color(0xFF4F6B00))
        },
    )

    val heartGradient: Brush = Brush.linearGradient(
        colors = listOf(Color(0xFFFF6BB3), Color(0xFFD6337A)),
    )

    val limeMixPalette: List<Color> = listOf(0x82DE24L, 0xC8F542L, 0x246212L, 0x5CD65CL).map(::rgb)
    val heartMixPalette: List<Color> = listOf(0xFF5FA8L, 0xFF9AC7L, 0xB81D66L, 0xFF7EB6L).map(::rgb)
    val oceanMixPalette: List<Color> = listOf(0x00A8E8L, 0x5CE1E6L, 0x0A4B78L, 0x48CAE4L).map(::rgb)

    val canvas: Color @Composable get() = if (dark) Color(0xFF0A0A0C) else Color(0xFFF6F5F1)
    val groupedCanvas: Color @Composable get() = if (dark) Color(0xFF0E0E11) else Color(0xFFF0EFEA)
    val surface: Color @Composable get() = if (dark) Color(0xFF141418) else Color.White
    val sidebarSurface: Color @Composable get() = if (dark) Color(0xFF141418) else Color(0xFFF2F1EC)
    val selectionTint: Color @Composable get() = if (dark) Color(0x24C8F542) else Color(0x1A4F6B00)
    val fg: Color @Composable get() = if (dark) Color(0xFFF4F4F6) else Color(0xFF141416)
    val secondary: Color @Composable get() = if (dark) Color.White.copy(alpha = 0.60f) else Color.Black.copy(alpha = 0.52f)
    val tertiary: Color @Composable get() = if (dark) Color.White.copy(alpha = 0.38f) else Color.Black.copy(alpha = 0.34f)
    val fill: Color @Composable get() = if (dark) Color.White.copy(alpha = 0.085f) else Color.Black.copy(alpha = 0.055f)
    val subtleFill: Color @Composable get() = if (dark) Color.White.copy(alpha = 0.05f) else Color.Black.copy(alpha = 0.032f)
    val divider: Color @Composable get() = if (dark) Color.White.copy(alpha = 0.08f) else Color.Black.copy(alpha = 0.075f)
    val primaryCTA: Color @Composable get() = if (dark) Color(0xFFC8F542) else Color(0xFF141416)
    val onPrimaryCTA: Color @Composable get() = if (dark) Color(0xFF0A0A0D) else Color.White

    object Radius {
        val rowArt: Dp = 10.dp
        val smallCard: Dp = 14.dp
        val shelfCover: Dp = 18.dp
        val tile: Dp = 16.dp
        val panel: Dp = CodaConcentric.outer(inner = tile, inset = 12.dp) // 28dp = 16 + 12
        val featured: Dp = CodaConcentric.outerForCircle(diameter = 32.dp, inset = 10.dp) // 26dp = 16 + 10
        val sidebar: Dp = 24.dp
        val iPadBar: Dp = CodaConcentric.outer(inner = 12.dp, inset = 10.dp) // 22dp = 12 + 10
    }

    fun rgb(hex: Long): Color = Color(
        red = ((hex shr 16) and 0xFF).toInt() / 255f,
        green = ((hex shr 8) and 0xFF).toInt() / 255f,
        blue = (hex and 0xFF).toInt() / 255f,
    )

    fun palette(source: MusicSourceKind): List<Color> = when (source) {
        MusicSourceKind.NETEASE -> listOf(0xFF2600L, 0xFF8A7AL, 0xD4142AL, 0xFFB3AEL).map(::rgb)
        MusicSourceKind.QQ -> listOf(0x12B86EL, 0xF5CC1BL, 0x0B8F72L, 0x8ED65AL).map(::rgb)
        MusicSourceKind.KUGOU -> listOf(0x0062FFL, 0x5FB2FFL, 0x0040C2L, 0x8FB4FFL).map(::rgb)
        MusicSourceKind.QISHUI -> listOf(0x18A83AL, 0x9AD03AL, 0x0B5A2CL, 0x22B3A0L).map(::rgb)
        MusicSourceKind.NAVIDROME, MusicSourceKind.EMBY, MusicSourceKind.FNOS ->
            listOf(0x5B5CE6L, 0x9E8CFFL, 0x312E91L, 0x7CC6FEL).map(::rgb)
        MusicSourceKind.PLUGIN, MusicSourceKind.ITUNES -> limeMixPalette
    }

    fun paletteForName(name: String): List<Color> {
        val lower = name.lowercase(Locale.ROOT)
        return when {
            lower.contains("网易") || lower.contains("netease") || lower.contains("163") -> palette(MusicSourceKind.NETEASE)
            lower.contains("qq") -> palette(MusicSourceKind.QQ)
            lower.contains("酷狗") || lower.contains("kugou") -> palette(MusicSourceKind.KUGOU)
            lower.contains("汽水") || lower.contains("qishui") || lower.contains("luna") -> palette(MusicSourceKind.QISHUI)
            lower.contains("波点") || lower.contains("bodian") -> listOf(0x05C995L, 0x3FD9B4L, 0x067A63L, 0x7FE3C6L).map(::rgb)
            lower.contains("nas") || lower.contains("navidrome") || lower.contains("emby") || lower.contains("飞牛") ->
                palette(MusicSourceKind.NAVIDROME)
            else -> limeMixPalette
        }
    }

    fun sourceIcon(source: MusicSourceKind): ImageVector = when (source) {
        MusicSourceKind.NETEASE -> Icons.Rounded.Radio
        MusicSourceKind.QQ -> Icons.Rounded.MusicNote
        MusicSourceKind.KUGOU -> Icons.Rounded.GraphicEq
        MusicSourceKind.QISHUI -> Icons.Rounded.AutoAwesome
        MusicSourceKind.NAVIDROME, MusicSourceKind.EMBY, MusicSourceKind.FNOS -> Icons.Rounded.Storage
        MusicSourceKind.PLUGIN, MusicSourceKind.ITUNES -> Icons.Rounded.LibraryMusic
    }
}

/** Deterministic positive hash seed matching iOS `track.seed`. */
val MusicTrack.codaSeed: Int
    get() = abs(id.hashCode())

// ==================== Native Liquid Glass / Clean Frosted Surface for Coda Chrome ====================

@Composable
fun Modifier.codaGlassSurface(
    shape: Shape = CircleShape,
    onMedia: Boolean = false,
    shadowElevation: Dp = 14.dp,
    backdrop: GlassBackdropState? = null,
): Modifier {
    val isDark = CodaTheme.dark
    if (!onMedia && backdrop != null && shape is CornerBasedShape && GlassRenderSafety.canUseBackdropBlur) {
        return this.liquidGlass(
            backdrop = backdrop,
            shape = shape,
            dark = isDark,
            shadow = shadowElevation > 0.dp,
            shadowRadius = shadowElevation,
            strength = GlassStylePref.strength,
            veil = 0f,
        )
    }
    val fill = when {
        onMedia -> Color(0x990D0D12)
        isDark -> Color(0xE814141A)
        else -> Color(0xF0FFFFFF)
    }
    val rim = when {
        onMedia -> Color.White.copy(alpha = 0.20f)
        isDark -> Color.White.copy(alpha = 0.12f)
        else -> Color.Black.copy(alpha = 0.08f)
    }
    val shadowCol = Color.Black.copy(alpha = if (onMedia) 0.28f else if (isDark) 0.36f else 0.10f)
    return this
        .then(if (shadowElevation > 0.dp) Modifier.shadow(shadowElevation, shape, ambientColor = shadowCol, spotColor = shadowCol) else Modifier)
        .clip(shape)
        .background(fill)
        .border(0.75.dp, rim, shape)
}

// ==================== Fast Direct-Client Blurred Cover (Works identically on API 21-35) ====================

private class CodaSoftBlur(private val radius: Int = 5) : Transformation {
    override val cacheKey: String = "coda-soft-blur-$radius"

    override suspend fun transform(input: Bitmap, size: coil.size.Size): Bitmap {
        val w = input.width
        val h = input.height
        if (w <= 2 || h <= 2) return input
        var a = IntArray(w * h).also { input.getPixels(it, 0, w, 0, 0, w, h) }
        var b = IntArray(w * h)
        repeat(3) {
            pass(a, b, w, h, 1, w)
            val t1 = a; a = b; b = t1
            pass(a, b, h, w, w, 1)
            val t2 = a; a = b; b = t2
        }
        return Bitmap.createBitmap(a, w, h, Bitmap.Config.ARGB_8888)
    }

    private fun pass(src: IntArray, dst: IntArray, n: Int, lines: Int, step: Int, stride: Int) {
        val span = 2 * radius + 1
        for (line in 0 until lines) {
            val base = line * stride
            var r = 0; var g = 0; var b = 0
            fun at(i: Int) = src[base + i.coerceIn(0, n - 1) * step]
            for (i in -radius..radius) {
                val p = at(i)
                r += (p shr 16) and 0xFF
                g += (p shr 8) and 0xFF
                b += p and 0xFF
            }
            for (i in 0 until n) {
                dst[base + i * step] = (0xFF shl 24) or ((r / span) shl 16) or ((g / span) shl 8) or (b / span)
                val out = at(i - radius)
                val inn = at(i + radius + 1)
                r += ((inn shr 16) and 0xFF) - ((out shr 16) and 0xFF)
                g += ((inn shr 8) and 0xFF) - ((out shr 8) and 0xFF)
                b += (inn and 0xFF) - (out and 0xFF)
            }
        }
    }
}

@Composable
fun CodaBlurredCover(
    url: String,
    modifier: Modifier = Modifier,
    alpha: Float = 1f,
    blurRadius: Int = 5,
) {
    if (url.isBlank()) return
    val ctx = LocalContext.current
    val loader = remember(ctx) { DirectMusicCoil.get(ctx) }
    val req = remember(url, blurRadius) {
        ImageRequest.Builder(ctx)
            .data(url)
            .size(56, 56)
            .transformations(CodaSoftBlur(blurRadius))
            .memoryCacheKey("coda-blur-$blurRadius:$url")
            .build()
    }
    AsyncImage(
        model = req,
        imageLoader = loader,
        contentDescription = null,
        contentScale = ContentScale.Crop,
        alpha = alpha,
        filterQuality = FilterQuality.Medium,
        modifier = modifier,
    )
}

/** Subtle top ambient cover tint for `MusicHomePage` (1:1 with iOS `MusicHomeAmbientBackdrop`). */
@Composable
fun CodaHomeAmbientBackdrop(
    coverURL: String,
    modifier: Modifier = Modifier,
) {
    if (coverURL.isBlank()) return
    val isDark = CodaTheme.dark
    val canvas = CodaTheme.canvas
    Box(modifier.fillMaxWidth().height(260.dp)) {
        CodaBlurredCover(
            url = coverURL,
            alpha = if (isDark) 0.18f else 0.08f,
            blurRadius = 6,
            modifier = Modifier.fillMaxSize(),
        )
        Box(
            Modifier
                .fillMaxSize()
                .background(Brush.verticalGradient(listOf(Color.Transparent, canvas))),
        )
    }
}

// ==================== Coda Section Header ====================

@Composable
fun CodaSectionHeader(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    showChevron: Boolean = false,
    onTapTitle: (() -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Column(
            modifier = Modifier
                .weight(1f)
                .then(if (onTapTitle != null) Modifier.clickable(onClick = onTapTitle) else Modifier),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(
                    text = title,
                    fontSize = 21.sp,
                    fontWeight = FontWeight.Bold,
                    color = CodaTheme.fg,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (showChevron) {
                    Icon(
                        imageVector = Icons.Rounded.ChevronRight,
                        contentDescription = null,
                        tint = CodaTheme.accent,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    fontSize = 12.5.sp,
                    color = CodaTheme.secondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        trailing?.invoke()
    }
}

// ==================== Animated 4-Bar Equalizer Indicator (Never collapses into dots when paused) ====================

@Composable
fun CodaPlayingEqualizer(
    active: Boolean = true,
    color: Color = CodaTheme.accent,
    height: Dp = 14.dp,
    modifier: Modifier = Modifier,
) {
    val reduceMotion = LocalReduceMotion.current
    val animated = active && !reduceMotion
    val bars = remember {
        listOf(
            Triple(0.24f, 0.88f, 0.42f) to 440,
            Triple(0.34f, 1.00f, 0.78f) to 350,
            Triple(0.22f, 0.76f, 0.56f) to 500,
            Triple(0.30f, 0.94f, 0.34f) to 400,
        )
    }
    val inf = if (animated) rememberInfiniteTransition(label = "codaEq") else null
    val ratios = bars.mapIndexed { idx, (spec, dur) ->
        if (inf != null) {
            inf.animateFloat(
                initialValue = spec.first,
                targetValue = spec.second,
                animationSpec = infiniteRepeatable(
                    animation = tween(dur, easing = FastOutSlowInEasing),
                    repeatMode = RepeatMode.Reverse,
                ),
                label = "eqBar$idx",
            ).value
        } else {
            spec.third
        }
    }

    Row(
        modifier = modifier
            .width(16.dp)
            .height(height)
            .alpha(if (active) 1f else 0.62f),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalAlignment = Alignment.Bottom,
    ) {
        ratios.forEach { ratio ->
            val barH = (height * ratio).coerceAtLeast(3.5.dp)
            Box(
                Modifier
                    .width(2.5.dp)
                    .height(barH)
                    .clip(RoundedCornerShape(1.dp))
                    .background(color),
            )
        }
    }
}

// ==================== Coda Lossless / Hi-Res Wave Quality Pill ====================

@Composable
fun CodaQualityCapsule(
    label: String,
    lossless: Boolean = false,
    onDark: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val accent = CodaTheme.accent
    val contentCol = if (onDark) Color.White.opacity(0.82f) else accent
    val textCol = if (onDark) Color.White.opacity(0.76f) else accent
    val bgCol = if (onDark) Color.White.opacity(0.08f) else accent.opacity(0.10f)
    val rimCol = if (onDark) Color.White.opacity(0.28f) else accent.opacity(0.32f)

    Row(
        modifier = modifier
            .height(21.dp)
            .clip(CircleShape)
            .background(bgCol)
            .border(0.75.dp, rimCol, CircleShape)
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (lossless) {
            Canvas(Modifier.size(width = 14.dp, height = 10.dp)) {
                val midY = size.height * 0.5f
                for (i in 0 until 3) {
                    val phase = i * 0.55f
                    val amp = size.height * (0.28f + i * 0.08f)
                    val path = Path()
                    for (step in 0..16) {
                        val t = step / 16f
                        val x = t * size.width
                        val env = sin(t * PI).toFloat()
                        val y = midY + sin(t * 2.0 * PI + phase).toFloat() * amp * env
                        if (step == 0) path.moveTo(x, y) else path.lineTo(x, y)
                    }
                    drawPath(
                        path = path,
                        color = contentCol,
                        style = Stroke(width = 0.9.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
                    )
                }
            }
        }
        Text(
            text = label,
            fontSize = 10.5.sp,
            fontWeight = FontWeight.Medium,
            color = textCol,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

private fun Color.opacity(alpha: Float): Color = copy(alpha = alpha)

// ==================== Coda Flowing Gradient Background (Hero Mix Cards & Daily Banner) ====================

@Composable
fun CodaFlowingGradient(
    palette: List<Color>,
    variant: Int = 0,
    modifier: Modifier = Modifier,
) {
    val fallback = CodaTheme.accent
    fun tone(i: Int): Color = if (palette.isEmpty()) fallback else palette[i % palette.size]
    val reduceMotion = LocalReduceMotion.current
    val drift = if (!reduceMotion) {
        rememberInfiniteTransition(label = "codaFlow$variant").animateFloat(
            initialValue = -1f,
            targetValue = 1f,
            animationSpec = infiniteRepeatable(
                animation = tween(7200, easing = FastOutSlowInEasing),
                repeatMode = RepeatMode.Reverse,
            ),
            label = "drift",
        ).value
    } else {
        0f
    }
    val sign = if (variant % 2 == 0) 1f else -1f
    val c0 = tone(0)
    val c1 = tone(1)
    val c2 = tone(2)
    val c3 = tone(3)

    Canvas(modifier.fillMaxSize()) {
        val w = size.width
        val h = size.height
        if (w <= 0f || h <= 0f) return@Canvas
        drawRect(Brush.verticalGradient(listOf(c1, c3)))

        val o1 = Offset(w * (0.36f - 0.14f * sign) + drift * 22.dp.toPx() * sign, h * 0.24f - drift * 14.dp.toPx())
        drawCircle(
            brush = Brush.radialGradient(listOf(c0.copy(alpha = 0.92f), Color.Transparent), center = o1, radius = max(w, h) * 0.68f),
            center = o1,
            radius = max(w, h) * 0.68f,
        )

        val o2 = Offset(w * (0.64f + 0.14f * sign) - drift * 20.dp.toPx() * sign, h * 0.56f + drift * 16.dp.toPx())
        drawCircle(
            brush = Brush.radialGradient(listOf(c2.copy(alpha = 0.86f), Color.Transparent), center = o2, radius = max(w, h) * 0.62f),
            center = o2,
            radius = max(w, h) * 0.62f,
        )

        val o3 = Offset(w * 0.5f + drift * 16.dp.toPx() * sign, h * 0.78f - drift * 12.dp.toPx())
        drawCircle(
            brush = Brush.radialGradient(listOf(c3.copy(alpha = 0.78f), Color.Transparent), center = o3, radius = max(w, h) * 0.50f),
            center = o3,
            radius = max(w, h) * 0.50f,
        )

        drawRect(
            Brush.verticalGradient(
                0.0f to Color.Transparent,
                0.45f to Color.Transparent,
                1.0f to c2.copy(alpha = 0.60f),
            ),
        )
    }
}

// ==================== Coda Tall Editorial Featured Card ====================

sealed interface CodaFeaturedStyle {
    data class Mix(val palette: List<Color>, val variant: Int = 0) : CodaFeaturedStyle
    data class Cover(val url: String, val fallbackPalette: List<Color>) : CodaFeaturedStyle
}

@Composable
fun CodaFeaturedCard(
    badgeText: String,
    badgeIcon: ImageVector,
    headline: String,
    caption: String,
    detail: String,
    style: CodaFeaturedStyle,
    width: Dp = 212.dp,
    height: Dp = 278.dp,
    onTap: () -> Unit,
    onPlay: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val isMix = style is CodaFeaturedStyle.Mix
    val primaryTint = when (style) {
        is CodaFeaturedStyle.Mix -> style.palette.getOrElse(2) { CodaTheme.accentDeep }
        is CodaFeaturedStyle.Cover -> style.fallbackPalette.getOrElse(2) { CodaTheme.accentDeep }
    }
    val shape = RoundedCornerShape(CodaTheme.Radius.featured)

    Box(
        modifier = modifier
            .size(width, height)
            .shadow(12.dp, shape, ambientColor = primaryTint.copy(alpha = 0.28f), spotColor = primaryTint.copy(alpha = 0.28f))
            .clip(shape)
            .clickable(onClick = onTap),
    ) {
        // Background Layer
        when (style) {
            is CodaFeaturedStyle.Mix -> {
                CodaFlowingGradient(palette = style.palette, variant = style.variant, modifier = Modifier.fillMaxSize())
            }
            is CodaFeaturedStyle.Cover -> {
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(
                            Brush.linearGradient(listOf(style.fallbackPalette.firstOrNull() ?: CodaTheme.accent, primaryTint)),
                        ),
                ) {
                    if (style.url.isNotBlank()) {
                        val coverH = height * 0.74f
                        // Mirrored blurred continuation below artwork (Coda signature cover melt)
                        CodaBlurredCover(
                            url = style.url,
                            blurRadius = 6,
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(coverH)
                                .offset(y = coverH * 0.62f)
                                .graphicsLayer {
                                    scaleX = 1.30f
                                    scaleY = -1.30f
                                },
                        )
                        // Sharp upper artwork smoothly fading out at bottom
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .height(coverH)
                                .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                                .drawWithContent {
                                    drawContent()
                                    drawRect(
                                        brush = Brush.verticalGradient(
                                            0.0f to Color.Black,
                                            0.74f to Color.Black,
                                            1.0f to Color.Transparent,
                                        ),
                                        blendMode = BlendMode.DstIn,
                                    )
                                },
                        ) {
                            YMCoverImage(url = style.url, modifier = Modifier.fillMaxSize(), corner = 0.dp)
                        }
                    }
                    // Top & bottom scrim for guaranteed white legibility
                    Box(
                        Modifier
                            .fillMaxSize()
                            .background(
                                Brush.verticalGradient(
                                    0.0f to Color.Black.copy(alpha = 0.46f),
                                    0.22f to Color.Black.copy(alpha = 0.14f),
                                    0.38f to Color.Transparent,
                                    0.52f to Color.Transparent,
                                    1.0f to Color.Black.copy(alpha = 0.66f),
                                ),
                            ),
                    )
                }
            }
        }

        // Center editorial headline for Mix cards
        if (isMix) {
            Box(
                Modifier
                    .fillMaxSize()
                    .padding(horizontal = 16.dp)
                    .offset(y = (-6).dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = headline,
                    fontSize = if (width >= 224.dp) 34.sp else 29.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        // Top-left badge
        Row(
            modifier = Modifier
                .align(Alignment.TopStart)
                .padding(start = 15.dp, top = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Icon(badgeIcon, contentDescription = null, tint = Color.White, modifier = Modifier.size(15.dp))
            Text(
                text = badgeText,
                fontSize = 12.5.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 1,
            )
        }

        // Top-right concentric Play button: 32dp circle (R=16) + 10dp inset == 26dp featured radius
        if (onPlay != null) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(10.dp)
                    .size(32.dp)
                    .shadow(6.dp, CircleShape)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.94f))
                    .clickable(onClick = onPlay),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Rounded.PlayArrow,
                    contentDescription = "播放",
                    tint = primaryTint,
                    modifier = Modifier.size(19.dp).offset(x = 1.dp),
                )
            }
        }

        // Bottom caption / headline / detail
        Column(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .fillMaxWidth()
                .padding(start = 16.dp, end = 16.dp, bottom = 15.dp),
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            Text(
                text = caption,
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                color = Color.White.copy(alpha = 0.88f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (!isMix) {
                Text(
                    text = headline,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(
                text = detail,
                fontSize = 12.5.sp,
                color = Color.White.copy(alpha = 0.94f),
                maxLines = if (isMix) 2 else 1,
                lineHeight = 16.sp,
                overflow = TextOverflow.Ellipsis,
            )
        }

        // Crisp hairline rim
        Box(
            Modifier
                .fillMaxSize()
                .border(0.6.dp, Color.White.copy(alpha = 0.16f), shape),
        )
    }
}

// ==================== Coda Listening Mode Mood Tiles (14 Curated Moods) ====================

data class CodaMoodTileSpec(
    val id: String,
    val title: String,
    val icon: ImageVector,
    val hexPalette: List<Long>,
    val keyword: String,
) {
    val palette: List<Color> get() = hexPalette.map(CodaTheme::rgb)

    companion object {
        val curated: List<CodaMoodTileSpec> = listOf(
            CodaMoodTileSpec("default", "默认漫游", Icons.Rounded.AutoAwesome, listOf(0x18A83A, 0x9AD03A, 0x0B5A2C, 0x22B3A0), ""),
            CodaMoodTileSpec("focus", "专注", Icons.Rounded.CenterFocusStrong, listOf(0x12799C, 0x55C2D6, 0x07324F, 0x2A5FB8), "纯音乐 专注"),
            CodaMoodTileSpec("emo", "深夜 EMO", Icons.Rounded.NightsStay, listOf(0x3A5FC0, 0x8FA3E8, 0x14204F, 0x6A4FB0), "深夜 伤感"),
            CodaMoodTileSpec("drive", "驾车", Icons.Rounded.DirectionsCar, listOf(0x2B6BFF, 0x85B8FF, 0x0B2A94, 0x6A63FF), "车载 节奏"),
            CodaMoodTileSpec("heal", "治愈", Icons.Rounded.Spa, listOf(0x00B596, 0x7FE8C8, 0x045E5C, 0x2FB9DE), "治愈 轻柔"),
            CodaMoodTileSpec("chill", "Chill", Icons.Rounded.LocalCafe, listOf(0xFF3F7F, 0xFF9EB8, 0xA0104F, 0xFF6F61), "Chill R&B"),
            CodaMoodTileSpec("sport", "运动燃脂", Icons.Rounded.LocalFireDepartment, listOf(0xFF3B1F, 0xFF9A3D, 0x9A0A14, 0xF0386B), "运动 燃"),
            CodaMoodTileSpec("nostalgic", "怀旧经典", Icons.Rounded.MicExternalOn, listOf(0xC8662B, 0xF2B26A, 0x66280F, 0xB8452F), "经典 老歌"),
            CodaMoodTileSpec("sleep", "助眠", Icons.Rounded.Bedtime, listOf(0x3B3FD8, 0x8F7BFF, 0x140F5E, 0x6A35D0), "助眠 轻音乐"),
            CodaMoodTileSpec("rain", "雨天", Icons.Rounded.WaterDrop, listOf(0x0A8BFF, 0x5FD6FF, 0x00409E, 0x1FC9C0), "雨天 民谣"),
            CodaMoodTileSpec("electronic", "电子派对", Icons.Rounded.Bolt, listOf(0x8A2BFF, 0xFF4FD8, 0x2A0A7A, 0x2296FF), "电音 节奏"),
            CodaMoodTileSpec("happy", "开心", Icons.Rounded.WbSunny, listOf(0xFF8A00, 0xFFCB3A, 0xB83A00, 0xFF5F3A), "轻快 开心"),
            CodaMoodTileSpec("ktv", "KTV 热唱", Icons.Rounded.Mic, listOf(0xC81F9E, 0xFF7AB8, 0x4A0A6B, 0x7A2BE0), "KTV 热门"),
            CodaMoodTileSpec("chinese", "国风韵律", Icons.Rounded.Air, listOf(0xD6283A, 0xF2A65A, 0x6E0F1E, 0xC8502B), "国风 古风"),
        )
    }
}

@Composable
fun CodaListeningModeCard(
    spec: CodaMoodTileSpec,
    side: Dp = 100.dp,
    flexibleWidth: Boolean = false,
    isCurrent: Boolean = false,
    isPlaying: Boolean = false,
    onTap: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val p = remember(spec.id) { spec.palette }
    val tileShape = RoundedCornerShape(CodaTheme.Radius.tile)
    val innerActiveShape = RoundedCornerShape(CodaConcentric.inner(CodaTheme.Radius.tile, 3.dp))
    val sizeMod = if (flexibleWidth) Modifier.fillMaxWidth().height(side) else Modifier.size(side)

    Box(
        modifier = modifier
            .then(sizeMod)
            .shadow(6.dp, tileShape, ambientColor = p[2].copy(alpha = 0.22f), spotColor = p[2].copy(alpha = 0.22f))
            .clip(tileShape)
            .clickable(onClick = onTap)
            .drawBehind {
                drawRect(Brush.linearGradient(listOf(p[0], p[3])))
                val orbCenter = Offset(size.width * 0.78f, size.height * 0.22f)
                drawCircle(
                    brush = Brush.radialGradient(listOf(p[1].copy(alpha = 0.65f), Color.Transparent), center = orbCenter, radius = size.minDimension * 0.68f),
                    center = orbCenter,
                    radius = size.minDimension * 0.68f,
                )
                drawRect(
                    Brush.verticalGradient(
                        0.0f to Color.Transparent,
                        0.38f to Color.Transparent,
                        1.0f to p[2].copy(alpha = 0.72f),
                    ),
                )
            }
            .border(0.6.dp, Color.White.copy(alpha = 0.18f), tileShape),
    ) {
        Icon(
            imageVector = spec.icon,
            contentDescription = null,
            tint = Color.White.copy(alpha = 0.95f),
            modifier = Modifier
                .align(Alignment.TopStart)
                .padding(11.dp)
                .size(23.dp),
        )
        if (isCurrent) {
            CodaPlayingEqualizer(
                active = isPlaying,
                color = Color.White,
                height = 12.dp,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(11.dp),
            )
        }
        Text(
            text = spec.title,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color.White,
            maxLines = 2,
            lineHeight = 16.sp,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .align(Alignment.BottomStart)
                .padding(start = 11.dp, end = 10.dp, bottom = 10.dp),
        )
        if (isCurrent) {
            Box(
                Modifier
                    .fillMaxSize()
                    .padding(3.dp)
                    .border(1.5.dp, Color.White.copy(alpha = 0.92f), innerActiveShape),
            )
        }
    }
}

// ==================== Coda Fluid Now Playing Backdrop ====================

@Composable
fun CodaFluidNowPlayingBackdrop(
    coverURL: String,
    seed: Int,
    dimForLyrics: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val reduceMotion = LocalReduceMotion.current
    val presets = remember {
        listOf(
            Triple(0x4A2B5FL, 0x1E263DL, 0x6E2C3EL),
            Triple(0x1D3B53L, 0x2F1B41L, 0x5C3328L),
            Triple(0x2B3A42L, 0x4E2A3CL, 0x1E2B3AL),
            Triple(0x5B2E2EL, 0x243447L, 0x3A254EL),
            Triple(0x1E4239L, 0x26294AL, 0x4B2B3FL),
        )
    }
    val pick = presets[abs(seed) % presets.size]
    val orb0 = remember(pick) { CodaTheme.rgb(pick.first) }
    val orb1 = remember(pick) { CodaTheme.rgb(pick.second) }
    val orb2 = remember(pick) { CodaTheme.rgb(pick.third) }

    val phase = if (!reduceMotion) {
        rememberInfiniteTransition(label = "fluidBackdrop").animateFloat(
            initialValue = 0f,
            targetValue = 1f,
            animationSpec = infiniteRepeatable(
                animation = tween(14000, easing = FastOutSlowInEasing),
                repeatMode = RepeatMode.Reverse,
            ),
            label = "phase",
        ).value
    } else {
        0.5f
    }

    val lyricsDim by animateFloatAsState(
        targetValue = if (dimForLyrics) 1f else 0f,
        animationSpec = tween(220),
        label = "fluidLyricsDim",
    )

    Box(modifier.fillMaxSize().background(Color(0xFF0E0E13))) {
        if (coverURL.isNotBlank()) {
            CodaBlurredCover(
                url = coverURL,
                alpha = 0.72f - 0.18f * lyricsDim,
                blurRadius = 6,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        val s = 1.15f + 0.08f * phase
                        scaleX = s
                        scaleY = s
                        rotationZ = -8f + 16f * phase
                    },
            )
        }

        Canvas(Modifier.fillMaxSize()) {
            val w = size.width
            val h = size.height
            if (w <= 0f || h <= 0f) return@Canvas

            val c0 = Offset(w * (0.28f - 0.16f * phase), h * (0.34f - 0.14f * phase))
            drawCircle(
                brush = Brush.radialGradient(listOf(orb0.copy(alpha = 0.56f), Color.Transparent), center = c0, radius = w * 0.78f),
                center = c0,
                radius = w * 0.78f,
            )

            val c1 = Offset(w * (0.62f + 0.18f * phase), h * (0.58f + 0.14f * phase))
            drawCircle(
                brush = Brush.radialGradient(listOf(orb1.copy(alpha = 0.52f), Color.Transparent), center = c1, radius = w * 0.75f),
                center = c1,
                radius = w * 0.75f,
            )

            val c2 = Offset(w * (0.32f + 0.30f * phase), h * (0.72f - 0.30f * phase))
            drawCircle(
                brush = Brush.radialGradient(listOf(orb2.copy(alpha = 0.36f), Color.Transparent), center = c2, radius = w * 0.60f),
                center = c2,
                radius = w * 0.60f,
            )

            drawRect(
                Brush.verticalGradient(
                    0.0f to Color.Black.copy(alpha = 0.26f + 0.18f * lyricsDim),
                    0.55f to Color.Black.copy(alpha = 0.36f + 0.18f * lyricsDim),
                    1.0f to Color.Black.copy(alpha = 0.58f + 0.14f * lyricsDim),
                ),
            )
        }
    }
}

// ==================== Coda Horizontal 3D Cover Flow Stage (with Floor Mirror Reflection) ====================

@Composable
fun CodaCoverFlowStage(
    tracks: List<MusicTrack>,
    focusIndex: Float,
    onFocusChange: (Float) -> Unit,
    onPlay: (MusicTrack) -> Unit,
    onOpenDetail: (MusicTrack) -> Unit,
    modifier: Modifier = Modifier,
) {
    val count = tracks.size
    if (count == 0) return

    val isDark = CodaTheme.dark
    val reduceMotion = LocalReduceMotion.current
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()

    val animPos = remember { Animatable(focusIndex.coerceIn(0f, (count - 1).toFloat())) }
    var isDragging by remember { mutableStateOf(false) }
    var lastTickIdx by remember { mutableIntStateOf(focusIndex.roundToInt().coerceIn(0, count - 1)) }

    LaunchedEffect(focusIndex, count) {
        if (!isDragging) {
            val target = focusIndex.coerceIn(0f, (count - 1).toFloat())
            if (abs(animPos.value - target) > 0.005f) {
                animPos.animateTo(
                    targetValue = target,
                    animationSpec = if (reduceMotion) tween(160) else spring(dampingRatio = 0.80f, stiffness = 320f),
                )
            }
        }
    }

    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .pointerInput(count, reduceMotion) {
                val velocityTracker = VelocityTracker()
                val sidePx = min(min(size.height * 0.66f, size.width * 0.62f), with(density) { 300.dp.toPx() }).coerceAtLeast(with(density) { 132.dp.toPx() })
                val dragStepPx = max(with(density) { 64.dp.toPx() }, sidePx * 0.44f)
                detectHorizontalDragGestures(
                    onDragStart = {
                        isDragging = true
                        velocityTracker.resetTracking()
                    },
                    onHorizontalDrag = { change, dragAmount ->
                        change.consume()
                        velocityTracker.addPosition(change.uptimeMillis, change.position)
                        val next = (animPos.value - dragAmount / dragStepPx).coerceIn(0f, (count - 1).toFloat())
                        scope.launch { animPos.snapTo(next) }
                        val rounded = next.roundToInt().coerceIn(0, count - 1)
                        if (rounded != lastTickIdx) {
                            lastTickIdx = rounded
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            onFocusChange(rounded.toFloat())
                        }
                    },
                    onDragEnd = {
                        val vx = velocityTracker.calculateVelocity().x
                        val predicted = (animPos.value - (vx * 0.16f) / dragStepPx).roundToInt().coerceIn(0, count - 1).toFloat()
                        isDragging = false
                        lastTickIdx = predicted.toInt()
                        onFocusChange(predicted)
                        scope.launch {
                            animPos.animateTo(
                                targetValue = predicted,
                                animationSpec = if (reduceMotion) tween(160) else spring(dampingRatio = 0.82f, stiffness = 340f),
                            )
                        }
                    },
                    onDragCancel = {
                        val target = animPos.value.roundToInt().coerceIn(0, count - 1).toFloat()
                        isDragging = false
                        onFocusChange(target)
                        scope.launch { animPos.animateTo(target, spring(dampingRatio = 0.82f, stiffness = 340f)) }
                    },
                )
            },
        contentAlignment = Alignment.Center,
    ) {
        val side = minOf(maxHeight * 0.66f, maxWidth * 0.62f, 300.dp).coerceAtLeast(132.dp)
        val sidePx = with(density) { side.toPx() }
        val livePos = animPos.value.coerceIn(0f, (count - 1).toFloat())
        val centeredIdx = livePos.roundToInt().coerceIn(0, count - 1)
        val lo = (centeredIdx - 4).coerceAtLeast(0)
        val hi = (centeredIdx + 5).coerceAtMost(count)
        val cameraDist = 11f * density.density

        for (idx in lo until hi) {
            val dist = idx.toFloat() - livePos
            val absDist = abs(dist)
            val near = dist.coerceIn(-1f, 1f)
            val xOffsetPx = (near * 0.62f + (dist - near) * 0.25f) * sidePx
            val angle = if (reduceMotion) 0f else -near * 56f
            val scale = if (reduceMotion) {
                if (absDist < 0.5f) 1f else 0.85f
            } else {
                (1f - abs(near) * 0.14f - (absDist - 1f).coerceAtLeast(0f) * 0.04f).coerceAtLeast(0.68f)
            }
            val dim = (min(1f, absDist) * 0.16f + (absDist - 1f).coerceAtLeast(0f) * 0.08f).coerceAtMost(0.55f)
            val isCenter = absDist < 0.45f
            val track = tracks[idx]
            val shape = RoundedCornerShape(16.dp)

            Column(
                modifier = Modifier
                    .zIndex(100f - absDist * 10f)
                    .graphicsLayer {
                        translationX = xOffsetPx
                        translationY = sidePx * 0.08f
                        rotationY = angle
                        scaleX = scale
                        scaleY = scale
                        cameraDistance = cameraDist
                    }
                    .clickable {
                        if (isCenter) {
                            onOpenDetail(track)
                        } else {
                            lastTickIdx = idx
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            onFocusChange(idx.toFloat())
                        }
                    },
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                // Main Sleeve
                Box(
                    Modifier
                        .size(side)
                        .shadow(
                            elevation = if (isCenter) 18.dp else 8.dp,
                            shape = shape,
                            ambientColor = Color.Black.copy(alpha = if (isDark) 0.52f else 0.24f),
                            spotColor = Color.Black.copy(alpha = if (isDark) 0.52f else 0.24f),
                        )
                        .clip(shape),
                ) {
                    YMCoverImage(url = track.coverURL, modifier = Modifier.fillMaxSize(), corner = 16.dp)
                    if (dim > 0.01f) {
                        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = dim)))
                    }
                    Box(
                        Modifier
                            .fillMaxSize()
                            .border(0.75.dp, Color.White.copy(alpha = if (isCenter) 0.24f else 0.08f), shape),
                    )
                    if (isCenter) {
                        Row(
                            modifier = Modifier
                                .align(Alignment.TopStart)
                                .padding(10.dp)
                                .clip(CircleShape)
                                .background(Color.Black.copy(alpha = 0.44f))
                                .padding(horizontal = 8.dp, vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Icon(CodaTheme.sourceIcon(track.source), null, tint = Color.White, modifier = Modifier.size(11.dp))
                            Text(track.sourceDisplayLabel, fontSize = 10.5.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1)
                        }

                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .padding(10.dp)
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(Color.Black.copy(alpha = 0.58f))
                                .clickable { onPlay(track) },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Rounded.PlayArrow, "播放", tint = Color.White, modifier = Modifier.size(20.dp).offset(x = 1.dp))
                        }
                    }
                }

                // Soft Floor Mirror Reflection (Coda Cover Flow signature)
                Box(
                    Modifier
                        .width(side)
                        .height(side * 0.30f)
                        .clip(RoundedCornerShape(topStart = 14.dp, topEnd = 14.dp))
                        .alpha(if (isDark) 0.24f else 0.18f)
                        .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                        .drawWithContent {
                            drawContent()
                            drawRect(
                                brush = Brush.verticalGradient(listOf(Color.Black, Color.Transparent)),
                                blendMode = BlendMode.DstIn,
                            )
                        },
                ) {
                    YMCoverImage(
                        url = track.coverURL,
                        corner = 14.dp,
                        modifier = Modifier
                            .size(side)
                            .graphicsLayer { scaleY = -1f },
                    )
                }
            }
        }
    }
}

// ==================== Coda System Media Volume Capsule Bar (Real Android AudioManager Sync) ====================

@Composable
fun CodaSystemVolumeBar(modifier: Modifier = Modifier) {
    val ctx = LocalContext.current
    val am = remember(ctx) { ctx.getSystemService(Context.AUDIO_SERVICE) as? AudioManager }
    val maxVol = remember(am) { (am?.getStreamMaxVolume(AudioManager.STREAM_MUSIC) ?: 15).coerceAtLeast(1) }

    fun readVolume(): Float {
        val cur = am?.getStreamVolume(AudioManager.STREAM_MUSIC) ?: 0
        return (cur.toFloat() / maxVol.toFloat()).coerceIn(0f, 1f)
    }

    var volume by remember { mutableFloatStateOf(readVolume()) }
    var dragging by remember { mutableStateOf(false) }
    var barWidthPx by remember { mutableIntStateOf(1) }

    DisposableEffect(ctx) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (!dragging) volume = readVolume()
            }
        }
        val filter = IntentFilter("android.media.VOLUME_CHANGED_ACTION")
        runCatching {
            if (Build.VERSION.SDK_INT >= 33) {
                ctx.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                ctx.registerReceiver(receiver, filter)
            }
        }
        onDispose {
            runCatching { ctx.unregisterReceiver(receiver) }
        }
    }

    fun applyVolume(frac: Float) {
        val clamped = frac.coerceIn(0f, 1f)
        volume = clamped
        val target = (clamped * maxVol).roundToInt().coerceIn(0, maxVol)
        runCatching { am?.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0) }
    }

    val railHeight by animateFloatAsState(targetValue = if (dragging) 9f else 6f, animationSpec = tween(140), label = "volH")

    Row(
        modifier = modifier.fillMaxWidth().height(24.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(
            imageVector = if (volume <= 0.01f) Icons.AutoMirrored.Rounded.VolumeMute else Icons.AutoMirrored.Rounded.VolumeDown,
            contentDescription = "减小音量",
            tint = Color.White.copy(alpha = 0.62f),
            modifier = Modifier
                .size(16.dp)
                .clickable { applyVolume((volume - 1f / maxVol).coerceAtLeast(0f)) },
        )
        Box(
            modifier = Modifier
                .weight(1f)
                .height(22.dp)
                .onSizeChanged { if (it.width > 0) barWidthPx = it.width }
                .pointerInput(maxVol) {
                    detectTapGestures { offset ->
                        applyVolume(offset.x / barWidthPx.toFloat())
                    }
                }
                .pointerInput(maxVol) {
                    detectHorizontalDragGestures(
                        onDragStart = { offset ->
                            dragging = true
                            applyVolume(offset.x / barWidthPx.toFloat())
                        },
                        onHorizontalDrag = { change, _ ->
                            change.consume()
                            applyVolume(change.position.x / barWidthPx.toFloat())
                        },
                        onDragEnd = { dragging = false },
                        onDragCancel = { dragging = false },
                    )
                },
            contentAlignment = Alignment.CenterStart,
        ) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(railHeight.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.22f)),
            ) {
                Box(
                    Modifier
                        .fillMaxWidth(volume.coerceIn(0f, 1f))
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = if (dragging) 1f else 0.88f)),
                )
            }
        }
        Icon(
            imageVector = Icons.AutoMirrored.Rounded.VolumeUp,
            contentDescription = "增大音量",
            tint = Color.White.copy(alpha = 0.62f),
            modifier = Modifier
                .size(16.dp)
                .clickable { applyVolume((volume + 1f / maxVol).coerceAtMost(1f)) },
        )
    }
}
