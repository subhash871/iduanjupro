package app.iduanju.ui.tv

import android.content.res.Configuration
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TvModePrefsTest {
    @Test
    fun autoModeDetectsTelevisionAndNonTouchBoxesWithoutAffectingPhones() {
        // Normal phone: touchscreen present, non-TV uiMode
        assertFalse(
            TvModePrefs.resolveShouldUseTvUi(
                prefMode = TvModePrefs.MODE_AUTO,
                uiModeType = Configuration.UI_MODE_TYPE_NORMAL,
                hasLeanback = false,
                hasTelevision = false,
                hasTouchscreen = true,
            ),
        )

        // Android 6 non-Leanback TV box: UI_MODE_TYPE_NORMAL + no touchscreen
        assertTrue(
            TvModePrefs.resolveShouldUseTvUi(
                prefMode = TvModePrefs.MODE_AUTO,
                uiModeType = Configuration.UI_MODE_TYPE_NORMAL,
                hasLeanback = false,
                hasTelevision = false,
                hasTouchscreen = false,
            ),
        )

        // Standard Android TV launched from a third-party launcher
        assertTrue(
            TvModePrefs.resolveShouldUseTvUi(
                prefMode = TvModePrefs.MODE_AUTO,
                uiModeType = Configuration.UI_MODE_TYPE_TELEVISION,
                hasLeanback = false,
                hasTelevision = true,
                hasTouchscreen = true,
            ),
        )
    }

    @Test
    fun explicitUserOverrideAndDebugQaExtraTakePrecedence() {
        assertTrue(
            TvModePrefs.resolveShouldUseTvUi(
                prefMode = TvModePrefs.MODE_TV,
                uiModeType = Configuration.UI_MODE_TYPE_NORMAL,
                hasLeanback = false,
                hasTelevision = false,
                hasTouchscreen = true,
            ),
        )
        assertFalse(
            TvModePrefs.resolveShouldUseTvUi(
                prefMode = TvModePrefs.MODE_MOBILE,
                uiModeType = Configuration.UI_MODE_TYPE_TELEVISION,
                hasLeanback = true,
                hasTelevision = true,
                hasTouchscreen = false,
            ),
        )
        assertFalse(
            TvModePrefs.resolveShouldUseTvUi(
                prefMode = TvModePrefs.MODE_TV,
                uiModeType = Configuration.UI_MODE_TYPE_TELEVISION,
                hasLeanback = true,
                hasTelevision = true,
                hasTouchscreen = false,
                hasDebugQaIntent = true,
            ),
        )
    }
}
