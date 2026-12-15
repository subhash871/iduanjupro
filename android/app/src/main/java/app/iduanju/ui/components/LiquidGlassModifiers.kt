package app.iduanju.ui.components

import android.graphics.Canvas as AndroidCanvas
import android.graphics.Color as AndroidColor
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.RenderEffect
import android.graphics.RenderNode
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.os.Build
import androidx.annotation.ColorInt
import androidx.annotation.RequiresApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CornerBasedShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import app.iduanju.ui.theme.IdjThemeColors
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Selection mark renderer: blurs the underlying glass within the selection's bounds
 * and applies an optical day/night color matrix through an eased rounded-rect mask.
 */
@RequiresApi(Build.VERSION_CODES.TIRAMISU)
internal class GlassSelection(private val density: Float, private val night: Boolean) {
    private var node = RenderNode("idj-glass-selection")
    private val mask: RuntimeShader? = runCatching { RuntimeShader(MASK) }
        .onFailure { GlassRenderSafety.tripAgsl("GlassSelection.init", it) }
        .getOrNull()
    private val toned: RenderEffect? = runCatching {
        val radius = GlassOptics.blurRadius(GlassOptics.MARK_SIGMA_DP * density).coerceAtLeast(0.5f)
        RenderEffect.createColorFilterEffect(
            ColorMatrixColorFilter(if (night) NIGHT else DAY),
            RenderEffect.createBlurEffect(radius, radius, Shader.TileMode.CLAMP),
        )
    }.onFailure { GlassRenderSafety.tripAgsl("GlassSelection.toned", it) }.getOrNull()
    private val placedBounds = RectF()
    private var placedRadius = Float.NaN
    private var placedLeft = 0
    private var placedTop = 0
    private var placedGlass: RenderNode? = null

    fun draw(canvas: AndroidCanvas, mark: GlassMark, glass: RenderNode, left: Int, top: Int) {
        if (mark.alpha <= 0f || mark.bounds.isEmpty || !GlassRenderSafety.canUseAgsl || !glass.hasDisplayList()) return
        val maskShader = mask ?: return
        val tonedEffect = toned ?: return
        try {
            val x = floor(mark.bounds.left).toInt()
            val y = floor(mark.bounds.top).toInt()
            val glassSwapped = placedGlass != null && glass !== placedGlass
            if (glassSwapped) node = RenderNode("idj-glass-selection")
            node.alpha = mark.alpha.coerceIn(0f, 1f)
            val geometryChanged = glassSwapped || mark.bounds != placedBounds || mark.radius != placedRadius ||
                left != placedLeft || top != placedTop || glass !== placedGlass || !node.hasDisplayList()
            if (geometryChanged) {
                val l = mark.bounds.left - x
                val t = mark.bounds.top - y
                val r = mark.bounds.right - x
                val b = mark.bounds.bottom - y
                val hx = (r - l) * 0.5f
                val hy = (b - t) * 0.5f
                val rad = mark.radius
                val rClamped = max(rad, 0.001f)
                val nodeW = (ceil(mark.bounds.right).toInt() - x).coerceAtLeast(1)
                val nodeH = (ceil(mark.bounds.bottom).toInt() - y).coerceAtLeast(1)
                node.setPosition(0, 0, nodeW, nodeH)
                maskShader.setFloatUniform("center", (l + r) * 0.5f, (t + b) * 0.5f)
                maskShader.setFloatUniform("inner", hx - rad, hy - rad)
                maskShader.setFloatUniform("rad", rad, 1f / rClamped, -0.43f * rClamped)
                maskShader.setFloatUniform(
                    "room",
                    ((hx - rad) / (0.45f * rClamped)).coerceIn(0f, 1f),
                    ((hy - rad) / (0.45f * rClamped)).coerceIn(0f, 1f),
                )
                node.setRenderEffect(RenderEffect.createChainEffect(RenderEffect.createRuntimeShaderEffect(maskShader, "content"), tonedEffect))
                val recording = node.beginRecording()
                try {
                    recording.translate((left - x).toFloat(), (top - y).toFloat())
                    recording.drawRenderNode(glass)
                } finally {
                    node.endRecording()
                }
                placedBounds.set(mark.bounds)
                placedRadius = mark.radius
                placedLeft = left
                placedTop = top
                placedGlass = glass
            }
            canvas.save()
            try {
                canvas.translate(x.toFloat(), y.toFloat())
                canvas.drawRenderNode(node)
            } finally {
                canvas.restore()
            }
        } catch (t: Throwable) {
            GlassRenderSafety.tripAgsl("GlassSelection.draw", t)
        }
    }

    private companion object {
        val DAY = ColorMatrix(
            floatArrayOf(
                1.1851f, -0.0502f, -0.0050f, 0f, -0.2f * 255f,
                -0.0149f, 1.1499f, -0.0051f, 0f, -0.2f * 255f,
                -0.0149f, -0.0500f, 1.1949f, 0f, -0.2f * 255f,
                0f, 0f, 0f, 1f, 0f,
            )
        )
        val NIGHT = ColorMatrix(
            floatArrayOf(
                1.1298f, -0.2361f, -0.0237f, 0f, -0.07f * 255f,
                -0.0701f, 0.9640f, -0.0238f, 0f, -0.07f * 255f,
                -0.0702f, -0.2360f, 1.1762f, 0f, -0.07f * 255f,
                0f, 0f, 0f, 1f, 0f,
            )
        )
        val MASK = """
            uniform shader content;
            uniform float2 center;
            uniform float2 inner;
            uniform float3 rad;
            uniform float2 room;

            float ease(float along) {
                float turn = cos(clamp((along - 0.1) * 0.94339623, -0.5, 0.5) * 3.14159265);
                return 0.017 * turn * turn;
            }

            half4 main(float2 p) {
                float2 q = abs(p - center) - inner;
                float d = length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - rad.x;
                if (d >= 0.5) return half4(0.0);
                if (d <= -0.5 - 0.02 * rad.x) return content.eval(p);
                float e = 0.0;
                if ((room.x > 0.0 || room.y > 0.0) && (q.x > rad.z || q.y > rad.z)) {
                    float ex = 0.0;
                    if (room.x > 0.0 && q.y > 0.0 && q.x > rad.z) {
                        float alongX = q.x > 0.0 ? atan(q.x, q.y) : q.x * rad.y;
                        if (alongX < 0.63) ex = room.x * ease(alongX);
                    }
                    float ey = 0.0;
                    if (room.y > 0.0 && q.x > 0.0 && q.y > rad.z) {
                        float alongY = q.y > 0.0 ? atan(q.y, q.x) : q.y * rad.y;
                        if (alongY < 0.63) ey = room.y * ease(alongY);
                    }
                    e = rad.x * (ex + ey);
                }
                return content.eval(p) * half(clamp(0.5 - d - e, 0.0, 1.0));
            }
        """.trimIndent()
    }
}

/**
 * Clear refractive selection lens shader for active tab/segment pills.
 * Bends what lies under its rim with subtle dispersion and specular edge lighting.
 */
@RequiresApi(Build.VERSION_CODES.TIRAMISU)
internal class GlassLens(
    private val density: Float,
    private var dark: Boolean,
) {
    private val shader: RuntimeShader? = runCatching { RuntimeShader(LENS_SHADER) }
        .onFailure { GlassRenderSafety.tripAgsl("GlassLens.init", it) }
        .getOrNull()
    private var strength = 1f
    @ColorInt private var tintColor = AndroidColor.TRANSPARENT
    private var aL = 0f; private var aT = 0f; private var aR = 0f; private var aB = 0f; private var aRad = 0f
    private var band = 1f
    private var depth = 0f
    private var highlight = 1f
    private val lineWidth = 0.7f * density

    fun setDark(isDark: Boolean) {
        dark = isDark
    }

    fun setTint(@ColorInt color: Int) {
        tintColor = color
    }

    fun setStrength(share: Float) {
        strength = share.coerceIn(0f, 1f)
    }

    fun setShape(shape: GlassShape, originX: Int, originY: Int) {
        aL = (shape.bounds.left - originX).toFloat()
        aT = (shape.bounds.top - originY).toFloat()
        aR = (shape.bounds.right - originX).toFloat()
        aB = (shape.bounds.bottom - originY).toFloat()
        aRad = shape.radius
        val thickness = shape.bounds.height().toFloat().coerceAtLeast(1f)
        band = max(min(thickness * 0.24f, 13f * density), 0.0001f)
        depth = min(thickness * 0.26f, 15f * density)
        highlight = min(thickness * 0.22f, 3.6f * density)
    }

    fun effect(): RenderEffect? {
        if (!GlassRenderSafety.canUseAgsl) return null
        val s = shader ?: return null
        return try {
            val aHx = (aR - aL) * 0.5f
            val aHy = (aB - aT) * 0.5f
            s.setFloatUniform("centerA", (aL + aR) * 0.5f, (aT + aB) * 0.5f)
            s.setFloatUniform("innerA", aHx - aRad, aHy - aRad)
            s.setFloatUniform("radiusA", aRad)
            s.setFloatUniform("invBand", 1f / band)
            s.setFloatUniform("depth", depth * strength)
            s.setFloatUniform("dispersion", 0.075f)
            s.setFloatUniform("cyan", 0.14f * strength)
            s.setColorUniform("tint", tintColor)
            val rimAlpha = (if (dark) 0.34f else 0.72f) * strength
            s.setFloatUniform("rim", 1f, 1f, 1f, rimAlpha)
            val lineVal = if (dark) 1f else 0f
            val lineAlpha = (if (dark) 0.14f else 0.10f) * strength
            s.setFloatUniform("line", lineVal, lineVal, lineVal, lineAlpha)
            s.setFloatUniform("lineWidth", lineWidth)
            s.setFloatUniform("invHighlightPos", 1f / max(highlight * 0.75f, 0.0001f))
            s.setFloatUniform("invHighlightNeg", 1f / max(highlight, 0.0001f))
            s.setFloatUniform("shadow", 0.024f * strength)
            s.setFloatUniform("shadowReach", 20f * density)
            s.setFloatUniform("shadowDrop", 6f * density)
            RenderEffect.createRuntimeShaderEffect(s, "content")
        } catch (t: Throwable) {
            GlassRenderSafety.tripAgsl("GlassLens.effect", t)
            null
        }
    }

    private companion object {
        const val LENS_SHADER = """
            uniform shader content;
            uniform float2 centerA;
            uniform float2 innerA;
            uniform float radiusA;
            uniform float invBand;
            uniform float depth;
            uniform float dispersion;
            uniform float cyan;
            layout(color) uniform half4 tint;
            uniform float4 rim;
            uniform float4 line;
            uniform float lineWidth;
            uniform float invHighlightPos;
            uniform float invHighlightNeg;
            uniform float shadow;
            uniform float shadowReach;
            uniform float shadowDrop;

            float roundedFast(float2 p, float2 center, float2 inner, float radius) {
                float2 q = abs(p - center) - inner;
                return length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
            }

            float2 roundedGradQ(float2 rel, float2 q) {
                float2 s = float2(rel.x < 0.0 ? -1.0 : 1.0, rel.y < 0.0 ? -1.0 : 1.0);
                if (q.x > 0.0 && q.y > 0.0) {
                    float len = length(q);
                    return len > 0.0001 ? s * (q / len) : float2(0.0, -1.0);
                }
                float diff = q.x - q.y;
                return diff > 0.0 ? float2(s.x, 0.0) : float2(0.0, s.y);
            }

            half4 main(float2 p) {
                float2 relA = p - centerA;
                float2 qA = abs(relA) - innerA;
                float d = length(max(qA, float2(0.0))) + min(max(qA.x, qA.y), 0.0) - radiusA;
                if (d >= 0.5) {
                    if (shadow <= 0.0) return half4(0.0);
                    float ds = roundedFast(p - float2(0.0, shadowDrop), centerA, innerA, radiusA);
                    if (ds >= shadowReach) return half4(0.0);
                    float a = shadow * (1.0 - smoothstep(0.0, shadowReach, max(ds, 0.0)));
                    return half4(0.0, 0.0, 0.0, half(a));
                }

                float cover = clamp(0.5 - d, 0.0, 1.0);
                float inner = max(-d, 0.0);
                float t = clamp(1.0 - inner * invBand, 0.0, 1.0);
                float2 outward = roundedGradQ(relA, qA);
                float shift = depth * t * t;
                float2 way = outward * shift;

                float3 color = float3(
                    content.eval(p - way * (1.0 + dispersion)).r,
                    content.eval(p - way).g,
                    content.eval(p - way * (1.0 - dispersion)).b
                );
                color.g = clamp(color.g + cyan * 0.18 * t, 0.0, 1.0);
                color.b = clamp(color.b + cyan * 0.30 * t, 0.0, 1.0);
                color = mix(color, float3(tint.rgb), float(tint.a));

                float up = abs(outward.y);
                float side = abs(outward.x);
                float lineEnd = lineWidth * 1.4;
                float crescent = lineWidth * (0.4 + 0.5 * up * up);
                float past = max(inner - lineEnd, 0.0);
                float thin = (1.0 - smoothstep(0.0, crescent, past)) * smoothstep(0.05, 0.4, up);
                float tail = 0.8 * exp(-past * (outward.y > 0.0 ? invHighlightPos : invHighlightNeg)) * smoothstep(0.45, 0.95, up);
                float lit = max(thin, tail);
                color = mix(color, rim.rgb, clamp(rim.a * lit, 0.0, 1.0));
                color = mix(color, line.rgb, line.a * (0.33 + 0.67 * smoothstep(0.5, 0.95, side))
                    * (1.0 - smoothstep(lineWidth * 0.7, lineEnd, inner)));

                return half4(half3(color * cover), half(cover));
            }
        """
    }
}

/** Per-consumer API 33+ rendering state held across frames to avoid allocations. */
@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private class LiquidGlassSurfaceRenderer(density: Float, dark: Boolean, shadow: Boolean) {
    private val layers = GlassLayers(density)
    private val sheet = GlassSheet(density, dark, shadow)
    private val outNode = RenderNode("idj-liquid-glass-surface")
    private val shapeBounds = Rect()
    private val srcRect = Rect()

    private var cachedW = -1
    private var cachedH = -1
    private var cachedRadius = Float.NaN
    private var cachedDark = !dark
    private var cachedShadow = !shadow
    private var cachedTint = 0
    private var hasEffect = false

    fun draw(
        canvas: AndroidCanvas,
        sourceNode: RenderNode,
        relLeft: Float,
        relTop: Float,
        widthPx: Float,
        heightPx: Float,
        cornerRadiusPx: Float,
        density: Float,
        dark: Boolean,
        shadow: Boolean,
        @ColorInt tintColor: Int,
        @ColorInt pageBgArgb: Int,
    ): Boolean {
        if (!GlassRenderSafety.canUseAgsl || !sourceNode.hasDisplayList()) return false
        if (!relLeft.isFinite() || !relTop.isFinite() || !widthPx.isFinite() || !heightPx.isFinite() || widthPx < 1f || heightPx < 1f) {
            return false
        }
        return try {
            val w = ceil(widthPx).toInt().coerceAtLeast(1)
            val h = ceil(heightPx).toInt().coerceAtLeast(1)
            val sideDp = min(widthPx, heightPx) / density
            val panel = GlassOptics.panel(sideDp)
            val padPx = ceil(GlassOptics.pad(sideDp) * density).toInt()
            val clampedRadius = cornerRadiusPx.coerceIn(0f, min(w, h) * 0.5f)

            val boundsLeft = floor(relLeft).toInt()
            val boundsTop = floor(relTop).toInt()
            shapeBounds.set(boundsLeft, boundsTop, boundsLeft + w, boundsTop + h)
            srcRect.set(shapeBounds)
            srcRect.inset(-padPx, -padPx)
            val srcW = srcRect.width().coerceAtLeast(1)
            val srcH = srcRect.height().coerceAtLeast(1)

            val effectDirty = !hasEffect || w != cachedW || h != cachedH ||
                clampedRadius != cachedRadius || dark != cachedDark ||
                shadow != cachedShadow || tintColor != cachedTint
            if (effectDirty) {
                layers.layout(srcW, srcH, panel, sideDp)
                sheet.setNight(dark)
                sheet.setShadow(shadow)
                sheet.setTint(tintColor)
                sheet.setShapes(GlassShape(shapeBounds, clampedRadius), null, srcRect.left, srcRect.top, 0f)
                sheet.setLayers(srcW, srcH, layers)
                val fx = sheet.effect() ?: return false
                outNode.setPosition(0, 0, layers.nodeWidth, layers.nodeHeight)
                outNode.setRenderEffect(fx)
                cachedW = w; cachedH = h; cachedRadius = clampedRadius
                cachedDark = dark; cachedShadow = shadow; cachedTint = tintColor
                hasEffect = true
            }

            // Record child blur cells before opening outNode.beginRecording() so recordings are never nested.
            layers.prepare(reRecordHalf = true) { halfCanvas ->
                // Fill the full aligned padded region with opaque page bg so boundary padding never leaks dark alpha.
                halfCanvas.drawColor(pageBgArgb)
                halfCanvas.translate(-srcRect.left.toFloat(), -srcRect.top.toFloat())
                halfCanvas.drawRenderNode(sourceNode)
            }
            val rec = outNode.beginRecording(layers.nodeWidth, layers.nodeHeight)
            try {
                layers.drawTo(rec)
            } finally {
                outNode.endRecording()
            }

            val dx = srcRect.left - relLeft
            val dy = srcRect.top - relTop
            canvas.save()
            try {
                canvas.translate(dx, dy)
                canvas.clipRect(0, 0, srcW, srcH)
                canvas.drawRenderNode(outNode)
            } finally {
                canvas.restore()
            }
            true
        } catch (t: Throwable) {
            hasEffect = false
            GlassRenderSafety.tripAgsl("LiquidGlassSurfaceRenderer.draw", t)
            false
        }
    }
    fun dispose() {
        layers.dispose()
        outNode.discardDisplayList()
    }
}

/** Per-consumer API 31+ hardware frosted blur renderer for FROSTED style and API 31-32 LIQUID fallback. */
@RequiresApi(Build.VERSION_CODES.S)
private class FrostedBlurRenderer(density: Float) {
    private val blurNode = RenderNode("idj-frosted-blur")
    private val blurRadiusPx = (18f * density).coerceAtLeast(1f)
    private var cachedW = -1
    private var cachedH = -1

    fun draw(
        canvas: AndroidCanvas,
        sourceNode: RenderNode,
        relLeft: Float,
        relTop: Float,
        widthPx: Float,
        heightPx: Float,
        @ColorInt pageBgArgb: Int,
    ): Boolean {
        if (!GlassRenderSafety.canUseBackdropBlur || !sourceNode.hasDisplayList()) return false
        if (!relLeft.isFinite() || !relTop.isFinite() || !widthPx.isFinite() || !heightPx.isFinite() || widthPx < 1f || heightPx < 1f) {
            return false
        }
        return try {
            val w = ceil(widthPx).toInt().coerceAtLeast(1)
            val h = ceil(heightPx).toInt().coerceAtLeast(1)
            val pad = ceil(blurRadiusPx * 1.5f).toInt()
            val srcW = w + pad * 2
            val srcH = h + pad * 2
            if (srcW != cachedW || srcH != cachedH) {
                blurNode.setPosition(0, 0, srcW, srcH)
                blurNode.setRenderEffect(
                    RenderEffect.createBlurEffect(blurRadiusPx, blurRadiusPx, Shader.TileMode.CLAMP)
                )
                cachedW = srcW
                cachedH = srcH
            }
            val rec = blurNode.beginRecording(srcW, srcH)
            try {
                rec.drawColor(pageBgArgb)
                rec.translate(-(relLeft - pad), -(relTop - pad))
                rec.drawRenderNode(sourceNode)
            } finally {
                blurNode.endRecording()
            }
            canvas.save()
            try {
                canvas.translate(-pad.toFloat(), -pad.toFloat())
                canvas.drawRenderNode(blurNode)
            } finally {
                canvas.restore()
            }
            true
        } catch (t: Throwable) {
            cachedW = -1; cachedH = -1
            GlassRenderSafety.tripHardwareBlur("FrostedBlurRenderer.draw", t)
            false
        }
    }

    fun dispose() {
        blurNode.discardDisplayList()
    }
}

/** Per-consumer API 33+ clear selection lens renderer. */
@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private class GlassLensRenderer(density: Float, dark: Boolean) {
    private val lens = GlassLens(density, dark)
    private val outNode = RenderNode("idj-glass-lens")
    private val shapeBounds = Rect()
    private val srcRect = Rect()

    private var cachedW = -1
    private var cachedH = -1
    private var cachedRadius = Float.NaN
    private var cachedDark = !dark
    private var cachedStrength = Float.NaN
    private var cachedTint = 0
    private var hasEffect = false

    fun draw(
        canvas: AndroidCanvas,
        sourceNode: RenderNode,
        relLeft: Float,
        relTop: Float,
        widthPx: Float,
        heightPx: Float,
        cornerRadiusPx: Float,
        density: Float,
        dark: Boolean,
        strength: Float,
        @ColorInt tintColor: Int,
        @ColorInt pageBgArgb: Int,
    ): Boolean {
        if (!GlassRenderSafety.canUseAgsl || !sourceNode.hasDisplayList()) return false
        if (!relLeft.isFinite() || !relTop.isFinite() || !widthPx.isFinite() || !heightPx.isFinite() || widthPx < 1f || heightPx < 1f) {
            return false
        }
        return try {
            val w = ceil(widthPx).toInt().coerceAtLeast(1)
            val h = ceil(heightPx).toInt().coerceAtLeast(1)
            val padPx = ceil(20f * density).toInt()
            val clampedRadius = cornerRadiusPx.coerceIn(0f, min(w, h) * 0.5f)
            val boundsLeft = floor(relLeft).toInt()
            val boundsTop = floor(relTop).toInt()
            shapeBounds.set(boundsLeft, boundsTop, boundsLeft + w, boundsTop + h)
            srcRect.set(shapeBounds)
            srcRect.inset(-padPx, -padPx)
            val srcW = srcRect.width().coerceAtLeast(1)
            val srcH = srcRect.height().coerceAtLeast(1)

            val effectDirty = !hasEffect || w != cachedW || h != cachedH ||
                clampedRadius != cachedRadius || dark != cachedDark ||
                strength != cachedStrength || tintColor != cachedTint
            if (effectDirty) {
                lens.setDark(dark)
                lens.setStrength(strength)
                lens.setTint(tintColor)
                lens.setShape(GlassShape(shapeBounds, clampedRadius), srcRect.left, srcRect.top)
                val fx = lens.effect() ?: return false
                outNode.setPosition(0, 0, srcW, srcH)
                outNode.setRenderEffect(fx)
                cachedW = w; cachedH = h; cachedRadius = clampedRadius
                cachedDark = dark; cachedStrength = strength; cachedTint = tintColor
                hasEffect = true
            }

            val rec = outNode.beginRecording(srcW, srcH)
            try {
                rec.drawColor(pageBgArgb)
                rec.translate(-srcRect.left.toFloat(), -srcRect.top.toFloat())
                rec.drawRenderNode(sourceNode)
            } finally {
                outNode.endRecording()
            }

            val dx = srcRect.left - relLeft
            val dy = srcRect.top - relTop
            canvas.save()
            try {
                canvas.translate(dx, dy)
                canvas.drawRenderNode(outNode)
            } finally {
                canvas.restore()
            }
            true
        } catch (t: Throwable) {
            hasEffect = false
            GlassRenderSafety.tripAgsl("GlassLensRenderer.draw", t)
            false
        }
    }

    fun dispose() {
        outNode.discardDisplayList()
    }
}

// ---------------------------------------------------------------------------
// Public Compose Modifiers
// ---------------------------------------------------------------------------

/**
 * Renders an AGSL Liquid Glass surface sampling [backdrop] on API 33+ when
 * [GlassStylePref.style] == [GlassStyle.LIQUID]. Automatically falls back to a clean
 * translucent or frosted surface on API <= 32, when [backdrop] is null, or in frosted mode.
 */
fun Modifier.liquidGlass(
    backdrop: GlassBackdropState?,
    shape: CornerBasedShape = RoundedCornerShape(percent = 50),
    dark: Boolean? = null,
    tint: Color = Color.Transparent,
    activeOverlay: Color = Color.Transparent,
    shadow: Boolean = true,
    shadowRadius: Dp = 18.dp,
    strength: Float? = null,
    veil: Float = 0f,
    fallbackBase: Color = Color.Unspecified,
    fallbackAlpha: Float = 0.90f,
): Modifier = composed {
    val c = IdjThemeColors
    val isDark = dark ?: c.dark
    val effectiveStrength = (strength ?: GlassStylePref.strength).coerceIn(0f, 1f)
    val isLiquid = GlassStylePref.style == GlassStyle.LIQUID
    val density = LocalDensity.current.density
    val baseColor = when {
        fallbackBase != Color.Unspecified -> fallbackBase
        isDark == c.dark -> c.surface
        else -> Color(0xFF15171C)
    }

    val useAgsl = isLiquid && backdrop != null && GlassRenderSafety.canUseAgsl

    if (useAgsl && backdrop != null) {
        val renderer = remember(density) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                LiquidGlassSurfaceRenderer(density, isDark, shadow)
            } else {
                null
            }
        }
        DisposableEffect(backdrop, renderer) {
            backdrop.attachConsumer()
            onDispose {
                backdrop.detachConsumer()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    renderer?.dispose()
                }
            }
        }
        val posHolder = remember { floatArrayOf(0f, 0f) }
        var posTick by remember { mutableIntStateOf(0) }
        val clipPath = remember { android.graphics.Path() }
        val clipRect = remember { RectF() }

        // Blend optional tint + strength veil so labels over imagery remain legible.
        val veilTintAlpha = ((if (isDark) 0.44f else 0.40f) * (1f - effectiveStrength)).coerceAtLeast(veil * 0.72f)
        val veilTint = (if (isDark) Color.Black else Color.White).copy(alpha = veilTintAlpha.coerceIn(0f, 0.82f))
        val combinedTint = compositeOverlay(veilTint, compositeOverlay(tint, activeOverlay))

        // Clean fallback colors if backdrop has not recorded its first frame yet.
        val fallbackFill = baseColor.copy(alpha = (if (isDark) 0.62f else 0.74f).coerceAtLeast(veil))
        val rimBrush = Brush.verticalGradient(
            listOf(
                Color.White.copy(alpha = if (isDark) 0.14f else 0.46f),
                Color.White.copy(alpha = if (isDark) 0.03f else 0.12f),
            )
        )

        this
            .onGloballyPositioned { coords ->
                if (coords.isAttached) {
                    val p = coords.positionInWindow()
                    if (posHolder[0] != p.x || posHolder[1] != p.y) {
                        posHolder[0] = p.x
                        posHolder[1] = p.y
                        posTick = (posTick + 1) and 0x3FFFFFFF
                    }
                }
            }
            .drawWithContent {
                @Suppress("UNUSED_VARIABLE")
                val tick = backdrop.drawTick + posTick
                val holder = backdrop.sourceHolder as? BackdropSourceHolder
                val nativeCanvas = drawContext.canvas.nativeCanvas
                val cornerPx = shape.topStart.toPx(size, this)
                val drawnAgsl = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    GlassRenderSafety.canUseAgsl &&
                    renderer != null &&
                    holder != null &&
                    backdrop.isReady &&
                    !backdrop.isRecording &&
                    nativeCanvas.isHardwareAccelerated &&
                    size.width >= 1f && size.height >= 1f
                ) {
                    val relLeft = posHolder[0] - backdrop.sourceOriginInWindow.x
                    val relTop = posHolder[1] - backdrop.sourceOriginInWindow.y
                    val pageBgArgb = if (AndroidColor.alpha(backdrop.lastBackgroundArgb) == 255) {
                        backdrop.lastBackgroundArgb
                    } else {
                        c.bg.toArgb() or (0xFF shl 24)
                    }
                    renderer.draw(
                        canvas = nativeCanvas,
                        sourceNode = holder.node,
                        relLeft = relLeft,
                        relTop = relTop,
                        widthPx = size.width,
                        heightPx = size.height,
                        cornerRadiusPx = cornerPx,
                        density = density,
                        dark = isDark,
                        shadow = shadow,
                        tintColor = combinedTint.toArgb(),
                        pageBgArgb = pageBgArgb,
                    )
                } else {
                    false
                }
                if (drawnAgsl) {
                    clipPath.rewind()
                    clipRect.set(0f, 0f, size.width, size.height)
                    clipPath.addRoundRect(clipRect, cornerPx, cornerPx, android.graphics.Path.Direction.CW)
                    nativeCanvas.save()
                    try {
                        nativeCanvas.clipPath(clipPath)
                        drawContent()
                    } finally {
                        nativeCanvas.restore()
                    }
                } else {
                    drawRoundRect(
                        color = fallbackFill,
                        cornerRadius = androidx.compose.ui.geometry.CornerRadius(cornerPx, cornerPx),
                    )
                    if (activeOverlay.alpha > 0f) {
                        drawRoundRect(
                            color = activeOverlay,
                            cornerRadius = androidx.compose.ui.geometry.CornerRadius(cornerPx, cornerPx),
                        )
                    }
                    drawContent()
                }
            }
            .then(if (!backdrop.isReady) Modifier.border(0.6.dp, rimBrush, shape) else Modifier)
    } else {
        // API 31+ hardware frosted blur when backdrop is available (covers FROSTED on API 31+ and LIQUID on API 31-32);
        // translucent fallback when backdrop is null or API < 31.
        val useHardwareFrost = backdrop != null && GlassRenderSafety.canUseBackdropBlur
        val frostRenderer = if (useHardwareFrost) {
            remember(density) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) FrostedBlurRenderer(density) else null
            }
        } else {
            null
        }
        if (useHardwareFrost && backdrop != null) {
            DisposableEffect(backdrop, frostRenderer) {
                backdrop.attachConsumer()
                onDispose {
                    backdrop.detachConsumer()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        frostRenderer?.dispose()
                    }
                }
            }
        }
        val frostPos = remember { floatArrayOf(0f, 0f) }
        var frostPosTick by remember { mutableIntStateOf(0) }
        val shadowColor = Color.Black.copy(alpha = if (isDark) 0.22f else 0.10f)
        val frostBlurTint = if (isDark) Color(0xFF1C1E24).copy(alpha = 0.62f) else Color.White.copy(alpha = 0.68f)
        val frostOpaqueFallback = if (isDark) Color(0xFF1C1E24).copy(alpha = 0.90f) else Color.White.copy(alpha = 0.94f)
        val frostBorder = if (isDark) Color.White.copy(alpha = 0.10f) else Color.Black.copy(alpha = 0.07f)
        val rimTop = Color.White.copy(alpha = if (isDark) 0.12f else 0.45f)
        val rimBottom = Color.White.copy(alpha = if (isDark) 0.03f else 0.12f)
        val sheer = if (isDark) (0.76f + (0.42f - 0.76f) * effectiveStrength) else (0.84f + (0.56f - 0.84f) * effectiveStrength)
        val liquidAlpha = (sheer * fallbackAlpha / 0.90f).coerceIn(maxOf(0.28f, veil.coerceAtMost(0.90f)), 0.90f)

        this
            .then(
                if (useHardwareFrost) {
                    Modifier.onGloballyPositioned { coords ->
                        if (coords.isAttached) {
                            val p = coords.positionInWindow()
                            if (frostPos[0] != p.x || frostPos[1] != p.y) {
                                frostPos[0] = p.x
                                frostPos[1] = p.y
                                frostPosTick = (frostPosTick + 1) and 0x3FFFFFFF
                            }
                        }
                    }
                } else {
                    Modifier
                }
            )
            .then(
                if (shadow && shadowRadius > 0.dp) {
                    Modifier.shadow(
                        if (!isLiquid) shadowRadius else shadowRadius * 0.5f,
                        shape,
                        ambientColor = shadowColor,
                        spotColor = shadowColor,
                    )
                } else {
                    Modifier
                }
            )
            .clip(shape)
            .then(
                if (useHardwareFrost && backdrop != null && frostRenderer != null) {
                    Modifier.drawWithContent {
                        @Suppress("UNUSED_VARIABLE")
                        val tick = backdrop.drawTick + frostPosTick
                        val holder = backdrop.sourceHolder as? BackdropSourceHolder
                        val nativeCanvas = drawContext.canvas.nativeCanvas
                        var drewBlur = false
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                            GlassRenderSafety.canUseBackdropBlur &&
                            holder != null &&
                            backdrop.isReady &&
                            !backdrop.isRecording &&
                            nativeCanvas.isHardwareAccelerated &&
                            size.width >= 1f && size.height >= 1f
                        ) {
                            val relLeft = frostPos[0] - backdrop.sourceOriginInWindow.x
                            val relTop = frostPos[1] - backdrop.sourceOriginInWindow.y
                            val pageBgArgb = if (AndroidColor.alpha(backdrop.lastBackgroundArgb) == 255) {
                                backdrop.lastBackgroundArgb
                            } else {
                                c.bg.toArgb() or (0xFF shl 24)
                            }
                            drewBlur = frostRenderer.draw(
                                canvas = nativeCanvas,
                                sourceNode = holder.node,
                                relLeft = relLeft,
                                relTop = relTop,
                                widthPx = size.width,
                                heightPx = size.height,
                                pageBgArgb = pageBgArgb,
                            )
                        }
                        val fill = when {
                            drewBlur && !isLiquid -> frostBlurTint
                            drewBlur -> baseColor.copy(alpha = (liquidAlpha * 0.72f).coerceIn(0.32f, 0.72f))
                            !isLiquid -> frostOpaqueFallback
                            else -> baseColor.copy(alpha = liquidAlpha)
                        }
                        drawRect(fill)
                        drawContent()
                    }
                } else if (!isLiquid) {
                    Modifier.background(frostOpaqueFallback)
                } else {
                    Modifier
                        .background(baseColor.copy(alpha = liquidAlpha))
                        .background(
                            Brush.verticalGradient(
                                0f to Color.White.copy(alpha = if (isDark) 0.06f else 0.20f),
                                0.35f to Color.Transparent,
                            )
                        )
                }
            )
            .then(if (tint.alpha > 0f) Modifier.background(tint) else Modifier)
            .then(if (activeOverlay.alpha > 0f) Modifier.background(activeOverlay) else Modifier)
            .then(
                if (!isLiquid) {
                    Modifier.border(0.7.dp, frostBorder, shape)
                } else {
                    Modifier.border(0.6.dp, Brush.verticalGradient(listOf(rimTop, rimBottom)), shape)
                }
            )
    }
}

/**
 * Clear refractive selection lens for active pills/tabs on API 33+, falling back to
 * a specular translucent pill on API <= 32 or non-LIQUID styles.
 */
fun Modifier.glassSelectionLens(
    backdrop: GlassBackdropState? = null,
    shape: CornerBasedShape = RoundedCornerShape(percent = 50),
    dark: Boolean? = null,
    tint: Color = Color.Transparent,
    lensStrength: Float = 1f,
    offsetXPx: () -> Float = { 0f },
    offsetYPx: () -> Float = { 0f },
): Modifier = composed {
    val c = IdjThemeColors
    val isDark = dark ?: c.dark
    val isLiquid = GlassStylePref.style == GlassStyle.LIQUID
    val density = LocalDensity.current.density
    val useLens = isLiquid && backdrop != null && GlassRenderSafety.canUseAgsl

    if (useLens && backdrop != null) {
        val renderer = remember(density) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                GlassLensRenderer(density, isDark)
            } else {
                null
            }
        }
        DisposableEffect(backdrop, renderer) {
            backdrop.attachConsumer()
            onDispose {
                backdrop.detachConsumer()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    renderer?.dispose()
                }
            }
        }
        val posHolder = remember { floatArrayOf(0f, 0f) }
        var posTick by remember { mutableIntStateOf(0) }
        val fallbackTint = if (tint.alpha > 0f) tint else Color.White.copy(alpha = if (isDark) 0.14f else 0.42f)

        this
            .onGloballyPositioned { coords ->
                if (coords.isAttached) {
                    val p = coords.positionInWindow()
                    if (posHolder[0] != p.x || posHolder[1] != p.y) {
                        posHolder[0] = p.x
                        posHolder[1] = p.y
                        posTick = (posTick + 1) and 0x3FFFFFFF
                    }
                }
            }
            .drawWithContent {
                @Suppress("UNUSED_VARIABLE")
                val tick = backdrop.drawTick + posTick
                val holder = backdrop.sourceHolder as? BackdropSourceHolder
                val nativeCanvas = drawContext.canvas.nativeCanvas
                val cornerPx = shape.topStart.toPx(size, this)
                val drewLens = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    GlassRenderSafety.canUseAgsl &&
                    renderer != null &&
                    holder != null &&
                    backdrop.isReady &&
                    !backdrop.isRecording &&
                    nativeCanvas.isHardwareAccelerated &&
                    size.width >= 1f && size.height >= 1f
                ) {
                    val relLeft = posHolder[0] + offsetXPx() - backdrop.sourceOriginInWindow.x
                    val relTop = posHolder[1] + offsetYPx() - backdrop.sourceOriginInWindow.y
                    val pageBgArgb = if (AndroidColor.alpha(backdrop.lastBackgroundArgb) == 255) {
                        backdrop.lastBackgroundArgb
                    } else {
                        c.bg.toArgb() or (0xFF shl 24)
                    }
                    renderer.draw(
                        canvas = nativeCanvas,
                        sourceNode = holder.node,
                        relLeft = relLeft,
                        relTop = relTop,
                        widthPx = size.width,
                        heightPx = size.height,
                        cornerRadiusPx = cornerPx,
                        density = density,
                        dark = isDark,
                        strength = lensStrength,
                        tintColor = tint.toArgb(),
                        pageBgArgb = pageBgArgb,
                    )
                } else {
                    false
                }
                if (drewLens) {
                    drawContent()
                } else {
                    drawRoundRect(
                        color = fallbackTint,
                        cornerRadius = androidx.compose.ui.geometry.CornerRadius(cornerPx, cornerPx),
                    )
                    drawContent()
                }
            }
    } else {
        this.glassPill(shape = shape, selected = true, dark = isDark, neutralSelected = tint.alpha == 0f)
    }
}

/** Alpha-composites [over] on top of [under] in sRGB space. */
private fun compositeOverlay(under: Color, over: Color): Color {
    if (over.alpha <= 0f) return under
    if (under.alpha <= 0f) return over
    val outA = over.alpha + under.alpha * (1f - over.alpha)
    if (outA <= 0f) return Color.Transparent
    val inv = 1f / outA
    return Color(
        red = (over.red * over.alpha + under.red * under.alpha * (1f - over.alpha)) * inv,
        green = (over.green * over.alpha + under.green * under.alpha * (1f - over.alpha)) * inv,
        blue = (over.blue * over.alpha + under.blue * under.alpha * (1f - over.alpha)) * inv,
        alpha = outA.coerceIn(0f, 1f),
    )
}
