package net.potafree.shinphony.terminal

import android.os.PowerManager
import android.widget.Magnifier
import net.potafree.shinphony.core.models.terminal.MouseMode
import net.potafree.shinphony.core.models.terminal.MouseTracking
import net.potafree.shinphony.core.models.terminal.ScreenBuffer
import net.potafree.shinphony.core.models.terminal.ScrollSource
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalCursorStyle as CoreCursorStyle
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.feature.terminal.bridge.TerminalCursorMetrics
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.native.ghostty.GhosttyCursorState
import net.potafree.shinphony.native.ghostty.GhosttyModeFlags
import net.potafree.shinphony.native.ghostty.GhosttyTerminalSession
import net.potafree.shinphony.native.ghostty.GhosttyViewportState
import net.potafree.shinphony.native.terminalgl.CellMetrics
import net.potafree.shinphony.native.terminalgl.TerminalCursorStyle as GlCursorStyle
import net.potafree.shinphony.native.terminalgl.TerminalGlFrameRateMode
import net.potafree.shinphony.native.terminalgl.TerminalGlPalette
import net.potafree.shinphony.native.terminalgl.TerminalGlSelection
import net.potafree.shinphony.native.terminalgl.TerminalSurfaceHost

/**
 * Pure JVM-testable mapper between `:core:models` / `:feature:terminal` contracts
 * and `:native:ghostty-vt` / `:native:terminal-gl` value types.
 */
object TerminalGlPaletteMapper {
    fun toGlPalette(
        appearance: TerminalAppearance,
        isDarkChrome: Boolean,
        isPowerSaveMode: Boolean,
    ): TerminalGlPalette {
        val resolved = appearance.resolvePalette(isDark = isDarkChrome)
        val cursorStyle = when (appearance.cursorStyle) {
            CoreCursorStyle.BAR -> GlCursorStyle.BAR
            CoreCursorStyle.BLOCK -> GlCursorStyle.BLOCK
            CoreCursorStyle.UNDERLINE -> GlCursorStyle.UNDERLINE
        }
        val preferredFrameRateHz = when (appearance.frameRateMode) {
            TerminalFrameRateMode.HZ_60 -> 60f
            TerminalFrameRateMode.AUTO,
            TerminalFrameRateMode.HZ_120,
            -> 120f
        }
        val glFrameRateMode = when (appearance.frameRateMode) {
            TerminalFrameRateMode.AUTO -> TerminalGlFrameRateMode.AUTO
            TerminalFrameRateMode.HZ_60 -> TerminalGlFrameRateMode.HZ_60
            TerminalFrameRateMode.HZ_120 -> TerminalGlFrameRateMode.HZ_120
        }
        return TerminalGlPalette(
            fgArgb = resolved.foreground.toInt(),
            bgArgb = resolved.background.toInt(),
            cursorArgb = resolved.cursor.toInt(),
            selectionArgb = resolved.selection.toInt(),
            ansi16Argb = IntArray(16) { idx -> resolved.ansi[idx].toInt() },
            fontAssetName = appearance.fontFamily.fileName,
            fontSizeSp = appearance.fontSize.toFloat(),
            cursorStyle = cursorStyle,
            cursorBlinkEnabled = appearance.cursorBlink && !isPowerSaveMode,
            powerSaveMode = isPowerSaveMode,
            preferredFrameRateHz = preferredFrameRateHz,
            frameRateMode = glFrameRateMode,
        )
    }

    fun toGlSelection(range: TerminalSelectionRange?): TerminalGlSelection? {
        val normalized = range?.normalized() ?: return null
        return TerminalGlSelection(
            startRow = normalized.start.row,
            startCol = normalized.start.col,
            endRow = normalized.end.row,
            endCol = normalized.end.col,
            isRectangular = normalized.rectangle,
        )
    }

    fun toSelectionRange(selection: TerminalGlSelection?): TerminalSelectionRange? {
        val current = selection ?: return null
        return TerminalSelectionRange(
            start = TerminalCellPos(row = current.startRow, col = current.startCol),
            end = TerminalCellPos(row = current.endRow, col = current.endCol),
            rectangle = current.isRectangular,
        ).normalized()
    }

    fun toHostModes(
        viewport: GhosttyViewportState,
        flags: GhosttyModeFlags,
        scrollSource: ScrollSource = ScrollSource.PLAIN,
        isComposing: Boolean = false,
    ): TerminalHostModes {
        val tracking = when (flags.mouseTrackingMode) {
            9 -> MouseTracking.X10
            1000 -> MouseTracking.NORMAL
            1002 -> MouseTracking.BUTTON
            1003 -> MouseTracking.ANY
            else -> MouseTracking.NONE
        }
        return TerminalHostModes(
            cols = viewport.cols,
            rows = viewport.rows,
            screen = if (flags.isAltScreen) ScreenBuffer.ALTERNATE else ScreenBuffer.PRIMARY,
            mouseMode = MouseMode(tracking = tracking, alternateScroll = flags.alternateScroll),
            scrollSource = scrollSource,
            applicationCursor = flags.applicationCursorKeys,
            bracketedPaste = flags.bracketedPaste,
            isAtBottom = viewport.isAtBottom,
            cursorVisible = flags.cursorVisible,
            isComposing = isComposing,
        )
    }

    fun cellAtPoint(xPx: Float, yPx: Float, metrics: CellMetrics): TerminalCellPos? {
        if (metrics.cellWidthPx <= 0 || metrics.cellHeightPx <= 0 || metrics.cols <= 0 || metrics.rows <= 0) {
            return null
        }
        val col = (xPx / metrics.cellWidthPx).toInt().coerceIn(0, metrics.cols - 1)
        val row = (yPx / metrics.cellHeightPx).toInt().coerceIn(0, metrics.rows - 1)
        return TerminalCellPos(row = row, col = col)
    }

    fun cursorMetrics(cursor: GhosttyCursorState, metrics: CellMetrics): TerminalCursorMetrics {
        val cellW = metrics.cellWidthPx.coerceAtLeast(1).toFloat()
        val cellH = metrics.cellHeightPx.coerceAtLeast(1).toFloat()
        return TerminalCursorMetrics(
            xPx = cursor.col.coerceAtLeast(0) * cellW,
            yPx = cursor.row.coerceAtLeast(0) * cellH,
            cellWidthPx = cellW,
            cellHeightPx = cellH,
        )
    }

    fun cursorCell(cursor: GhosttyCursorState): TerminalCellPos =
        TerminalCellPos(
            row = cursor.row.coerceAtLeast(0),
            col = cursor.col.coerceAtLeast(0),
        )

    fun rowExtractBounds(row: Int, viewport: GhosttyViewportState): IntRange? {
        if (viewport.rows <= 0 || viewport.cols <= 0) return null
        if (row !in 0 until viewport.rows) return null
        return 0..(viewport.cols - 1)
    }

    fun gridSizeForPixels(
        availableWidthPx: Int,
        availableHeightPx: Int,
        metrics: CellMetrics,
    ): Pair<Int, Int>? {
        if (availableWidthPx <= 0 || availableHeightPx <= 0 ||
            metrics.cellWidthPx <= 0 || metrics.cellHeightPx <= 0
        ) {
            return null
        }
        val cols = (availableWidthPx / metrics.cellWidthPx).coerceIn(1, 1000)
        val rows = (availableHeightPx / metrics.cellHeightPx).coerceIn(1, 1000)
        return cols to rows
    }
}

/**
 * Concrete `:app` adapter binding `:feature:terminal`'s [TerminalHostBridge] contract to
 * [TerminalSurfaceHost], [GhosttyTerminalSession], [PowerManager], and [Magnifier].
 */
class NativeTerminalHostBridge(
    private val surfaceHost: TerminalSurfaceHost,
    private val sessionProvider: () -> GhosttyTerminalSession,
    private val powerManager: PowerManager? = null,
    private val onSendInput: (ByteArray) -> Unit = {},
    private val onResizeGrid: (cols: Int, rows: Int) -> Unit = { _, _ -> },
    private val magnifierFactory: (() -> Magnifier?)? = null,
) : TerminalHostBridge {

    constructor(
        surfaceHost: TerminalSurfaceHost,
        session: GhosttyTerminalSession,
        powerManager: PowerManager? = null,
        onSendInput: (ByteArray) -> Unit = {},
        magnifierFactory: (() -> Magnifier?)? = null,
    ) : this(
        surfaceHost = surfaceHost,
        sessionProvider = { session },
        powerManager = powerManager,
        onSendInput = onSendInput,
        onResizeGrid = { _, _ -> },
        magnifierFactory = magnifierFactory,
    )

    private val session: GhosttyTerminalSession
        get() = sessionProvider()

    private var lastAppearance: TerminalAppearance = TerminalAppearance.DEFAULT
    private var lastDarkChrome: Boolean = false
    private var magnifier: Magnifier? = null
    private var scrollAnimationActive: Boolean = false

    @Volatile
    private var isComposingActive: Boolean = false

    fun isPowerSaveMode(): Boolean = powerManager?.isPowerSaveMode == true

    override fun sendInput(bytes: ByteArray) {
        if (bytes.isNotEmpty()) {
            onSendInput(bytes)
        }
    }

    override fun resizeGrid(cols: Int, rows: Int) {
        val currentSession = session
        if (currentSession.isClosed || cols <= 0 || rows <= 0) return
        val metrics = surfaceHost.cellMetrics()
        val current = currentSession.viewportState()
        val clampedCols = cols.coerceIn(1, 1000)
        val clampedRows = rows.coerceIn(1, 1000)
        if (current.cols == clampedCols && current.rows == clampedRows) return
        currentSession.resize(
            cols = clampedCols,
            rows = clampedRows,
            cellWidthPx = metrics.cellWidthPx,
            cellHeightPx = metrics.cellHeightPx,
        )
        onResizeGrid(clampedCols, clampedRows)
    }

    fun resizeGridForPixels(availableWidthPx: Int, availableHeightPx: Int) {
        val metrics = surfaceHost.cellMetrics()
        val (cols, rows) = TerminalGlPaletteMapper.gridSizeForPixels(
            availableWidthPx = availableWidthPx,
            availableHeightPx = availableHeightPx,
            metrics = metrics,
        ) ?: return
        resizeGrid(cols, rows)
    }

    override fun scrollViewportDelta(lines: Int) {
        if (session.isClosed || lines == 0) return
        session.scrollViewportDelta(lines)
    }

    override fun setSelection(range: TerminalSelectionRange?) {
        surfaceHost.setSelection(TerminalGlPaletteMapper.toGlSelection(range))
    }

    override fun extractSelectedText(range: TerminalSelectionRange): String {
        if (session.isClosed) return ""
        val normalized = range.normalized()
        return session.extractText(
            startRow = normalized.start.row.coerceAtLeast(0),
            startCol = normalized.start.col.coerceAtLeast(0),
            endRow = normalized.end.row.coerceAtLeast(0),
            endCol = normalized.end.col.coerceAtLeast(0),
        )
    }

    override fun setComposingText(text: String) {
        isComposingActive = text.isNotEmpty()
        if (session.isClosed) return
        if (text.isEmpty()) {
            surfaceHost.setComposingRange(row = 0, startCol = 0, length = 0)
            return
        }
        val cursor = session.cursorState()
        val codePoints = text.codePointCount(0, text.length)
        surfaceHost.setComposingRange(
            row = cursor.row.coerceAtLeast(0),
            startCol = cursor.col.coerceAtLeast(0),
            length = codePoints,
        )
    }

    override fun applyAppearance(appearance: TerminalAppearance, isDarkChrome: Boolean) {
        lastAppearance = appearance
        lastDarkChrome = isDarkChrome
        val glPalette = TerminalGlPaletteMapper.toGlPalette(
            appearance = appearance,
            isDarkChrome = isDarkChrome,
            isPowerSaveMode = isPowerSaveMode(),
        )
        surfaceHost.setPalette(glPalette)
        if (!session.isClosed) {
            session.setDefaultColors(
                fgArgb = glPalette.fgArgb,
                bgArgb = glPalette.bgArgb,
                cursorArgb = glPalette.cursorArgb,
            )
        }
    }

    fun syncDefaultColorsToActiveSession() {
        val currentSession = session
        if (currentSession.isClosed) return
        val glPalette = TerminalGlPaletteMapper.toGlPalette(
            appearance = lastAppearance,
            isDarkChrome = lastDarkChrome,
            isPowerSaveMode = isPowerSaveMode(),
        )
        currentSession.setDefaultColors(
            fgArgb = glPalette.fgArgb,
            bgArgb = glPalette.bgArgb,
            cursorArgb = glPalette.cursorArgb,
        )
    }

    fun refreshPowerSaveMode() {
        val glPalette = TerminalGlPaletteMapper.toGlPalette(
            appearance = lastAppearance,
            isDarkChrome = lastDarkChrome,
            isPowerSaveMode = isPowerSaveMode(),
        )
        surfaceHost.setPalette(glPalette)
    }

    fun setScrollAnimationActive(active: Boolean) {
        if (scrollAnimationActive == active) return
        scrollAnimationActive = active
        surfaceHost.setActiveAnimationHint(active)
    }

    override fun currentModes(): TerminalHostModes {
        if (session.isClosed) return TerminalHostModes()
        return TerminalGlPaletteMapper.toHostModes(
            viewport = session.viewportState(),
            flags = session.modeFlags(),
            isComposing = isComposingActive,
        )
    }

    override fun cellAtPoint(xPx: Float, yPx: Float): TerminalCellPos? =
        TerminalGlPaletteMapper.cellAtPoint(xPx, yPx, surfaceHost.cellMetrics())

    override fun cursorMetrics(): TerminalCursorMetrics {
        if (session.isClosed) return TerminalCursorMetrics()
        return TerminalGlPaletteMapper.cursorMetrics(
            cursor = session.cursorState(),
            metrics = surfaceHost.cellMetrics(),
        )
    }

    override fun visibleRowText(row: Int): String? {
        val currentSession = session
        if (currentSession.isClosed) return null
        val bounds = TerminalGlPaletteMapper.rowExtractBounds(row, currentSession.viewportState()) ?: return null
        return currentSession.extractText(
            startRow = row,
            startCol = bounds.first,
            endRow = row,
            endCol = bounds.last,
        )
    }

    override fun visibleRowCount(): Int {
        val currentSession = session
        if (currentSession.isClosed) return 0
        return currentSession.viewportState().rows.coerceAtLeast(0)
    }

    override fun cursorCell(): TerminalCellPos? {
        val currentSession = session
        if (currentSession.isClosed) return null
        return TerminalGlPaletteMapper.cursorCell(currentSession.cursorState())
    }

    override fun showMagnifier(xPx: Float, yPx: Float) {
        val active = magnifier ?: (
            magnifierFactory?.invoke() ?: runCatching { surfaceHost.createMagnifier() }.getOrNull()
            )?.also { magnifier = it } ?: return
        runCatching { active.show(xPx, yPx) }
    }

    override fun dismissMagnifier() {
        magnifier?.let { active -> runCatching { active.dismiss() } }
    }

    fun release() {
        dismissMagnifier()
        magnifier = null
        setScrollAnimationActive(false)
    }
}
