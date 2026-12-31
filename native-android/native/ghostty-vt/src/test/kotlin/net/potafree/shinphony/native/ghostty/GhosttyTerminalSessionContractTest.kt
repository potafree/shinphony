package net.potafree.shinphony.native.ghostty

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class GhosttyTerminalSessionContractTest {
    @Test
    fun createRejectsInvalidGridDimensionsAndNegativeScrollbackBeforeJni() {
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.create(cols = 0, rows = 24)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.create(cols = 1001, rows = 24)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.create(cols = 80, rows = 0)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.create(cols = 80, rows = 1001)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.create(cols = 80, rows = 24, maxScrollback = -1)
        }
    }

    @Test
    fun writeBoundsValidationRejectsOutOfRangeSlices() {
        val bytes = "hello".toByteArray(Charsets.UTF_8)
        GhosttyTerminalSession.validateWriteBounds(bytes, 0, bytes.size)
        GhosttyTerminalSession.validateWriteBounds(bytes, 2, 3)
        GhosttyTerminalSession.validateWriteBounds(bytes, 5, 0)

        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.validateWriteBounds(bytes, -1, 1)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.validateWriteBounds(bytes, 0, -1)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.validateWriteBounds(bytes, 3, 4)
        }
    }

    @Test
    fun resizeBoundsValidationEnforcesOneToOneThousand() {
        GhosttyTerminalSession.validateDimensions(1, 1)
        GhosttyTerminalSession.validateDimensions(1000, 1000)

        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.validateDimensions(0, 24)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.validateDimensions(80, 1001)
        }
    }

    @Test
    fun stateModelsAndCursorStyleDecodeCleanly() {
        val viewport = GhosttyViewportState(
            totalRows = 120,
            viewportOffset = 96,
            rows = 24,
            cols = 80,
            isAtBottom = true,
        )
        assertEquals(120, viewport.totalRows)
        assertTrue(viewport.isAtBottom)

        val modes = GhosttyModeFlags(
            isAltScreen = true,
            bracketedPaste = true,
            applicationCursorKeys = false,
            mouseTrackingMode = 1006,
            mouseFormatSgr = true,
            focusEvents = true,
            cursorVisible = true,
        )
        assertTrue(modes.isAltScreen)
        assertTrue(modes.bracketedPaste)
        assertFalse(modes.applicationCursorKeys)

        val cursor = GhosttyCursorState(
            col = 12,
            row = 4,
            visible = true,
            style = GhosttyCursorStyle.fromNative(1),
        )
        assertEquals(GhosttyCursorStyle.BLOCK, cursor.style)
        assertEquals(GhosttyCursorStyle.BAR, GhosttyCursorStyle.fromNative(0))
        assertEquals(GhosttyCursorStyle.UNDERLINE, GhosttyCursorStyle.fromNative(2))
        assertEquals(GhosttyCursorStyle.BLOCK_HOLLOW, GhosttyCursorStyle.fromNative(3))
    }

    @Test
    fun extractTextCoordinateValidationRejectsNegativeIndices() {
        GhosttyTerminalSession.validateExtractCoordinates(0, 0, 0, 10)
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.validateExtractCoordinates(-1, 0, 0, 5)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.validateExtractCoordinates(0, -1, 0, 5)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.validateExtractCoordinates(0, 0, -1, 5)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyTerminalSession.validateExtractCoordinates(0, 0, 0, -1)
        }
    }
}
