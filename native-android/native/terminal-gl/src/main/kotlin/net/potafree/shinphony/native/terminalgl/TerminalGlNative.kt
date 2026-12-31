package net.potafree.shinphony.native.terminalgl

import android.view.Surface
import net.potafree.shinphony.native.ghostty.GhosttyVtNative

internal object TerminalGlNative {
    private val loaded: Unit by lazy {
        GhosttyVtNative.ensureLoaded()
        System.loadLibrary("shin_terminal_gl")
    }

    fun ensureLoaded() {
        loaded
    }

    @JvmStatic
    external fun nativeCreate(rasterizer: GlyphRasterizer): Long

    @JvmStatic
    external fun nativeDestroy(handle: Long)

    @JvmStatic
    external fun nativeSurfaceCreated(handle: Long, surface: Surface, width: Int, height: Int)

    @JvmStatic
    external fun nativeSurfaceChanged(handle: Long, width: Int, height: Int)

    @JvmStatic
    external fun nativeSurfaceDestroyed(handle: Long)

    @JvmStatic
    external fun nativeAttachSession(handle: Long, retainedSessionPtr: Long)

    @JvmStatic
    external fun nativeSetPalette(
        handle: Long,
        fgArgb: Int,
        bgArgb: Int,
        cursorArgb: Int,
        selectionArgb: Int,
        ansi16: IntArray,
        cursorStyle: Int,
        cursorBlinkEnabled: Boolean,
        powerSaveMode: Boolean,
        cellWidthPx: Int,
        cellHeightPx: Int,
        baselineOffsetPx: Int,
        invalidateAtlas: Boolean,
    )

    @JvmStatic
    external fun nativeSetSelection(
        handle: Long,
        active: Boolean,
        startRow: Int,
        startCol: Int,
        endRow: Int,
        endCol: Int,
        rectangular: Boolean,
    )

    @JvmStatic
    external fun nativeSetComposingRange(handle: Long, row: Int, startCol: Int, length: Int)

    @JvmStatic
    external fun nativeSetBlinkSettleMs(handle: Long, settleMs: Long)

    @JvmStatic
    external fun nativeSetMinFrameIntervalNs(handle: Long, minFrameIntervalNs: Long)

    @JvmStatic
    external fun nativeSetPaused(handle: Long, paused: Boolean)

    @JvmStatic
    external fun nativeReadStats(handle: Long): LongArray?
}
