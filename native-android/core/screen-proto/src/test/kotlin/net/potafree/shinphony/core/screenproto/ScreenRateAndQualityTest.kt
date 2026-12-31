package net.potafree.shinphony.core.screenproto

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ScreenRateAndQualityTest {
    @Test
    fun rateControllerCapsAt30FpsBacksOffAndClimbsBack() {
        val rate = ScreenRateController()
        var admitted = 0
        for (i in 0 until 120) {
            if (rate.admit(atMicros = i * 16_667L, inFlightBytes = 0)) admitted++
        }
        assertTrue(admitted in 58..62, "2s of 60fps capture should admit ~60 frames, got $admitted")

        val congested = ScreenRateController()
        assertEquals(4_000_000, congested.bitsPerSecond)
        val backlog = congested.bitsPerSecond / 8
        var admittedBehind = 0
        for (i in 0 until 60) {
            if (congested.admit(atMicros = i * 33_334L, inFlightBytes = backlog)) admittedBehind++
        }
        assertEquals(0, admittedBehind)
        assertEquals(2_000_000, congested.bitsPerSecond)

        for (i in 60 until 660) {
            congested.admit(atMicros = i * 33_334L, inFlightBytes = 0)
        }
        assertEquals(6_000_000, congested.bitsPerSecond)
    }

    @Test
    fun rateControllerAcceptsExplicitNowMsAndAdjustsBudgetForRtt() {
        val rate = ScreenRateController()
        rate.setRoundTrip(millis = 50) // 2 * 50ms = 100ms = 0.10s
        assertEquals(50_000, rate.budgetBytes) // 4_000_000 / 8 * 0.10
        assertTrue(rate.admitAtMillis(nowMs = 1_000L, inFlightBytes = 0))
        rate.configure(maxBitsPerSecond = 8_000_000, maxFps = 60)
        assertTrue(rate.admitAtMillis(nowMs = 1_017L, inFlightBytes = 0))
    }

    @Test
    fun captureGeometryFitsPointsAndUsesEvenDimensionsWithoutUpscaling() {
        assertEquals(1512 to 982, ScreenCaptureGeometry.size(1512, 982, 0, 0))
        assertEquals(800 to 518, ScreenCaptureGeometry.size(1512, 982, 800, 800))
        assertEquals(1512 to 982, ScreenCaptureGeometry.size(1512, 982, 3000, 3000))
    }

    @Test
    fun qualityPresetsResolveExpectedEngineCLimits() {
        val autoWifi = ScreenQualityPreset.AUTO.resolveLimits(
            network = ScreenNetworkPath.UNCONSTRAINED,
            maxScreenSidePixels = 1704,
        )
        assertEquals(0, autoWifi.presetByte)
        assertEquals(6_000_000, autoWifi.maxBitsPerSecond)
        assertEquals(60, autoWifi.maxFps)
        assertEquals(1704, autoWifi.maxWidth)
        assertEquals(1704, autoWifi.maxHeight)

        val autoCellular = ScreenQualityPreset.AUTO.resolveLimits(
            network = ScreenNetworkPath(isExpensive = true),
            maxScreenSidePixels = 1704,
        )
        assertEquals(2, autoCellular.presetByte)
        assertEquals(1_000_000, autoCellular.maxBitsPerSecond)
        assertEquals(15, autoCellular.maxFps)
        assertEquals(1280, autoCellular.maxWidth)
        assertEquals(1280, autoCellular.maxHeight)

        val sharp = ScreenQualityPreset.SHARP.resolveLimits(maxScreenSidePixels = 1704)
        assertEquals(1, sharp.presetByte)
        assertEquals(12_000_000, sharp.maxBitsPerSecond)
        assertEquals(60, sharp.maxFps)
        assertEquals(0, sharp.maxWidth)
        assertEquals(0, sharp.maxHeight)

        val balanced = ScreenQualityPreset.BALANCED.resolveLimits(maxScreenSidePixels = 1704)
        assertEquals(1, balanced.presetByte)
        assertEquals(6_000_000, balanced.maxBitsPerSecond)
        assertEquals(60, balanced.maxFps)
        assertEquals(1920, balanced.maxWidth)
        assertEquals(1920, balanced.maxHeight)

        val dataSaver = ScreenQualityPreset.DATA_SAVER.resolveLimits(maxScreenSidePixels = 1704)
        assertEquals(2, dataSaver.presetByte)
        assertEquals(1_000_000, dataSaver.maxBitsPerSecond)
        assertEquals(15, dataSaver.maxFps)
        assertEquals(1280, dataSaver.maxWidth)
        assertEquals(1280, dataSaver.maxHeight)
    }
}
