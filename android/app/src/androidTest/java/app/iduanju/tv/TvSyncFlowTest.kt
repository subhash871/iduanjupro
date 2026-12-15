package app.iduanju.tv

import androidx.compose.ui.input.key.Key
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.IdjApp
import app.iduanju.data.AppBackup
import app.iduanju.ui.UiEvidence
import app.iduanju.ui.tv.TvActivity
import app.iduanju.tv.support.MockWebDav
import app.iduanju.tv.support.focusedTag
import app.iduanju.tv.support.hasTag
import app.iduanju.tv.support.navigateTo
import app.iduanju.tv.support.press
import app.iduanju.tv.support.pressUntil
import app.iduanju.tv.support.textOf
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 原型 sync-flow.test.mjs 的常量：模拟云端里「另一台设备」的进度《样例短剧·贰》第 12 集 0:35。 */
private const val PEER_SHOW_ID = "ui-tv-2"
private const val PEER_TITLE = "样例短剧·贰"
private const val PEER_EPISODE = 12
private const val PEER_POSITION_SECONDS = 35.0
private const val CLIP_DURATION_SECONDS = 60.0
private const val RESUME_TOLERANCE_MS = 1_500L
private const val PLAYBACK_TIMEOUT_MS = 15_000L
private const val USERNAME = "demo@tv.com"
private const val PASSWORD = "pass"
private const val SYNC_TIMEOUT_MS = 6_000L
private const val CONNECTED_STATUS = "WebDAV 连接正常"
/** 另一台设备的记录须比本机清空历史留下的删除墓碑新，否则按「删除不回流」规则不会合并（§4 第 14 条）。 */
private const val PEER_CLOCK_SKEW_MS = 1_000L

/**
 * 电视端同步流程（对应原型 tests/sync-flow.test.mjs 的 7 个用例，按同一顺序逐步断言）：
 * 我的 → 配置 WebDAV → 双向同步拉到对端进度 → 电视续播 → 返回恢复焦点 → 上传 → 开启自动同步。
 * WebDAV 服务器用 OkHttp MockWebServer 在插桩进程内模拟，不使用 Docker。
 */
@RunWith(AndroidJUnit4::class)
class TvSyncFlowTest {
    @get:Rule val ui = createAndroidComposeRule<TvActivity>()
    private val sync get() = IdjApp.instance.webdav
    private val library get() = IdjApp.instance.library
    private lateinit var dav: MockWebDav

    @Before fun setUp() {
        library.clearHistory()
        library.clearFavorites()
        sync.clearConfig()
        dav = MockWebDav(USERNAME, PASSWORD)
        dav.seed(cloudSnapshot())
    }

    @After fun tearDown() {
        sync.clearConfig()
        library.clearHistory()
        dav.shutdown()
    }

    private fun step(name: String, block: () -> Unit) {
        try {
            block()
        } catch (e: AssertionError) {
            throw AssertionError("步骤「$name」失败：${e.message}（当前焦点 ${ui.focusedTag()}）", e)
        }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test
    fun syncFlow() {
        step("从「我的」进入 WebDAV 多端同步，状态为未配置") { enterSyncPage() }
        step("快捷填充地址，用屏幕键盘填账号与密码") { configureCredentials() }
        step("测试并保存，再立即双向同步，拉到另一台设备的进度") { testAndSync() }
        step("从合并记录直接续播：电视接着另一台设备的进度看") { resumeFromPulled() }
        step("返回同步页焦点恢复到那条合并记录，进度改由电视记录") { backRestoresFocus() }
        step("仅上传后，云端拿到电视的最新进度") { pushOnly() }
        step("开启自动同步后返回「我的」，状态同步更新") { enableAutoSync() }
    }

    @Test
    fun textEntryKeepsDirectionalFocusAndRestoresFieldOnBack() {
        enterSyncPage()
        ui.navigateTo("sync:field:serverUrl")
        ui.press(Key.DirectionCenter)
        val field = ui.onNodeWithTag("text:field")
        field.assertIsFocused()
        ui.press(Key.DirectionCenter)
        field.assert(hasSetTextAction())
        ui.press(Key.DirectionDown)
        val snippet = ui.focusedTag()
        assertTrue("方向键应将焦点留在快捷片段，实际 $snippet", snippet?.startsWith("text:snippet:") == true)
        field.assert(!hasSetTextAction())
        ui.navigateTo("text:field")
        ui.press(Key.DirectionCenter)
        field.assert(hasSetTextAction())
        ui.press(Key.Back)
        field.assertIsFocused().assert(!hasSetTextAction())
    }

    private fun enterSyncPage() {
        ui.pressUntil(Key.DirectionLeft, "进入侧栏") { it.startsWith("rail:") }
        ui.pressUntil(Key.DirectionDown, "侧栏「我的」") { it == "rail:mine" }
        ui.press(Key.DirectionCenter)
        ui.navigateTo("mine:row:webdav")
        assertTrue("入口行应显示未配置，实际 ${ui.textOf("mine:row:webdav")}", ui.textOf("mine:row:webdav")?.contains("未配置") == true)
        ui.press(Key.DirectionCenter)
        assertEquals("未配置时初始焦点在坚果云快捷填充", "sync:preset:jianguoyun", ui.focusedTag())
    }

    private fun configureCredentials() {
        ui.press(Key.DirectionCenter)
        waitForToast("坚果云")
        // 快捷填充写入的是坚果云地址；测试把地址改成进程内模拟服务器，账号与密码仍用屏幕键盘逐字输入
        sync.serverURL = dav.start()
        sync.saveConfig()
        ui.navigateTo("sync:field:username")
        ui.press(Key.DirectionCenter)
        val field = ui.onNodeWithTag("text:field")
        ui.press(Key.DirectionCenter)
        field.performTextReplacement(USERNAME)
        field.performImeAction()
        ui.navigateTo("sync:field:password")
        ui.press(Key.DirectionCenter)
        typeWithKeyboard(PASSWORD)
        assertEquals(USERNAME, sync.username)
        assertEquals(PASSWORD, sync.password)
        assertEquals(dav.server.url("/dav/").toString(), sync.serverURL)
    }

    /** 逐字用屏幕键盘输入，最后按「完成」。 */
    private fun typeWithKeyboard(text: String) {
        text.forEach { ch -> ui.navigateTo("text:key:$ch"); ui.press(Key.DirectionCenter) }
        ui.navigateTo("text:done")
        ui.press(Key.DirectionCenter)
        ui.waitUntil(SYNC_TIMEOUT_MS) { ui.focusedTag()?.startsWith("sync:") == true }
    }

    private fun testAndSync() {
        ui.navigateTo("sync:test")
        ui.press(Key.DirectionCenter)
        waitForToast("WebDAV 连接正常")
        // 测试连接结束才允许点同步：否则按钮仍处于 busy 禁用态，点击会被吞掉
        ui.waitUntil(SYNC_TIMEOUT_MS) { sync.busy == null }
        assertTrue("测试连接后应已是已配置状态", sync.isConfigured)
        ui.navigateTo("sync:now")
        assertEquals("点同步前焦点应在主按钮", "sync:now", ui.focusedTag())
        ui.press(Key.DirectionCenter)
        // 先等状态改写：UI 会因 busy 禁用按钮而丢焦点，用 toast 计时不可靠
        val changed = runCatching { ui.waitUntil(SYNC_TIMEOUT_MS) { sync.lastStatus != CONNECTED_STATUS } }
        println("SYNC_V2_FLOW lastStatus=${sync.lastStatus} busy=${sync.busy} changed=${changed.isSuccess} focus=${ui.focusedTag()}")
        assertTrue(
            "同步未开始或未完成：lastStatus=${sync.lastStatus}，busy=${sync.busy}，result=${ui.textOf("sync:result")}，requests=${dav.requests}",
            changed.isSuccess,
        )
        assertTrue("同步结果异常：${sync.lastStatus}", sync.lastStatus.orEmpty().contains("双向合并完成"))
        val progress = library.progress(PEER_SHOW_ID)
        assertEquals("拉下来的进度应是第 $PEER_EPISODE 集", PEER_EPISODE, progress?.episodeNumber)
        assertTrue("「最近一次从云端合并」应列出另一台设备的进度", hasFocusable("sync:pulled:$PEER_SHOW_ID"))
    }

    private fun resumeFromPulled() {
        ui.navigateTo("sync:pulled:$PEER_SHOW_ID")
        ui.press(Key.DirectionCenter)
        val floor = (PEER_POSITION_SECONDS * 1_000L - RESUME_TOLERANCE_MS).toLong()
        ui.waitUntil(PLAYBACK_TIMEOUT_MS) { UiEvidence.playerPositionMs >= floor }
        val now = library.progress(PEER_SHOW_ID)
        assertEquals(PEER_EPISODE, now?.episodeNumber)
        waitForToast("继续播放")
    }

    private fun backRestoresFocus() {
        ui.pressUntil(Key.Back, "退出播放器") { it.startsWith("sync:") }
        assertEquals("sync:pulled:$PEER_SHOW_ID", ui.focusedTag())
        val progress = library.progress(PEER_SHOW_ID)
        assertTrue("进度应改由电视记录，实际 ${progress?.seconds}", (progress?.seconds ?: 0.0) >= PEER_POSITION_SECONDS - RESUME_TOLERANCE_MS / 1_000.0)
    }

    private fun pushOnly() {
        ui.navigateTo("sync:push")
        ui.press(Key.DirectionCenter)
        waitForToast("已上传到云端")
        val cloud = cloudProgress()
        assertEquals("云端进度应与电视一致", library.progress(PEER_SHOW_ID)?.updatedAt, cloud?.optLong("updatedAtMs"))
    }

    private fun enableAutoSync() {
        ui.navigateTo("sync:auto")
        ui.press(Key.DirectionCenter)
        assertTrue(sync.autoSync)
        ui.press(Key.Back)
        assertEquals("返回「我的」应回到入口行", "mine:row:webdav", ui.focusedTag())
        assertTrue("入口行应显示自动同步状态，实际 ${ui.textOf("mine:row:webdav")}", ui.textOf("mine:row:webdav")?.contains("自动") == true)
    }

    private fun waitForToast(pattern: String) {
        val regex = Regex(pattern)
        try {
            ui.waitUntil(SYNC_TIMEOUT_MS) { ui.textOf("toast")?.let { regex.containsMatchIn(it) } == true }
        } catch (e: androidx.compose.ui.test.ComposeTimeoutException) {
            val status = sync.lastStatus
            val busy = sync.busy
            throw AssertionError("等待提示 /$pattern/ 超时，当前提示=${ui.textOf("toast")}，结果=${ui.textOf("sync:result")}，lastStatus=$status，busy=$busy", e)
        }
    }

    private fun hasFocusable(key: String): Boolean = ui.hasTag(key)

    /** 云端初始文件：用 AppBackup 的归档格式封装一份便携 JSON，带另一台设备的进度。 */
    private fun cloudSnapshot(): ByteArray {
        val progress = MockWebDav.progressJson(PEER_SHOW_ID, PEER_TITLE, PEER_EPISODE, PEER_POSITION_SECONDS, CLIP_DURATION_SECONDS, System.currentTimeMillis() + PEER_CLOCK_SKEW_MS)
        val portable = JSONObject().put("progress", org.json.JSONArray().put(progress)).put("progressMeta", JSONObject())
            .put("favorites", org.json.JSONArray()).put("favoritesMeta", JSONObject()).put("searchHistory", org.json.JSONArray()).put("searchHistoryMeta", JSONObject())
        val json = JSONObject().put("magic", AppBackup.MAGIC_STRING).put("portable", portable).toString().toByteArray(Charsets.UTF_8)
        return AppBackup.encodeArchive(json)
    }

    /** 云端文件里该剧的进度记录：v2 分片优先，未迁移时回退 v1 文件。 */
    private fun cloudProgress(): JSONObject? {
        val root = dav.v2Archive() ?: run {
            val bytes = dav.cloudFile() ?: return null
            JSONObject(String(AppBackup.decodeArchive(bytes), Charsets.UTF_8))
        }
        val arr = root.optJSONObject("portable")?.optJSONArray("progress") ?: return null
        return (0 until arr.length()).map(arr::getJSONObject).firstOrNull { it.optString("sid") == PEER_SHOW_ID }
    }
}
