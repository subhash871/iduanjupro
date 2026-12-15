package app.iduanju.ui.tv

import android.app.Activity
import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import app.iduanju.MainActivity

/**
 * 兼容非 Leanback 电视桌面（如安卓 6/9 机顶盒、当贝桌面等仅启动普通 LAUNCHER 入口）的 TV 模式识别与手动切换。
 *
 * 偏好值 `stv.ui.tvMode`：
 * - `"auto"`（默认）：自动检测 TELEVISION UI 模式、Leanback 特性或无触摸屏硬件；
 * - `"tv"`：强制进入电视端 `TvActivity`；
 * - `"mobile"`：强制留在手机/平板 `MainActivity`。
 */
object TvModePrefs {
    private const val PREF_FILE = "idj"
    private const val KEY_TV_MODE = "stv.ui.tvMode"
    const val MODE_AUTO = "auto"
    const val MODE_TV = "tv"
    const val MODE_MOBILE = "mobile"

    fun getMode(ctx: Context): String =
        ctx.getSharedPreferences(PREF_FILE, Context.MODE_PRIVATE).getString(KEY_TV_MODE, MODE_AUTO) ?: MODE_AUTO

    fun setMode(ctx: Context, mode: String) {
        ctx.getSharedPreferences(PREF_FILE, Context.MODE_PRIVATE).edit().putString(KEY_TV_MODE, mode).apply()
    }

    fun shouldRedirectToTv(ctx: Context, intent: Intent?): Boolean {
        val hasDebugQaIntent = intent != null && (
            intent.hasExtra("qaPage") ||
                intent.hasExtra("qaPanel") ||
                intent.hasExtra("qaKeepChrome") ||
                intent.hasExtra("route")
            )
        val uiMode = (ctx.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager)?.currentModeType
            ?: (ctx.resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK)
        val pm = ctx.packageManager
        @Suppress("DEPRECATION")
        val hasTelevision = pm.hasSystemFeature(PackageManager.FEATURE_TELEVISION)
        return resolveShouldUseTvUi(
            prefMode = getMode(ctx),
            uiModeType = uiMode,
            hasLeanback = pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK),
            hasTelevision = hasTelevision,
            hasTouchscreen = pm.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN),
            hasDebugQaIntent = hasDebugQaIntent,
        )
    }

    internal fun resolveShouldUseTvUi(
        prefMode: String?,
        uiModeType: Int,
        hasLeanback: Boolean,
        hasTelevision: Boolean,
        hasTouchscreen: Boolean,
        hasDebugQaIntent: Boolean = false,
    ): Boolean {
        if (hasDebugQaIntent) return false
        return when (prefMode) {
            MODE_TV -> true
            MODE_MOBILE -> false
            else -> uiModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
                hasLeanback ||
                hasTelevision ||
                !hasTouchscreen
        }
    }

    fun isTouchNonTvDevice(ctx: Context): Boolean {
        val uiMode = (ctx.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager)?.currentModeType
            ?: (ctx.resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK)
        val pm = ctx.packageManager
        @Suppress("DEPRECATION")
        val hasTelevision = pm.hasSystemFeature(PackageManager.FEATURE_TELEVISION)
        return resolveIsTouchNonTv(
            uiModeType = uiMode,
            hasLeanback = pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK),
            hasTelevision = hasTelevision,
            hasTouchscreen = pm.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN),
        )
    }

    internal fun resolveIsTouchNonTv(
        uiModeType: Int,
        hasLeanback: Boolean,
        hasTelevision: Boolean,
        hasTouchscreen: Boolean,
    ): Boolean = hasTouchscreen &&
        uiModeType != Configuration.UI_MODE_TYPE_TELEVISION &&
        !hasLeanback &&
        !hasTelevision

    fun switchToTvUi(ctx: Context) {
        setMode(ctx, MODE_TV)
        openTvActivity(ctx)
    }

    fun switchToMobileUi(ctx: Context) {
        setMode(ctx, MODE_MOBILE)
        val i = Intent(ctx, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        ctx.startActivity(i)
        (ctx as? Activity)?.finish()
    }

    fun openTvActivity(ctx: Context) {
        val i = Intent(ctx, TvActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        ctx.startActivity(i)
        (ctx as? Activity)?.finish()
    }
}
