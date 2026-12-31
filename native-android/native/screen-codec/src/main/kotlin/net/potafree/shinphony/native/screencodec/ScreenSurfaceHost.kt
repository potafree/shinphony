package net.potafree.shinphony.native.screencodec

import android.content.Context
import android.graphics.Bitmap
import android.graphics.SurfaceTexture
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.util.AttributeSet
import android.view.PixelCopy
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.roundToInt
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenSize
import net.potafree.shinphony.core.screenproto.ScreenViewport

/**
 * Event-driven `SurfaceView` hosting:
 * - Dedicated EGL/GLES 3.0 render `HandlerThread` (`libshin_screen_codec.so`)
 * - `SurfaceTexture` (`OnFrameAvailableListener` on the EGL render thread)
 * - Async `ScreenVideoDecoder` (`MediaCodec` `KEY_LOW_LATENCY = 1`)
 * - 1-pass OES video + `ScreenViewport` zoom/pan + RGBA8 remote cursor composite
 *
 * Emits 0 GPU submits and 0 CPU wakeups when static or paused.
 */
class ScreenSurfaceHost @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0,
) : SurfaceView(context, attrs, defStyleAttr), SurfaceHolder.Callback {

    private val renderThread = HandlerThread("ShinScreenRender").apply { start() }
    private val renderHandler = Handler(renderThread.looper)

    private val decoder = ScreenVideoDecoder(
        onError = { err -> onDecoderError?.invoke(err) },
    )

    private val pausedFlag = AtomicBoolean(false)
    private val releasedFlag = AtomicBoolean(false)

    @Volatile
    private var nativeGlHandle: Long = 0L

    @Volatile
    private var surfaceWidthPx: Int = 0

    @Volatile
    private var surfaceHeightPx: Int = 0

    @Volatile
    private var hasValidSurface: Boolean = false

    @Volatile
    private var targetFrameRateHz: Float = DEFAULT_STREAM_FPS

    var onDecoderError: ((Throwable) -> Unit)? = null

    private var snapshotThread: HandlerThread? = null
    private var snapshotHandler: Handler? = null

    // Render-thread owned state (accessed only on renderThread):
    private var pausedOnRenderThread: Boolean = false
    private var surfaceTexture: SurfaceTexture? = null
    private var decoderSurface: Surface? = null
    private var hasVideoFrame: Boolean = false
    private val texMatrix = FloatArray(16).apply {
        this[0] = 1f
        this[5] = 1f
        this[10] = 1f
        this[15] = 1f
    }
    private var renderViewport = ScreenViewport(ScreenSize.ZERO, ScreenSize.ZERO)
    private var explicitViewportSet: Boolean = false
    private var lastVideoWidth: Int = 0
    private var lastVideoHeight: Int = 0

    private var cursorRgbaBytes: ByteArray? = null
    private var cursorWidthPx: Int = 0
    private var cursorHeightPx: Int = 0
    private var cursorHotspotX: Int = 0
    private var cursorHotspotY: Int = 0
    private var cursorNormX: Float = 0.5f
    private var cursorNormY: Float = 0.5f
    private var cursorVisible: Boolean = false
    private var cursorTextureUploaded: Boolean = false

    init {
        holder.addCallback(this)
        ensureNativeGlHandle()
    }

    private fun ensureNativeGlHandle(): Long {
        val existing = nativeGlHandle
        if (existing != 0L || releasedFlag.get()) return existing
        ScreenCodecNative.ensureLoaded()
        val created = ScreenCodecNative.nativeGlCreate()
        nativeGlHandle = created
        return created
    }

    fun setTargetFrameRate(fps: Float) {
        val clamped = fps.coerceAtLeast(0f)
        targetFrameRateHz = clamped
        if (!pausedFlag.get() && hasValidSurface) {
            applySurfaceFrameRate(clamped)
        }
    }

    fun setPaused(paused: Boolean) {
        if (releasedFlag.get()) return
        pausedFlag.set(paused)
        if (paused) {
            applySurfaceFrameRate(0f)
            decoder.pause()
            runOnRenderThreadSync(timeoutMs = 500L) {
                pausedOnRenderThread = true
            }
        } else {
            if (hasValidSurface) {
                applySurfaceFrameRate(targetFrameRateHz)
            }
            runOnRenderThreadSync(timeoutMs = 500L) {
                pausedOnRenderThread = false
                decoder.resume(decoderSurface?.takeIf { it.isValid })
            }
        }
    }

    fun submitVideoFrame(
        codec: ScreenHostCodec,
        width: Int,
        height: Int,
        accessUnitBytes: ByteArray,
        ptsUs: Long,
        isKeyFrame: Boolean,
        isConfig: Boolean,
    ) {
        if (releasedFlag.get() || pausedFlag.get()) return
        if (width > 0 && height > 0) {
            val prevW = lastVideoWidth
            val prevH = lastVideoHeight
            if (prevW != width || prevH != height) {
                lastVideoWidth = width
                lastVideoHeight = height
                renderHandler.post {
                    if (!explicitViewportSet) {
                        renderViewport.resize(
                            view = ScreenSize(surfaceWidthPx.toFloat(), surfaceHeightPx.toFloat()),
                            frame = ScreenSize(width.toFloat(), height.toFloat()),
                        )
                    }
                }
            }
        }
        decoder.submitFrame(
            codec = codec,
            width = width,
            height = height,
            accessUnitBytes = accessUnitBytes,
            ptsUs = ptsUs,
            isKeyFrame = isKeyFrame,
            isConfig = isConfig,
        )
    }

    fun updateViewport(viewport: ScreenViewport) {
        if (releasedFlag.get()) return
        val viewSize = viewport.viewSize
        val frameSize = viewport.frameSize
        val zoom = viewport.zoom
        val frameRect = viewport.frameRect

        renderHandler.post {
            explicitViewportSet = true
            val effectiveView = if (viewSize.width > 0f && viewSize.height > 0f) {
                viewSize
            } else {
                ScreenSize(surfaceWidthPx.toFloat(), surfaceHeightPx.toFloat())
            }
            val effectiveFrame = if (frameSize.width > 0f && frameSize.height > 0f) {
                frameSize
            } else {
                ScreenSize(lastVideoWidth.toFloat(), lastVideoHeight.toFloat())
            }
            val copy = ScreenViewport(effectiveView, effectiveFrame, maxZoom = viewport.maxZoom)
            if (zoom > ScreenViewport.MIN_ZOOM && effectiveFrame.width > 0f && effectiveFrame.height > 0f) {
                copy.zoomTo(
                    newZoom = zoom,
                    anchor = net.potafree.shinphony.core.screenproto.ScreenPoint.ZERO,
                    atViewPoint = net.potafree.shinphony.core.screenproto.ScreenPoint(frameRect.x, frameRect.y),
                )
            }
            renderViewport = copy
            if (!pausedOnRenderThread && hasValidSurface && (hasVideoFrame || cursorVisible)) {
                drawCurrentFrameOnRenderThread()
            }
        }
    }

    fun updateCursor(
        rgbaBytes: ByteArray?,
        width: Int,
        height: Int,
        hotspotX: Int,
        hotspotY: Int,
        normX: Float,
        normY: Float,
        visible: Boolean,
    ) {
        if (releasedFlag.get()) return
        val bytesCopy = rgbaBytes?.copyOf()
        renderHandler.post {
            val imageChanged = bytesCopy != null &&
                (cursorRgbaBytes == null ||
                    width != cursorWidthPx ||
                    height != cursorHeightPx ||
                    !bytesCopy.contentEquals(cursorRgbaBytes))

            if (bytesCopy != null && width > 0 && height > 0) {
                cursorRgbaBytes = bytesCopy
                cursorWidthPx = width
                cursorHeightPx = height
                if (imageChanged) {
                    cursorTextureUploaded = false
                }
            } else if (rgbaBytes == null && width <= 0 && height <= 0) {
                cursorRgbaBytes = null
                cursorWidthPx = 0
                cursorHeightPx = 0
                cursorTextureUploaded = false
            }

            cursorHotspotX = hotspotX
            cursorHotspotY = hotspotY
            cursorNormX = normX.coerceIn(0f, 1f)
            cursorNormY = normY.coerceIn(0f, 1f)
            cursorVisible = visible

            if (!pausedOnRenderThread && hasValidSurface) {
                uploadCursorTextureIfNeededOnRenderThread()
                if (hasVideoFrame || cursorVisible) {
                    drawCurrentFrameOnRenderThread()
                }
            }
        }
    }

    fun captureSnapshotAsync(
        maxWidthPx: Int = 640,
        callback: (Bitmap?) -> Unit,
    ) {
        val surface = holder.surface
        val w = surfaceWidthPx
        val h = surfaceHeightPx
        if (!hasValidSurface || surface == null || !surface.isValid ||
            w <= 0 || h <= 0 || maxWidthPx <= 0
        ) {
            callback(null)
            return
        }

        val scale = if (w > maxWidthPx) maxWidthPx.toFloat() / w.toFloat() else 1f
        val targetW = max(1, (w * scale).roundToInt()).coerceAtMost(maxWidthPx)
        val targetH = max(1, (h * scale).roundToInt())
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

    fun stats(): ScreenCodecStats {
        val handle = nativeGlHandle
        val glRaw = if (handle != 0L) ScreenCodecNative.nativeGlReadStats(handle) else null
        return ScreenCodecStats(
            framesDecoded = decoder.framesDecoded(),
            framesRendered = glRaw?.getOrNull(0) ?: 0L,
            framesDropped = decoder.framesDropped(),
            glErrorCount = glRaw?.getOrNull(1) ?: 0L,
        )
    }

    fun release() {
        if (!releasedFlag.compareAndSet(false, true)) {
            return
        }
        pausedFlag.set(true)
        hasValidSurface = false
        applySurfaceFrameRate(0f)
        decoder.stopAndRelease()

        runOnRenderThreadSync(timeoutMs = 1_000L) {
            pausedOnRenderThread = true
            releaseSurfaceTextureOnRenderThread()
            val handle = nativeGlHandle
            nativeGlHandle = 0L
            if (handle != 0L) {
                ScreenCodecNative.nativeGlDestroy(handle)
            }
        }
        renderThread.quitSafely()
        snapshotThread?.quitSafely()
        snapshotThread = null
        snapshotHandler = null
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        if (releasedFlag.get()) return
        val handle = ensureNativeGlHandle()
        if (handle == 0L) return
        val frame = holder.surfaceFrame
        val w = frame.width()
        val h = frame.height()
        surfaceWidthPx = w
        surfaceHeightPx = h
        hasValidSurface = true

        applySurfaceFrameRate(if (pausedFlag.get()) 0f else targetFrameRateHz)

        val surface = holder.surface
        renderHandler.post {
            if (releasedFlag.get() || !surface.isValid) return@post
            releaseSurfaceTextureOnRenderThread()
            val oesTexId = ScreenCodecNative.nativeGlSurfaceCreated(handle, surface, w, h)
            if (oesTexId <= 0) {
                return@post
            }
            cursorTextureUploaded = false
            uploadCursorTextureIfNeededOnRenderThread()

            if (!explicitViewportSet) {
                renderViewport.resize(
                    view = ScreenSize(w.toFloat(), h.toFloat()),
                    frame = ScreenSize(lastVideoWidth.toFloat(), lastVideoHeight.toFloat()),
                )
            }

            val st = SurfaceTexture(oesTexId)
            st.setOnFrameAvailableListener(
                { onSurfaceTextureFrameAvailableOnRenderThread() },
                renderHandler,
            )
            val decSurf = Surface(st)
            surfaceTexture = st
            decoderSurface = decSurf
            decoder.setOutputSurface(decSurf)
            if (!pausedFlag.get()) {
                decoder.resume(decSurf)
            }
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        if (releasedFlag.get()) return
        surfaceWidthPx = width
        surfaceHeightPx = height
        hasValidSurface = width > 0 && height > 0
        val handle = nativeGlHandle
        if (handle == 0L) return
        renderHandler.post {
            if (releasedFlag.get()) return@post
            ScreenCodecNative.nativeGlSurfaceChanged(handle, width, height)
            if (!explicitViewportSet) {
                renderViewport.resize(view = ScreenSize(width.toFloat(), height.toFloat()))
            }
            if (!pausedOnRenderThread && (hasVideoFrame || cursorVisible)) {
                drawCurrentFrameOnRenderThread()
            }
        }
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        hasValidSurface = false
        applySurfaceFrameRate(0f)
        decoder.setOutputSurface(null)
        val handle = nativeGlHandle
        runOnRenderThreadSync(timeoutMs = 1_000L) {
            releaseSurfaceTextureOnRenderThread()
            if (handle != 0L) {
                ScreenCodecNative.nativeGlSurfaceDestroyed(handle)
            }
        }
    }

    private fun onSurfaceTextureFrameAvailableOnRenderThread() {
        val st = surfaceTexture ?: return
        try {
            st.updateTexImage()
            st.getTransformMatrix(texMatrix)
        } catch (_: RuntimeException) {
            return
        }
        hasVideoFrame = true
        if (pausedOnRenderThread || pausedFlag.get() || releasedFlag.get() || !hasValidSurface) {
            return
        }
        drawCurrentFrameOnRenderThread()
    }

    private fun uploadCursorTextureIfNeededOnRenderThread() {
        val handle = nativeGlHandle
        if (handle == 0L || cursorTextureUploaded) return
        val bytes = cursorRgbaBytes
        if (bytes != null && cursorWidthPx > 0 && cursorHeightPx > 0) {
            if (ScreenCodecNative.nativeGlUpdateCursorTexture(handle, bytes, cursorWidthPx, cursorHeightPx)) {
                cursorTextureUploaded = true
            }
        } else {
            ScreenCodecNative.nativeGlUpdateCursorTexture(handle, null, 0, 0)
            cursorTextureUploaded = true
        }
    }

    private fun drawCurrentFrameOnRenderThread() {
        val handle = nativeGlHandle
        if (handle == 0L || pausedOnRenderThread || pausedFlag.get() || releasedFlag.get()) {
            return
        }
        uploadCursorTextureIfNeededOnRenderThread()

        val frameNorm = ScreenGlViewportMath.computeFrameRectNorm(renderViewport)
        val cursorNorm = if (cursorVisible && cursorWidthPx > 0 && cursorHeightPx > 0) {
            ScreenGlViewportMath.computeCursorRectNorm(
                viewport = renderViewport,
                normX = cursorNormX,
                normY = cursorNormY,
                cursorWidthPx = cursorWidthPx,
                cursorHeightPx = cursorHeightPx,
                hotspotX = cursorHotspotX,
                hotspotY = cursorHotspotY,
            )
        } else {
            NormalizedRect.ZERO
        }

        ScreenCodecNative.nativeGlRenderFrame(
            handle = handle,
            texMatrix = texMatrix,
            hasVideoFrame = hasVideoFrame,
            frameX = frameNorm.x,
            frameY = frameNorm.y,
            frameW = frameNorm.width,
            frameH = frameNorm.height,
            cursorVisible = cursorVisible && cursorWidthPx > 0 && cursorHeightPx > 0,
            cursorX = cursorNorm.x,
            cursorY = cursorNorm.y,
            cursorW = cursorNorm.width,
            cursorH = cursorNorm.height,
        )
    }

    private fun releaseSurfaceTextureOnRenderThread() {
        hasVideoFrame = false
        decoderSurface?.release()
        decoderSurface = null
        surfaceTexture?.setOnFrameAvailableListener(null)
        surfaceTexture?.release()
        surfaceTexture = null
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

    private fun ensureSnapshotHandler(): Handler {
        val existing = snapshotHandler
        if (existing != null) return existing
        val thread = HandlerThread("ShinScreenSnapshot").apply { start() }
        val handler = Handler(thread.looper)
        snapshotThread = thread
        snapshotHandler = handler
        return handler
    }

    private fun runOnRenderThreadSync(timeoutMs: Long, action: () -> Unit) {
        if (Thread.currentThread() === renderThread) {
            action()
            return
        }
        val latch = CountDownLatch(1)
        val posted = renderHandler.post {
            try {
                action()
            } finally {
                latch.countDown()
            }
        }
        if (posted) {
            runCatching { latch.await(timeoutMs, TimeUnit.MILLISECONDS) }
        }
    }

    companion object {
        private const val DEFAULT_STREAM_FPS: Float = 60f
    }
}
