package net.potafree.shinphony.feature.terminal

import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.feature.terminal.bridge.TerminalCursorMetrics
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes

class FakeTerminalHostBridge(
    var modes: TerminalHostModes = TerminalHostModes(),
    var metrics: TerminalCursorMetrics = TerminalCursorMetrics(xPx = 36f, yPx = 72f, cellWidthPx = 18f, cellHeightPx = 36f),
    var selectedTextProvider: (TerminalSelectionRange) -> String = { "" },
    var visibleRows: List<String> = emptyList(),
    var wrappedContinuationRows: Set<Int> = emptySet(),
    var cursorPosition: TerminalCellPos? = null,
) : TerminalHostBridge {

    val sentBytes: MutableList<ByteArray> = mutableListOf()
    val resizes: MutableList<Pair<Int, Int>> = mutableListOf()
    val scrollDeltas: MutableList<Int> = mutableListOf()
    val selections: MutableList<TerminalSelectionRange?> = mutableListOf()
    val composingHistory: MutableList<String> = mutableListOf()
    val appliedAppearances: MutableList<Pair<TerminalAppearance, Boolean>> = mutableListOf()
    val magnifierPoints: MutableList<Pair<Float, Float>> = mutableListOf()
    var magnifierDismissCount: Int = 0
    var visibleRowTextCalls: Int = 0

    fun sentUtf8(): String = sentBytes.joinToString("") { it.toString(Charsets.UTF_8) }

    override fun sendInput(bytes: ByteArray) {
        sentBytes.add(bytes.copyOf())
    }

    override fun resizeGrid(cols: Int, rows: Int) {
        resizes.add(cols to rows)
    }

    override fun scrollViewportDelta(lines: Int) {
        scrollDeltas.add(lines)
    }

    override fun setSelection(range: TerminalSelectionRange?) {
        selections.add(range)
    }

    override fun extractSelectedText(range: TerminalSelectionRange): String =
        selectedTextProvider(range)

    override fun setComposingText(text: String) {
        composingHistory.add(text)
    }

    override fun applyAppearance(appearance: TerminalAppearance, isDarkChrome: Boolean) {
        appliedAppearances.add(appearance to isDarkChrome)
    }

    override fun currentModes(): TerminalHostModes = modes

    override fun cellAtPoint(xPx: Float, yPx: Float): TerminalCellPos? {
        if (xPx < 0f || yPx < 0f) return null
        val col = (xPx / metrics.cellWidthPx).toInt().coerceIn(0, (modes.cols - 1).coerceAtLeast(0))
        val row = (yPx / metrics.cellHeightPx).toInt().coerceIn(0, (modes.rows - 1).coerceAtLeast(0))
        return TerminalCellPos(row = row, col = col)
    }

    override fun showMagnifier(xPx: Float, yPx: Float) {
        magnifierPoints.add(xPx to yPx)
    }

    override fun dismissMagnifier() {
        magnifierDismissCount++
    }

    override fun cursorMetrics(): TerminalCursorMetrics = metrics

    override fun visibleRowText(row: Int): String? {
        visibleRowTextCalls++
        return visibleRows.getOrNull(row)
    }

    override fun visibleRowCount(): Int =
        if (visibleRows.isNotEmpty()) visibleRows.size else modes.rows

    override fun cursorCell(): TerminalCellPos? = cursorPosition

    override fun rowIsWrapContinuation(row: Int): Boolean = row in wrappedContinuationRows
}
