package net.potafree.shinphony.feature.terminal.bridge

import net.potafree.shinphony.core.models.terminal.MouseMode
import net.potafree.shinphony.core.models.terminal.ScreenBuffer
import net.potafree.shinphony.core.models.terminal.ScrollSource
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange

data class TerminalHostModes(
    val cols: Int = 80,
    val rows: Int = 24,
    val screen: ScreenBuffer = ScreenBuffer.PRIMARY,
    val mouseMode: MouseMode = MouseMode(),
    val scrollSource: ScrollSource = ScrollSource.PLAIN,
    val applicationCursor: Boolean = false,
    val bracketedPaste: Boolean = false,
    val isAtBottom: Boolean = true,
    val cursorVisible: Boolean = true,
    val isComposing: Boolean = false,
)

data class TerminalCursorMetrics(
    val xPx: Float = 0f,
    val yPx: Float = 0f,
    val cellWidthPx: Float = 18f,
    val cellHeightPx: Float = 36f,
)

interface TerminalHostBridge {
    fun sendInput(bytes: ByteArray)
    fun resizeGrid(cols: Int, rows: Int)
    fun scrollViewportDelta(lines: Int)
    fun setSelection(range: TerminalSelectionRange?)
    fun extractSelectedText(range: TerminalSelectionRange): String
    fun setComposingText(text: String)
    fun applyAppearance(appearance: TerminalAppearance, isDarkChrome: Boolean)
    fun currentModes(): TerminalHostModes
    fun cellAtPoint(xPx: Float, yPx: Float): TerminalCellPos?
    fun showMagnifier(xPx: Float, yPx: Float)
    fun dismissMagnifier()
    fun cursorMetrics(): TerminalCursorMetrics = TerminalCursorMetrics()
    fun visibleRowText(row: Int): String? = null
    fun visibleRowCount(): Int = currentModes().rows
    fun cursorCell(): TerminalCellPos? = null
    fun rowIsWrapContinuation(row: Int): Boolean = false
    fun rowWraps(row: Int): Boolean = false
}
