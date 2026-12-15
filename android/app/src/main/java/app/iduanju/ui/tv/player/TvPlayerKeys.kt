package app.iduanju.ui.tv.player

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.input.key.KeyEvent
import app.iduanju.ui.player.PlayerSession
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.TvKeys
import app.iduanju.ui.tv.focus.TvFocusRegistry

/** 遥控器快进 / 快退的步长（开发说明 §4 第 9 条）。 */
const val SEEK_STEP_MS = 10_000L
/** 控件无操作后自动隐藏的时间（开发说明 §4 第 10 条）。 */
const val CHROME_HIDE_MS = 5_000L
/** 进度条的焦点 key。 */
const val SEEK_KEY = "player:seek"

/**
 * 播放器的按键分流与控件显隐（原型 js/screens/player.js）：
 * 控件隐藏时 ←/→ 快退 / 快进 10 秒、OK 播放 / 暂停、↑/↓ 唤出控件；
 * 控件可见且焦点在进度条上时 ←/→ 拖动进度；媒体键始终生效。
 */
@Stable
class TvPlayerKeys(private val session: PlayerSession, private val registry: TvFocusRegistry) {
    var isChromeVisible by mutableStateOf(true)
        private set
    /** 每次按键递增，用来重新开始 5 秒自动隐藏计时。 */
    var actionTick by mutableIntStateOf(0)
        private set

    var lastChromeFocus: String? = null
        private set
    private var nextChromeFocus: String? = null

    fun takeChromeFocus(): String? = nextChromeFocus.also { nextChromeFocus = null }

    fun showChrome() {
        isChromeVisible = true
    }

    fun hideChrome() {
        if (isChromeVisible) lastChromeFocus = registry.currentKey
        isChromeVisible = false
    }

    /** 页面优先处理的按键；返回 true 表示已消费。 */
    fun handleKey(event: KeyEvent): Boolean {
        val key = TvKeys.from(event) ?: return false
        if (!TvKeys.isKeyDown(event)) return key != TvKey.Back
        if (key == TvKey.Back) return false
        if (session.error != null) return false
        if (handleMediaKey(key)) return true
        val wasHidden = !isChromeVisible
        actionTick++
        showChrome()
        if (wasHidden) return handleHiddenKey(key)
        val move = key as? TvKey.Move ?: return false
        return registry.currentKey == SEEK_KEY && seekKey(move)
    }

    private fun handleMediaKey(key: TvKey): Boolean = when (key) {
        TvKey.MediaPlayPause -> { session.togglePlay(); true }
        TvKey.MediaFastForward -> { seekBy(SEEK_STEP_MS); true }
        TvKey.MediaRewind -> { seekBy(-SEEK_STEP_MS); true }
        else -> false
    }

    private fun handleHiddenKey(key: TvKey): Boolean = when (key) {
        is TvKey.Move -> {
            val step = when (key.direction) {
                TvKey.Direction.Right -> SEEK_STEP_MS
                TvKey.Direction.Left -> -SEEK_STEP_MS
                else -> 0L
            }
            if (step != 0L) {
                nextChromeFocus = SEEK_KEY
                seekBy(step)
            }
            true
        }
        TvKey.Ok -> { session.togglePlay(); true }
        else -> false
    }

    private fun seekKey(move: TvKey.Move): Boolean {
        val step = when (move.direction) {
            TvKey.Direction.Right -> SEEK_STEP_MS
            TvKey.Direction.Left -> -SEEK_STEP_MS
            else -> return false
        }
        seekBy(step)
        return true
    }

    private fun seekBy(deltaMs: Long) {
        if (session.clock.dur > 0L) session.seekBy(deltaMs)
        showChrome()
    }

    /** 返回键：控件可见时先收起，再按一次才退出播放器。 */
    fun handleBack(): Boolean {
        if (!isChromeVisible || session.error != null) return false
        hideChrome()
        return true
    }
}
