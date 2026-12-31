package net.potafree.shinphony.native.terminalgl

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class TerminalGlModelsAndEmojiTest {
    @Test
    fun classifiesColorEmojiVsMonochromeTextNerdFontsAndCjk() {
        assertTrue(GlyphRasterizer.isLikelyColorEmoji("\uD83D\uDE80")) // rocket
        assertTrue(GlyphRasterizer.isLikelyColorEmoji("\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67\u200D\uD83D\uDC66")) // family ZWJ
        assertTrue(GlyphRasterizer.isLikelyColorEmoji("\uD83C\uDF89")) // party popper
        assertTrue(GlyphRasterizer.isLikelyColorEmoji("\u2764\uFE0F")) // heart with VS16

        assertFalse(GlyphRasterizer.isLikelyColorEmoji("A"))
        assertFalse(GlyphRasterizer.isLikelyColorEmoji("中"))
        assertFalse(GlyphRasterizer.isLikelyColorEmoji("繁"))
        assertFalse(GlyphRasterizer.isLikelyColorEmoji("日"))
        assertFalse(GlyphRasterizer.isLikelyColorEmoji("한"))
        assertFalse(GlyphRasterizer.isLikelyColorEmoji("\ue0b0"))
        assertFalse(GlyphRasterizer.isLikelyColorEmoji("\uf126"))
    }

    @Test
    fun paletteValidatesAnsi16LengthAndFontSize() {
        val defaultPalette = TerminalGlPalette.defaultDark()
        assertEquals(16, defaultPalette.ansi16Argb.size)
        assertEquals(TerminalGlPalette.DEFAULT_FONT_ASSET, defaultPalette.fontAssetName)

        assertThrows(IllegalArgumentException::class.java) {
            defaultPalette.copy(ansi16Argb = IntArray(8))
        }
        assertThrows(IllegalArgumentException::class.java) {
            defaultPalette.copy(fontSizeSp = 0f)
        }
        assertThrows(IllegalArgumentException::class.java) {
            defaultPalette.copy(preferredFrameRateHz = 0f)
        }
        assertEquals(60f, defaultPalette.copy(preferredFrameRateHz = 60f).preferredFrameRateHz, 0.001f)
    }

    @Test
    fun wideColorEmojiScalesDownAndCentersWithinTargetWidth() {
        val fit = GlyphRasterizer.computeGlyphFit(
            rawAdvancePx = 54f,
            visualWidthPx = 50f,
            targetWidthPx = 40,
            baselinePx = 30f,
            isColor = true,
            horizontalPadPx = 1f,
        )
        assertTrue("Expected scale < 1 for wide emoji, got ${fit.scale}", fit.scale < 1f)
        val drawnRight = fit.translateX + 54f * fit.scale
        assertTrue("Left edge must be >= 0, got ${fit.translateX}", fit.translateX >= 0f)
        assertTrue("Right edge must be <= targetWidthPx (40), got $drawnRight", drawnRight <= 40.001f)
        assertEquals(1f, fit.translateX, 0.01f)
        assertEquals(39f, drawnRight, 0.01f)

        val asciiFit = GlyphRasterizer.computeGlyphFit(
            rawAdvancePx = 18f,
            visualWidthPx = 16f,
            targetWidthPx = 20,
            baselinePx = 30f,
            isColor = false,
            horizontalPadPx = 1f,
        )
        assertEquals(1f, asciiFit.scale, 0.001f)
        assertEquals(0f, asciiFit.translateX, 0.001f)
        assertEquals(30f, asciiFit.translateY, 0.001f)
    }

    @Test
    fun frameRatePolicyDistinguishesAutoHz60AndHz120WithPersistentCap() {
        // AUTO: 0f idle, 120f animating, 0ns min interval (unless power-save).
        assertEquals(0f, TerminalFrameRatePolicy.surfaceFrameRateHz(TerminalGlFrameRateMode.AUTO, false, false), 0.01f)
        assertEquals(120f, TerminalFrameRatePolicy.surfaceFrameRateHz(TerminalGlFrameRateMode.AUTO, true, false), 0.01f)
        assertEquals(0L, TerminalFrameRatePolicy.minFrameIntervalNs(TerminalGlFrameRateMode.AUTO, false))

        // HZ_60: persistent 60f both idle & animating + 16ms native pacing floor!
        assertEquals(60f, TerminalFrameRatePolicy.surfaceFrameRateHz(TerminalGlFrameRateMode.HZ_60, false, false), 0.01f)
        assertEquals(60f, TerminalFrameRatePolicy.surfaceFrameRateHz(TerminalGlFrameRateMode.HZ_60, true, false), 0.01f)
        assertEquals(16_000_000L, TerminalFrameRatePolicy.minFrameIntervalNs(TerminalGlFrameRateMode.HZ_60, false))

        // HZ_120: persistent 120f while not in power-save; power-save clamps to 60f + 16ms floor.
        assertEquals(120f, TerminalFrameRatePolicy.surfaceFrameRateHz(TerminalGlFrameRateMode.HZ_120, false, false), 0.01f)
        assertEquals(60f, TerminalFrameRatePolicy.surfaceFrameRateHz(TerminalGlFrameRateMode.HZ_120, true, true), 0.01f)
        assertEquals(16_000_000L, TerminalFrameRatePolicy.minFrameIntervalNs(TerminalGlFrameRateMode.HZ_120, true))
    }
}
