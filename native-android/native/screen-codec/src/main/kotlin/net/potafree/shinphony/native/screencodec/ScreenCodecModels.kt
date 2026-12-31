package net.potafree.shinphony.native.screencodec

import java.io.ByteArrayOutputStream
import java.util.ArrayDeque
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenPoint
import net.potafree.shinphony.core.screenproto.ScreenViewport

data class ScreenCodecStats(
    val framesDecoded: Long,
    val framesRendered: Long,
    val framesDropped: Long,
    val glErrorCount: Long,
)

data class NormalizedRect(
    val x: Float,
    val y: Float,
    val width: Float,
    val height: Float,
) {
    companion object {
        val FULL = NormalizedRect(0f, 0f, 1f, 1f)
        val ZERO = NormalizedRect(0f, 0f, 0f, 0f)
    }
}

class ScreenUdpDatagram(
    data: ByteArray,
    val host: String,
    val port: Int,
) {
    val data: ByteArray = data.copyOf()

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ScreenUdpDatagram) return false
        return port == other.port && host == other.host && data.contentEquals(other.data)
    }

    override fun hashCode(): Int {
        var result = data.contentHashCode()
        result = 31 * result + host.hashCode()
        result = 31 * result + port
        return result
    }

    override fun toString(): String = "ScreenUdpDatagram(host=$host, port=$port, bytes=${data.size})"
}

class ScreenVideoAccessUnit(
    val codec: ScreenHostCodec,
    val width: Int,
    val height: Int,
    data: ByteArray,
    val ptsUs: Long,
    val isKeyFrame: Boolean,
    val isConfig: Boolean,
) {
    val data: ByteArray = data.copyOf()
}

/**
 * Pure JVM projection math matching the GLES 3.0 1-pass OES composite shader uniforms.
 */
object ScreenGlViewportMath {
    fun computeFrameRectNorm(viewport: ScreenViewport): NormalizedRect {
        val viewW = viewport.viewSize.width
        val viewH = viewport.viewSize.height
        val frameW = viewport.frameSize.width
        val frameH = viewport.frameSize.height
        if (viewW <= 0f || viewH <= 0f || frameW <= 0f || frameH <= 0f) {
            return NormalizedRect.FULL
        }
        val rect = viewport.frameRect
        if (rect.width <= 0f || rect.height <= 0f) {
            return NormalizedRect.FULL
        }
        return NormalizedRect(
            x = rect.x / viewW,
            y = rect.y / viewH,
            width = rect.width / viewW,
            height = rect.height / viewH,
        )
    }

    fun computeCursorRectNorm(
        viewport: ScreenViewport,
        normX: Float,
        normY: Float,
        cursorWidthPx: Int,
        cursorHeightPx: Int,
        hotspotX: Int,
        hotspotY: Int,
    ): NormalizedRect {
        val viewW = viewport.viewSize.width
        val viewH = viewport.viewSize.height
        if (viewW <= 0f || viewH <= 0f || cursorWidthPx <= 0 || cursorHeightPx <= 0) {
            return NormalizedRect.ZERO
        }
        val clampedX = normX.coerceIn(0f, 1f)
        val clampedY = normY.coerceIn(0f, 1f)
        val frameW = viewport.frameSize.width
        val frameH = viewport.frameSize.height
        val (tipX, tipY, scale) = if (frameW > 0f && frameH > 0f) {
            val viewPt = viewport.toView(ScreenPoint(clampedX * frameW, clampedY * frameH))
            Triple(viewPt.x, viewPt.y, viewport.scale)
        } else {
            Triple(clampedX * viewW, clampedY * viewH, 1f)
        }
        val left = tipX - hotspotX * scale
        val top = tipY - hotspotY * scale
        val width = cursorWidthPx * scale
        val height = cursorHeightPx * scale
        return NormalizedRect(
            x = left / viewW,
            y = top / viewH,
            width = width / viewW,
            height = height / viewH,
        )
    }

    fun mapViewNormToFrameUv(
        viewNormX: Float,
        viewNormY: Float,
        frameRectNorm: NormalizedRect,
    ): Pair<Float, Float> {
        if (frameRectNorm.width <= 0f || frameRectNorm.height <= 0f) {
            return -1f to -1f
        }
        val u = (viewNormX - frameRectNorm.x) / frameRectNorm.width
        val v = (viewNormY - frameRectNorm.y) / frameRectNorm.height
        return u to v
    }
}

/**
 * Pure JVM Annex-B framing and MIME helpers for H.264 / HEVC hardware decoders.
 */
object ScreenAnnexB {
    private val START_CODE_4 = byteArrayOf(0x00, 0x00, 0x00, 0x01)

    fun mimeTypeFor(codec: ScreenHostCodec): String = when (codec) {
        ScreenHostCodec.H264 -> "video/avc"
        ScreenHostCodec.HEVC -> "video/hevc"
    }

    fun hasStartCode(bytes: ByteArray): Boolean =
        has4ByteStartCode(bytes) || has3ByteStartCode(bytes)

    private fun has4ByteStartCode(bytes: ByteArray): Boolean =
        bytes.size >= 4 &&
            bytes[0] == 0.toByte() &&
            bytes[1] == 0.toByte() &&
            bytes[2] == 0.toByte() &&
            bytes[3] == 1.toByte()

    private fun has3ByteStartCode(bytes: ByteArray): Boolean =
        bytes.size >= 3 &&
            bytes[0] == 0.toByte() &&
            bytes[1] == 0.toByte() &&
            bytes[2] == 1.toByte()

    fun parameterSetsToAnnexB(parameterSets: List<ByteArray>): ByteArray {
        val out = ByteArrayOutputStream()
        for (ps in parameterSets) {
            if (ps.isEmpty()) continue
            if (!hasStartCode(ps)) {
                out.write(START_CODE_4)
            }
            out.write(ps)
        }
        return out.toByteArray()
    }

    fun ensureAnnexB(bytes: ByteArray): ByteArray {
        if (bytes.isEmpty() || has4ByteStartCode(bytes)) {
            return bytes.copyOf()
        }
        tryConvertLengthPrefixedToAnnexB(bytes)?.let { return it }
        if (has3ByteStartCode(bytes)) {
            return bytes.copyOf()
        }
        val out = ByteArray(4 + bytes.size)
        START_CODE_4.copyInto(out, 0)
        bytes.copyInto(out, 4)
        return out
    }

    /**
     * Converts a complete 4-byte big-endian length-prefixed AVCC/HVCC NALU stream
     * (`[u32 len][nal_bytes]...`, as emitted by `shinphony-hook` `PackAccessUnit`) into Annex-B
     * by replacing each 4-byte length prefix in-place with `00 00 00 01` (exact same byte count).
     *
     * Checked before 3-byte `00 00 01` detection so valid 256..511 byte AVCC/HVCC NALUs whose
     * length prefix begins with `00 00 01 xx` are converted rather than passed through corrupted.
     */
    private fun tryConvertLengthPrefixedToAnnexB(bytes: ByteArray): ByteArray? {
        var pos = 0
        var nalCount = 0
        while (pos < bytes.size) {
            if (pos + 4 > bytes.size) return null
            val nalLen: Long =
                ((bytes[pos].toLong() and 0xFFL) shl 24) or
                    ((bytes[pos + 1].toLong() and 0xFFL) shl 16) or
                    ((bytes[pos + 2].toLong() and 0xFFL) shl 8) or
                    (bytes[pos + 3].toLong() and 0xFFL)
            if (nalLen <= 0L || pos + 4L + nalLen > bytes.size.toLong()) return null
            pos += 4 + nalLen.toInt()
            nalCount++
        }
        if (nalCount <= 0 || pos != bytes.size) return null

        val out = bytes.copyOf()
        var writePos = 0
        while (writePos < bytes.size) {
            val nalLen =
                ((bytes[writePos].toInt() and 0xFF) shl 24) or
                    ((bytes[writePos + 1].toInt() and 0xFF) shl 16) or
                    ((bytes[writePos + 2].toInt() and 0xFF) shl 8) or
                    (bytes[writePos + 3].toInt() and 0xFF)
            out[writePos] = 0x00
            out[writePos + 1] = 0x00
            out[writePos + 2] = 0x00
            out[writePos + 3] = 0x01
            writePos += 4 + nalLen
        }
        return out
    }
}

/**
 * Bounded, synchronized low-latency access-unit queue for async MediaCodec feeding.
 *
 * - Never drops codec config buffers (`isConfig == true`).
 * - Caches latest config bytes per codec so decoder recovery can replay CSD.
 * - Drops stale delta frames when a fresh keyframe arrives or when capacity is exceeded.
 */
class ScreenVideoAuQueue(
    private val maxCapacity: Int = DEFAULT_CAPACITY,
) {
    init {
        require(maxCapacity >= 1) { "maxCapacity must be >= 1" }
    }

    private val lock = Any()
    private val queue = ArrayDeque<ScreenVideoAccessUnit>()
    private val latestConfigByCodec = HashMap<ScreenHostCodec, ByteArray>()
    private var droppedFrames = 0L

    val size: Int
        get() = synchronized(lock) { queue.size }

    val droppedCount: Long
        get() = synchronized(lock) { droppedFrames }

    fun lastConfigFor(codec: ScreenHostCodec): ByteArray? = synchronized(lock) {
        latestConfigByCodec[codec]?.copyOf()
    }

    fun enqueue(au: ScreenVideoAccessUnit) {
        synchronized(lock) {
            if (au.isConfig) {
                latestConfigByCodec[au.codec] = ScreenAnnexB.ensureAnnexB(au.data)
                // Remove any superseded stale config for the same codec still queued.
                val iter = queue.iterator()
                while (iter.hasNext()) {
                    val existing = iter.next()
                    if (existing.isConfig && existing.codec == au.codec) {
                        iter.remove()
                    }
                }
                queue.addLast(au)
                return
            }

            if (au.isKeyFrame) {
                // Drop stale queued non-config frames ahead of this fresh keyframe.
                val iter = queue.iterator()
                while (iter.hasNext()) {
                    val existing = iter.next()
                    if (!existing.isConfig) {
                        iter.remove()
                        droppedFrames++
                    }
                }
                queue.addLast(au)
                return
            }

            // Delta frame: enforce maxCapacity without evicting codec configs or breaking an IDR GOP.
            while (queue.size >= maxCapacity) {
                if (!removeOldestDroppableDeltaLocked()) {
                    break
                }
                droppedFrames++
            }
            if (queue.size >= maxCapacity) {
                droppedFrames++
                return
            }
            queue.addLast(au)
        }
    }

    fun peek(): ScreenVideoAccessUnit? = synchronized(lock) { queue.peekFirst() }

    fun poll(): ScreenVideoAccessUnit? = synchronized(lock) { queue.pollFirst() }

    fun pollIfSame(expected: ScreenVideoAccessUnit): Boolean = synchronized(lock) {
        if (queue.peekFirst() === expected) {
            queue.pollFirst()
            true
        } else {
            false
        }
    }

    fun clearFramesKeepConfig() {
        synchronized(lock) {
            queue.clear()
        }
    }

    fun clearAll() {
        synchronized(lock) {
            queue.clear()
            latestConfigByCodec.clear()
        }
    }

    private fun removeOldestDroppableDeltaLocked(): Boolean {
        // Never evict an IDR keyframe or break an active IDR-rooted GOP prefix.
        if (queue.any { it.isKeyFrame }) {
            return false
        }
        val iter = queue.iterator()
        while (iter.hasNext()) {
            val item = iter.next()
            if (!item.isConfig && !item.isKeyFrame) {
                iter.remove()
                return true
            }
        }
        return false
    }

    companion object {
        const val DEFAULT_CAPACITY: Int = 16
    }
}

/**
 * Pure JVM keyframe gate preventing delta frames from being fed into a freshly configured or
 * reset hardware decoder before the first IDR keyframe arrives (avoids green corruption / CodecException).
 */
class ScreenVideoDecodeGate {
    @Volatile
    var awaitingKeyframe: Boolean = true
        private set

    fun onCodecReset() {
        awaitingKeyframe = true
    }

    fun shouldQueueToCodec(au: ScreenVideoAccessUnit): Boolean {
        if (au.isConfig) return true
        if (awaitingKeyframe) {
            if (au.isKeyFrame) {
                awaitingKeyframe = false
                return true
            }
            return false
        }
        return true
    }
}

/**
 * Pure JVM parameter validator for ScreenUdpSocketNative.
 */
object ScreenUdpSocketContract {
    const val MAX_UDP_RECV_BYTES: Int = 65_536

    fun isValidPort(port: Int): Boolean = port in 1..65_535

    fun isValidBindPort(port: Int): Boolean = port in 0..65_535

    fun normalizeHost(host: String): String {
        val trimmed = host.trim()
        return if (trimmed.length >= 2 && trimmed.startsWith('[') && trimmed.endsWith(']')) {
            trimmed.substring(1, trimmed.length - 1).trim()
        } else {
            trimmed
        }
    }

    fun validateSendArgs(
        host: String,
        port: Int,
        dataLength: Int,
        offset: Int,
        length: Int,
    ) {
        require(normalizeHost(host).isNotBlank()) { "host must not be blank" }
        require(isValidPort(port)) { "port must be in 1..65535, got $port" }
        require(offset >= 0 && length >= 0 && offset <= dataLength && length <= dataLength - offset) {
            "invalid slice offset=$offset length=$length for dataLength=$dataLength"
        }
    }

    fun validateRecvMaxBytes(maxBytes: Int): Int {
        require(maxBytes > 0) { "maxBytes must be > 0, got $maxBytes" }
        return maxBytes.coerceAtMost(MAX_UDP_RECV_BYTES)
    }
}
