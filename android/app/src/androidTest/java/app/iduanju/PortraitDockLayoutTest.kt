package app.iduanju

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.ui.player.PortraitDockRow
import app.iduanju.ui.theme.IdjTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Verifies the portrait player dock keeps the fullscreen toggle visible on narrow phones and scaled fonts. */
@RunWith(AndroidJUnit4::class)
class PortraitDockLayoutTest {
    @get:Rule
    val ui = createComposeRule()

    @Test
    fun narrowWidthAndLargeFontKeepFullscreenButtonIntact() {
        val dockWidthDp = 324.dp // 360dp phone minus BottomConsole horizontal padding (14dp + 4dp) * 2
        ui.setContent {
            val baseDensity = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(baseDensity.density, fontScale = 1.35f)) {
                IdjTheme(dark = true) {
                    Box(Modifier.width(dockWidthDp)) {
                        PortraitDockRow(
                            playing = true,
                            epPillText = "第 100/120 集",
                            episodesActive = false,
                            speedLabel = "1.25×",
                            speedActive = true,
                            danmakuCapable = true,
                            danmakuOn = true,
                            enabled = true,
                            canToggleOrientation = true,
                            onTogglePlay = {},
                            onEpisodes = {},
                            onSpeed = {},
                            onDanmaku = {},
                            onOrientation = {},
                        )
                    }
                }
            }
        }
        ui.waitForIdle()
        val danmakuNode = ui.onNodeWithContentDescription("关闭弹幕")
        val fullscreenNode = ui.onNodeWithContentDescription("横屏全屏")
        danmakuNode.assertIsDisplayed()
        fullscreenNode.assertIsDisplayed()

        val density = ui.density.density
        val bounds = fullscreenNode.fetchSemanticsNode().boundsInRoot
        assertTrue("Expected full 38dp width, got ${bounds.width / density}dp", bounds.width >= 37.5f * density)
        assertTrue("Expected fullscreen button inside 324dp dock, right=${bounds.right / density}dp", bounds.right <= 324.5f * density)
    }
}
