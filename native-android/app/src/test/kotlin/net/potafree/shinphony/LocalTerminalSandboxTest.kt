package net.potafree.shinphony

import net.potafree.shinphony.terminal.LocalTerminalSandbox
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LocalTerminalSandboxTest {
    private fun newSandbox(): Pair<LocalTerminalSandbox, StringBuilder> {
        val out = StringBuilder()
        val sandbox = LocalTerminalSandbox { bytes ->
            out.append(bytes.toString(Charsets.UTF_8))
        }
        return sandbox to out
    }

    @Test
    fun emitWelcomeIncludesAnsiCjkEmojiNerdFontAndPrompt() {
        val (sandbox, out) = newSandbox()
        sandbox.emitWelcome()
        val text = out.toString()

        assertTrue("Expected ANSI escape sequence in welcome", text.contains("\u001b["))
        assertTrue("Expected CJK in welcome", text.contains("中文"))
        assertTrue("Expected emoji in welcome", text.contains("🚀"))
        assertTrue("Expected Nerd Font glyph in welcome", text.contains("\ue0b0"))
        assertTrue("Expected prompt at end of welcome", text.endsWith(LocalTerminalSandbox.PROMPT))
    }

    @Test
    fun echoesUtf8CjkEmojiAndRunsEchoCommandOnEnter() {
        val (sandbox, out) = newSandbox()
        sandbox.handleInput("echo hi 中文 🚀\r".toByteArray(Charsets.UTF_8))
        val text = out.toString()

        assertTrue("Expected echoed input", text.contains("echo hi 中文 🚀"))
        assertTrue("Expected echo output line", text.contains("\r\nhi 中文 🚀\r\n"))
        assertTrue("Expected prompt after command", text.endsWith(LocalTerminalSandbox.PROMPT))
    }

    @Test
    fun backspaceRemovesLastCodePointIncludingWideCjkAndEmoji() {
        val (sandbox, out) = newSandbox()
        sandbox.handleInput("echo ab中🚀\u007f\u007fc\r".toByteArray(Charsets.UTF_8))
        val text = out.toString()

        assertTrue("Expected backspace erasure", text.contains("\b"))
        assertTrue("Expected updated echo output 'abc'", text.contains("\r\nabc\r\n"))
    }

    @Test
    fun ctrlCCancelsCurrentLineAndReprintsPrompt() {
        val (sandbox, out) = newSandbox()
        sandbox.handleInput("partial-cmd\u0003".toByteArray(Charsets.UTF_8))
        val text = out.toString()

        assertTrue("Expected ^C marker", text.contains("^C\r\n"))
        assertTrue("Expected prompt after Ctrl+C", text.endsWith(LocalTerminalSandbox.PROMPT))

        out.clear()
        sandbox.handleInput("\r".toByteArray(Charsets.UTF_8))
        assertEquals("\r\n${LocalTerminalSandbox.PROMPT}", out.toString())
    }

    @Test
    fun clearCommandEmitsAnsiScreenClearSequence() {
        val (sandbox, out) = newSandbox()
        sandbox.handleInput("clear\r".toByteArray(Charsets.UTF_8))
        val text = out.toString()

        assertTrue("Expected ANSI clear sequence", text.contains("\u001b[2J\u001b[H"))
        assertTrue("Expected prompt after clear", text.endsWith(LocalTerminalSandbox.PROMPT))
    }

    @Test
    fun burstCommandEmits200ColoredAnsiLines() {
        val (sandbox, out) = newSandbox()
        sandbox.handleInput("burst\r".toByteArray(Charsets.UTF_8))
        val text = out.toString()

        val burstLines = text.split("\r\n").filter { it.contains("/200]") }
        assertEquals(200, burstLines.size)
        assertTrue("Expected colored ANSI codes in burst lines", burstLines.all { it.contains("\u001b[") })
        assertTrue("Expected prompt after burst", text.endsWith(LocalTerminalSandbox.PROMPT))
    }

    @Test
    fun hcCommandEmitsStructuredHcMessageBlock() {
        val (sandbox, out) = newSandbox()
        sandbox.handleInput("hc\r".toByteArray(Charsets.UTF_8))
        val text = out.toString()

        assertTrue("Expected <hc from=\"t3g1\" block", text.contains("<hc from=\"t3g1\""))
        assertTrue("Expected closing </hc> tag", text.contains("</hc>"))
        assertTrue("Expected prompt after hc", text.endsWith(LocalTerminalSandbox.PROMPT))
    }

    @Test
    fun handlesCrlfWithoutDoublePromptAndIgnoresBracketedPasteMarkers() {
        val (sandbox, out) = newSandbox()
        sandbox.handleInput("\u001b[200~echo pasted\u001b[201~\r\n".toByteArray(Charsets.UTF_8))
        val text = out.toString()

        assertFalse("Bracketed paste start marker must not appear in output", text.contains("[200~"))
        assertFalse("Bracketed paste end marker must not appear in output", text.contains("[201~"))
        assertTrue("Expected pasted echo output", text.contains("\r\npasted\r\n"))
        val promptCount = text.windowed(LocalTerminalSandbox.PROMPT.length).count { it == LocalTerminalSandbox.PROMPT }
        assertEquals(1, promptCount)
    }
}
