package net.potafree.shinphony.terminal

import net.potafree.shinphony.core.models.terminal.CopyTextCleanup
import net.potafree.shinphony.native.ghostty.GhosttyTerminalSession

/**
 * Pure Kotlin local PTY-like sandbox feeding [GhosttyTerminalSession] prior to M2 SSH wiring.
 *
 * Accepts a raw byte sink so all ANSI, CJK, emoji, line-editing, and command behaviors
 * remain 100% unit-testable on the JVM without loading native libraries.
 */
class LocalTerminalSandbox(
    private val writeOutput: (ByteArray) -> Unit,
) {
    constructor(session: GhosttyTerminalSession) : this(
        writeOutput = { bytes ->
            if (!session.isClosed && bytes.isNotEmpty()) {
                session.write(bytes)
            }
        },
    )

    private val lock = Any()
    private val lineBuffer = StringBuilder()
    private var lastWasCr = false

    fun emitWelcome() {
        val banner = buildString {
            append("\u001b[1;32mShinphony\u001b[0m ")
            append("\u001b[38;5;208mLocal Sandbox\u001b[0m ")
            append("\u001b[38;2;90;200;250m(M1)\u001b[0m\r\n")
            append("CJK: 中文 / 繁體 / 日本語 / 한국어  Emoji: 🚀🎉\r\n")
            append("Nerd: \ue0b0 \uf126 feat/android-m1-app-wiring\r\n")
            append("Commands: echo <text>, clear, burst, hc, help\r\n")
            append(PROMPT)
        }
        emit(banner)
    }

    fun handleInput(bytes: ByteArray) {
        if (bytes.isEmpty()) return
        val sanitized = bytes.toString(Charsets.UTF_8)
            .replace(BRACKET_START, "")
            .replace(BRACKET_END, "")
        val out = StringBuilder()
        synchronized(lock) {
            var i = 0
            while (i < sanitized.length) {
                val cp = sanitized.codePointAt(i)
                val charCount = Character.charCount(cp)
                when {
                    cp == 0x1B -> {
                        // Skip simple CSI / SS3 sequences (e.g., arrow keys) from the line buffer.
                        i = skipEscapeSequence(sanitized, i)
                        lastWasCr = false
                        continue
                    }
                    cp == 0x03 -> {
                        lastWasCr = false
                        lineBuffer.setLength(0)
                        out.append("^C\r\n").append(PROMPT)
                    }
                    cp == 0x04 -> {
                        lastWasCr = false
                        if (lineBuffer.isEmpty()) {
                            out.append("\r\n").append(PROMPT)
                        }
                    }
                    cp == 0x0C -> {
                        lastWasCr = false
                        out.append(CLEAR_SCREEN).append(PROMPT).append(lineBuffer)
                    }
                    cp == 0x7F || cp == 0x08 -> {
                        lastWasCr = false
                        if (lineBuffer.isNotEmpty()) {
                            val removedCp = lineBuffer.codePointBefore(lineBuffer.length)
                            val removedChars = Character.charCount(removedCp)
                            val removedStr = String(Character.toChars(removedCp))
                            val width = CopyTextCleanup.columns(removedStr).coerceAtLeast(1)
                            lineBuffer.delete(lineBuffer.length - removedChars, lineBuffer.length)
                            repeat(width) { out.append('\b') }
                            repeat(width) { out.append(' ') }
                            repeat(width) { out.append('\b') }
                        }
                    }
                    cp == '\r'.code -> {
                        lastWasCr = true
                        submitLine(out)
                    }
                    cp == '\n'.code -> {
                        if (lastWasCr) {
                            lastWasCr = false
                        } else {
                            submitLine(out)
                        }
                    }
                    cp < 0x20 && cp != '\t'.code -> {
                        lastWasCr = false
                    }
                    else -> {
                        lastWasCr = false
                        val glyph = String(Character.toChars(cp))
                        lineBuffer.append(glyph)
                        out.append(glyph)
                    }
                }
                i += charCount
            }
        }
        if (out.isNotEmpty()) {
            emit(out.toString())
        }
    }

    private fun submitLine(out: StringBuilder) {
        val raw = lineBuffer.toString()
        lineBuffer.setLength(0)
        out.append("\r\n")
        val trimmed = raw.trim()
        when {
            trimmed.isEmpty() -> out.append(PROMPT)
            trimmed == "clear" -> out.append(CLEAR_SCREEN).append(PROMPT)
            trimmed == "burst" -> {
                appendBurstLines(out)
                out.append(PROMPT)
            }
            trimmed == "hc" -> {
                out.append("\u001b[36m")
                    .append(SAMPLE_HC_MESSAGE)
                    .append("\u001b[0m\r\n")
                    .append(PROMPT)
            }
            trimmed == "help" -> {
                out.append("Available commands: echo <text>, clear, burst, hc, help\r\n")
                    .append(PROMPT)
            }
            trimmed == "echo" -> out.append("\r\n").append(PROMPT)
            trimmed.startsWith("echo ") -> out.append(trimmed.removePrefix("echo ")).append("\r\n").append(PROMPT)
            else -> out.append("sandbox: ").append(trimmed).append("\r\n").append(PROMPT)
        }
    }

    private fun appendBurstLines(out: StringBuilder) {
        for (index in 1..BURST_LINE_COUNT) {
            val ansi16 = 31 + (index % 6)
            val ansi256 = 16 + ((index * 7) % 216)
            val r = (index * 11) % 256
            val g = (80 + index * 5) % 256
            val b = (255 - index) % 256
            out.append("\u001b[1;").append(ansi16).append('m')
                .append(String.format("[%03d/%03d]", index, BURST_LINE_COUNT))
                .append("\u001b[0m ")
                .append("\u001b[38;5;").append(ansi256).append("mANSI-256\u001b[0m ")
                .append("\u001b[38;2;").append(r).append(';').append(g).append(';').append(b)
                .append("mTrueColor 中文 🚀\u001b[0m\r\n")
        }
    }

    private fun skipEscapeSequence(text: String, escIndex: Int): Int {
        var i = escIndex + 1
        if (i >= text.length) return i
        val lead = text[i]
        if (lead == '[' || lead == 'O') {
            i++
            while (i < text.length) {
                val ch = text[i]
                i++
                if (ch.code in 0x40..0x7E) break
            }
            return i
        }
        return i + 1
    }

    private fun emit(text: String) {
        writeOutput(text.toByteArray(Charsets.UTF_8))
    }

    companion object {
        const val PROMPT: String = "shinphony-local ~ % "
        const val BURST_LINE_COUNT: Int = 200
        const val CLEAR_SCREEN: String = "\u001b[2J\u001b[H"
        const val BRACKET_START: String = "\u001b[200~"
        const val BRACKET_END: String = "\u001b[201~"
        const val SAMPLE_HC_MESSAGE: String =
            "<hc from=\"t3g1\" reach=\"hc send t3g1\">Build #1085 wired :feature:terminal to :native:terminal-gl and :native:ghostty-vt cleanly.</hc>"
    }
}
