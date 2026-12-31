package net.potafree.shinphony

import net.potafree.shinphony.core.models.terminal.BuiltInTerminalThemes
import net.potafree.shinphony.core.models.terminal.MouseTracking
import net.potafree.shinphony.core.models.terminal.ScreenBuffer
import net.potafree.shinphony.core.models.terminal.ScrollSource
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalBundledFont
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalCursorStyle as CoreCursorStyle
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.native.ghostty.GhosttyCursorState
import net.potafree.shinphony.native.ghostty.GhosttyCursorStyle
import net.potafree.shinphony.native.ghostty.GhosttyModeFlags
import net.potafree.shinphony.native.ghostty.GhosttyViewportState
import net.potafree.shinphony.native.terminalgl.CellMetrics
import net.potafree.shinphony.native.terminalgl.TerminalCursorStyle as GlCursorStyle
import net.potafree.shinphony.native.terminalgl.TerminalGlSelection
import net.potafree.shinphony.terminal.TerminalGlPaletteMapper
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeTerminalHostBridgeTest {
    @Test
    fun toGlPaletteMapsDarkChromeAutomaticPaletteAndFonts() {
        val appearance = TerminalAppearance(
            fontFamily = TerminalBundledFont.FIRA_CODE,
            fontSize = 15.5,
            cursorStyle = CoreCursorStyle.BAR,
            cursorBlink = true,
            palette = TerminalPaletteChoice.AUTOMATIC,
        )
        val expectedCore = appearance.resolvePalette(isDark = true)
        val gl = TerminalGlPaletteMapper.toGlPalette(
            appearance = appearance,
            isDarkChrome = true,
            isPowerSaveMode = false,
        )

        assertEquals(expectedCore.foreground.toInt(), gl.fgArgb)
        assertEquals(expectedCore.background.toInt(), gl.bgArgb)
        assertEquals(expectedCore.cursor.toInt(), gl.cursorArgb)
        assertEquals(expectedCore.selection.toInt(), gl.selectionArgb)
        assertArrayEquals(IntArray(16) { expectedCore.ansi[it].toInt() }, gl.ansi16Argb)
        assertEquals(TerminalBundledFont.FIRA_CODE.fileName, gl.fontAssetName)
        assertEquals(15.5f, gl.fontSizeSp, 0.001f)
        assertEquals(GlCursorStyle.BAR, gl.cursorStyle)
        assertTrue(gl.cursorBlinkEnabled)
        assertFalse(gl.powerSaveMode)
    }

    @Test
    fun toGlPaletteMapsLightChromeAndExplicitPaletteChoice() {
        val appearance = TerminalAppearance(
            fontFamily = TerminalBundledFont.HACK,
            fontSize = 12.0,
            cursorStyle = CoreCursorStyle.UNDERLINE,
            cursorBlink = false,
            palette = TerminalPaletteChoice.SOLARIZED_LIGHT,
        )
        val expectedCore = BuiltInTerminalThemes.byChoice(TerminalPaletteChoice.SOLARIZED_LIGHT, isDark = false)
        val gl = TerminalGlPaletteMapper.toGlPalette(
            appearance = appearance,
            isDarkChrome = false,
            isPowerSaveMode = false,
        )

        assertEquals(expectedCore.background.toInt(), gl.bgArgb)
        assertEquals(expectedCore.foreground.toInt(), gl.fgArgb)
        assertEquals(TerminalBundledFont.HACK.fileName, gl.fontAssetName)
        assertEquals(12.0f, gl.fontSizeSp, 0.001f)
        assertEquals(GlCursorStyle.UNDERLINE, gl.cursorStyle)
        assertFalse(gl.cursorBlinkEnabled)
    }

    @Test
    fun toGlPaletteDisablesBlinkUnderPowerSaveMode() {
        val appearance = TerminalAppearance(
            cursorStyle = CoreCursorStyle.BLOCK,
            cursorBlink = true,
            palette = TerminalPaletteChoice.DRACULA,
        )
        val gl = TerminalGlPaletteMapper.toGlPalette(
            appearance = appearance,
            isDarkChrome = true,
            isPowerSaveMode = true,
        )

        assertEquals(GlCursorStyle.BLOCK, gl.cursorStyle)
        assertTrue(gl.powerSaveMode)
        assertFalse(gl.cursorBlinkEnabled)
    }

    @Test
    fun selectionRangeRoundTripsAndNormalizes() {
        assertNull(TerminalGlPaletteMapper.toGlSelection(null))
        assertNull(TerminalGlPaletteMapper.toSelectionRange(null))

        val reversed = TerminalSelectionRange(
            start = TerminalCellPos(row = 5, col = 12),
            end = TerminalCellPos(row = 2, col = 4),
            rectangle = false,
        )
        val gl = TerminalGlPaletteMapper.toGlSelection(reversed)
        assertEquals(TerminalGlSelection(startRow = 2, startCol = 4, endRow = 5, endCol = 12, isRectangular = false), gl)

        val rect = TerminalSelectionRange(
            start = TerminalCellPos(row = 4, col = 10),
            end = TerminalCellPos(row = 1, col = 3),
            rectangle = true,
        )
        val glRect = TerminalGlPaletteMapper.toGlSelection(rect)
        assertEquals(TerminalGlSelection(startRow = 1, startCol = 3, endRow = 4, endCol = 10, isRectangular = true), glRect)
        assertEquals(rect.normalized(), TerminalGlPaletteMapper.toSelectionRange(glRect))
    }

    @Test
    fun toHostModesMapsGhosttyFlagsAndViewportState() {
        val viewport = GhosttyViewportState(totalRows = 120, viewportOffset = 96, rows = 24, cols = 80, isAtBottom = true)
        val altFlags = GhosttyModeFlags(
            isAltScreen = true,
            bracketedPaste = true,
            applicationCursorKeys = true,
            mouseTrackingMode = 1002,
            mouseFormatSgr = true,
            focusEvents = true,
            cursorVisible = true,
        )
        val altModes = TerminalGlPaletteMapper.toHostModes(viewport, altFlags, ScrollSource.PLAIN)
        assertEquals(80, altModes.cols)
        assertEquals(24, altModes.rows)
        assertEquals(ScreenBuffer.ALTERNATE, altModes.screen)
        assertEquals(MouseTracking.BUTTON, altModes.mouseMode.tracking)
        assertTrue(altModes.mouseMode.reportsWheel)
        assertTrue(altModes.applicationCursor)
        assertTrue(altModes.bracketedPaste)

        val primaryModes = TerminalGlPaletteMapper.toHostModes(
            viewport,
            altFlags.copy(isAltScreen = false, mouseTrackingMode = 0, bracketedPaste = false, applicationCursorKeys = false),
        )
        assertEquals(ScreenBuffer.PRIMARY, primaryModes.screen)
        assertEquals(MouseTracking.NONE, primaryModes.mouseMode.tracking)
        assertFalse(primaryModes.mouseMode.reportsWheel)
        assertFalse(primaryModes.applicationCursor)
        assertFalse(primaryModes.bracketedPaste)

        assertEquals(MouseTracking.X10, TerminalGlPaletteMapper.toHostModes(viewport, altFlags.copy(mouseTrackingMode = 9)).mouseMode.tracking)
        assertEquals(MouseTracking.NORMAL, TerminalGlPaletteMapper.toHostModes(viewport, altFlags.copy(mouseTrackingMode = 1000)).mouseMode.tracking)
        assertEquals(MouseTracking.ANY, TerminalGlPaletteMapper.toHostModes(viewport, altFlags.copy(mouseTrackingMode = 1003)).mouseMode.tracking)
    }

    @Test
    fun cellAtPointAndCursorMetricsAndGridSizingRespectCellMetrics() {
        val metrics = CellMetrics(cellWidthPx = 20, cellHeightPx = 40, cols = 50, rows = 25, baselineOffsetPx = 30)
        assertEquals(TerminalCellPos(row = 2, col = 3), TerminalGlPaletteMapper.cellAtPoint(65f, 95f, metrics))
        assertEquals(TerminalCellPos(row = 0, col = 0), TerminalGlPaletteMapper.cellAtPoint(-10f, -5f, metrics))
        assertEquals(TerminalCellPos(row = 24, col = 49), TerminalGlPaletteMapper.cellAtPoint(9999f, 9999f, metrics))
        assertNull(TerminalGlPaletteMapper.cellAtPoint(10f, 10f, CellMetrics(0, 40, 0, 25)))

        val cursor = GhosttyCursorState(col = 7, row = 3, visible = true, style = GhosttyCursorStyle.BLOCK)
        val cursorMetrics = TerminalGlPaletteMapper.cursorMetrics(cursor, metrics)
        assertEquals(140f, cursorMetrics.xPx, 0.001f)
        assertEquals(120f, cursorMetrics.yPx, 0.001f)
        assertEquals(20f, cursorMetrics.cellWidthPx, 0.001f)
        assertEquals(40f, cursorMetrics.cellHeightPx, 0.001f)

        assertEquals(50 to 20, TerminalGlPaletteMapper.gridSizeForPixels(1000, 815, metrics))
        assertNull(TerminalGlPaletteMapper.gridSizeForPixels(0, 800, metrics))
    }

    @Test
    fun toGlPaletteMapsFrameRateModeAndToHostModesReadsAlternateScroll() {
        val hz60 = TerminalGlPaletteMapper.toGlPalette(
            appearance = TerminalAppearance(frameRateMode = TerminalFrameRateMode.HZ_60),
            isDarkChrome = true,
            isPowerSaveMode = false,
        )
        assertEquals(60f, hz60.preferredFrameRateHz, 0.001f)

        val hz120 = TerminalGlPaletteMapper.toGlPalette(
            appearance = TerminalAppearance(frameRateMode = TerminalFrameRateMode.HZ_120),
            isDarkChrome = true,
            isPowerSaveMode = false,
        )
        assertEquals(120f, hz120.preferredFrameRateHz, 0.001f)

        val auto = TerminalGlPaletteMapper.toGlPalette(
            appearance = TerminalAppearance(frameRateMode = TerminalFrameRateMode.AUTO),
            isDarkChrome = true,
            isPowerSaveMode = false,
        )
        assertEquals(120f, auto.preferredFrameRateHz, 0.001f)

        val viewport = GhosttyViewportState(totalRows = 40, viewportOffset = 16, rows = 24, cols = 80, isAtBottom = true)
        val flagsAltScrollOff = GhosttyModeFlags(
            isAltScreen = true,
            bracketedPaste = false,
            applicationCursorKeys = false,
            mouseTrackingMode = 0,
            mouseFormatSgr = false,
            focusEvents = false,
            cursorVisible = true,
            alternateScroll = false,
        )
        val modesOff = TerminalGlPaletteMapper.toHostModes(viewport, flagsAltScrollOff)
        assertFalse("Expected alternateScroll=false from DEC mode 1007", modesOff.mouseMode.alternateScroll)

        val modesOn = TerminalGlPaletteMapper.toHostModes(viewport, flagsAltScrollOff.copy(alternateScroll = true))
        assertTrue("Expected alternateScroll=true from DEC mode 1007", modesOn.mouseMode.alternateScroll)
    }
}
