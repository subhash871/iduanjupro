package app.iduanju.tv

import android.view.KeyEvent as NativeKeyEvent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.input.key.KeyEvent
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.ui.tv.focus.TvFocusNode
import app.iduanju.ui.tv.focus.TvFocusRegistry
import app.iduanju.ui.tv.focus.TvFocusScope
import app.iduanju.ui.tv.focus.TvKeyDispatcher
import app.iduanju.ui.tv.focus.TvKeyHooks
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TvKeyDispatcherTest {
    private val registry = TvFocusRegistry()
    private val hooks = TvKeyHooks()
    private val dispatcher = TvKeyDispatcher(registry, hooks, { null }, { false })

    @Test
    fun forwardsBothHalvesOfUnhandledKeys() {
        for (code in listOf(NativeKeyEvent.KEYCODE_DPAD_CENTER, NativeKeyEvent.KEYCODE_DPAD_RIGHT, NativeKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)) {
            assertFalse(preview(NativeKeyEvent.ACTION_DOWN, code))
            assertFalse(preview(NativeKeyEvent.ACTION_UP, code))
        }
    }

    @Test
    fun singleOkActivatesOnceEvenWhenOpeningTextInput() {
        val scope = TvFocusScope()
        registry.activeScope = scope
        var activations = 0
        val node = TvFocusNode("field", null, emptyMap(), FocusRequester(), scope, null)
        node.onClick = { activations++; hooks.isTextInputActive = true }
        registry.register(node)
        registry.noteFocused(node.key)

        assertTrue(preview(NativeKeyEvent.ACTION_DOWN))
        assertTrue(preview(NativeKeyEvent.ACTION_DOWN, repeat = 1))
        assertTrue(preview(NativeKeyEvent.ACTION_UP))
        assertEquals(1, activations)
        assertFalse(preview(NativeKeyEvent.ACTION_DOWN))
        assertFalse(preview(NativeKeyEvent.ACTION_UP))
    }

    private fun preview(action: Int, code: Int = NativeKeyEvent.KEYCODE_DPAD_CENTER, repeat: Int = 0): Boolean {
        val event = KeyEvent(NativeKeyEvent(0, 0, action, code, repeat))
        return dispatcher.preview(event) { error("意外收到返回键") }
    }
}
