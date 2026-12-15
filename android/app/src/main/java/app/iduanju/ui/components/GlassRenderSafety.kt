package app.iduanju.ui.components

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.iduanju.BuildConfig
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Runtime circuit breaker and cold-start native-crash watchdog for GPU glass/blur effects
 * (AGSL [android.graphics.RuntimeShader], manual [android.graphics.RenderNode] backdrop recording,
 * Haze blur layers, and cross-window [android.view.WindowManager.LayoutParams.FLAG_BLUR_BEHIND]).
 *
 * Why both layers are needed:
 * 1. Kotlin `try/catch` catches Java/Kotlin exceptions (e.g. strict AGSL shader compilation / uniform errors
 *    on Android 16 / HyperOS 3) and immediately falls back within the same frame.
 * 2. Native `SIGSEGV` crashes in `RenderThread` / `libhwui` / GPU drivers (e.g. Mali/Immortalis Vulkan on
 *    early Android 16 ROMs) terminate the process before any Kotlin `catch` block can execute. The synchronous
 *    cold-start probe persists `probe_in_flight=true` before Frame 1 and clears it only after 3 clean animation
 *    frames (or normal `onStop`). If the process dies mid-startup, the very next launch automatically starts in
 *    Safe Render Mode (pure translucent Compose surfaces without `RenderNode`/`RuntimeShader`/`Haze`/`FLAG_BLUR_BEHIND`)
 *    for the current `(Build.FINGERPRINT, VERSION_CODE)` pair.
 */
object GlassRenderSafety {
    private const val TAG = "IDJ-GlassSafety"
    private const val PREF_NAME = "idj_render_guard"
    private const val KEY_SAFE_BUILD = "safe_mode_build"
    private const val KEY_PROBE_IN_FLIGHT = "probe_in_flight"
    private const val KEY_PROBE_BUILD = "probe_build"
    private const val KEY_VERIFIED_BUILD = "verified_build"

    internal data class LaunchDecision(
        val safeModeActive: Boolean,
        val trippedFromPreviousCrash: Boolean,
    )

    @Volatile private var prefs: SharedPreferences? = null
    @Volatile private var filesDirRef: File? = null
    @Volatile private var currentBuildKey: String = ""
    @Volatile private var verifiedBuildKey: String? = null
    @Volatile private var probeArmedInSession: Boolean = false

    /** Disables AGSL [android.graphics.RuntimeShader] surfaces and selection lenses (falls back to frosted/translucent). */
    var agslDisabled by mutableStateOf(false)
        private set

    /** Disables ALL hardware backdrop blur (`RenderNode` recording, AGSL, Haze blur, and `FLAG_BLUR_BEHIND`). */
    var hardwareBlurDisabled by mutableStateOf(false)
        private set

    /** True when the current launch automatically entered Safe Render Mode because the previous launch crashed on Frame 1. */
    var trippedFromPreviousCrash by mutableStateOf(false)
        private set

    val canUseAgsl: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !agslDisabled && !hardwareBlurDisabled

    val canUseBackdropBlur: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !hardwareBlurDisabled

    val canUseHazeBlur: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !hardwareBlurDisabled

    val canUseWindowBlur: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !hardwareBlurDisabled

    /** Pure decision function for unit tests and startup evaluation. */
    internal fun evaluateLaunchState(
        currentBuildKey: String,
        savedSafeBuildKey: String?,
        savedProbeInFlight: Boolean,
        savedProbeBuildKey: String?,
    ): LaunchDecision {
        if (currentBuildKey.isEmpty()) {
            return LaunchDecision(safeModeActive = false, trippedFromPreviousCrash = false)
        }
        if (savedSafeBuildKey == currentBuildKey) {
            return LaunchDecision(safeModeActive = true, trippedFromPreviousCrash = false)
        }
        if (savedProbeInFlight && savedProbeBuildKey == currentBuildKey) {
            return LaunchDecision(safeModeActive = true, trippedFromPreviousCrash = true)
        }
        return LaunchDecision(safeModeActive = false, trippedFromPreviousCrash = false)
    }

    internal fun shouldArmStartupProbe(
        currentBuildKey: String,
        safeModeActive: Boolean,
        verifiedBuildKey: String?,
    ): Boolean = currentBuildKey.isNotEmpty() && !safeModeActive && verifiedBuildKey != currentBuildKey

    /** Call once from `IdjApp.onCreate()` before any Activity or Compose tree is created. */
    fun init(context: Context) {
        val app = context.applicationContext ?: context
        filesDirRef = app.filesDir
        val sp = runCatching { app.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE) }.getOrNull()
        prefs = sp
        val buildKey = "${Build.FINGERPRINT}|${BuildConfig.VERSION_CODE}"
        currentBuildKey = buildKey
        if (sp == null) return

        val savedSafe = sp.getString(KEY_SAFE_BUILD, null)
        val savedProbeInFlight = sp.getBoolean(KEY_PROBE_IN_FLIGHT, false)
        val savedProbeBuild = sp.getString(KEY_PROBE_BUILD, null)
        verifiedBuildKey = sp.getString(KEY_VERIFIED_BUILD, null)

        val decision = evaluateLaunchState(
            currentBuildKey = buildKey,
            savedSafeBuildKey = savedSafe,
            savedProbeInFlight = savedProbeInFlight,
            savedProbeBuildKey = savedProbeBuild,
        )
        hardwareBlurDisabled = decision.safeModeActive
        agslDisabled = decision.safeModeActive
        trippedFromPreviousCrash = decision.trippedFromPreviousCrash

        if (decision.trippedFromPreviousCrash) {
            runCatching { Log.w(TAG, "Previous cold start crashed during GPU render probe; enabling Safe Render Mode for $buildKey") }
            sp.edit()
                .putString(KEY_SAFE_BUILD, buildKey)
                .putBoolean(KEY_PROBE_IN_FLIGHT, false)
                .remove(KEY_VERIFIED_BUILD)
                .commit()
            recordDiagnostic("auto-safe-mode: previous cold start terminated during GPU render probe ($buildKey)")
        } else if (savedProbeInFlight && savedProbeBuild != buildKey) {
            // OS or app upgraded since an interrupted probe — clear stale flag so the new build probes cleanly.
            sp.edit().putBoolean(KEY_PROBE_IN_FLIGHT, false).apply()
        }
    }

    /**
     * Synchronously arms the cold-start probe before `MainActivity.setContent` renders Frame 1.
     * Uses `commit()` so the flag is on disk before `RenderThread` touches AGSL / `RenderNode` / `Haze`.
     * No-op once the current `(Build.FINGERPRINT, VERSION_CODE)` has already been verified healthy.
     */
    fun beginStartupRenderProbe() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        if (!shouldArmStartupProbe(currentBuildKey, hardwareBlurDisabled, verifiedBuildKey)) return
        probeArmedInSession = true
        prefs?.edit()
            ?.putBoolean(KEY_PROBE_IN_FLIGHT, true)
            ?.putString(KEY_PROBE_BUILD, currentBuildKey)
            ?.commit()
    }

    /** Called after the root screen completes 3 clean animation frames without crashing. */
    fun markStartupRenderHealthy() {
        if (!probeArmedInSession) return
        probeArmedInSession = false
        verifiedBuildKey = currentBuildKey
        prefs?.edit()
            ?.putBoolean(KEY_PROBE_IN_FLIGHT, false)
            ?.putString(KEY_VERIFIED_BUILD, currentBuildKey)
            ?.apply()
    }

    /**
     * Called from `MainActivity.onStop()` so switching away before Frame 3 does not falsely
     * trip Safe Render Mode (a real native `SIGSEGV` or fatal UI crash never reaches `onStop()`).
     */
    fun cancelPendingStartupProbe() {
        if (!probeArmedInSession) return
        probeArmedInSession = false
        prefs?.edit()?.putBoolean(KEY_PROBE_IN_FLIGHT, false)?.apply()
    }

    /** Trips AGSL `RuntimeShader` fallback for the remainder of the session (keeps frosted/translucent). */
    fun tripAgsl(source: String, error: Throwable?) {
        if (!agslDisabled) {
            agslDisabled = true
            runCatching { Log.w(TAG, "Disabling AGSL Liquid Glass after error in $source", error) }
            recordDiagnostic("tripAgsl($source): ${error?.stackTraceToString() ?: "unknown"}")
        }
    }

    /** Trips full Safe Render Mode (disables AGSL, `RenderNode` backdrop, `Haze`, and `FLAG_BLUR_BEHIND`). */
    fun tripHardwareBlur(source: String, error: Throwable?) {
        val newlyTripped = !hardwareBlurDisabled
        agslDisabled = true
        hardwareBlurDisabled = true
        if (newlyTripped) {
            runCatching { Log.w(TAG, "Enabling Safe Render Mode after error in $source", error) }
            if (currentBuildKey.isNotEmpty()) {
                prefs?.edit()
                    ?.putString(KEY_SAFE_BUILD, currentBuildKey)
                    ?.putBoolean(KEY_PROBE_IN_FLIGHT, false)
                    ?.remove(KEY_VERIFIED_BUILD)
                    ?.apply()
            }
            recordDiagnostic("tripHardwareBlur($source): ${error?.stackTraceToString() ?: "unknown"}")
        }
    }

    /** Allows manual recovery when the user explicitly re-selects Liquid Glass in Appearance settings. */
    fun resetSafeMode() {
        agslDisabled = false
        hardwareBlurDisabled = false
        trippedFromPreviousCrash = false
        verifiedBuildKey = null
        prefs?.edit()
            ?.remove(KEY_SAFE_BUILD)
            ?.putBoolean(KEY_PROBE_IN_FLIGHT, false)
            ?.remove(KEY_VERIFIED_BUILD)
            ?.apply()
    }

    internal fun resetForTest() {
        prefs = null
        filesDirRef = null
        currentBuildKey = ""
        verifiedBuildKey = null
        probeArmedInSession = false
        agslDisabled = false
        hardwareBlurDisabled = false
        trippedFromPreviousCrash = false
    }

    private fun recordDiagnostic(message: String) {
        val dir = filesDirRef ?: return
        runCatching {
            val ts = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
            File(dir, "last_render_fallback.txt").writeText(
                "time=$ts\nmodel=${Build.MANUFACTURER} ${Build.MODEL}\nsdk=${Build.VERSION.SDK_INT}\ndisplay=${Build.DISPLAY}\nfingerprint=${Build.FINGERPRINT}\nversion=${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})\n\n$message\n"
            )
        }
    }
}

/**
 * Persists uncaught Java/Kotlin crashes to `filesDir/last_crash.txt` before forwarding to the system
 * handler so device-specific startup failures can always be inspected without adb.
 */
object StartupCrashLog {
    private const val TAG = "IDJ-CrashLog"
    @Volatile private var installed = false

    fun install(context: Context) {
        if (installed) return
        installed = true
        val dir = (context.applicationContext ?: context).filesDir
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            runCatching {
                val ts = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
                val header = buildString {
                    appendLine("time=$ts")
                    appendLine("thread=${thread.name}")
                    appendLine("device=${Build.MANUFACTURER} ${Build.MODEL}")
                    appendLine("sdk=${Build.VERSION.SDK_INT} release=${Build.VERSION.RELEASE}")
                    appendLine("display=${Build.DISPLAY}")
                    appendLine("fingerprint=${Build.FINGERPRINT}")
                    appendLine("app=${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
                    appendLine("renderSafeMode=${GlassRenderSafety.hardwareBlurDisabled} agslDisabled=${GlassRenderSafety.agslDisabled}")
                    appendLine()
                    append(throwable.stackTraceToString())
                }
                File(dir, "last_crash.txt").writeText(header)
                Log.e(TAG, "Uncaught exception on ${thread.name}", throwable)
            }
            previous?.uncaughtException(thread, throwable)
        }
    }
}
