package net.potafree.shinphony.feature.terminal.input

import net.potafree.shinphony.core.models.terminal.ScrollDispatch
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.core.models.terminal.ViewportScrollRouter
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.links.TerminalBufferLinks
import net.potafree.shinphony.feature.terminal.links.TerminalLink

class TerminalGestureController(
    private val bridge: TerminalHostBridge,
    private val onSelectionChanged: (TerminalSelectionRange?) -> Unit = {},
    private val onClearSelectionWithoutIme: () -> Unit = {},
    private val onLinkTapped: (TerminalLink) -> Unit = {},
    private val onPromptCursorMoved: (Int) -> Unit = {},
) {
    private var scrollRemainderPx: Float = 0f
    private var selectionAnchor: TerminalCellPos? = null
    private var activeSelection: TerminalSelectionRange? = null

    fun onVerticalScroll(deltaYPx: Float, focusXPx: Float, focusYPx: Float) {
        val cellHeight = bridge.cursorMetrics().cellHeightPx.coerceAtLeast(1f)
        scrollRemainderPx += deltaYPx
        val lines = (scrollRemainderPx / cellHeight).toInt()
        if (lines != 0) {
            scrollRemainderPx -= lines * cellHeight
            dispatchLines(lines, focusXPx, focusYPx)
        }
    }

    fun onVerticalFling(velocityYPx: Float, focusXPx: Float, focusYPx: Float) {
        val cellHeight = bridge.cursorMetrics().cellHeightPx.coerceAtLeast(1f)
        val impulseLines = (velocityYPx / (cellHeight * FLING_DIVISOR)).toInt().coerceIn(-MAX_FLING_LINES, MAX_FLING_LINES)
        if (impulseLines != 0) {
            dispatchLines(impulseLines, focusXPx, focusYPx)
        }
    }

    fun onLongPress(xPx: Float, yPx: Float) {
        val cell = bridge.cellAtPoint(xPx, yPx) ?: return
        selectionAnchor = cell
        val range = TerminalSelectionRange(cell, cell)
        activeSelection = range
        bridge.setSelection(range)
        bridge.showMagnifier(xPx, yPx)
        onSelectionChanged(range)
    }

    fun onSelectionDrag(xPx: Float, yPx: Float) {
        val anchor = selectionAnchor ?: return
        val cell = bridge.cellAtPoint(xPx, yPx) ?: return
        val range = TerminalSelectionRange(anchor, cell).normalized()
        activeSelection = range
        bridge.setSelection(range)
        bridge.showMagnifier(xPx, yPx)
        onSelectionChanged(range)
    }

    fun onSelectionDragEnd() {
        bridge.dismissMagnifier()
    }

    fun syncSelection(range: TerminalSelectionRange?) {
        activeSelection = range
        if (range == null) {
            selectionAnchor = null
        }
    }

    fun onSingleTap(xPx: Float, yPx: Float): Boolean {
        if (activeSelection != null) {
            selectionAnchor = null
            activeSelection = null
            bridge.setSelection(null)
            bridge.dismissMagnifier()
            onSelectionChanged(null)
            onClearSelectionWithoutIme()
            return true
        }
        val cell = bridge.cellAtPoint(xPx, yPx) ?: return false
        val promptPlan = PromptClickPlanner.planMove(cell, bridge)
        if (promptPlan != null) {
            bridge.sendInput(promptPlan.bytes)
            onPromptCursorMoved(promptPlan.steps)
            return true
        }
        val link = TerminalBufferLinks.linkAt(cell, bridge)
        if (link != null && link.opensOnSingleTap) {
            onLinkTapped(link)
            return true
        }
        return false
    }

    private fun dispatchLines(lineDelta: Int, focusXPx: Float, focusYPx: Float) {
        val modes = bridge.currentModes()
        val cell = bridge.cellAtPoint(focusXPx, focusYPx)
        val col1Based = (cell?.col ?: 0) + 1
        val row1Based = (cell?.row ?: 0) + 1
        when (
            val dispatch = ViewportScrollRouter.dispatch(
                lineDelta = lineDelta,
                screen = modes.screen,
                mouseMode = modes.mouseMode,
                source = modes.scrollSource,
                col = col1Based,
                row = row1Based,
                maxCols = modes.cols,
                maxRows = modes.rows,
                applicationCursor = modes.applicationCursor,
            )
        ) {
            is ScrollDispatch.Scrollback -> bridge.scrollViewportDelta(dispatch.lines)
            is ScrollDispatch.MouseWheel -> dispatch.events.forEach { event ->
                bridge.sendInput(event.toByteArray(Charsets.UTF_8))
            }
            is ScrollDispatch.ArrowKeys -> {
                if (dispatch.sequence.isNotEmpty()) {
                    bridge.sendInput(dispatch.sequence.toByteArray(Charsets.UTF_8))
                }
            }
            ScrollDispatch.None -> Unit
        }
    }

    companion object {
        private const val FLING_DIVISOR = 12f
        private const val MAX_FLING_LINES = 12
    }
}
