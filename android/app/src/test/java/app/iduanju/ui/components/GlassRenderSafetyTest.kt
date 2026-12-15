package app.iduanju.ui.components

import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class GlassRenderSafetyTest {

    @Before
    fun setUp() {
        GlassRenderSafety.resetForTest()
    }

    @After
    fun tearDown() {
        GlassRenderSafety.resetForTest()
    }

    @Test
    fun freshLaunchStartsInNormalModeAndArmsProbe() {
        val key = "Xiaomi/rothko/rothko:16/WNNCNXM.C11|115"
        val decision = GlassRenderSafety.evaluateLaunchState(
            currentBuildKey = key,
            savedSafeBuildKey = null,
            savedProbeInFlight = false,
            savedProbeBuildKey = null,
        )
        assertFalse(decision.safeModeActive)
        assertFalse(decision.trippedFromPreviousCrash)
        assertTrue(GlassRenderSafety.shouldArmStartupProbe(key, decision.safeModeActive, verifiedBuildKey = null))
    }

    @Test
    fun previousColdStartCrashDuringProbeTripsSafeModeImmediately() {
        val key = "Xiaomi/rothko/rothko:16/WNNCNXM.C11|115"
        val decision = GlassRenderSafety.evaluateLaunchState(
            currentBuildKey = key,
            savedSafeBuildKey = null,
            savedProbeInFlight = true,
            savedProbeBuildKey = key,
        )
        assertTrue(decision.safeModeActive)
        assertTrue(decision.trippedFromPreviousCrash)
        assertFalse(GlassRenderSafety.shouldArmStartupProbe(key, decision.safeModeActive, verifiedBuildKey = null))
    }

    @Test
    fun subsequentLaunchOnSameBuildStaysInSafeModeWithoutRetrippingFlag() {
        val key = "Xiaomi/rothko/rothko:16/WNNCNXM.C11|115"
        val decision = GlassRenderSafety.evaluateLaunchState(
            currentBuildKey = key,
            savedSafeBuildKey = key,
            savedProbeInFlight = false,
            savedProbeBuildKey = null,
        )
        assertTrue(decision.safeModeActive)
        assertFalse(decision.trippedFromPreviousCrash)
    }

    @Test
    fun osOrAppUpgradeClearsOldSafeModeAndReProbes() {
        val oldKey = "Xiaomi/rothko/rothko:16/WNNCNXM.C11|115"
        val newOsKey = "Xiaomi/rothko/rothko:16/WNNCNXM.C15|115"
        val decision = GlassRenderSafety.evaluateLaunchState(
            currentBuildKey = newOsKey,
            savedSafeBuildKey = oldKey,
            savedProbeInFlight = true,
            savedProbeBuildKey = oldKey,
        )
        assertFalse(decision.safeModeActive)
        assertFalse(decision.trippedFromPreviousCrash)
        assertTrue(GlassRenderSafety.shouldArmStartupProbe(newOsKey, decision.safeModeActive, verifiedBuildKey = oldKey))
    }

    @Test
    fun verifiedBuildSkipsSynchronousProbe() {
        val key = "Xiaomi/rothko/rothko:16/WNNCNXM.C11|115"
        assertFalse(GlassRenderSafety.shouldArmStartupProbe(key, safeModeActive = false, verifiedBuildKey = key))
    }

    @Test
    fun runtimeTripsDisableAgslThenHardwareBlurCleanly() {
        assertFalse(GlassRenderSafety.agslDisabled)
        assertFalse(GlassRenderSafety.hardwareBlurDisabled)

        GlassRenderSafety.tripAgsl("test-agsl", IllegalArgumentException("bad shader"))
        assertTrue(GlassRenderSafety.agslDisabled)
        assertFalse(GlassRenderSafety.hardwareBlurDisabled)

        GlassRenderSafety.tripHardwareBlur("test-blur", RuntimeException("render node failed"))
        assertTrue(GlassRenderSafety.agslDisabled)
        assertTrue(GlassRenderSafety.hardwareBlurDisabled)

        GlassRenderSafety.resetSafeMode()
        assertFalse(GlassRenderSafety.agslDisabled)
        assertFalse(GlassRenderSafety.hardwareBlurDisabled)
    }
}
