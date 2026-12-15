package app.iduanju.tv

import android.view.KeyEvent
import androidx.test.platform.app.InstrumentationRegistry
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.test.ext.junit.rules.ActivityScenarioRule
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.IdjApp
import app.iduanju.debug.TvFixture
import app.iduanju.ui.UiEvidence
import app.iduanju.ui.player.PlayerPrefs
import app.iduanju.ui.tv.player.PLAYER_SPEEDS
import app.iduanju.ui.tv.TvActivity
import app.iduanju.tv.support.assertSingleFocus
import app.iduanju.tv.support.focusedTag
import app.iduanju.tv.support.hasTag
import app.iduanju.tv.support.press
import app.iduanju.tv.support.pressUntil
import app.iduanju.tv.support.textOf
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.ConcurrentLinkedQueue

/** 原型 keyboard-flow.test.mjs 的最小观看秒数与续播容差。 */
private const val MIN_WATCH_SECONDS = 4
private const val RESUME_TOLERANCE_MS = 1_500L
private const val PLAYBACK_TIMEOUT_MS = 15_000L
private const val MENU_PLAYBACK_SAMPLE_MS = 500L
private const val STEPS_TO_THE_RIGHT = 2
private val CARD_KEY = Regex("""discover:rank:[^:]+""")
private val EPISODE_KEY = Regex("""detail:ep:(\d+)""")
private typealias TvRule = AndroidComposeTestRule<ActivityScenarioRule<TvActivity>, TvActivity>

/** 主路径中跨步骤共享的状态。 */
private class Path(val ui: TvRule) {
    var cardKey = ""
    var episode = 0
    var savedMs = 0L
    val showId get() = cardKey.substringAfterLast(':')
}

/**
 * 电视端主路径（对应原型 tests/keyboard-flow.test.mjs，按同一顺序逐步断言）：
 * 找剧 → 选集 → 播放 → 返回 → 续看 → 逐级返回 → 首页继续观看。只用方向键、OK、返回。
 */
@RunWith(AndroidJUnit4::class)
class TvMainPathTest {
    @get:Rule val ui = createAndroidComposeRule<TvActivity>()

    private val library get() = IdjApp.instance.library

    @Before fun cleanLibrary() { library.clearHistory() }

    @After fun releasePlayer() { library.clearHistory() }

    private fun <T> step(name: String, block: () -> T): T {
        try {
            return block()
        } catch (e: AssertionError) {
            throw AssertionError("步骤「$name」失败：${e.message}（当前焦点 ${ui.focusedTag()}）", e)
        }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test
    fun mainPath() {
        val p = Path(ui)
        step("从首页经侧栏进入找剧") { enterDiscover(p.ui) }
        step("找剧中选一部剧进入详情") { openDetail(p) }
        step("在详情页选集并开始播放") { pickEpisodeAndPlay(p) }
        step("返回详情时焦点回到刚才那一集，进度已记录") { backAndCheckProgress(p) }
        step("续看：从主按钮继续，定位到上次的位置") { resume(p) }
        step("逐级返回：播放器 → 详情主按钮 → 找剧原卡片 → 侧栏") { backStepByStep(p) }
        step("首页「继续观看」出现刚看的剧") { homeContinueWatching(p) }
    }

    @Test
    fun railSwitchesTabsAndRetainsFocusUntilEnteringContent() {
        assertTrue(ui.focusedTag()?.startsWith("home:") == true)
        ui.press(Key.Back)
        assertEquals("rail:home", ui.focusedTag())
        ui.press(Key.DirectionDown)
        assertEquals("rail:discover", ui.focusedTag())
        assertTrue(ui.hasTag("discover:tab:rank"))
        ui.press(Key.DirectionRight)
        assertTrue(ui.focusedTag()?.startsWith("discover:") == true)
        ui.press(Key.Back)
        assertEquals("rail:discover", ui.focusedTag())
        ui.press(Key.Back)
        assertEquals("rail:home", ui.focusedTag())
        ui.press(Key.DirectionCenter)
        assertTrue(ui.focusedTag()?.startsWith("home:") == true)
    }

    @Test
    fun backupLinePlaysFromDetailAndPlayerCanSwitchBack() {
        val p = Path(ui)
        enterDiscover(ui)
        openDetail(p)
        val backupEpisode = TvFixture.BACKUP_ONLY_EPISODE
        try {
            // Give the main line a saved preference: the explicit detail choice must win.
            library.setPreferredLine(p.showId, TvFixture.PRIMARY_LINE_ID)
            step("从详情备用线路播放独有集数") {
                assertTrue("主线路不应显示第 $backupEpisode 集", !ui.hasTag("detail:ep:$backupEpisode"))
                ui.onNodeWithTag("detail:line:${TvFixture.BACKUP_LINE_ID}").performSemanticsAction(SemanticsActions.OnClick)
                ui.onNodeWithTag("detail:ep:$backupEpisode").performSemanticsAction(SemanticsActions.OnClick)
                awaitPlayingEpisode(backupEpisode, lineSize = 2)
            }
            step("播放器选集面板以当前线路打开，并切回主线路") {
                library.setPreferredLine(p.showId, null)
                ui.onNodeWithTag("player:episodes").performSemanticsAction(SemanticsActions.OnClick)
                ui.waitUntil(PLAYBACK_TIMEOUT_MS) { ui.hasTag("player-ep:ep:$backupEpisode") }
                assertTrue("播放器选集应默认显示备用线路", !ui.hasTag("player-ep:ep:1"))
                ui.onNodeWithTag("player-ep:line:${TvFixture.PRIMARY_LINE_ID}").performSemanticsAction(SemanticsActions.OnClick)
                ui.onNodeWithTag("player-ep:ep:1").performSemanticsAction(SemanticsActions.OnClick)
                awaitPlayingEpisode(1, lineSize = TvFixture.EPISODE_COUNT)
                assertEquals(TvFixture.PRIMARY_LINE_ID, library.preferredLine(p.showId))
            }
        } finally {
            library.setPreferredLine(p.showId, null)
        }
    }

    @Test
    fun escapeAndSystemBackDismissOneLayerAtATime() {
        val path = Path(ui)
        enterDiscover(ui)
        openDetail(path)
        ui.press(Key.DirectionCenter)
        awaitPlayingEpisode(1, lineSize = TvFixture.EPISODE_COUNT)
        ui.pressUntil(Key.DirectionRight, "倍速") { it == "player:speed" }
        ui.press(Key.DirectionCenter)
        val selected = "menu:speed:${PlayerPrefs.getSpeed(ui.activity)}"
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) { ui.hasTag(selected) }

        sendRemoteKey(KeyEvent.KEYCODE_ESCAPE)
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) { ui.focusedTag() == "player:speed" }
        ui.press(Key.DirectionCenter)
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) { ui.hasTag(selected) }
        sendRemoteKey(KeyEvent.KEYCODE_BACK)
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) { ui.focusedTag() == "player:speed" }
        ui.runOnUiThread { ui.activity.onBackPressedDispatcher.onBackPressed() }
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) { !ui.hasTag("player:toggle") }
        assertTrue("首次返回只收起播放控件", !ui.hasTag("detail:play"))

        sendRemoteKey(KeyEvent.KEYCODE_ESCAPE)
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) { ui.focusedTag() == "detail:play" }
        sendRemoteKey(KeyEvent.KEYCODE_ESCAPE)
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) { ui.focusedTag() == path.cardKey }
    }

    @Test
    fun playbackMenusKeepFocusOnTheCurrentRow() {
        val path = Path(ui)
        enterDiscover(ui)
        openDetail(path)
        ui.press(Key.DirectionCenter)
        awaitPlayingEpisode(1, lineSize = TvFixture.EPISODE_COUNT)

        ui.pressUntil(Key.DirectionRight, "倍速") { it == "player:speed" }
        val speed = PlayerPrefs.getSpeed(ui.activity)
        val faster = PLAYER_SPEEDS.getOrNull(PLAYER_SPEEDS.indexOf(speed) + 1)
        if (faster != null) {
            checkMenuFocus("player:speed", "menu:speed:$speed", "menu:speed:$faster", KeyEvent.KEYCODE_DPAD_DOWN)
        } else {
            val slower = PLAYER_SPEEDS[PLAYER_SPEEDS.lastIndex - 1]
            checkMenuFocus("player:speed", "menu:speed:$speed", "menu:speed:$slower", KeyEvent.KEYCODE_DPAD_UP)
        }
        ui.pressUntil(Key.DirectionRight, "画质") { it == "player:quality" }
        checkMenuFocus("player:quality", "menu:line:${TvFixture.PRIMARY_LINE_ID}", "menu:line:${TvFixture.BACKUP_LINE_ID}")
    }

    private fun checkMenuFocus(button: String, selected: String, next: String, direction: Int = KeyEvent.KEYCODE_DPAD_DOWN) {
        val focusEvents = ConcurrentLinkedQueue<String>()
        UiEvidence.onTvFocus = { key ->
            if (key.startsWith("menu:") || key == button) focusEvents.add(key)
        }
        sendRemoteKey(KeyEvent.KEYCODE_DPAD_CENTER)
        try {
            awaitFocusDuringPlayback(focusEvents, listOf(selected))
            sendRemoteKey(direction)
            ui.waitUntil(PLAYBACK_TIMEOUT_MS) { focusEvents.lastOrNull() == next }
            sendRemoteKey(KeyEvent.KEYCODE_DPAD_LEFT)
            sendRemoteKey(KeyEvent.KEYCODE_DPAD_RIGHT)
            awaitFocusDuringPlayback(focusEvents, listOf(selected, next))
            sendRemoteKey(KeyEvent.KEYCODE_BACK)
            ui.waitUntil(PLAYBACK_TIMEOUT_MS) { focusEvents.lastOrNull() == button }
        } finally {
            UiEvidence.onTvFocus = null
        }
        assertEquals(button, focusEvents.lastOrNull())
    }

    private fun awaitFocusDuringPlayback(events: ConcurrentLinkedQueue<String>, expected: List<String>) {
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) { events.lastOrNull() == expected.last() }
        val start = UiEvidence.playerPositionMs
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) {
            assertEquals(expected, events.toList())
            UiEvidence.playerPositionMs >= start + MENU_PLAYBACK_SAMPLE_MS
        }
    }

    private fun sendRemoteKey(keyCode: Int) {
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(keyCode)
    }

    private fun awaitPlayingEpisode(episode: Int, lineSize: Int) {
        val label = hasText("第${episode}集 · 共 $lineSize 集", substring = true)
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) {
            ui.onAllNodes(label).fetchSemanticsNodes().isNotEmpty() &&
                UiEvidence.playerPlaying && UiEvidence.playerPositionMs > 1_000L
        }
    }

    private fun enterDiscover(ui: TvRule) {
        ui.pressUntil(Key.DirectionLeft, "进入侧栏") { it.startsWith("rail:") }
        ui.pressUntil(Key.DirectionDown, "侧栏「找剧」") { it == "rail:discover" }
        assertTrue("按 OK 前应已切换到找剧", ui.hasTag("discover:tab:rank"))
        assertEquals("自动切换后焦点应留在侧栏", "rail:discover", ui.focusedTag())
        ui.press(Key.DirectionCenter)
        assertTrue("Enter 后焦点应进入找剧内容区，实际 ${ui.focusedTag()}", ui.focusedTag()?.startsWith("discover:") == true)
        ui.assertSingleFocus("找剧")
    }

    private fun openDetail(p: Path) {
        p.cardKey = p.ui.pressUntil(Key.DirectionDown, "找剧里的剧集卡片") { CARD_KEY.matches(it) }
        p.ui.press(Key.DirectionCenter)
        assertEquals("详情页初始焦点应在主按钮", "detail:play", p.ui.focusedTag())
        assertTrue("主按钮应为「开始播放」，实际 ${p.ui.textOf("detail:play")}", p.ui.textOf("detail:play")?.contains("开始播放") == true)
    }

    private fun pickEpisodeAndPlay(p: Path) {
        p.ui.pressUntil(Key.DirectionDown, "选集网格") { EPISODE_KEY.matches(it) }
        repeat(STEPS_TO_THE_RIGHT) { p.ui.press(Key.DirectionRight) }
        val key = p.ui.focusedTag().orEmpty()
        p.episode = EPISODE_KEY.find(key)?.groupValues?.get(1)?.toIntOrNull() ?: 0
        assertTrue("右移两格后应选中靠后的集数，实际 $key", p.episode > 1)
        p.ui.press(Key.DirectionCenter)
        p.ui.waitUntil(PLAYBACK_TIMEOUT_MS) { p.ui.focusedTag() == "player:toggle" }
        p.ui.waitUntil(PLAYBACK_TIMEOUT_MS) { UiEvidence.playerPositionMs > MIN_WATCH_SECONDS * 1_000L }
    }

    private fun backAndCheckProgress(p: Path) {
        p.ui.pressUntil(Key.Back, "退出播放器") { it.startsWith("detail:") }
        assertEquals("应恢复到进入播放器前的选集格", "detail:ep:${p.episode}", p.ui.focusedTag())
        val progress = library.progress(p.showId)
        assertNotNull("进度应已记录", progress)
        assertEquals("进度记录：$progress", p.episode, progress?.episodeNumber)
        assertTrue("进度应超过 3 秒，实际 ${progress?.seconds}", (progress?.seconds ?: 0.0) > MIN_WATCH_SECONDS - 1.0)
        p.savedMs = ((progress?.seconds ?: 0.0) * 1_000L).toLong()
        assertTrue("主按钮应显示继续第 ${p.episode} 集，实际 ${p.ui.textOf("detail:play")}", p.ui.textOf("detail:play")?.contains("继续第 ${p.episode} 集") == true)
        p.ui.assertSingleFocus("详情")
    }

    private fun resume(p: Path) {
        p.ui.pressUntil(Key.DirectionUp, "主按钮") { it == "detail:play" }
        p.ui.press(Key.DirectionCenter)
        // 电视端在首帧后提示「已从 mm:ss 继续播放第 N 集」；提示只停留 2.6 秒，先等它再核对位置
        val notice = androidx.compose.ui.test.hasText("继续播放", substring = true)
        p.ui.waitUntil(PLAYBACK_TIMEOUT_MS) { p.ui.onAllNodes(notice).fetchSemanticsNodes().isNotEmpty() }
        p.ui.waitUntil(PLAYBACK_TIMEOUT_MS) { UiEvidence.playerPositionMs >= p.savedMs - RESUME_TOLERANCE_MS }
    }

    private fun homeContinueWatching(p: Path) {
        p.ui.pressUntil(Key.DirectionUp, "侧栏「首页」") { it == "rail:home" }
        p.ui.press(Key.DirectionCenter)
        p.ui.waitUntil(PLAYBACK_TIMEOUT_MS) { p.ui.hasTag("home:continue:${p.showId}") }
        assertTrue("继续观看货架应包含刚看的剧", p.ui.hasTag("home:continue:${p.showId}"))
    }

    private fun backStepByStep(p: Path) {
        p.ui.pressUntil(Key.Back, "退回详情") { it.startsWith("detail:") }
        assertEquals("detail:play", p.ui.focusedTag())
        p.ui.press(Key.Back)
        assertEquals("应回到找剧里进入详情前的那张卡", p.cardKey, p.ui.focusedTag())
        p.ui.press(Key.Back)
        assertEquals("一级页再按返回应回到侧栏当前 Tab", "rail:discover", p.ui.focusedTag())
    }
}
