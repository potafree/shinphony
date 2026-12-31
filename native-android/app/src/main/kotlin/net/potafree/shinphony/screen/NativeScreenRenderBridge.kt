package net.potafree.shinphony.screen

import android.graphics.BitmapFactory
import java.io.Closeable
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.screenproto.ScreenCursorShape
import net.potafree.shinphony.core.screenproto.ScreenCursorState
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenUDPOffer
import net.potafree.shinphony.core.screenproto.ScreenViewport
import net.potafree.shinphony.feature.screen.bridge.ScreenRenderBridge
import net.potafree.shinphony.native.screencodec.ScreenAnnexB
import net.potafree.shinphony.native.screencodec.ScreenCodecStats
import net.potafree.shinphony.native.screencodec.ScreenSurfaceHost
import net.potafree.shinphony.native.screencodec.ScreenUdpDatagram
import net.potafree.shinphony.native.screencodec.ScreenUdpSocketNative

internal data class DecodedCursorRgba(
    val rgba: ByteArray,
    val width: Int,
    val height: Int,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is DecodedCursorRgba) return false
        return width == other.width && height == other.height && rgba.contentEquals(other.rgba)
    }

    override fun hashCode(): Int {
        var result = rgba.contentHashCode()
        result = 31 * result + width
        result = 31 * result + height
        return result
    }
}

internal interface ScreenSurfaceSink {
    fun submitVideoFrame(
        codec: ScreenHostCodec,
        width: Int,
        height: Int,
        accessUnitBytes: ByteArray,
        ptsUs: Long,
        isKeyFrame: Boolean,
        isConfig: Boolean,
    )

    fun updateViewport(viewport: ScreenViewport)

    fun updateCursor(
        rgbaBytes: ByteArray?,
        width: Int,
        height: Int,
        hotspotX: Int,
        hotspotY: Int,
        normX: Float,
        normY: Float,
        visible: Boolean,
    )

    fun setPaused(paused: Boolean)

    fun stats(): ScreenCodecStats

    fun release()
}

internal interface ScreenUdpSocketHandle : Closeable {
    val isClosed: Boolean
    fun localPort(): Int
    fun setPeer(host: String, port: Int): Boolean = true
    fun sendTo(host: String, port: Int, data: ByteArray, offset: Int = 0, length: Int = data.size - offset): Int
    fun recvFrom(maxBytes: Int, timeoutMs: Int = -1): ScreenUdpDatagram?
    override fun close()
}

private class SurfaceHostSink(
    private val host: ScreenSurfaceHost,
) : ScreenSurfaceSink {
    override fun submitVideoFrame(
        codec: ScreenHostCodec,
        width: Int,
        height: Int,
        accessUnitBytes: ByteArray,
        ptsUs: Long,
        isKeyFrame: Boolean,
        isConfig: Boolean,
    ) = host.submitVideoFrame(
        codec = codec,
        width = width,
        height = height,
        accessUnitBytes = accessUnitBytes,
        ptsUs = ptsUs,
        isKeyFrame = isKeyFrame,
        isConfig = isConfig,
    )

    override fun updateViewport(viewport: ScreenViewport) = host.updateViewport(viewport)

    override fun updateCursor(
        rgbaBytes: ByteArray?,
        width: Int,
        height: Int,
        hotspotX: Int,
        hotspotY: Int,
        normX: Float,
        normY: Float,
        visible: Boolean,
    ) = host.updateCursor(
        rgbaBytes = rgbaBytes,
        width = width,
        height = height,
        hotspotX = hotspotX,
        hotspotY = hotspotY,
        normX = normX,
        normY = normY,
        visible = visible,
    )

    override fun setPaused(paused: Boolean) = host.setPaused(paused)

    override fun stats(): ScreenCodecStats = host.stats()

    override fun release() = host.release()
}

private class NativeUdpSocketHandle(
    private val socket: ScreenUdpSocketNative,
) : ScreenUdpSocketHandle {
    override val isClosed: Boolean get() = socket.isClosed
    override fun localPort(): Int = socket.localPort()
    override fun setPeer(host: String, port: Int): Boolean = socket.setPeer(host, port)
    override fun sendTo(host: String, port: Int, data: ByteArray, offset: Int, length: Int): Int =
        socket.sendTo(host, port, data, offset, length)

    override fun recvFrom(maxBytes: Int, timeoutMs: Int): ScreenUdpDatagram? =
        socket.recvFrom(maxBytes = maxBytes, timeoutMs = timeoutMs)

    override fun close() = socket.close()
}

private const val MAX_CURSOR_DIMENSION_PX: Int = 512

internal fun parsePngIhdrDimensions(pngBytes: ByteArray): Pair<Int, Int>? {
    // PNG signature (8 bytes) + IHDR length (4) + "IHDR" (4) + width (4) + height (4) = 24 bytes.
    if (pngBytes.size < 24) return null
    val sig = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
    for (i in sig.indices) {
        if (pngBytes[i] != sig[i]) return null
    }
    if (pngBytes[12] != 0x49.toByte() ||
        pngBytes[13] != 0x48.toByte() ||
        pngBytes[14] != 0x44.toByte() ||
        pngBytes[15] != 0x52.toByte()
    ) {
        return null
    }
    val w = ((pngBytes[16].toInt() and 0xFF) shl 24) or
        ((pngBytes[17].toInt() and 0xFF) shl 16) or
        ((pngBytes[18].toInt() and 0xFF) shl 8) or
        (pngBytes[19].toInt() and 0xFF)
    val h = ((pngBytes[20].toInt() and 0xFF) shl 24) or
        ((pngBytes[21].toInt() and 0xFF) shl 16) or
        ((pngBytes[22].toInt() and 0xFF) shl 8) or
        (pngBytes[23].toInt() and 0xFF)
    return w to h
}

internal fun decodeAndroidPngToRgba(pngBytes: ByteArray): DecodedCursorRgba? {
    if (pngBytes.isEmpty()) return null
    parsePngIhdrDimensions(pngBytes)?.let { (ihdrW, ihdrH) ->
        if (ihdrW !in 1..MAX_CURSOR_DIMENSION_PX || ihdrH !in 1..MAX_CURSOR_DIMENSION_PX) {
            return null
        }
    }
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(pngBytes, 0, pngBytes.size, bounds)
    if (bounds.outWidth !in 1..MAX_CURSOR_DIMENSION_PX ||
        bounds.outHeight !in 1..MAX_CURSOR_DIMENSION_PX
    ) {
        return null
    }
    val bmp = BitmapFactory.decodeByteArray(pngBytes, 0, pngBytes.size) ?: return null
    try {
        val width = bmp.width
        val height = bmp.height
        if (width !in 1..MAX_CURSOR_DIMENSION_PX || height !in 1..MAX_CURSOR_DIMENSION_PX) return null
        val pixels = IntArray(width * height)
        bmp.getPixels(pixels, 0, width, 0, 0, width, height)
        val rgba = ByteArray(pixels.size * 4)
        var out = 0
        for (px in pixels) {
            rgba[out++] = ((px ushr 16) and 0xFF).toByte()
            rgba[out++] = ((px ushr 8) and 0xFF).toByte()
            rgba[out++] = (px and 0xFF).toByte()
            rgba[out++] = ((px ushr 24) and 0xFF).toByte()
        }
        return DecodedCursorRgba(rgba = rgba, width = width, height = height)
    } finally {
        bmp.recycle()
    }
}

/**
 * Concrete `:app` bridge implementing [ScreenRenderBridge] over [ScreenSurfaceHost] (GLES 3.0 OES +
 * async hardware `MediaCodec`) and [ScreenUdpSocketNative] (`wake_pipe`-backed blocking UDP reader
 * with 0 idle CPU wakeups).
 */
class NativeScreenRenderBridge internal constructor(
    private val surfaceSink: ScreenSurfaceSink,
    private val udpScope: CoroutineScope,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val udpSocketOpener: () -> ScreenUdpSocketHandle = {
        NativeUdpSocketHandle(ScreenUdpSocketNative.open(bindPort = 0))
    },
    private val pngDecoder: (ByteArray) -> DecodedCursorRgba? = ::decodeAndroidPngToRgba,
) : ScreenRenderBridge {

    constructor(
        surfaceHost: ScreenSurfaceHost,
        udpScope: CoroutineScope,
        ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    ) : this(
        surfaceSink = SurfaceHostSink(surfaceHost),
        udpScope = udpScope,
        ioDispatcher = ioDispatcher,
    )

    private val renderStateLock = Any()
    private val udpLock = Any()
    private val released = AtomicBoolean(false)

    private var activeCodec: ScreenHostCodec = ScreenHostCodec.H264
    private var frameWidth: Int = 0
    private var frameHeight: Int = 0
    private var pendingCsd: Pair<ScreenHostCodec, ByteArray>? = null

    private var cachedCursorShape: ScreenCursorShape? = null
    private var cachedCursorRgba: DecodedCursorRgba? = null

    private var activeSocket: ScreenUdpSocketHandle? = null
    private var activeRemoteHost: String? = null
    private var activeRemotePort: Int = 0
    private var udpReaderJob: Job? = null

    override fun submitVideoFormat(codec: ScreenHostCodec, parameterSets: List<ByteArray>) {
        if (released.get()) return
        val annexB = ScreenAnnexB.parameterSetsToAnnexB(parameterSets)
        if (annexB.isEmpty()) {
            synchronized(renderStateLock) {
                activeCodec = codec
            }
            return
        }
        val toSubmitWidth: Int
        val toSubmitHeight: Int
        synchronized(renderStateLock) {
            activeCodec = codec
            if (frameWidth > 0 && frameHeight > 0) {
                pendingCsd = null
                toSubmitWidth = frameWidth
                toSubmitHeight = frameHeight
            } else {
                pendingCsd = codec to annexB
                toSubmitWidth = 0
                toSubmitHeight = 0
            }
        }
        if (toSubmitWidth > 0 && toSubmitHeight > 0) {
            surfaceSink.submitVideoFrame(
                codec = codec,
                width = toSubmitWidth,
                height = toSubmitHeight,
                accessUnitBytes = annexB,
                ptsUs = 0L,
                isKeyFrame = false,
                isConfig = true,
            )
        }
    }

    override fun submitVideoFrame(
        captureMicros: ULong,
        keyframe: Boolean,
        frameSeq: Long?,
        data: ByteArray,
    ) {
        if (released.get() || data.isEmpty()) return
        val codec: ScreenHostCodec
        val width: Int
        val height: Int
        val flushedCsd: Pair<ScreenHostCodec, ByteArray>?
        synchronized(renderStateLock) {
            codec = activeCodec
            width = if (frameWidth > 0) frameWidth else DEFAULT_FRAME_WIDTH
            height = if (frameHeight > 0) frameHeight else DEFAULT_FRAME_HEIGHT
            flushedCsd = pendingCsd
            pendingCsd = null
        }
        if (flushedCsd != null) {
            surfaceSink.submitVideoFrame(
                codec = flushedCsd.first,
                width = width,
                height = height,
                accessUnitBytes = flushedCsd.second,
                ptsUs = 0L,
                isKeyFrame = false,
                isConfig = true,
            )
        }
        surfaceSink.submitVideoFrame(
            codec = codec,
            width = width,
            height = height,
            accessUnitBytes = data,
            ptsUs = captureMicros.toLong(),
            isKeyFrame = keyframe,
            isConfig = false,
        )
    }

    override fun updateViewport(viewport: ScreenViewport) {
        if (released.get()) return
        val fw = viewport.frameSize.width.toInt()
        val fh = viewport.frameSize.height.toInt()
        var flushedCsd: Pair<ScreenHostCodec, ByteArray>? = null
        synchronized(renderStateLock) {
            if (fw > 0 && fh > 0) {
                frameWidth = fw
                frameHeight = fh
                flushedCsd = pendingCsd
                pendingCsd = null
            }
        }
        surfaceSink.updateViewport(viewport)
        if (flushedCsd != null && fw > 0 && fh > 0) {
            surfaceSink.submitVideoFrame(
                codec = flushedCsd!!.first,
                width = fw,
                height = fh,
                accessUnitBytes = flushedCsd!!.second,
                ptsUs = 0L,
                isKeyFrame = false,
                isConfig = true,
            )
        }
    }

    override fun updateCursor(cursor: ScreenCursorState) {
        if (released.get()) return
        val fw: Int
        val fh: Int
        val decoded: DecodedCursorRgba?
        synchronized(renderStateLock) {
            fw = if (frameWidth > 0) frameWidth else DEFAULT_FRAME_WIDTH
            fh = if (frameHeight > 0) frameHeight else DEFAULT_FRAME_HEIGHT
            val shape = cursor.shape
            decoded = when {
                shape == null -> null
                shape == cachedCursorShape -> cachedCursorRgba
                else -> {
                    val fresh = runCatching { pngDecoder(shape.pngData) }.getOrNull()
                    cachedCursorShape = shape
                    cachedCursorRgba = fresh
                    fresh
                }
            }
        }
        val normX = (cursor.x.toFloat() / fw.toFloat()).coerceIn(0f, 1f)
        val normY = (cursor.y.toFloat() / fh.toFloat()).coerceIn(0f, 1f)
        val shape = cursor.shape
        surfaceSink.updateCursor(
            rgbaBytes = decoded?.rgba,
            width = decoded?.width ?: 0,
            height = decoded?.height ?: 0,
            hotspotX = shape?.hotX ?: 0,
            hotspotY = shape?.hotY ?: 0,
            normX = normX,
            normY = normY,
            visible = cursor.isVisible,
        )
    }

    override fun setPaused(paused: Boolean) {
        if (released.get()) return
        surfaceSink.setPaused(paused)
    }

    override fun openUdpMedia(
        offer: ScreenUDPOffer,
        remoteHost: String,
        onPacket: (ByteArray) -> Unit,
    ): Boolean {
        if (released.get()) return false
        if (remoteHost.isBlank() || offer.udpPort !in 1..65_535) return false
        closeUdpMedia()
        val socket = runCatching { udpSocketOpener() }.getOrNull() ?: return false
        val peerResolved = runCatching { socket.setPeer(remoteHost, offer.udpPort) }.getOrDefault(false)
        if (!peerResolved) {
            runCatching { socket.close() }
            return false
        }
        val reader = udpScope.launch(ioDispatcher) {
            try {
                while (isActive && !socket.isClosed) {
                    val datagram = socket.recvFrom(maxBytes = UDP_MAX_RECV_BYTES, timeoutMs = -1) ?: break
                    if (datagram.data.isNotEmpty()) {
                        onPacket(datagram.data)
                    }
                }
            } catch (_: CancellationException) {
                // Normal shutdown
            } catch (_: Throwable) {
                // Socket closed or errored
            }
        }
        val installed = synchronized(udpLock) {
            if (released.get()) {
                false
            } else {
                activeSocket = socket
                activeRemoteHost = remoteHost
                activeRemotePort = offer.udpPort
                udpReaderJob = reader
                true
            }
        }
        if (!installed) {
            runCatching { socket.close() }
            reader.cancel()
            return false
        }
        return true
    }

    override fun sendUdpMedia(datagram: ByteArray): Boolean {
        if (datagram.isEmpty()) return false
        return sendUdpPacket(datagram) == datagram.size
    }

    fun sendUdpPacket(data: ByteArray): Int {
        if (released.get() || data.isEmpty()) return if (data.isEmpty()) 0 else -1
        val socket: ScreenUdpSocketHandle
        val host: String
        val port: Int
        synchronized(udpLock) {
            socket = activeSocket ?: return -1
            host = activeRemoteHost ?: return -1
            port = activeRemotePort
        }
        if (socket.isClosed || port !in 1..65_535) return -1
        return runCatching { socket.sendTo(host, port, data) }.getOrDefault(-1)
    }

    fun localUdpPort(): Int = synchronized(udpLock) { activeSocket?.localPort() ?: 0 }

    override fun closeUdpMedia() {
        val socket: ScreenUdpSocketHandle?
        val job: Job?
        synchronized(udpLock) {
            socket = activeSocket
            job = udpReaderJob
            activeSocket = null
            activeRemoteHost = null
            activeRemotePort = 0
            udpReaderJob = null
        }
        // Close socket first so native wake_pipe unblocks recvFrom(timeoutMs = -1) in 0 ms.
        runCatching { socket?.close() }
        job?.cancel()
    }

    fun stats(): ScreenCodecStats = surfaceSink.stats()

    override fun release() {
        if (!released.compareAndSet(false, true)) return
        closeUdpMedia()
        surfaceSink.release()
    }

    companion object {
        const val UDP_MAX_RECV_BYTES: Int = 2048
        private const val DEFAULT_FRAME_WIDTH: Int = 1920
        private const val DEFAULT_FRAME_HEIGHT: Int = 1080
    }
}
