package app.iduanju.tv

import androidx.compose.ui.input.key.Key
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.ui.tv.TvActivity
import app.iduanju.tv.support.focusedTag
import app.iduanju.tv.support.press
import app.iduanju.tv.support.pressUntil
import app.iduanju.tv.support.textOf
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 验证自绘搜索键盘与中文系统输入共用查询内容。 */
@RunWith(AndroidJUnit4::class)
class TvSystemInputTest {
    @get:Rule val ui = createAndroidComposeRule<TvActivity>()

    @Test
    fun searchKeepsSystemInputAlongsideCustomKeyboard() {
        enterSearch()
        ui.onNodeWithTag("search:keyboard").assertExists()
        ui.press(Key.DirectionUp)
        assertEquals("search:field", ui.focusedTag())
        ui.press(Key.DirectionCenter)
        val field = ui.onNodeWithTag("search:field").assert(hasSetTextAction())
        field.performTextClearance()
        field.performTextInput(SEARCH_QUERY)
        val value = field.fetchSemanticsNode().config[SemanticsProperties.EditableText]
        assertEquals(SEARCH_QUERY, value.text)
        field.performImeAction()
        ui.waitUntil(INPUT_TIMEOUT_MS) { ui.focusedTag() == "search:field" }
        assertEquals(SEARCH_QUERY, ui.textOf("search:field"))
        ui.press(Key.DirectionCenter)
        ui.onNodeWithTag("search:field").assert(hasSetTextAction())
        ui.press(Key.Back)
        ui.waitUntil(INPUT_TIMEOUT_MS) { ui.focusedTag() == "search:field" }
        assertEquals(SEARCH_QUERY, ui.textOf("search:field"))
    }

    @Test
    fun remoteEditsQueryWithoutMovingKeyboardFocus() {
        enterSearch()
        ui.press(Key.DirectionCenter)
        assertEquals("A", ui.textOf("search:field"))
        assertEquals("search:key:A", ui.focusedTag())
        ui.press(Key.DirectionRight)
        assertEquals("search:key:B", ui.focusedTag())
        ui.press(Key.DirectionCenter)
        assertEquals("AB", ui.textOf("search:field"))
        ui.pressUntil(Key.DirectionDown, "键盘清空键") { it == "search:key:clear" }
        ui.press(Key.DirectionRight)
        assertEquals("search:key:backspace", ui.focusedTag())
        ui.press(Key.DirectionCenter)
        assertEquals("A", ui.textOf("search:field"))
        ui.press(Key.DirectionLeft)
        ui.press(Key.DirectionCenter)
        assertEquals("搜索短剧 / 演员", ui.textOf("search:field"))
        assertEquals("search:key:clear", ui.focusedTag())
    }

    @Test
    fun movingUpKeepsCurrentKeyboardColumn() {
        enterSearch()
        ui.press(Key.DirectionDown)
        assertEquals("search:key:G", ui.focusedTag())
        ui.press(Key.DirectionRight)
        assertEquals("search:key:H", ui.focusedTag())
        ui.press(Key.DirectionUp)
        assertEquals("search:key:B", ui.focusedTag())
    }

    private fun enterSearch() {
        ui.pressUntil(Key.DirectionLeft, "进入侧栏") { it.startsWith("rail:") }
        ui.pressUntil(Key.DirectionUp, "侧栏搜索") { it == "rail:search" }
        ui.press(Key.DirectionCenter)
        ui.waitUntil(INPUT_TIMEOUT_MS) { ui.focusedTag() == "search:key:A" }
    }

    private companion object {
        const val SEARCH_QUERY = "系统输入法"
        const val INPUT_TIMEOUT_MS = 3_000L
    }
}
