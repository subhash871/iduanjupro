package app.iduanju.ui.player

import org.junit.Assert.assertEquals
import org.junit.Test

class PlayerGesturesTest {
    @Test
    fun portraitReservesMiddleSixtyPercentForEpisodeSwipe() {
        val portraitEdge = playerAdjustEdgeFraction(isLandscape = false)
        assertEquals(0.20f, portraitEdge, 0.0001f)
        assertEquals(0.60f, 1f - portraitEdge * 2f, 0.0001f)

        val landscapeEdge = playerAdjustEdgeFraction(isLandscape = true)
        assertEquals(0.20f, landscapeEdge, 0.0001f)
        assertEquals(0.60f, 1f - landscapeEdge * 2f, 0.0001f)
    }
}
