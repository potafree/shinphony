package net.potafree.shinphony.core.models.terminal

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class TerminalAppearanceTest {

    @Test
    fun allBuiltInPalettesMatchIosColorsAndHaveOpaqueAnsiAndAlphaSelection() {
        assertEquals(11, BuiltInTerminalPaletteId.builtIns.size)
        assertEquals(12, BuiltInTerminalPaletteId.entries.size)

        val shin = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.SHINPHONY_DARK)
        assertEquals(0xFF101211L, shin.background)
        assertEquals(0xFFE4E8E5L, shin.foreground)
        assertEquals(0xFF80C69AL, shin.cursor)
        assertEquals(0xFF171B18L, shin.ansi[0])
        assertEquals(0xFFF4F7F4L, shin.ansi[15])
        assertTrue(shin.isDark)
        val selAlpha = (shin.selection ushr 24) and 0xFF
        assertTrue(selAlpha in 25..72, "Selection alpha should be translucent (10%..28%), was $selAlpha")

        val nord = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.NORD)
        assertEquals(0xFF2E3440L, nord.background)
        assertEquals(0xFFECEFF4L, nord.foreground)
        assertEquals(0xFF88C0D0L, nord.cursor)
        assertTrue(nord.isDark)

        val solLight = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.SOLARIZED_LIGHT)
        assertEquals(0xFFFDF6E3L, solLight.background)
        assertEquals(0xFF4C6168L, solLight.foreground)
        assertEquals(0xFF206889L, solLight.cursor)
        assertFalse(solLight.isDark)

        val solDark = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.SOLARIZED_DARK)
        assertEquals(0xFF002B36L, solDark.background)
        assertEquals(0xFF839496L, solDark.foreground)
        assertEquals(0xFF93A1A1L, solDark.cursor)
        assertTrue(solDark.isDark)

        val dracula = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.DRACULA)
        assertEquals(0xFF282A36L, dracula.background)
        assertEquals(0xFFF8F8F2L, dracula.foreground)
        assertEquals(0xFFBD93F9L, dracula.ansi[4])

        val oneDark = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.ONE_DARK)
        assertEquals(0xFF282C34L, oneDark.background)
        assertEquals(0xFF528BFFL, oneDark.cursor)

        val gruvbox = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.GRUVBOX_DARK)
        assertEquals(0xFF282828L, gruvbox.background)
        assertEquals(0xFFEBDBB2L, gruvbox.foreground)

        val tokyo = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.TOKYO_NIGHT)
        assertEquals(0xFF1A1B26L, tokyo.background)
        assertEquals(0xFFC0CAF5L, tokyo.foreground)

        val mocha = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.CATPPUCCIN_MOCHA)
        assertEquals(0xFF1E1E2EL, mocha.background)
        assertEquals(0xFFF5E0DCL, mocha.cursor)

        val latte = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.CATPPUCCIN_LATTE)
        assertEquals(0xFFEFF1F5L, latte.background)
        assertFalse(latte.isDark)

        val ghLight = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.GITHUB_LIGHT)
        assertEquals(0xFFFFFFFFL, ghLight.background)
        assertEquals(0xFF0969DAL, ghLight.cursor)
        assertFalse(ghLight.isDark)

        val lightModern = BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.LIGHT_MODERN)
        assertEquals(0xFFFFFFFFL, lightModern.background)
        assertEquals(0xFF005FB8L, lightModern.cursor)
        assertFalse(lightModern.isDark)
        assertFalse(BuiltInTerminalPaletteId.LIGHT_MODERN.isBuiltIn)

        for (id in BuiltInTerminalPaletteId.entries) {
            val p = BuiltInTerminalThemes.palette(id)
            assertEquals(16, p.ansi.size)
            assertEquals(0xFFL, (p.background ushr 24) and 0xFF)
            assertEquals(0xFFL, (p.foreground ushr 24) and 0xFF)
            assertEquals(0xFFL, (p.cursor ushr 24) and 0xFF)
            assertTrue(p.ansi.all { ((it ushr 24) and 0xFF) == 0xFFL }, "${id.rawValue} ansi opaque")
            val p256 = p.palette256()
            assertEquals(256, p256.size)
            assertEquals(p.ansi[7], p256[15])
        }
    }

    @Test
    fun autoPalettePairNormalizesAndResolvesByBrightness() {
        val invalid = TerminalAutoPalettePair(
            enabled = true,
            light = BuiltInTerminalPaletteId.DRACULA,
            dark = BuiltInTerminalPaletteId.GITHUB_LIGHT,
        )
        val normalized = invalid.normalized()
        assertEquals(BuiltInTerminalPaletteId.SOLARIZED_LIGHT, normalized.light)
        assertEquals(BuiltInTerminalPaletteId.SHINPHONY_DARK, normalized.dark)
        assertEquals(BuiltInTerminalPaletteId.SOLARIZED_LIGHT, invalid.resolve(isDark = false))
        assertEquals(BuiltInTerminalPaletteId.SHINPHONY_DARK, invalid.resolve(isDark = true))

        val appearance = TerminalAppearance(
            palette = TerminalPaletteChoice.AUTOMATIC,
            autoPalettePair = TerminalAutoPalettePair(
                enabled = true,
                light = BuiltInTerminalPaletteId.CATPPUCCIN_LATTE,
                dark = BuiltInTerminalPaletteId.TOKYO_NIGHT,
            ),
        )
        assertEquals(
            BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.CATPPUCCIN_LATTE),
            appearance.resolvePalette(isDark = false),
        )
        assertEquals(
            BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.TOKYO_NIGHT),
            appearance.resolvePalette(isDark = true),
        )

        val fixed = appearance.copy(palette = TerminalPaletteChoice.NORD)
        assertEquals(
            BuiltInTerminalThemes.palette(BuiltInTerminalPaletteId.NORD),
            fixed.resolvePalette(isDark = false),
        )
        assertNotEquals(
            fixed.resolvePalette(isDark = false),
            appearance.resolvePalette(isDark = false),
        )
    }

    @Test
    fun fontCatalogListsExactFourBundledNerdFonts() {
        assertEquals(4, TerminalFontCatalog.bundledFonts.size)
        assertEquals(
            listOf(
                "JetBrainsMonoNerdFont-Regular.ttf",
                "HackNerdFont-Regular.ttf",
                "MesloLGSNerdFont-Regular.ttf",
                "FiraCodeNerdFont-Regular.ttf",
            ),
            TerminalFontCatalog.bundledFonts.map { TerminalFontCatalog.fileName(it) },
        )
        assertEquals("JetBrainsMonoNerdFont-Regular", TerminalFontCatalog.resourceName(TerminalBundledFont.JET_BRAINS_MONO))
        assertEquals(TerminalBundledFont.FIRA_CODE, TerminalFontCatalog.byFileName("FiraCodeNerdFont-Regular.ttf"))
        assertNull(TerminalFontCatalog.byFileName("Unknown.ttf"))
    }

    @Test
    fun appearanceClampsFontSizeAndPreservesCursorAndFrameRateModes() {
        assertEquals(9.0, TerminalAppearance.clampedFontSize(4.0))
        assertEquals(24.0, TerminalAppearance.clampedFontSize(30.0))
        assertEquals(13.5, TerminalAppearance.clampedFontSize(13.3))
        assertEquals(13.0, TerminalAppearance.clampedFontSize(Double.NaN))
        assertEquals(13.0, TerminalAppearance.clampedFontSize(Double.POSITIVE_INFINITY))

        val a = TerminalAppearance(
            fontSize = 100.0,
            cursorStyle = TerminalCursorStyle.BAR,
            cursorBlink = false,
            frameRateMode = TerminalFrameRateMode.HZ_120,
        )
        assertEquals(24.0, a.fontSize)
        assertEquals(TerminalCursorStyle.BAR, a.cursorStyle)
        assertFalse(a.cursorBlink)
        assertEquals(TerminalFrameRateMode.HZ_120, a.frameRateMode)
        assertEquals(setOf(TerminalCursorStyle.BLOCK, TerminalCursorStyle.BAR, TerminalCursorStyle.UNDERLINE), TerminalCursorStyle.entries.toSet())
        assertEquals(setOf(TerminalFrameRateMode.AUTO, TerminalFrameRateMode.HZ_60, TerminalFrameRateMode.HZ_120), TerminalFrameRateMode.entries.toSet())
        assertThrows(IllegalArgumentException::class.java) {
            TerminalPalette(0L, 0L, 0L, 0L, emptyList())
        }
    }
}
