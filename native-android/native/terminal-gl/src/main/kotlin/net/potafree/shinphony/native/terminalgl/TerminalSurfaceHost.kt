package net.potafree.shinphony.native.terminalgl

import android.content.Context
import android.graphics.Bitmap
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
import android.util.AttributeSet
import android.view.PixelCopy
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.widget.Magnifier
import kotlin.math.max
import kotlin.math.roundToInt
import net.potafree.shinphony.native.ghostty.GhosttyTerminalSession

/**
 * Single persistent `SurfaceView` hosting the C++20 GLES 3.0 Dual-Atlas terminal renderer.
 *
 * Tab switches swap the active C++ `ShinGhosttySession` pointer via [attachSession] without
 * tearing down EGL or the `SurfaceView`.
 */
class TerminalSurfaceHost @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0,
) : SurfaceView(context, attrs, defStyleAttr), SurfaceHolder.Callback {

    private val rasterizer = GlyphRasterizer(context.applicationContext)
    private val powerManager: PowerManager? =
        context.getSystemService(Context.POWER_SERVICE) as? PowerManager

    private var nativeHandle: Long = 0L
    private var currentPalette: TerminalGlPalette = TerminalGlPalette.defaultDark()
    private var currentFrameRateMode: TerminalGlFrameRateMode = TerminalGlFrameRateMode.AUTO
    private var currentPowerSaveMode: Boolean = false
    private var animationHintActive: Boolean = false
    private var surfaceWidthPx: Int = 0
    private var surfaceHeightPx: Int = 0
    private var hasValidSurface: Boolean = false

    private var snapshotThread: HandlerThread? = null
    private var snapshotHandler: Handler? = null

    var blinkSettleMs: Long = CursorBlinkSettleController.DEFAULT_SETTLE_TIMEOUT_MS
        set(value) {
            val clamped = value.coerceAtLeast(0L)
            field = clamped
            val handle = nativeHandle
            if (handle != 0L) {
                TerminalGlNative.nativeSetBlinkSettleMs(handle, clamped)
            }
        }

    init {
        holder.addCallback(this)
        ensureNativeRenderer()
        applyPaletteLocked(currentPalette, invalidateAtlas = false)
    }

    private fun ensureNativeRenderer() {
        if (nativeHandle != 0L) return
        TerminalGlNative.ensureLoaded()
        nativeHandle = TerminalGlNative.nativeCreate(rasterizer)
        if (nativeHandle != 0L) {
            TerminalGlNative.nativeSetBlinkSettleMs(nativeHandle, blinkSettleMs)
        }
    }

    fun attachSession(session: GhosttyTerminalSession?) {
        ensureNativeRenderer()
        val handle = nativeHandle
        if (handle == 0L) return
        val retainedPtr = session?.retainNativeSession() ?: 0L
        TerminalGlNative.nativeAttachSession(handle, retainedPtr)
    }

    fun setPalette(palette: TerminalGlPalette) {
        ensureNativeRenderer()
        currentPalette = palette
        val fontChanged = rasterizer.updateFont(palette.fontAssetName, palette.fontSizeSp)
        applyPaletteLocked(palette, invalidateAtlas = fontChanged)
    }

    private fun applyPaletteLocked(palette: TerminalGlPalette, invalidateAtlas: Boolean) {
        val effectivePowerSave = palette.powerSaveMode || (powerManager?.isPowerSaveMode == true)
        currentFrameRateMode = palette.frameRateMode
        currentPowerSaveMode = effectivePowerSave
        applySurfaceFrameRate(
            TerminalFrameRatePolicy.surfaceFrameRateHz(
                mode = currentFrameRateMode,
                animationHintActive = animationHintActive,
                powerSaveMode = effectivePowerSave,
            ),
        )
        val handle = nativeHandle
        if (handle == 0L) return
        TerminalGlNative.nativeSetMinFrameIntervalNs(
            handle,
            TerminalFrameRatePolicy.minFrameIntervalNs(currentFrameRateMode, effectivePowerSave),
        )
        val metrics = rasterizer.currentMetrics(surfaceWidthPx, surfaceHeightPx)
        TerminalGlNative.nativeSetPalette(
            handle = handle,
            fgArgb = palette.fgArgb,
            bgArgb = palette.bgArgb,
            cursorArgb = palette.cursorArgb,
            selectionArgb = palette.selectionArgb,
            ansi16 = palette.ansi16Argb,
            cursorStyle = palette.cursorStyle.nativeValue,
            cursorBlinkEnabled = palette.cursorBlinkEnabled,
            powerSaveMode = effectivePowerSave,
            cellWidthPx = metrics.cellWidthPx,
            cellHeightPx = metrics.cellHeightPx,
            baselineOffsetPx = metrics.baselineOffsetPx,
            invalidateAtlas = invalidateAtlas,
        )
    }

    fun setSelection(selection: TerminalGlSelection?) {
        val handle = nativeHandle
        if (handle == 0L) return
        if (selection == null) {
            TerminalGlNative.nativeSetSelection(handle, false, 0, 0, 0, 0, false)
        } else {
            TerminalGlNative.nativeSetSelection(
                handle,
                true,
                selection.startRow,
                selection.startCol,
                selection.endRow,
                selection.endCol,
                selection.isRectangular,
            )
        }
    }

    fun setComposingRange(row: Int, startCol: Int, length: Int) {
        val handle = nativeHandle
        if (handle == 0L) return
        TerminalGlNative.nativeSetComposingRange(handle, row, startCol, max(0, length))
    }

    fun setPaused(paused: Boolean) {
        val handle = nativeHandle
        if (handle == 0L) return
        TerminalGlNative.nativeSetPaused(handle, paused)
    }

    fun setActiveAnimationHint(active: Boolean) {
        animationHintActive = active
        val targetRate = TerminalFrameRatePolicy.surfaceFrameRateHz(
            mode = currentFrameRateMode,
            animationHintActive = active,
            powerSaveMode = currentPowerSaveMode,
        )
        applySurfaceFrameRate(targetRate)
    }

    private fun applySurfaceFrameRate(targetRate: Float) {
        val surface = holder.surface
        if (surface == null || !surface.isValid) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            surface.setFrameRate(
                targetRate,
                Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS,
            )
        } else {
            surface.setFrameRate(targetRate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
        }
    }

    fun createMagnifier(): Magnifier = Magnifier.Builder(this).build()

    fun cellMetrics(): CellMetrics =
        rasterizer.currentMetrics(surfaceWidthPx, surfaceHeightPx)

    fun stats(): TerminalGlStats {
        val handle = nativeHandle
        if (handle == 0L) {
            return TerminalGlStats(0L, 0L, 0L, 0L, 0L)
        }
        val raw = TerminalGlNative.nativeReadStats(handle)
            ?: return TerminalGlStats(0L, 0L, 0L, 0L, 0L)
        return TerminalGlStats(
            framesRendered = raw[0],
            glErrorCount = raw[1],
            atlasHits = raw[2],
            atlasMisses = raw[3],
            idleFrameCallbacksSkipped = raw[4],
        )
    }

    fun captureSnapshotAsync(
        maxWidthPx: Int = 640,
        callback: (Bitmap?) -> Unit,
    ) {
        val surface = holder.surface
        if (!hasValidSurface || surface == null || !surface.isValid ||
            surfaceWidthPx <= 0 || surfaceHeightPx <= 0 || maxWidthPx <= 0
        ) {
            callback(null)
            return
        }

        val scale = if (surfaceWidthPx > maxWidthPx) {
            maxWidthPx.toFloat() / surfaceWidthPx.toFloat()
        } else {
            1f
        }
        val targetW = max(1, (surfaceWidthPx * scale).roundToInt()).coerceAtMost(maxWidthPx)
        val targetH = max(1, (surfaceHeightPx * scale).roundToInt())
        val bitmap = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
        val handler = ensureSnapshotHandler()

        try {
            PixelCopy.request(
                this,
                bitmap,
                { result ->
                    if (result == PixelCopy.SUCCESS) {
                        callback(bitmap)
                    } else {
                        bitmap.recycle()
                        callback(null)
                    }
                },
                handler,
            )
        } catch (_: IllegalArgumentException) {
            bitmap.recycle()
            callback(null)
        }
    }

    private fun ensureSnapshotHandler(): Handler {
        val existing = snapshotHandler
        if (existing != null) return existing
        val thread = HandlerThread("ShinTerminalSnapshot").apply { start() }
        val handler = Handler(thread.looper)
        snapshotThread = thread
        snapshotHandler = handler
        return handler
    }

    fun release() {
        hasValidSurface = false
        val handle = nativeHandle
        nativeHandle = 0L
        if (handle != 0L) {
            TerminalGlNative.nativeDestroy(handle)
        }
        rasterizer.release()
        snapshotThread?.quitSafely()
        snapshotThread = null
        snapshotHandler = null
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        ensureNativeRenderer()
        val frame = holder.surfaceFrame
        surfaceWidthPx = frame.width()
        surfaceHeightPx = frame.height()
        hasValidSurface = true
        applyPaletteLocked(currentPalette, invalidateAtlas = false)
        val handle = nativeHandle
        if (handle != 0L) {
            TerminalGlNative.nativeSurfaceCreated(handle, holder.surface, surfaceWidthPx, surfaceHeightPx)
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        surfaceWidthPx = width
        surfaceHeightPx = height
        hasValidSurface = width > 0 && height > 0
        val handle = nativeHandle
        if (handle != 0L) {
            TerminalGlNative.nativeSurfaceChanged(handle, width, height)
        }
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        hasValidSurface = false
        val handle = nativeHandle
        if (handle != 0L) {
            TerminalGlNative.nativeSurfaceDestroyed(handle)
        }
    }
}
