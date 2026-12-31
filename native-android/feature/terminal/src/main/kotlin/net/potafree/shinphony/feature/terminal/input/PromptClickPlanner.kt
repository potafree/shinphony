package net.potafree.shinphony.feature.terminal.input

import kotlin.math.abs
import net.potafree.shinphony.core.models.terminal.MouseTracking
import net.potafree.shinphony.core.models.terminal.ScreenBuffer
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes

data class PromptMovePlan(
    val steps: Int,
    val sequence: String,
) {
    val bytes: ByteArray
        get() = sequence.toByteArray(Charsets.UTF_8)
}

/**
 * Tap a character on the active primary-screen shell prompt to move the cursor there
 * via discrete left/right arrow sequences (works across readline, zle, and Ink).
 */
object PromptClickPlanner {

    const val MAX_STEPS: Int = 512

    private val promptDelimiters = listOf("% ", "$ ", "# ", "❯ ", "› ", "➜ ", "> ")

    fun planMove(target: TerminalCellPos, bridge: TerminalHostBridge): PromptMovePlan? {
        val cursor = bridge.cursorCell() ?: return null
        val modes = bridge.currentModes()
        val rowText = bridge.visibleRowText(cursor.row) ?: return null
        return planMove(cursor = cursor, target = target, rowText = rowText, modes = modes)
    }

    fun planMove(
        cursor: TerminalCellPos,
        target: TerminalCellPos,
        rowText: String,
        modes: TerminalHostModes,
    ): PromptMovePlan? {
        if (modes.screen != ScreenBuffer.PRIMARY) return null
        if (modes.mouseMode.tracking != MouseTracking.NONE) return null
        if (!modes.isAtBottom) return null
        if (!modes.cursorVisible) return null
        if (modes.isComposing) return null
        if (modes.cols <= 0) return null
        if (target.row != cursor.row) return null
        if (target.col !in 0 until modes.cols) return null
        if (cursor.col !in 0..modes.cols) return null

        val trimmedEndCol = contentEndColumn(rowText, modes.cols)
        if (trimmedEndCol == 0 && cursor.col == 0) return null

        val promptInputStart = detectPromptInputStart(rowText, cursor.col)
        if (promptInputStart != null && target.col < promptInputStart) {
            return null
        }

        val clampedTargetCol = target.col.coerceAtMost(maxOf(trimmedEndCol, cursor.col))
        val effectiveTargetCol = if (promptInputStart != null) {
            clampedTargetCol.coerceAtLeast(promptInputStart)
        } else {
            clampedTargetCol
        }

        val targetCharIdx = columnToCharIndex(rowText, effectiveTargetCol)
        val cursorCharIdx = columnToCharIndex(rowText, cursor.col)
        val delta = targetCharIdx - cursorCharIdx
        if (delta == 0 || abs(delta) > MAX_STEPS) return null

        return PromptMovePlan(
            steps = delta,
            sequence = encodeSteps(delta, modes.applicationCursor),
        )
    }

    fun encodeSteps(steps: Int, applicationCursor: Boolean): String {
        if (steps == 0) return ""
        val token = when {
            steps > 0 && applicationCursor -> "\u001bOC"
            steps > 0 -> "\u001b[C"
            applicationCursor -> "\u001bOD"
            else -> "\u001b[D"
        }
        return token.repeat(abs(steps))
    }

    private fun detectPromptInputStart(rowText: String, cursorCol: Int): Int? {
        val searchLimit = columnToUtf16Offset(rowText, cursorCol).coerceAtMost(rowText.length)
        if (searchLimit <= 0) return null
        val prefix = rowText.substring(0, searchLimit)
        var bestEnd: Int? = null
        for (delimiter in promptDelimiters) {
            val idx = prefix.lastIndexOf(delimiter)
            if (idx >= 0) {
                val after = idx + delimiter.length
                if (bestEnd == null || after > bestEnd) {
                    bestEnd = after
                }
            }
        }
        return bestEnd?.let { charIndexToColumn(rowText, it) }
    }

    private fun columnToUtf16Offset(rowText: String, targetCol: Int): Int {
        var col = 0
        var i = 0
        while (i < rowText.length && col < targetCol) {
            val cp = rowText.codePointAt(i)
            val width = cellWidth(cp)
            if (targetCol < col + width) {
                return i
            }
            col += width
            i += Character.charCount(cp)
        }
        return i
    }

    private fun contentEndColumn(rowText: String, cols: Int): Int {
        var col = 0
        var lastContentEnd = 0
        var i = 0
        while (i < rowText.length && col < cols) {
            val cp = rowText.codePointAt(i)
            val width = cellWidth(cp)
            if (cp != 0x20 && cp !in 0x2500..0x257F) {
                lastContentEnd = (col + width).coerceAtMost(cols)
            }
            col += width
            i += Character.charCount(cp)
        }
        return lastContentEnd
    }

    private fun columnToCharIndex(rowText: String, targetCol: Int): Int {
        var col = 0
        var chars = 0
        var i = 0
        while (i < rowText.length && col < targetCol) {
            val cp = rowText.codePointAt(i)
            val width = cellWidth(cp)
            if (targetCol < col + width) {
                // Tap on spacer tail of a wide character snaps to its head character.
                return chars
            }
            col += width
            chars++
            i += Character.charCount(cp)
        }
        return chars + (targetCol - col).coerceAtLeast(0)
    }

    private fun charIndexToColumn(rowText: String, charOffset: Int): Int {
        var col = 0
        var i = 0
        val limit = charOffset.coerceAtMost(rowText.length)
        while (i < limit) {
            val cp = rowText.codePointAt(i)
            col += cellWidth(cp)
            i += Character.charCount(cp)
        }
        return col
    }

    private fun cellWidth(cp: Int): Int {
        val wide = cp in 0x1100..0x115F ||
            cp in 0x2E80..0xA4CF ||
            cp in 0xAC00..0xD7A3 ||
            cp in 0xF900..0xFAFF ||
            cp in 0xFE30..0xFE4F ||
            cp in 0xFF00..0xFF60 ||
            cp in 0xFFE0..0xFFE6 ||
            cp in 0x1F300..0x1FAFF ||
            cp in 0x20000..0x3FFFD
        return if (wide) 2 else 1
    }
}
