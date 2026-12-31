package net.potafree.shinphony.core.models.terminal

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class TerminalInputTest {

    @Test
    fun encodesBasicAndSpecialKeys() {
        assertEquals("hello", TerminalKeyEncoder.encode(TerminalKey.Text("hello")))
        assertEquals(" ", TerminalKeyEncoder.encode(TerminalKey.Space))
        assertEquals("\r", TerminalKeyEncoder.encode(TerminalKey.Enter))
        assertEquals("\u007f", TerminalKeyEncoder.encode(TerminalKey.Backspace))
        assertEquals("\t", TerminalKeyEncoder.encode(TerminalKey.Tab))
        assertEquals("\u001b[Z", TerminalKeyEncoder.encode(TerminalKey.Tab, TerminalShortcutModifiers(shift = true)))
        assertEquals("\u001b", TerminalKeyEncoder.encode(TerminalKey.Escape))

        assertEquals("\u001b[2~", TerminalKeyEncoder.encode(TerminalKey.Insert))
        assertEquals("\u001b[3~", TerminalKeyEncoder.encode(TerminalKey.Delete))
        assertEquals("\u001b[5~", TerminalKeyEncoder.encode(TerminalKey.PageUp))
        assertEquals("\u001b[6~", TerminalKeyEncoder.encode(TerminalKey.PageDown))
        assertEquals("\u001b[H", TerminalKeyEncoder.encode(TerminalKey.Home))
        assertEquals("\u001b[F", TerminalKeyEncoder.encode(TerminalKey.End))
        assertEquals("\u001bOH", TerminalKeyEncoder.encode(TerminalKey.Home, applicationCursor = true))
        assertEquals("\u001bOF", TerminalKeyEncoder.encode(TerminalKey.End, applicationCursor = true))
    }

    @Test
    fun encodesArrowsInNormalAndApplicationCursorModesAndWithModifiers() {
        assertEquals("\u001b[A", TerminalKeyEncoder.encode(TerminalKey.ArrowUp, applicationCursor = false))
        assertEquals("\u001b[B", TerminalKeyEncoder.encode(TerminalKey.ArrowDown, applicationCursor = false))
        assertEquals("\u001b[C", TerminalKeyEncoder.encode(TerminalKey.ArrowRight, applicationCursor = false))
        assertEquals("\u001b[D", TerminalKeyEncoder.encode(TerminalKey.ArrowLeft, applicationCursor = false))

        assertEquals("\u001bOA", TerminalKeyEncoder.encode(TerminalKey.ArrowUp, applicationCursor = true))
        assertEquals("\u001bOB", TerminalKeyEncoder.encode(TerminalKey.ArrowDown, applicationCursor = true))
        assertEquals("\u001bOC", TerminalKeyEncoder.encode(TerminalKey.ArrowRight, applicationCursor = true))
        assertEquals("\u001bOD", TerminalKeyEncoder.encode(TerminalKey.ArrowLeft, applicationCursor = true))

        assertEquals("\u001b[1;5C", TerminalKeyEncoder.encode(TerminalKey.ArrowRight, TerminalShortcutModifiers(control = true)))
        assertEquals("\u001b[1;3D", TerminalKeyEncoder.encode(TerminalKey.ArrowLeft, TerminalShortcutModifiers(alt = true)))
        assertEquals("\u001b[1;2A", TerminalKeyEncoder.encode(TerminalKey.ArrowUp, TerminalShortcutModifiers(shift = true)))
    }

    @Test
    fun encodesControlAndAltChordsAndFunctionKeys() {
        assertEquals('\u0001', TerminalKeyEncoder.encodeControlChar('a'))
        assertEquals('\u0003', TerminalKeyEncoder.encodeControlChar('C'))
        assertEquals('\u001a', TerminalKeyEncoder.encodeControlChar('z'))
        assertEquals('\u001b', TerminalKeyEncoder.encodeControlChar('['))
        assertEquals('\u001c', TerminalKeyEncoder.encodeControlChar('\\'))
        assertEquals('\u001d', TerminalKeyEncoder.encodeControlChar(']'))
        assertEquals('\u001e', TerminalKeyEncoder.encodeControlChar('^'))
        assertEquals('\u001f', TerminalKeyEncoder.encodeControlChar('_'))
        assertEquals('\u007f', TerminalKeyEncoder.encodeControlChar('?'))
        assertEquals('\u0000', TerminalKeyEncoder.encodeControlChar(' '))
        assertNull(TerminalKeyEncoder.encodeControlChar('!'))

        assertEquals("\u0003", TerminalKeyEncoder.encode(TerminalKey.CharKey('c'), TerminalShortcutModifiers(control = true)))
        assertEquals("\u001bx", TerminalKeyEncoder.encode(TerminalKey.CharKey('x'), TerminalShortcutModifiers(alt = true)))
        assertEquals("\u001b\u0003", TerminalKeyEncoder.encode(TerminalKey.CharKey('c'), TerminalShortcutModifiers(control = true, alt = true)))
        assertEquals("\u001bf", TerminalKeyEncoder.encode(TerminalKey.CharKey('f'), TerminalShortcutModifiers(meta = true)))
        assertEquals("\u001b ", TerminalKeyEncoder.encode(TerminalKey.Space, TerminalShortcutModifiers(alt = true)))

        val expectedFn = listOf(
            "\u001bOP", "\u001bOQ", "\u001bOR", "\u001bOS",
            "\u001b[15~", "\u001b[17~", "\u001b[18~", "\u001b[19~",
            "\u001b[20~", "\u001b[21~", "\u001b[23~", "\u001b[24~",
        )
        for (i in 1..12) {
            assertEquals(expectedFn[i - 1], TerminalKeyEncoder.encode(TerminalKey.Function(i)), "F$i")
        }

        assertEquals("\u001b[1;5P", TerminalKeyEncoder.encode(TerminalKey.Function(1), TerminalShortcutModifiers(control = true)))
        assertEquals("\u001b[15;2~", TerminalKeyEncoder.encode(TerminalKey.Function(5), TerminalShortcutModifiers(shift = true)))

        assertEquals("\u001b[1;5A", TerminalKeyEncoder.encodeKeyBarAction(TerminalAccessoryAction.ARROW_UP, setOf(LockableModifier.CONTROL)))
        assertEquals("\u001bOA", TerminalKeyEncoder.encodeKeyBarAction(TerminalAccessoryAction.ARROW_UP, emptySet(), applicationCursor = true))
        assertEquals("\u0001[", TerminalKeyEncoder.encodeKeyBarAction(TerminalAccessoryAction.TMUX, tmuxPrefix = "Ctrl+A"))
    }

    @Test
    fun mouseReporterEncodesSgr1006WithClampingModifiersAndMotion() {
        assertEquals("\u001b[<0;1;1M", MouseReporter.encodeSgr(MouseButton.LEFT, MouseAction.PRESS, col = 0, row = -5, maxCols = 80, maxRows = 24))
        assertEquals("\u001b[<0;80;24m", MouseReporter.encodeSgr(MouseButton.LEFT, MouseAction.RELEASE, col = 200, row = 99, maxCols = 80, maxRows = 24))
        assertEquals("\u001b[<32;10;5M", MouseReporter.encodeSgr(MouseButton.LEFT, MouseAction.MOTION, col = 10, row = 5))
        assertEquals("\u001b[<28;3;4M", MouseReporter.encodeSgr(MouseButton.LEFT, MouseAction.PRESS, col = 3, row = 4, shift = true, alt = true, control = true))
        assertEquals("\u001b[<64;12;7M", MouseReporter.encodeWheel(up = true, col = 12, row = 7))
        assertEquals("\u001b[<65;12;7M", MouseReporter.encodeWheel(up = false, col = 12, row = 7))
    }

    @Test
    fun scrollRouterMatchesIosParityAcrossPrimaryAltAndMouseModes() {
        assertEquals(ScrollRoute.SCROLLBACK, ViewportScrollRouter.route(ScreenBuffer.PRIMARY, MouseMode(MouseTracking.NONE), ScrollSource.PLAIN))
        assertEquals(ScrollRoute.SCROLLBACK, ViewportScrollRouter.route(ScreenBuffer.PRIMARY, MouseMode(MouseTracking.X10), ScrollSource.PLAIN))
        assertEquals(ScrollRoute.WHEEL_REPORTS, ViewportScrollRouter.route(ScreenBuffer.PRIMARY, MouseMode(MouseTracking.NORMAL), ScrollSource.PLAIN))
        assertEquals(ScrollRoute.SCROLLBACK, ViewportScrollRouter.route(ScreenBuffer.PRIMARY, MouseMode(MouseTracking.ANY), ScrollSource.HC))

        assertEquals(ScrollRoute.WHEEL_REPORTS, ViewportScrollRouter.route(ScreenBuffer.ALTERNATE, MouseMode(MouseTracking.BUTTON), ScrollSource.PLAIN))
        assertEquals(ScrollRoute.ARROWS, ViewportScrollRouter.route(ScreenBuffer.ALTERNATE, MouseMode(MouseTracking.NONE, alternateScroll = true), ScrollSource.PLAIN))
        assertEquals(ScrollRoute.SCROLLBACK, ViewportScrollRouter.route(ScreenBuffer.ALTERNATE, MouseMode(MouseTracking.NONE, alternateScroll = false), ScrollSource.PLAIN))

        assertEquals(ScrollDispatch.None, ViewportScrollRouter.dispatch(0, ScreenBuffer.PRIMARY, MouseMode(), ScrollSource.PLAIN))
        assertEquals(ScrollDispatch.Scrollback(3), ViewportScrollRouter.dispatch(3, ScreenBuffer.PRIMARY, MouseMode(), ScrollSource.PLAIN))
        assertEquals(
            ScrollDispatch.MouseWheel(listOf("\u001b[<64;5;6M", "\u001b[<64;5;6M")),
            ViewportScrollRouter.dispatch(2, ScreenBuffer.ALTERNATE, MouseMode(MouseTracking.NORMAL), ScrollSource.PLAIN, col = 5, row = 6),
        )
        assertEquals(
            ScrollDispatch.ArrowKeys("\u001bOB\u001bOB\u001bOB"),
            ViewportScrollRouter.dispatch(-3, ScreenBuffer.ALTERNATE, MouseMode(MouseTracking.NONE, alternateScroll = true), ScrollSource.PLAIN, applicationCursor = true),
        )
        assertEquals(
            ScrollDispatch.ArrowKeys("\u001b[A\u001b[A"),
            ViewportScrollRouter.dispatch(2, ScreenBuffer.ALTERNATE, MouseMode(MouseTracking.NONE, alternateScroll = true), ScrollSource.PLAIN, applicationCursor = false),
        )
        assertFalse(MouseMode(MouseTracking.X10).reportsWheel)
        assertTrue(MouseMode(MouseTracking.ANY).reportsWheel)
    }
}
