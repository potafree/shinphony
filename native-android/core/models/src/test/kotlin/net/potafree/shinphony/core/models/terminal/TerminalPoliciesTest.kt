package net.potafree.shinphony.core.models.terminal

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class TerminalPoliciesTest {

    @Test
    fun pasteSafetyWrapsBracketedStripsInjectionAndFlagsUnsafeText() {
        assertEquals(PasteDecision.EMPTY, PasteSafety.decide("", bracketed = false))
        assertEquals(PasteDecision.EMPTY, PasteSafety.decide("", bracketed = true))
        assertEquals(PasteDecision.SEND, PasteSafety.decide("hello world", bracketed = false))
        assertEquals(PasteDecision.NEEDS_CONFIRMATION, PasteSafety.decide("line1\nline2", bracketed = false))
        assertEquals(PasteDecision.NEEDS_CONFIRMATION, PasteSafety.decide("line1\rline2", bracketed = false))
        assertEquals(PasteDecision.SEND, PasteSafety.decide("line1\nline2", bracketed = true))

        assertTrue(PasteSafety.requiresConfirmation("a\nb"))
        assertTrue(PasteSafety.requiresConfirmation("a\u0007b"))
        assertTrue(PasteSafety.requiresConfirmation("a\u001b[201~b"))
        assertFalse(PasteSafety.requiresConfirmation("plain\ttext"))

        val injected = "safe\u001b[201~evil\u001b[200~more\u0085end"
        val encoded = PasteSafety.encode(injected, bracketed = true)
        assertTrue(encoded.startsWith(PasteSafety.BRACKET_START))
        assertTrue(encoded.endsWith(PasteSafety.BRACKET_END))
        val inner = encoded.removePrefix(PasteSafety.BRACKET_START).removeSuffix(PasteSafety.BRACKET_END)
        assertFalse(inner.contains(PasteSafety.BRACKET_END))
        assertFalse(inner.contains(PasteSafety.BRACKET_START))
        assertFalse(inner.contains('\u001b'))
        assertFalse(inner.contains('\u0085'))
        assertEquals("safeevilmoreend", inner)

        assertEquals("a\rb\rc", PasteSafety.encode("a\r\nb\nc", bracketed = false))
    }

    @Test
    fun copyTextCleanupSupportsAllThreeModesAndAgentReflow() {
        assertEquals("hello\nworld", CopyTextCleanup.copy("hello   \nworld\t\n\n"))

        val wrappedParagraph = "This is a simple paragraph that was\nwrapped across two lines."
        assertEquals(
            "This is a simple paragraph that was wrapped across two lines.",
            CopyTextCleanup.copyAsOneLine(wrappedParagraph),
        )

        val cjk = "你好世界\n欢迎使用"
        assertEquals("你好世界欢迎使用", CopyTextCleanup.copyAsOneLine(cjk))

        val quoted = "> first line\n> second line"
        val cleanedQuote = CopyTextCleanup.tidy(quoted, TerminalCopyOptions(joinParagraphs = true, removeQuotePrefix = true))
        assertEquals("first line second line", cleanedQuote)

        val fenced = "```kotlin\nval x = 1\nval y = 2\n```"
        assertEquals(fenced, CopyTextCleanup.tidy(fenced))

        val splitUrl = "See https://example.com/docs/\ngetting-started/index.html"
        assertEquals("See https://example.com/docs/getting-started/index.html", CopyTextCleanup.tidy(splitUrl, TerminalCopyOptions(repairLinks = true)))
        assertEquals("See https://example.com/docs/getting-started/index.html", CopyTextCleanup.tidy("See https://example.com/docs/\ngetting-started/index.html", TerminalCopyOptions(joinParagraphs = false, repairLinks = true)))
        assertEquals("See https://example.com/docs/\n?page=2", CopyTextCleanup.tidy("See https://example.com/docs/\n?page=2", TerminalCopyOptions(repairLinks = false)))
        assertEquals("See https://example.com/docs/?page=2", CopyTextCleanup.tidy("See https://example.com/docs/?page=2", TerminalCopyOptions(repairLinks = true)))
        assertEquals("See https://example.com/docs/42", CopyTextCleanup.tidy("See https://example.com/docs/\n42", TerminalCopyOptions(repairLinks = true)))

        // AgentCopyReflow: greedy word wrap at narrow column width with lead + gutter.
        val rows = listOf(
            CopiedRow("⏺ This is a long response that clearly"),
            CopiedRow("  wraps onto the next line cleanly."),
        )
        val reflowed = AgentCopyReflow.reflow(rows, cols = 40)
        assertEquals("This is a long response that clearly wraps onto the next line cleanly.", reflowed)

        val gutterRows = listOf(
            CopiedRow("  ▎ First sentence that definitely fits"),
            CopiedRow("  ▎ tightly on the wrapped column edge."),
        )
        assertEquals("First sentence that definitely fits tightly on the wrapped column edge.", AgentCopyReflow.reflow(gutterRows, cols = 42))

        // Clean up & copy runs reflow for agent output and preserves code fences / removes quotes otherwise.
        val agentText = "⏺ Here is a long answer that fills the\n  entire width of the terminal pane."
        assertEquals(
            "Here is a long answer that fills the entire width of the terminal pane.",
            CopyTextCleanup.format(agentText, CopyMode.CLEAN_UP_AND_COPY, cols = 40),
        )

        // Plain non-agent text returns null from AgentCopyReflow.reflow.
        assertNull(AgentCopyReflow.reflow(listOf(CopiedRow("plain line one"), CopiedRow("plain line two")), cols = 80))

        // Column width counts CJK and emoji as 2.
        assertEquals(4, CopyTextCleanup.columns("你好"))
        assertEquals(2, CopyTextCleanup.columns("🙂"))
        assertEquals(5, CopyTextCleanup.columns("a你好"))
    }

    @Test
    fun cursorBlinkPolicySettlesAfter15sAndEmitsZeroWakeupsWhenDisabledPowerSaveOrUnfocused() {
        val policy = CursorBlinkPolicy()

        // Active blink at t=0: visible, next wake at 530ms
        val d0 = policy.evaluate(nowMs = 0L, blinkEnabled = true, isPowerSaveMode = false, isFocused = true)
        assertEquals(CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = 530L), d0)

        // At t=530ms: hidden, next wake at 530ms
        val d1 = policy.evaluate(nowMs = 530L, blinkEnabled = true, isPowerSaveMode = false, isFocused = true)
        assertEquals(CursorBlinkDecision(cursorVisible = false, nextWakeDelayMs = 530L), d1)

        // Disabled / power save / unfocused -> steady visible, null wake delay (0 wakeups)
        assertEquals(
            CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null),
            policy.evaluate(nowMs = 600L, blinkEnabled = false, isPowerSaveMode = false, isFocused = true),
        )
        assertEquals(
            CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null),
            policy.evaluate(nowMs = 600L, blinkEnabled = true, isPowerSaveMode = true, isFocused = true),
        )
        assertEquals(
            CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null),
            policy.evaluate(nowMs = 600L, blinkEnabled = true, isPowerSaveMode = false, isFocused = false),
        )
        assertEquals(
            CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null),
            policy.evaluate(nowMs = 600L, blinkEnabled = true, isPowerSaveMode = false, isFocused = true, isReduceMotion = true),
        )

        // Just before settle while OFF: 14_900 / 530 = 28 (even -> visible), so check 14_500 / 530 = 27 (odd -> hidden)
        // Next flip = 28 * 530 = 14_840 < 15_000 -> delay 340
        val beforeSettle = policy.evaluate(nowMs = 14_500L, blinkEnabled = true, isPowerSaveMode = false, isFocused = true)
        assertFalse(beforeSettle.cursorVisible)
        assertEquals(340L, beforeSettle.nextWakeDelayMs)

        // At 14_840: 28 (visible), next flip 29 * 530 = 15_370 >= 15_000 -> already ON, so settle with 0 wakeups!
        val settleWhileOn = policy.evaluate(nowMs = 14_840L, blinkEnabled = true, isPowerSaveMode = false, isFocused = true)
        assertEquals(CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null), settleWhileOn)

        // At 15_000ms: settled -> steady visible, null wake delay
        val settled = policy.evaluate(nowMs = 15_000L, blinkEnabled = true, isPowerSaveMode = false, isFocused = true)
        assertEquals(CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null), settled)
        assertTrue(policy.isSettled(15_000L))

        // Activity restarts blink
        policy.reset(nowMs = 20_000L)
        assertFalse(policy.isSettled(20_000L))
        assertEquals(
            CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = 530L),
            policy.evaluate(nowMs = 20_000L, blinkEnabled = true, isPowerSaveMode = false, isFocused = true),
        )

        // When settle occurs during OFF phase, schedule one final wake to turn steady-on at settleTimeoutMs.
        val shortPolicy = CursorBlinkPolicy(settleTimeoutMs = 1_000L, halfPeriodMs = 530L)
        shortPolicy.reset(nowMs = 0L)
        val offBeforeSettle = shortPolicy.evaluate(nowMs = 700L, blinkEnabled = true, isPowerSaveMode = false, isFocused = true)
        assertEquals(CursorBlinkDecision(cursorVisible = false, nextWakeDelayMs = 300L), offBeforeSettle)
        val atSettle = shortPolicy.evaluate(nowMs = 1_000L, blinkEnabled = true, isPowerSaveMode = false, isFocused = true)
        assertEquals(CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null), atSettle)
    }

    @Test
    fun selectionRangeNormalizesContainsAndExpandsWordAndLine() {
        val reversed = TerminalSelectionRange(TerminalCellPos(5, 10), TerminalCellPos(2, 4))
        val norm = reversed.normalized()
        assertEquals(TerminalCellPos(2, 4), norm.start)
        assertEquals(TerminalCellPos(5, 10), norm.end)
        assertEquals(4, norm.rowSpan)

        assertTrue(reversed.contains(2, 4))
        assertTrue(reversed.contains(3, 0))
        assertTrue(reversed.contains(5, 10))
        assertFalse(reversed.contains(2, 3))
        assertFalse(reversed.contains(5, 11))

        val rect = TerminalSelectionRange(TerminalCellPos(4, 12), TerminalCellPos(2, 5), rectangle = true)
        assertEquals(TerminalCellPos(2, 5), rect.normalized().start)
        assertEquals(TerminalCellPos(4, 12), rect.normalized().end)
        assertTrue(rect.contains(3, 8))
        assertFalse(rect.contains(3, 4))
        assertFalse(rect.contains(3, 13))

        val word = TerminalSelectionRange.expandWord("echo hello_world!", row = 7, col = 8)
        assertNotNull(word)
        assertEquals(TerminalSelectionRange(TerminalCellPos(7, 5), TerminalCellPos(7, 15)), word)
        assertNull(TerminalSelectionRange.expandWord("hello world", row = 7, col = 5))

        assertEquals(
            TerminalSelectionRange(TerminalCellPos(3, 0), TerminalCellPos(3, 79)),
            TerminalSelectionRange.expandLine(row = 3, cols = 80),
        )
    }
}
