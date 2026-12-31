package net.potafree.shinphony.design

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class DesignTest {
    @Test fun paletteMatchesD3() {
        assertEquals(0xFFFFFFFFL, ShinPalette.Light.background)
        assertEquals(0xFF212121L, ShinPalette.Dark.background)
        assertEquals(0xFF0D0D0DL, ShinPalette.Light.accent)
        assertEquals(0xFFFFFFFFL, ShinPalette.Dark.accent)
        assertEquals(0xFFECECECL, ShinPalette.Dark.text)
        assertEquals(0xFF0D0D0DL, ShinPalette.Dark.onAccent)
    }

    @Test fun typographyAndGeometryMatchNativeDesign() {
        assertEquals(34, ShinTypography.largeTitle.size)
        assertEquals(17, ShinTypography.body.size)
        assertEquals(12, ShinTypography.caption.size)
        assertEquals(16, ShinRadius.card)
        assertEquals(12, ShinRadius.control)
        assertEquals(44, ShinSpacing.touch)
        assertEquals(48, ShinSpacing.androidTouch)
    }

    @Test fun groupedSurfacesAndChromeTokensMatchIosParity() {
        assertEquals(0xFFF5F5F5L, ShinPalette.Light.groupedBackground)
        assertEquals(0xFFFFFFFFL, ShinPalette.Light.groupedCard)
        assertEquals(0xFFC9C9C9L, ShinPalette.Light.border)
        assertEquals(0xFFE5E5E5L, ShinPalette.Light.cardBorder)
        assertEquals(0xFF141414L, ShinPalette.Dark.groupedBackground)
        assertEquals(0xFF1F1F1FL, ShinPalette.Dark.groupedCard)
        assertEquals(0xFF4A4A4AL, ShinPalette.Dark.border)
        assertEquals(0x00000000L, ShinPalette.Dark.cardBorder)
        assertEquals(14, ShinRadius.groupedCard)
        assertEquals(999, ShinRadius.pill)
    }

    @Test fun monochromeChromeHasZeroChroma() {
        fun assertNeutral(name: String, argb: Long) {
            val r = (argb shr 16) and 0xFF
            val g = (argb shr 8) and 0xFF
            val b = argb and 0xFF
            assertEquals(r, g, "$name should be monochrome (R=$r, G=$g, B=$b)")
            assertEquals(g, b, "$name should be monochrome (R=$r, G=$g, B=$b)")
        }

        for ((prefix, palette) in listOf("Light" to ShinPalette.Light, "Dark" to ShinPalette.Dark)) {
            assertNeutral("$prefix.background", palette.background)
            assertNeutral("$prefix.sidebar", palette.sidebar)
            assertNeutral("$prefix.surface", palette.surface)
            assertNeutral("$prefix.raised", palette.raised)
            assertNeutral("$prefix.groupedBackground", palette.groupedBackground)
            assertNeutral("$prefix.groupedCard", palette.groupedCard)
            assertNeutral("$prefix.pillBackground", palette.pillBackground)
            assertNeutral("$prefix.segmentTrack", palette.segmentTrack)
            assertNeutral("$prefix.segmentActive", palette.segmentActive)
            assertNeutral("$prefix.text", palette.text)
            assertNeutral("$prefix.secondary", palette.secondary)
            assertNeutral("$prefix.tertiary", palette.tertiary)
            assertNeutral("$prefix.accent", palette.accent)
            assertNeutral("$prefix.onAccent", palette.onAccent)
            assertNeutral("$prefix.idle", palette.idle)
        }
    }

    @Test fun lightAndDarkPalettesMeetWcagContrast() {
        fun assertContrast(label: String, fg: Long, bg: Long, minRatio: Double) {
            val ratio = ShinColorMath.contrastRatio(fg, bg)
            assertTrue(ratio >= minRatio, "$label contrast $ratio < $minRatio")
        }

        for ((name, p) in listOf("Light" to ShinPalette.Light, "Dark" to ShinPalette.Dark)) {
            assertContrast("$name text/background", p.text, p.background, 4.5)
            assertContrast("$name secondary/background", p.secondary, p.background, 4.5)
            assertContrast("$name tertiary/background", p.tertiary, p.background, 4.5)
            assertContrast("$name text/groupedCard", p.text, p.groupedCard, 4.5)
            assertContrast("$name secondary/groupedCard", p.secondary, p.groupedCard, 4.5)
            assertContrast("$name tertiary/groupedCard", p.tertiary, p.groupedCard, 4.5)
            assertContrast("$name text/surface", p.text, p.surface, 4.5)
            assertContrast("$name secondary/surface", p.secondary, p.surface, 4.5)
            assertContrast("$name tertiary/raised", p.tertiary, p.raised, 4.5)
            assertContrast("$name onAccent/accent", p.onAccent, p.accent, 15.0)
            assertContrast("$name success/groupedCard", p.success, p.groupedCard, 4.5)
            assertContrast("$name warning/groupedCard", p.warning, p.groupedCard, 4.5)
            assertContrast("$name danger/groupedCard", p.danger, p.groupedCard, 4.5)
        }
    }

    @Test fun typographyHelperTokensMatchIosHierarchy() {
        assertTrue(ShinTypography.screenTitle.size >= ShinTypography.cardTitle.size)
        assertTrue(ShinTypography.cardTitle.weight >= 600)
        assertTrue(ShinTypography.sectionHeader.weight >= 600)
        assertTrue(ShinTypography.rowTitle.size > ShinTypography.rowSubtitle.size)
        assertTrue(ShinTypography.monoMeta.monospace)
        assertTrue(ShinTypography.monoMeta.tabularFigures)
        assertTrue(ShinTypography.buttonLabel.weight >= 600)
        assertTrue(ShinTypography.badgeLabel.tabularFigures)
        assertTrue(ShinTypography.badgeLabel.weight >= 600)
    }

    @Test fun automaticIdentityColorsAreDeterministic() {
        assertEquals(5, ShinPalette.automaticIdentityColors.size)
        val first = ShinPalette.automaticIdentityColor("mac-studio:22")
        val second = ShinPalette.automaticIdentityColor("mac-studio:22")
        assertEquals(first, second)
        assertTrue(first in ShinPalette.automaticIdentityColors)
    }
}
