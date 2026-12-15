package app.iduanju.ui.tv

import androidx.compose.ui.focus.FocusRequester
import app.iduanju.ui.tv.focus.TvFocusNode
import app.iduanju.ui.tv.focus.TvFocusRegistry
import app.iduanju.ui.tv.focus.TvFocusScope
import app.iduanju.ui.tv.focus.activateByTap
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TvFocusTouchActivationTest {
    @Test
    fun enabledTapInvokesClickEvenWhenFocusCannotTransfer() {
        val registry = TvFocusRegistry()
        val scope = TvFocusScope()
        registry.activeScope = scope
        val node = TvFocusNode("mine:row:mobile", null, emptyMap(), FocusRequester(), scope, null)
        registry.register(node)
        var clicks = 0

        val activated = registry.activateByTap("mine:row:mobile", enabled = true) { clicks++ }

        assertTrue(activated)
        assertEquals(1, clicks)
    }

    @Test
    fun disabledTapDoesNotInvokeClick() {
        val registry = TvFocusRegistry()
        var clicks = 0

        val activated = registry.activateByTap("mine:row:mobile", enabled = false) { clicks++ }

        assertFalse(activated)
        assertEquals(0, clicks)
    }

    @Test
    fun touchExitPillShowsOnlyOnTouchNonTvDevices() {
        assertTrue(
            TvModePrefs.resolveIsTouchNonTv(
                uiModeType = android.content.res.Configuration.UI_MODE_TYPE_NORMAL,
                hasLeanback = false,
                hasTelevision = false,
                hasTouchscreen = true,
            ),
        )
        assertFalse(
            TvModePrefs.resolveIsTouchNonTv(
                uiModeType = android.content.res.Configuration.UI_MODE_TYPE_TELEVISION,
                hasLeanback = true,
                hasTelevision = true,
                hasTouchscreen = false,
            ),
        )
        assertFalse(
            TvModePrefs.resolveIsTouchNonTv(
                uiModeType = android.content.res.Configuration.UI_MODE_TYPE_NORMAL,
                hasLeanback = false,
                hasTelevision = false,
                hasTouchscreen = false,
            ),
        )
    }
}
