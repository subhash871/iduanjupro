package app.iduanju.music

import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.Speaker
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.*

// MARK: - Live Android Audio Output Route Monitor

data class MusicAudioRouteInfo(
    val deviceName: String = "本机扬声器",
    val deviceKind: String = "speaker", // speaker | bluetooth | wired | usb | hdmi
    val sampleRateHz: Int = 48000,
    val channels: Int = 2,
) {
    val isBluetooth: Boolean get() = deviceKind == "bluetooth"
    val isWiredOrDAC: Boolean get() = deviceKind == "wired" || deviceKind == "usb" || deviceKind == "hdmi"

    val capabilityNote: String
        get() {
            val khz = if (sampleRateHz % 1000 == 0) "${sampleRateHz / 1000} kHz" else String.format("%.1f kHz", sampleRateHz / 1000.0)
            return when (deviceKind) {
                "bluetooth" -> "蓝牙无线输出（$khz · 蓝牙编码会重采样压缩无损音频）"
                "usb" -> "USB / 外置 DAC（$khz · $channels 声道 · 支持高解析度无损输出）"
                "wired" -> "有线耳机输出（$khz · $channels 声道 · 支持无损直通）"
                "hdmi" -> "HDMI / 数字输出（$khz · $channels 声道）"
                else -> "本机扬声器（$khz · $channels 声道）"
            }
        }

    val formattedOutputStage: String
        get() = "$deviceName · $sampleRateHz Hz · $channels 声道"
}

class MusicAudioRouteMonitor(private val context: Context, private val onRouteChanged: () -> Unit = {}) {
    var info by mutableStateOf(MusicAudioRouteInfo())
        private set

    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    private val callback: AudioDeviceCallback? = if (Build.VERSION.SDK_INT >= 23) {
        object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) = refresh()
            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) = refresh()
        }
    } else null

    init {
        refresh()
        if (Build.VERSION.SDK_INT >= 23 && callback != null) {
            runCatching { audioManager?.registerAudioDeviceCallback(callback, Handler(Looper.getMainLooper())) }
        }
    }

    fun refresh() {
        val am = audioManager ?: return
        val sr = runCatching { am.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)?.toIntOrNull() }.getOrNull() ?: 48000
        var chosenName = "本机扬声器"
        var chosenKind = "speaker"
        var chosenChannels = 2

        if (Build.VERSION.SDK_INT >= 23) {
            val outputs = runCatching { am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList() }.getOrDefault(emptyList())
            val best = outputs.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_USB_DEVICE || it.type == AudioDeviceInfo.TYPE_USB_HEADSET
            } ?: outputs.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES || it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET
            } ?: outputs.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    (Build.VERSION.SDK_INT >= 31 && it.type == AudioDeviceInfo.TYPE_BLE_HEADSET)
            } ?: outputs.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_HDMI
            } ?: outputs.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            }

            if (best != null) {
                val prod = best.productName?.toString()?.trim().orEmpty()
                chosenChannels = best.channelCounts.maxOrNull()?.coerceAtLeast(2) ?: 2
                when (best.type) {
                    AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET -> {
                        chosenKind = "usb"
                        chosenName = prod.ifBlank { "USB-C / 外置 DAC" }
                    }
                    AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET -> {
                        chosenKind = "wired"
                        chosenName = prod.ifBlank { "有线耳机" }
                    }
                    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, 26 /* TYPE_BLE_HEADSET */ -> {
                        chosenKind = "bluetooth"
                        chosenName = prod.ifBlank { "蓝牙音频设备" }
                    }
                    AudioDeviceInfo.TYPE_HDMI -> {
                        chosenKind = "hdmi"
                        chosenName = prod.ifBlank { "HDMI 音频" }
                    }
                    else -> {
                        chosenKind = "speaker"
                        chosenName = "本机扬声器"
                    }
                }
            }
        }
        val next = MusicAudioRouteInfo(chosenName, chosenKind, sr, chosenChannels)
        if (next != info) {
            info = next
            onRouteChanged()
        }
    }
}

// MARK: - Yimeng 10-Band Equalizer Settings & Presets (Parity with iOS MusicEffects.swift)

data class MusicFXPreset(
    val name: String,
    val bands: List<Double>,
    val bass: Double,
    val vocal: Double,
)

data class MusicFXSettings(
    val on: Boolean = false,
    val preset: String = "平直",
    val bands: List<Double> = List(10) { 0.0 },
    val bass: Double = 0.0,       // 0..12 dB low shelf @ 80 Hz
    val vocal: Double = 0.0,      // 0..8 dB presence @ 2.8 kHz
    val preamp: Double = 0.0,     // -12..+6 dB
    val autoHeadroom: Boolean = true,
    val limiter: Boolean = true,
) {
    val effectivePreamp: Double
        get() {
            if (!autoHeadroom) return preamp
            val peak = max(0.0, bands.maxOrNull() ?: 0.0) + bass * 0.7 + vocal * 0.5
            return min(preamp, -peak)
        }

    companion object {
        val freqs = floatArrayOf(31f, 62f, 125f, 250f, 500f, 1000f, 2000f, 4000f, 8000f, 16000f)
        val freqLabels = listOf("31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k")

        val presets = listOf(
            MusicFXPreset("平直", listOf(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0), 0.0, 0.0),
            MusicFXPreset("超重低音", listOf(7.0, 6.0, 4.5, 2.0, 0.0, -1.0, 0.0, 0.0, 1.0, 1.0), 6.0, 0.0),
            MusicFXPreset("清澈人声", listOf(-3.0, -2.0, -1.0, 1.0, 3.0, 4.0, 4.0, 2.0, 1.0, 0.0), 0.0, 4.0),
            MusicFXPreset("现场", listOf(2.0, 1.0, 0.0, -1.0, 0.0, 1.5, 2.5, 3.0, 3.0, 2.0), 1.0, 1.5),
            MusicFXPreset("摇滚", listOf(5.0, 4.0, 2.0, -1.0, -2.0, -1.0, 2.0, 4.0, 5.0, 5.0), 2.0, 0.0),
            MusicFXPreset("古典", listOf(4.0, 3.0, 2.0, 0.0, -1.0, -1.0, 0.0, 2.0, 3.0, 4.0), 0.0, 0.0),
            MusicFXPreset("流行", listOf(-1.0, 1.0, 3.0, 4.0, 3.0, 0.0, -1.0, -1.0, 1.0, 2.0), 1.0, 2.0),
            MusicFXPreset("电子", listOf(6.0, 5.0, 2.0, 0.0, -2.0, 1.0, 0.0, 2.0, 4.0, 5.0), 3.0, 0.0),
            MusicFXPreset("爵士", listOf(3.0, 2.0, 1.0, 2.0, -1.0, -1.0, 0.0, 1.0, 2.0, 3.0), 0.0, 1.0),
            MusicFXPreset("耳机增强", listOf(3.0, 2.5, 1.0, 0.0, -0.5, 0.0, 1.5, 3.0, 2.0, 3.5), 2.0, 1.0),
            MusicFXPreset("夜间", listOf(-2.0, -1.0, 0.0, 0.0, 1.0, 1.0, 0.0, -2.0, -3.0, -4.0), 0.0, 1.0),
        )
    }
}

class MusicFXStore(context: Context, private val onChanged: () -> Unit = {}) {
    private val prefs = context.getSharedPreferences("stv_music_fx_v1", Context.MODE_PRIVATE)
    var settings by mutableStateOf(load())
        private set

    init {
        MusicFXParams.set(settings)
    }

    fun update(next: MusicFXSettings) {
        if (next == settings) return
        settings = next
        MusicFXParams.set(next)
        save(next)
        onChanged()
    }

    fun pick(preset: MusicFXPreset) {
        update(
            settings.copy(
                preset = preset.name,
                bands = preset.bands,
                bass = preset.bass,
                vocal = preset.vocal,
                on = if (!settings.on && preset.name != "平直") true else settings.on,
            )
        )
    }

    fun resetFlat() {
        val flat = MusicFXSettings.presets.first()
        update(
            settings.copy(
                preset = flat.name,
                bands = flat.bands,
                bass = 0.0,
                vocal = 0.0,
                preamp = 0.0,
                autoHeadroom = true,
                limiter = true,
            )
        )
    }

    private fun load(): MusicFXSettings {
        val raw = prefs.getString("json", null) ?: return MusicFXSettings()
        return runCatching {
            val o = JSONObject(raw)
            val arr = o.optJSONArray("bands")
            val bands = if (arr != null && arr.length() == 10) {
                List(10) { arr.optDouble(it, 0.0) }
            } else List(10) { 0.0 }
            MusicFXSettings(
                on = o.optBoolean("on", false),
                preset = o.optString("preset", "平直"),
                bands = bands,
                bass = o.optDouble("bass", 0.0),
                vocal = o.optDouble("vocal", 0.0),
                preamp = o.optDouble("preamp", 0.0),
                autoHeadroom = o.optBoolean("autoHeadroom", true),
                limiter = o.optBoolean("limiter", true),
            )
        }.getOrDefault(MusicFXSettings())
    }

    private fun save(s: MusicFXSettings) {
        val o = JSONObject()
            .put("on", s.on)
            .put("preset", s.preset)
            .put("bands", JSONArray(s.bands))
            .put("bass", s.bass)
            .put("vocal", s.vocal)
            .put("preamp", s.preamp)
            .put("autoHeadroom", s.autoHeadroom)
            .put("limiter", s.limiter)
        prefs.edit().putString("json", o.toString()).apply()
    }
}

// MARK: - Thread-safe RBJ Cookbook 12-Biquad Parameters + ExoPlayer Real-Time AudioProcessor

object MusicFXParams {
    @Volatile
    private var current = MusicFXSettings()
    private val versionCounter = AtomicInteger(0)

    fun set(s: MusicFXSettings) {
        current = s
        versionCounter.incrementAndGet()
    }

    fun snapshot(): Pair<MusicFXSettings, Int> = current to versionCounter.get()

    /** Returns flat array of [b0, b1, b2, a1, a2] per active biquad section. */
    fun coefficients(s: MusicFXSettings, sampleRate: Double): DoubleArray {
        if (sampleRate <= 8000.0) return DoubleArray(0)
        val out = ArrayList<Double>(60)
        fun peak(f: Double, g: Double, bw: Double) {
            if (g == 0.0 || f >= sampleRate * 0.45) return
            val A = 10.0.pow(g / 40.0)
            val w = 2.0 * PI * f / sampleRate
            val sn = sin(w)
            val cs = cos(w)
            val al = sn * sinh(ln(2.0) / 2.0 * bw * w / sn)
            val a0 = 1.0 + al / A
            out.add((1.0 + al * A) / a0)
            out.add((-2.0 * cs) / a0)
            out.add((1.0 - al * A) / a0)
            out.add((-2.0 * cs) / a0)
            out.add((1.0 - al / A) / a0)
        }
        fun lowShelf(f: Double, g: Double) {
            if (g == 0.0 || f >= sampleRate * 0.45) return
            val A = 10.0.pow(g / 40.0)
            val w = 2.0 * PI * f / sampleRate
            val sn = sin(w)
            val cs = cos(w)
            val al = sn / 2.0 * sqrt(2.0)
            val sA = 2.0 * sqrt(A) * al
            val a0 = (A + 1.0) + (A - 1.0) * cs + sA
            out.add(A * ((A + 1.0) - (A - 1.0) * cs + sA) / a0)
            out.add(2.0 * A * ((A - 1.0) - (A + 1.0) * cs) / a0)
            out.add(A * ((A + 1.0) - (A - 1.0) * cs - sA) / a0)
            out.add(-2.0 * ((A - 1.0) + (A + 1.0) * cs) / a0)
            out.add(((A + 1.0) + (A - 1.0) * cs - sA) / a0)
        }
        for (i in MusicFXSettings.freqs.indices) {
            val g = s.bands.getOrElse(i) { 0.0 }
            peak(MusicFXSettings.freqs[i].toDouble(), g, 1.0)
        }
        lowShelf(80.0, s.bass)
        peak(2800.0, s.vocal, 1.4)
        return out.toDoubleArray()
    }
}

/**
 * Real-time streaming 12-biquad graphic EQ + preamp + 64-frame peak limiter for Media3 / ExoPlayer.
 * Works identically across all Android devices (speakers, Bluetooth, USB DAC, emulator) with live
 * glitch-free toggling and zero-modification passthrough when FX is disabled.
 */
@UnstableApi
class MusicFXAudioProcessor : BaseAudioProcessor() {
    private var version = -1
    private var fxOn = false
    private var coeffs = DoubleArray(0)
    private var sectionCount = 0
    private var z1 = DoubleArray(0)
    private var z2 = DoubleArray(0)
    private var preamp = 1.0f
    private var limiterOn = true
    private var limiterGain = 1.0f
    private var workBuf = FloatArray(0)

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT) {
            return AudioProcessor.AudioFormat.NOT_SET
        }
        version = -1
        return inputAudioFormat
    }

    private fun refreshIfNeeded() {
        val (s, v) = MusicFXParams.snapshot()
        if (v == version) return
        version = v
        fxOn = s.on
        if (!fxOn) {
            sectionCount = 0
            limiterGain = 1.0f
            return
        }
        val sr = inputAudioFormat.sampleRate.coerceAtLeast(8000).toDouble()
        coeffs = MusicFXParams.coefficients(s, sr)
        sectionCount = coeffs.size / 5
        val ch = inputAudioFormat.channelCount.coerceAtLeast(1)
        val needed = ch * sectionCount
        if (z1.size != needed) {
            z1 = DoubleArray(needed)
            z2 = DoubleArray(needed)
        } else {
            z1.fill(0.0)
            z2.fill(0.0)
        }
        preamp = 10.0.pow(s.effectivePreamp / 20.0).toFloat()
        limiterOn = s.limiter
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        refreshIfNeeded()

        val out = replaceOutputBuffer(remaining).order(ByteOrder.nativeOrder())
        if (!fxOn) {
            out.put(inputBuffer)
            out.flip()
            return
        }

        val ch = inputAudioFormat.channelCount.coerceAtLeast(1)
        val sr = inputAudioFormat.sampleRate.coerceAtLeast(8000).toDouble()
        val isFloat = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val bytesPerSample = if (isFloat) 4 else 2
        val totalFrames = remaining / (bytesPerSample * ch)
        if (totalFrames <= 0) {
            out.put(inputBuffer)
            out.flip()
            return
        }

        val needed = totalFrames * ch
        if (workBuf.size < needed) workBuf = FloatArray(needed)
        val work = workBuf
        val src = inputBuffer.slice().order(ByteOrder.nativeOrder())
        if (isFloat) {
            for (i in 0 until needed) work[i] = src.float * preamp
        } else {
            val inv = preamp / 32768f
            for (i in 0 until needed) work[i] = src.short.toFloat() * inv
        }
        inputBuffer.position(inputBuffer.limit())

        // Direct Form II Transposed biquad cascade per channel
        if (sectionCount > 0) {
            for (c in 0 until ch) {
                for (sec in 0 until sectionCount) {
                    val ci = sec * 5
                    val b0 = coeffs[ci]
                    val b1 = coeffs[ci + 1]
                    val b2 = coeffs[ci + 2]
                    val a1 = coeffs[ci + 3]
                    val a2 = coeffs[ci + 4]
                    val zi = c * sectionCount + sec
                    var s1 = z1[zi]
                    var s2 = z2[zi]
                    var idx = c
                    for (f in 0 until totalFrames) {
                        val x = work[idx].toDouble()
                        val y = b0 * x + s1
                        s1 = b1 * x - a1 * y + s2
                        s2 = b2 * x - a2 * y
                        work[idx] = y.toFloat()
                        idx += ch
                    }
                    z1[zi] = if (s1.isFinite()) s1 else 0.0
                    z2[zi] = if (s2.isFinite()) s2 else 0.0
                }
            }
        }

        // 64-frame stereo-linked peak limiter (ceiling -0.3 dBFS, ~80 ms release)
        if (limiterOn) {
            val ceil = 0.966f
            val rel = exp(-64.0 / (0.08 * sr)).toFloat()
            var frame = 0
            while (frame < totalFrames) {
                val m = min(64, totalFrames - frame)
                var peak = 0f
                val startIdx = frame * ch
                val endIdx = (frame + m) * ch
                for (i in startIdx until endIdx) {
                    val a = abs(work[i])
                    if (a > peak) peak = a
                }
                val target = if (peak * limiterGain > ceil) ceil / max(peak, 1e-9f) else 1f
                val g0 = limiterGain
                limiterGain = if (target < limiterGain) target else min(1f, target - (target - limiterGain) * rel)
                val step = if (target < g0) 0f else (limiterGain - g0) / m.toFloat()
                val startG = if (target < g0) limiterGain else g0
                if (startG != 1f || step != 0f) {
                    var g = startG
                    for (f in 0 until m) {
                        val base = (frame + f) * ch
                        for (c in 0 until ch) work[base + c] *= g
                        g += step
                    }
                }
                frame += m
            }
        }

        if (isFloat) {
            for (i in 0 until needed) out.putFloat(work[i].coerceIn(-1f, 1f))
        } else {
            for (i in 0 until needed) out.putShort((work[i].coerceIn(-1f, 1f) * 32767f).toInt().toShort())
        }
        out.flip()
    }

    override fun onFlush() {
        z1.fill(0.0)
        z2.fill(0.0)
        limiterGain = 1.0f
    }

    override fun onReset() {
        z1 = DoubleArray(0)
        z2 = DoubleArray(0)
        workBuf = FloatArray(0)
        sectionCount = 0
        limiterGain = 1.0f
        version = -1
    }
}

// MARK: - Compose Yimeng Equalizer Dialog (10-Band Interactive Curve + 11 Presets + Output Route)

@Composable
fun MusicEffectsDialog(
    fxStore: MusicFXStore,
    routeInfo: MusicAudioRouteInfo,
    onDismiss: () -> Unit,
) {
    val s = fxStore.settings
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = Color(0xFF141418),
        title = {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Tune, null, tint = YMColors.Lime, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Column(Modifier.weight(1f)) {
                    Text("译梦音效与均衡器", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                    Text(
                        if (s.on) "已开启 · ${s.preset} · 12 段实时 DSP" else "关闭 · 原始无损直通",
                        color = Color.White.copy(alpha = 0.62f),
                        fontSize = 11.5.sp,
                    )
                }
                Switch(
                    checked = s.on,
                    onCheckedChange = { fxStore.update(s.copy(on = it)) },
                    colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                )
            }
        },
        text = {
            Column(
                Modifier
                    .fillMaxWidth()
                    .heightIn(max = 460.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // 11 Presets Row
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("预设曲线", color = Color.White.copy(alpha = 0.72f), fontSize = 12.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    Text(
                        "重置平直",
                        color = YMColors.Lime,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.clickable { fxStore.resetFlat() },
                    )
                }
                Row(
                    Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    MusicFXSettings.presets.forEach { p ->
                        val active = s.preset == p.name
                        Row(
                            Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(if (active) Color.White else Color.White.copy(alpha = 0.08f))
                                .clickable { fxStore.pick(p) }
                                .padding(horizontal = 12.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            if (active) {
                                Box(Modifier.size(5.dp).clip(CircleShape).background(YMColors.Lime))
                            }
                            Text(
                                p.name,
                                fontSize = 12.sp,
                                fontWeight = if (active) FontWeight.Bold else FontWeight.Normal,
                                color = if (active) Color.Black else Color.White,
                            )
                        }
                    }
                }

                // 10-Band Interactive Bézier Curve
                MusicEQCurveCanvas(
                    bands = s.bands,
                    enabled = s.on,
                    onBandsChange = { nextBands ->
                        fxStore.update(s.copy(bands = nextBands, preset = "自定义", on = true))
                    },
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(168.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color.White.copy(alpha = 0.05f))
                        .padding(horizontal = 6.dp, vertical = 8.dp),
                )

                // Bass & Vocal
                FxSliderRow("低音增强 (80 Hz)", s.bass, 0f..12f, "+%.1f dB") {
                    fxStore.update(s.copy(bass = it))
                }
                FxSliderRow("人声清晰 (2.8 kHz)", s.vocal, 0f..8f, "+%.1f dB") {
                    fxStore.update(s.copy(vocal = it))
                }

                // Auto Headroom + Preamp + Limiter
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("自动预留余量（防削波）", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        Text(String.format("实际前级 %+.1f dB", s.effectivePreamp), color = YMColors.Lime, fontSize = 11.sp)
                    }
                    Switch(
                        checked = s.autoHeadroom,
                        onCheckedChange = { fxStore.update(s.copy(autoHeadroom = it)) },
                        colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                    )
                }
                FxSliderRow("前级增益", s.preamp, -12f..6f, "%+.1f dB") {
                    fxStore.update(s.copy(preamp = it))
                }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("峰值限制器 (-0.3 dBFS)", color = Color.White, fontSize = 13.sp, modifier = Modifier.weight(1f))
                    Switch(
                        checked = s.limiter,
                        onCheckedChange = { fxStore.update(s.copy(limiter = it)) },
                        colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                    )
                }

                // Live output device capability note
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(Color.White.copy(alpha = 0.06f))
                        .padding(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(
                        if (routeInfo.isWiredOrDAC || routeInfo.isBluetooth) Icons.Rounded.Headphones else Icons.Rounded.Speaker,
                        null,
                        tint = if (routeInfo.isWiredOrDAC) YMColors.Lime else Color.White.copy(alpha = 0.72f),
                        modifier = Modifier.size(16.dp),
                    )
                    Column {
                        Text("当前输出：${routeInfo.deviceName}", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        Text(routeInfo.capabilityNote, color = Color.White.copy(alpha = 0.62f), fontSize = 11.sp, lineHeight = 15.sp)
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("完成", color = YMColors.Lime, fontWeight = FontWeight.Bold) }
        },
    )
}

@Composable
private fun FxSliderRow(
    title: String,
    value: Double,
    range: ClosedFloatingPointRange<Float>,
    fmt: String,
    onChange: (Double) -> Unit,
) {
    Column {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(title, color = Color.White, fontSize = 13.sp, modifier = Modifier.weight(1f))
            Text(String.format(fmt, value), color = Color.White.copy(alpha = 0.72f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
        Slider(
            value = value.toFloat().coerceIn(range.start, range.endInclusive),
            onValueChange = { v -> onChange((v * 2f).roundToInt() / 2.0) },
            valueRange = range,
            colors = SliderDefaults.colors(thumbColor = YMColors.Lime, activeTrackColor = YMColors.Lime),
        )
    }
}

@Composable
private fun MusicEQCurveCanvas(
    bands: List<Double>,
    enabled: Boolean,
    onBandsChange: (List<Double>) -> Unit,
    modifier: Modifier = Modifier,
) {
    val latestBands by rememberUpdatedState(bands)
    val latestOnChange by rememberUpdatedState(onBandsChange)
    var draggingIdx by remember { mutableStateOf<Int?>(null) }

    Column(modifier) {
        Box(
            Modifier
                .weight(1f)
                .fillMaxWidth()
                .pointerInput(Unit) {
                    detectTapGestures { offset ->
                        val w = size.width.toFloat().coerceAtLeast(1f)
                        val h = size.height.toFloat().coerceAtLeast(1f)
                        val idx = ((offset.x / (w / 10f)).toInt()).coerceIn(0, 9)
                        val db = (((h / 2f - offset.y) / (h / 2f - 10f).coerceAtLeast(1f)) * 12f).coerceIn(-12f, 12f)
                        val snapped = (db * 2f).roundToInt() / 2.0
                        val next = latestBands.toMutableList()
                        if (next.size == 10) {
                            next[idx] = snapped
                            latestOnChange(next)
                        }
                    }
                }
                .pointerInput(Unit) {
                    detectDragGestures(
                        onDragStart = { offset ->
                            val w = size.width.toFloat().coerceAtLeast(1f)
                            draggingIdx = ((offset.x / (w / 10f)).toInt()).coerceIn(0, 9)
                        },
                        onDragEnd = { draggingIdx = null },
                        onDragCancel = { draggingIdx = null },
                        onDrag = { change, _ ->
                            val w = size.width.toFloat().coerceAtLeast(1f)
                            val h = size.height.toFloat().coerceAtLeast(1f)
                            val idx = draggingIdx ?: ((change.position.x / (w / 10f)).toInt()).coerceIn(0, 9)
                            val db = (((h / 2f - change.position.y) / (h / 2f - 10f).coerceAtLeast(1f)) * 12f).coerceIn(-12f, 12f)
                            val snapped = (db * 2f).roundToInt() / 2.0
                            val next = latestBands.toMutableList()
                            if (next.size == 10 && next[idx] != snapped) {
                                next[idx] = snapped
                                latestOnChange(next)
                            }
                        },
                    )
                },
        ) {
            Canvas(Modifier.fillMaxSize()) {
                val w = size.width
                val h = size.height
                val alphaScale = if (enabled) 1f else 0.45f
                val safe = if (bands.size == 10) bands else List(10) { 0.0 }
                val pts = safe.mapIndexed { i, v ->
                    Offset(
                        x = w * (i + 0.5f) / 10f,
                        y = h / 2f - (v.toFloat() / 12f) * (h / 2f - 10f),
                    )
                }

                // Grid lines: -6, 0, +6 dB
                listOf(-6f, 0f, 6f).forEach { db ->
                    val y = h / 2f - (db / 12f) * (h / 2f - 10f)
                    drawLine(
                        color = Color.White.copy(alpha = if (db == 0f) 0.24f else 0.12f),
                        start = Offset(0f, y),
                        end = Offset(w, y),
                        strokeWidth = if (db == 0f) 1.5f else 1f,
                        pathEffect = if (db == 0f) null else PathEffect.dashPathEffect(floatArrayOf(6f, 8f)),
                    )
                }

                // Catmull-Rom smooth cubic Bézier path
                val all = buildList {
                    add(Offset(0f, pts.first().y))
                    addAll(pts)
                    add(Offset(w, pts.last().y))
                }
                val strokePath = Path().apply { moveTo(all[0].x, all[0].y) }
                val fillPath = Path().apply {
                    moveTo(0f, h)
                    lineTo(all[0].x, all[0].y)
                }
                for (i in 0 until all.size - 1) {
                    val p0 = all[max(0, i - 1)]
                    val p1 = all[i]
                    val p2 = all[i + 1]
                    val p3 = all[min(all.size - 1, i + 2)]
                    val c1 = Offset(p1.x + (p2.x - p0.x) / 6f, p1.y + (p2.y - p0.y) / 6f)
                    val c2 = Offset(p2.x - (p3.x - p1.x) / 6f, p2.y - (p3.y - p1.y) / 6f)
                    strokePath.cubicTo(c1.x, c1.y, c2.x, c2.y, p2.x, p2.y)
                    fillPath.cubicTo(c1.x, c1.y, c2.x, c2.y, p2.x, p2.y)
                }
                fillPath.lineTo(w, h)
                fillPath.close()

                drawPath(fillPath, color = YMColors.Lime.copy(alpha = 0.14f * alphaScale))
                drawPath(strokePath, color = Color.White.copy(alpha = 0.9f * alphaScale), style = Stroke(width = 4f, cap = StrokeCap.Round))

                pts.forEachIndexed { i, pt ->
                    val active = draggingIdx == i
                    val r = if (active) 13f else 8.5f
                    drawCircle(
                        color = if (active) YMColors.Lime else Color(0xFF141418),
                        radius = r,
                        center = pt,
                    )
                    drawCircle(
                        color = if (active) YMColors.Lime else Color.White.copy(alpha = 0.85f * alphaScale),
                        radius = r,
                        center = pt,
                        style = Stroke(width = 2.5f),
                    )
                }
            }

            draggingIdx?.let { idx ->
                val v = bands.getOrElse(idx) { 0.0 }
                Text(
                    "${MusicFXSettings.freqLabels[idx]}Hz ${String.format("%+.1f dB", v)}",
                    color = YMColors.Lime,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.align(Alignment.TopEnd).padding(4.dp),
                )
            }
        }
        Row(Modifier.fillMaxWidth().padding(top = 4.dp)) {
            MusicFXSettings.freqLabels.forEachIndexed { idx, label ->
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    Text(
                        label,
                        fontSize = 9.sp,
                        color = if (draggingIdx == idx) YMColors.Lime else Color.White.copy(alpha = 0.55f),
                        fontWeight = if (draggingIdx == idx) FontWeight.Bold else FontWeight.Normal,
                    )
                }
            }
        }
    }
}
