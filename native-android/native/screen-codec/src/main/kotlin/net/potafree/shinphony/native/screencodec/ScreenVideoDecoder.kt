package net.potafree.shinphony.native.screencodec

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import java.nio.ByteBuffer
import java.util.ArrayDeque
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import net.potafree.shinphony.core.screenproto.ScreenHostCodec

/**
 * Asynchronous hardware `MediaCodec` low-latency video decoder (`KEY_LOW_LATENCY = 1`).
 *
 * Runs entirely event-driven on a dedicated `HandlerThread` via `MediaCodec.Callback`:
 * - Zero polling threads or busy loops.
 * - Outputs directly into `SurfaceTexture`'s `Surface` (`releaseOutputBuffer(index, true)`).
 * - Immediately stops & releases `MediaCodec` on [pause] or [stopAndRelease] (0 background power).
 */
class ScreenVideoDecoder(
    private val onError: ((Throwable) -> Unit)? = null,
    private val onFrameDecoded: ((ptsUs: Long) -> Unit)? = null,
) {
    private val auQueue = ScreenVideoAuQueue()
    private val decodeGate = ScreenVideoDecodeGate()
    private val decodedCounter = AtomicLong(0L)
    private val droppedCounter = AtomicLong(0L)
    private val pausedFlag = AtomicBoolean(false)
    private val releasedFlag = AtomicBoolean(false)

    private val decoderThread = HandlerThread("ShinScreenDecoder").apply { start() }
    private val decoderHandler = Handler(decoderThread.looper)

    // Accessed strictly on decoderThread:
    private var outputSurface: Surface? = null
    private var activeCodec: MediaCodec? = null
    private var configuredCodecType: ScreenHostCodec? = null
    private var configuredWidth: Int = 0
    private var configuredHeight: Int = 0
    private val availableInputIndices = ArrayDeque<Int>()

    private val codecCallback = object : MediaCodec.Callback() {
        override fun onInputBufferAvailable(codec: MediaCodec, index: Int) {
            if (codec !== activeCodec || pausedFlag.get() || releasedFlag.get()) {
                return
            }
            availableInputIndices.addLast(index)
            drainQueuedInputsOnDecoderThread()
        }

        override fun onOutputBufferAvailable(
            codec: MediaCodec,
            index: Int,
            info: MediaCodec.BufferInfo,
        ) {
            if (codec !== activeCodec) {
                return
            }
            val shouldRender = !pausedFlag.get() && !releasedFlag.get() && outputSurface?.isValid == true
            try {
                codec.releaseOutputBuffer(index, shouldRender)
            } catch (t: Throwable) {
                handleDecoderFailureOnDecoderThread(t)
                return
            }
            if (shouldRender) {
                decodedCounter.incrementAndGet()
                onFrameDecoded?.invoke(info.presentationTimeUs)
            }
        }

        override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) {
            if (codec !== activeCodec) {
                return
            }
            handleDecoderFailureOnDecoderThread(e)
        }

        override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {
            // Output SurfaceTexture handles dynamic crop/transform via getTransformMatrix().
        }
    }

    fun setOutputSurface(surface: Surface?) {
        if (releasedFlag.get()) return
        runOnDecoderThreadSync(timeoutMs = 500L) {
            val changed = outputSurface !== surface
            outputSurface = surface
            if (surface == null || !surface.isValid) {
                teardownCodecOnDecoderThread()
            } else if (changed && activeCodec != null) {
                teardownCodecOnDecoderThread()
                drainQueuedInputsOnDecoderThread()
            } else if (!pausedFlag.get()) {
                drainQueuedInputsOnDecoderThread()
            }
        }
    }

    fun submitFrame(
        codec: ScreenHostCodec,
        width: Int,
        height: Int,
        accessUnitBytes: ByteArray,
        ptsUs: Long,
        isKeyFrame: Boolean,
        isConfig: Boolean,
    ) {
        if (releasedFlag.get() || pausedFlag.get()) {
            return
        }
        if (width <= 0 || height <= 0 || accessUnitBytes.isEmpty()) {
            return
        }
        val au = ScreenVideoAccessUnit(
            codec = codec,
            width = width,
            height = height,
            data = accessUnitBytes,
            ptsUs = ptsUs,
            isKeyFrame = isKeyFrame,
            isConfig = isConfig,
        )
        auQueue.enqueue(au)
        decoderHandler.post { drainQueuedInputsOnDecoderThread() }
    }

    fun pause() {
        pausedFlag.set(true)
        if (releasedFlag.get()) return
        auQueue.clearFramesKeepConfig()
        runOnDecoderThreadSync(timeoutMs = 500L) {
            teardownCodecOnDecoderThread()
        }
    }

    fun resume(surface: Surface? = null) {
        if (releasedFlag.get()) return
        pausedFlag.set(false)
        decoderHandler.post {
            if (surface != null) {
                outputSurface = surface
            }
            drainQueuedInputsOnDecoderThread()
        }
    }

    fun stopAndRelease() {
        if (!releasedFlag.compareAndSet(false, true)) {
            return
        }
        pausedFlag.set(true)
        auQueue.clearAll()
        runOnDecoderThreadSync(timeoutMs = 500L) {
            outputSurface = null
            teardownCodecOnDecoderThread()
        }
        decoderThread.quitSafely()
    }

    fun framesDecoded(): Long = decodedCounter.get()

    fun framesDropped(): Long = droppedCounter.get() + auQueue.droppedCount

    private fun drainQueuedInputsOnDecoderThread() {
        if (pausedFlag.get() || releasedFlag.get()) {
            return
        }
        val surface = outputSurface
        if (surface == null || !surface.isValid) {
            return
        }

        val head = auQueue.peek() ?: return
        val needsConfigure = activeCodec == null ||
            configuredCodecType != head.codec ||
            configuredWidth != head.width ||
            configuredHeight != head.height

        if (needsConfigure) {
            val initialCsd = if (head.isConfig) {
                ScreenAnnexB.ensureAnnexB(head.data)
            } else {
                auQueue.lastConfigFor(head.codec)
            }
            if (!configureCodecOnDecoderThread(head.codec, head.width, head.height, surface, initialCsd)) {
                return
            }
            if (head.isConfig) {
                auQueue.pollIfSame(head)
            }
        }

        val codec = activeCodec ?: return
        while (availableInputIndices.isNotEmpty()) {
            val next = auQueue.peek() ?: break
            if (next.codec != configuredCodecType ||
                next.width != configuredWidth ||
                next.height != configuredHeight
            ) {
                val initialCsd = if (next.isConfig) {
                    ScreenAnnexB.ensureAnnexB(next.data)
                } else {
                    auQueue.lastConfigFor(next.codec)
                }
                if (!configureCodecOnDecoderThread(next.codec, next.width, next.height, surface, initialCsd)) {
                    return
                }
                if (next.isConfig) {
                    auQueue.pollIfSame(next)
                }
                break
            }

            val index = availableInputIndices.removeFirst()
            val au = auQueue.poll() ?: break
            if (!decodeGate.shouldQueueToCodec(au)) {
                droppedCounter.incrementAndGet()
                availableInputIndices.addFirst(index)
                continue
            }
            val payload = ScreenAnnexB.ensureAnnexB(au.data)
            try {
                val inputBuffer = codec.getInputBuffer(index)
                if (inputBuffer == null || inputBuffer.capacity() < payload.size) {
                    droppedCounter.incrementAndGet()
                    codec.queueInputBuffer(index, 0, 0, 0L, 0)
                    continue
                }
                inputBuffer.clear()
                inputBuffer.put(payload)
                var flags = 0
                if (au.isConfig) {
                    flags = flags or MediaCodec.BUFFER_FLAG_CODEC_CONFIG
                }
                if (au.isKeyFrame) {
                    flags = flags or MediaCodec.BUFFER_FLAG_KEY_FRAME
                }
                codec.queueInputBuffer(index, 0, payload.size, au.ptsUs, flags)
            } catch (t: Throwable) {
                handleDecoderFailureOnDecoderThread(t)
                return
            }
        }
    }

    private fun configureCodecOnDecoderThread(
        codecType: ScreenHostCodec,
        width: Int,
        height: Int,
        surface: Surface,
        cachedCsd: ByteArray?,
    ): Boolean {
        teardownCodecOnDecoderThread()
        decodeGate.onCodecReset()
        val mime = ScreenAnnexB.mimeTypeFor(codecType)

        // Attempt 1: KEY_LOW_LATENCY=1 + KEY_PRIORITY=0 + best-effort KEY_OPERATING_RATE.
        // Fallback 2: KEY_LOW_LATENCY=1 + KEY_PRIORITY=0.
        // Fallback 3: base format only.
        val attempts = listOf(
            buildMediaFormat(mime, width, height, cachedCsd, lowLatency = true, operatingRate = true),
            buildMediaFormat(mime, width, height, cachedCsd, lowLatency = true, operatingRate = false),
            buildMediaFormat(mime, width, height, cachedCsd, lowLatency = false, operatingRate = false),
        )

        var lastError: Throwable? = null
        for (format in attempts) {
            var candidate: MediaCodec? = null
            try {
                candidate = MediaCodec.createDecoderByType(mime)
                candidate.setCallback(codecCallback, decoderHandler)
                candidate.configure(format, surface, null, 0)
                activeCodec = candidate
                configuredCodecType = codecType
                configuredWidth = width
                configuredHeight = height
                availableInputIndices.clear()
                candidate.start()
                return true
            } catch (t: Throwable) {
                lastError = t
                if (candidate === activeCodec) {
                    activeCodec = null
                }
                runCatching { candidate?.release() }
            }
        }

        configuredCodecType = null
        configuredWidth = 0
        configuredHeight = 0
        availableInputIndices.clear()
        lastError?.let { onError?.invoke(it) }
        return false
    }

    private fun buildMediaFormat(
        mime: String,
        width: Int,
        height: Int,
        cachedCsd: ByteArray?,
        lowLatency: Boolean,
        operatingRate: Boolean,
    ): MediaFormat {
        val format = MediaFormat.createVideoFormat(mime, width, height)
        if (lowLatency) {
            format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            format.setInteger(MediaFormat.KEY_PRIORITY, 0)
        }
        if (operatingRate) {
            format.setInteger(MediaFormat.KEY_OPERATING_RATE, DEFAULT_OPERATING_RATE_FPS)
        }
        if (cachedCsd != null && cachedCsd.isNotEmpty()) {
            format.setByteBuffer("csd-0", ByteBuffer.wrap(cachedCsd))
        }
        return format
    }

    private fun teardownCodecOnDecoderThread() {
        val codec = activeCodec
        activeCodec = null
        configuredCodecType = null
        configuredWidth = 0
        configuredHeight = 0
        availableInputIndices.clear()
        decodeGate.onCodecReset()
        if (codec != null) {
            runCatching { codec.flush() }
            runCatching { codec.stop() }
            runCatching { codec.release() }
        }
    }

    private fun handleDecoderFailureOnDecoderThread(error: Throwable) {
        teardownCodecOnDecoderThread()
        onError?.invoke(error)
    }

    private fun runOnDecoderThreadSync(timeoutMs: Long, action: () -> Unit) {
        if (Thread.currentThread() === decoderThread) {
            action()
            return
        }
        val latch = CountDownLatch(1)
        val posted = decoderHandler.post {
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
        private const val DEFAULT_OPERATING_RATE_FPS: Int = 120
    }
}
