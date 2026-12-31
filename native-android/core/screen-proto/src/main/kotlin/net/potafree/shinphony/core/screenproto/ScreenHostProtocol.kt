package net.potafree.shinphony.core.screenproto

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.security.SecureRandom

/**
 * Engine C TCP wire format, v1: `u8 type`, `u32 length`, `payload` (big-endian).
 * Byte-for-byte parity with `apple/RemoteScreen/Sources/ShinphonyRemoteScreen/ScreenHostProtocol.swift`.
 */
enum class ScreenHostCodec(val rawValue: Int) {
    HEVC(1),
    H264(2),
    ;

    companion object {
        fun fromRaw(raw: Int): ScreenHostCodec? = entries.firstOrNull { it.rawValue == raw }
    }
}

enum class ScreenHostDesktopState(val rawValue: Int) {
    ACTIVE(0),
    LOCKED(1),
    SECURE(2),
    ;

    companion object {
        fun fromRaw(raw: Int): ScreenHostDesktopState? = entries.firstOrNull { it.rawValue == raw }
    }
}

enum class ScreenHostByeReason(val rawValue: Int) {
    AUTH(1),
    BUSY(2),
    HOST_STOPPED(3),
    PROTOCOL_ERROR(4),
    PERMISSION_MISSING(5),
    ;

    companion object {
        fun fromRaw(raw: Int): ScreenHostByeReason? = entries.firstOrNull { it.rawValue == raw }
    }
}

data class ScreenHostStats(
    val targetBitsPerSecond: Long,
    val width: Int,
    val height: Int,
    val refineMaxQP: Int,
    val frames: Long,
    val refines: Long,
    val bytes: ULong,
)

/**
 * Host -> client `0x90 UdpOffer`. Secret travels only over SSH and never touches disk or logs.
 */
class ScreenUDPOffer(
    val udpVersion: Int,
    val udpPort: Int,
    val sessionId: ULong,
    masterSecret: ByteArray,
    val maxUdpPayload: Int,
    val flags: Int,
) {
    private val secretBytes: ByteArray = masterSecret.copyOf()

    fun masterSecretCopy(): ByteArray = secretBytes.copyOf()

    fun wipe() {
        secretBytes.fill(0)
    }

    val redactedDescription: String
        get() = "UdpOffer(v$udpVersion, port $udpPort, session ${sessionId.toString(16)}, max $maxUdpPayload)"

    override fun toString(): String = redactedDescription

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ScreenUDPOffer) return false
        return udpVersion == other.udpVersion &&
            udpPort == other.udpPort &&
            sessionId == other.sessionId &&
            secretBytes.contentEquals(other.secretBytes) &&
            maxUdpPayload == other.maxUdpPayload &&
            flags == other.flags
    }

    override fun hashCode(): Int {
        var result = udpVersion
        result = 31 * result + udpPort
        result = 31 * result + sessionId.hashCode()
        result = 31 * result + secretBytes.contentHashCode()
        result = 31 * result + maxUdpPayload
        result = 31 * result + flags
        return result
    }
}

enum class ScreenUDPDeactivateReason(val rawValue: Int) {
    TIMEOUT(1),
    LOSS_THRESHOLD(2),
    PATH_CHANGE(3),
    USER_SSH_ONLY(4),
    ;

    companion object {
        fun fromRaw(raw: Int): ScreenUDPDeactivateReason? = entries.firstOrNull { it.rawValue == raw }
    }
}

enum class ScreenHostProtocolError {
    MALFORMED,
    TOO_LARGE,
}

class ScreenHostProtocolException(val error: ScreenHostProtocolError) : Exception(error.name)

sealed class ScreenHostMessage {
    data class Hello(
        val version: Int = PROTOCOL_VERSION,
        val token: String,
        val maxWidth: Int,
        val maxHeight: Int,
    ) : ScreenHostMessage() {
        override fun toString(): String =
            "Hello(version=$version, token=<redacted>, maxWidth=$maxWidth, maxHeight=$maxHeight)"
    }

    data class Pointer(val x: Int, val y: Int, val buttons: Int) : ScreenHostMessage()
    data class Scroll(val x: Int, val y: Int, val dx: Int, val dy: Int) : ScreenHostMessage()
    data class Key(val keysym: Long, val down: Boolean) : ScreenHostMessage()
    data class Clipboard(val text: String) : ScreenHostMessage()
    data class Text(val text: String) : ScreenHostMessage()
    data object KeyframeRequest : ScreenHostMessage()
    data class Ping(val value: ULong) : ScreenHostMessage()
    data class Settings(
        val preset: Int,
        val maxBitsPerSecond: Long,
        val maxFps: Int,
        val maxWidth: Int,
        val maxHeight: Int,
    ) : ScreenHostMessage()

    data object Pause : ScreenHostMessage()
    data object Resume : ScreenHostMessage()
    data class RegionRequest(val x: Int, val y: Int, val width: Int, val height: Int) : ScreenHostMessage()
    data class Network(val rttMillis: Int) : ScreenHostMessage()
    data class CaretWatch(val enabled: Boolean) : ScreenHostMessage()
    data class UdpActivate(
        val sessionId: ULong,
        val generation: Int,
        val probeNonce: ULong,
        val pathToken: Long,
    ) : ScreenHostMessage()

    data class UdpDeactivate(
        val sessionId: ULong,
        val lastDecodedFrameSeq: Long,
        val reason: Int,
    ) : ScreenHostMessage()

    data class TcpMediaFeedback(
        val lastDecodedFrameSeq: Long,
        val ackedVideoBytes: ULong,
        val receivedKbps: Long,
        val owdGradientUs: Int,
    ) : ScreenHostMessage()

    data class Welcome(
        val version: Int,
        val width: Int,
        val height: Int,
        val codec: ScreenHostCodec,
    ) : ScreenHostMessage()

    data class Pong(val value: ULong) : ScreenHostMessage()
    data object Accepted : ScreenHostMessage()

    class VideoFormat(
        val codec: ScreenHostCodec,
        parameterSets: List<ByteArray>,
    ) : ScreenHostMessage() {
        val parameterSets: List<ByteArray> = parameterSets.map { it.copyOf() }

        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is VideoFormat) return false
            if (codec != other.codec || parameterSets.size != other.parameterSets.size) return false
            for (i in parameterSets.indices) {
                if (!parameterSets[i].contentEquals(other.parameterSets[i])) return false
            }
            return true
        }

        override fun hashCode(): Int {
            var result = codec.hashCode()
            for (ps in parameterSets) {
                result = 31 * result + ps.contentHashCode()
            }
            return result
        }

        override fun toString(): String = "VideoFormat(codec=$codec, parameterSets=${parameterSets.size})"
    }

    class VideoFrame(
        val captureMicros: ULong,
        val keyframe: Boolean,
        val frameSeq: Long? = null,
        data: ByteArray,
    ) : ScreenHostMessage() {
        val data: ByteArray = data.copyOf()

        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is VideoFrame) return false
            return captureMicros == other.captureMicros &&
                keyframe == other.keyframe &&
                frameSeq == other.frameSeq &&
                data.contentEquals(other.data)
        }

        override fun hashCode(): Int {
            var result = captureMicros.hashCode()
            result = 31 * result + keyframe.hashCode()
            result = 31 * result + (frameSeq?.hashCode() ?: 0)
            result = 31 * result + data.contentHashCode()
            return result
        }

        override fun toString(): String =
            "VideoFrame(captureMicros=$captureMicros, keyframe=$keyframe, frameSeq=$frameSeq, bytes=${data.size})"
    }

    data class UdpOffer(val offer: ScreenUDPOffer) : ScreenHostMessage() {
        override fun toString(): String = "UdpOffer(${offer.redactedDescription})"
    }

    data class HostUdpDeactivate(
        val sessionId: ULong,
        val lastDecodedFrameSeq: Long,
        val reason: Int,
    ) : ScreenHostMessage()

    data class HostClipboard(val text: String) : ScreenHostMessage()
    data class Stats(val stats: ScreenHostStats) : ScreenHostMessage()
    data class Cursor(val x: Int, val y: Int, val visible: Boolean) : ScreenHostMessage()

    class CursorImage(
        val id: Long,
        val hotX: Int,
        val hotY: Int,
        val width: Int,
        val height: Int,
        png: ByteArray,
    ) : ScreenHostMessage() {
        val png: ByteArray = png.copyOf()

        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is CursorImage) return false
            return id == other.id &&
                hotX == other.hotX &&
                hotY == other.hotY &&
                width == other.width &&
                height == other.height &&
                png.contentEquals(other.png)
        }

        override fun hashCode(): Int {
            var result = id.hashCode()
            result = 31 * result + hotX
            result = 31 * result + hotY
            result = 31 * result + width
            result = 31 * result + height
            result = 31 * result + png.contentHashCode()
            return result
        }

        override fun toString(): String =
            "CursorImage(id=$id, hot=($hotX,$hotY), size=${width}x$height, bytes=${png.size})"
    }

    data class CursorShape(val id: Long) : ScreenHostMessage()
    data class Region(val x: Int, val y: Int, val width: Int, val height: Int) : ScreenHostMessage()
    data class Caret(val x: Int, val y: Int, val width: Int, val height: Int, val source: Int) : ScreenHostMessage()
    data class Timing(
        val captureToEncodedMicros: Long,
        val encodedToSentMicros: Long,
        val rttMillis: Int,
        val lowLatency: Boolean,
        val framesSent: Long,
        val pictures: Long,
    ) : ScreenHostMessage()

    data class DesktopState(val state: ScreenHostDesktopState) : ScreenHostMessage()
    data class InputBlocked(val blocked: Boolean) : ScreenHostMessage()
    data class Bye(val reason: ScreenHostByeReason, val detail: String) : ScreenHostMessage()

    val typeByte: Int
        get() = when (this) {
            is Hello -> 0x01
            is Pointer -> 0x10
            is Scroll -> 0x11
            is Key -> 0x12
            is Clipboard -> 0x13
            is Text -> 0x14
            KeyframeRequest -> 0x20
            is Ping -> 0x21
            is Settings -> 0x22
            Pause -> 0x23
            Resume -> 0x24
            is RegionRequest -> 0x25
            is Network -> 0x26
            is CaretWatch -> 0x27
            is UdpActivate -> 0x28
            is UdpDeactivate -> 0x29
            is TcpMediaFeedback -> 0x2A
            is Welcome -> 0x80
            is Pong -> 0x81
            is VideoFormat -> 0x82
            is VideoFrame -> 0x83
            is HostClipboard -> 0x84
            is Stats -> 0x85
            Accepted -> 0x86
            is Cursor -> 0x87
            is CursorImage -> 0x88
            is CursorShape -> 0x89
            is Timing -> 0x8A
            is Region -> 0x8B
            is InputBlocked -> 0x8C
            is Caret -> 0x8D
            is DesktopState -> 0x8E
            is Bye -> 0x8F
            is UdpOffer -> 0x90
            is HostUdpDeactivate -> 0x91
        }

    fun encoded(): ByteArray {
        val p = ByteArrayOutputStream()
        when (this) {
            is Hello -> {
                val tokenBytes = token.toByteArray(Charsets.UTF_8)
                p.writeBe16(version)
                p.writeBe16(tokenBytes.size)
                p.write(tokenBytes)
                p.writeBe16(maxWidth)
                p.writeBe16(maxHeight)
            }
            is Pointer -> {
                p.writeBe16(x)
                p.writeBe16(y)
                p.write(buttons and 0xFF)
            }
            is Scroll -> {
                p.writeBe16(x)
                p.writeBe16(y)
                p.writeBe16(dx and 0xFFFF)
                p.writeBe16(dy and 0xFFFF)
            }
            is Key -> {
                p.writeBe32(keysym)
                p.write(if (down) 1 else 0)
            }
            is Clipboard -> p.write(text.toByteArray(Charsets.UTF_8))
            is HostClipboard -> p.write(text.toByteArray(Charsets.UTF_8))
            is Text -> p.write(text.toByteArray(Charsets.UTF_8))
            KeyframeRequest, Accepted, Pause, Resume -> Unit
            is Settings -> {
                p.write(preset and 0xFF)
                p.writeBe32(maxBitsPerSecond)
                p.write(maxFps and 0xFF)
                p.writeBe16(maxWidth)
                p.writeBe16(maxHeight)
            }
            is Ping -> p.writeBe64(value)
            is Pong -> p.writeBe64(value)
            is Welcome -> {
                p.writeBe16(version)
                p.writeBe16(width)
                p.writeBe16(height)
                p.write(codec.rawValue)
            }
            is VideoFormat -> {
                p.write(codec.rawValue)
                p.write(parameterSets.size and 0xFF)
                for (ps in parameterSets) {
                    p.writeBe16(ps.size)
                    p.write(ps)
                }
            }
            is VideoFrame -> {
                p.writeBe64(captureMicros)
                val flags = (if (keyframe) 1 else 0) or (if (frameSeq != null) HAS_FRAME_SEQ else 0)
                p.write(flags)
                if (frameSeq != null) {
                    p.writeBe32(frameSeq)
                }
                p.write(data)
            }
            is UdpOffer -> {
                p.writeBe16(offer.udpVersion)
                p.writeBe16(offer.udpPort)
                p.writeBe64(offer.sessionId)
                val secret = offer.masterSecretCopy()
                try {
                    p.write(secret)
                } finally {
                    secret.fill(0)
                }
                p.writeBe16(offer.maxUdpPayload)
                p.write(offer.flags and 0xFF)
            }
            is UdpActivate -> {
                p.writeBe64(sessionId)
                p.writeBe16(generation)
                p.writeBe64(probeNonce)
                p.writeBe32(pathToken)
            }
            is UdpDeactivate -> {
                p.writeBe64(sessionId)
                p.writeBe32(lastDecodedFrameSeq)
                p.write(reason and 0xFF)
            }
            is HostUdpDeactivate -> {
                p.writeBe64(sessionId)
                p.writeBe32(lastDecodedFrameSeq)
                p.write(reason and 0xFF)
            }
            is TcpMediaFeedback -> {
                p.writeBe32(lastDecodedFrameSeq)
                p.writeBe64(ackedVideoBytes)
                p.writeBe32(receivedKbps)
                p.writeBe32(owdGradientUs.toLong() and 0xFFFF_FFFFL)
            }
            is Cursor -> {
                p.writeBe16(x)
                p.writeBe16(y)
                p.write(if (visible) 1 else 0)
            }
            is CursorImage -> {
                p.writeBe32(id)
                p.writeBe16(hotX)
                p.writeBe16(hotY)
                p.writeBe16(width)
                p.writeBe16(height)
                p.write(png)
            }
            is CursorShape -> p.writeBe32(id)
            is Network -> p.writeBe16(rttMillis)
            is RegionRequest -> {
                p.writeBe16(x)
                p.writeBe16(y)
                p.writeBe16(width)
                p.writeBe16(height)
            }
            is Region -> {
                p.writeBe16(x)
                p.writeBe16(y)
                p.writeBe16(width)
                p.writeBe16(height)
            }
            is CaretWatch -> p.write(if (enabled) 1 else 0)
            is DesktopState -> p.write(state.rawValue)
            is InputBlocked -> p.write(if (blocked) 1 else 0)
            is Caret -> {
                p.writeBe16(x)
                p.writeBe16(y)
                p.writeBe16(width)
                p.writeBe16(height)
                p.write(source and 0xFF)
            }
            is Timing -> {
                p.writeBe32(captureToEncodedMicros)
                p.writeBe32(encodedToSentMicros)
                p.writeBe16(rttMillis)
                p.write(if (lowLatency) 1 else 0)
                p.writeBe32(framesSent)
                p.writeBe32(pictures)
            }
            is Stats -> {
                p.writeBe32(stats.targetBitsPerSecond)
                p.writeBe16(stats.width)
                p.writeBe16(stats.height)
                p.write(stats.refineMaxQP and 0xFF)
                p.writeBe32(stats.frames)
                p.writeBe32(stats.refines)
                p.writeBe64(stats.bytes)
            }
            is Bye -> {
                p.write(reason.rawValue)
                p.write(detail.toByteArray(Charsets.UTF_8))
            }
        }

        val payload = p.toByteArray()
        val out = ByteArray(5 + payload.size)
        out[0] = typeByte.toByte()
        val len = payload.size
        out[1] = ((len ushr 24) and 0xFF).toByte()
        out[2] = ((len ushr 16) and 0xFF).toByte()
        out[3] = ((len ushr 8) and 0xFF).toByte()
        out[4] = (len and 0xFF).toByte()
        payload.copyInto(out, destinationOffset = 5)
        return out
    }

    companion object {
        const val PROTOCOL_VERSION: Int = 1
        const val HAS_FRAME_SEQ: Int = 0x02
        const val MAX_PAYLOAD: Int = 16 shl 20
        const val MAX_PRE_AUTH_PAYLOAD: Int = 4 shl 10

        internal fun decode(type: Int, payload: ByteArray): ScreenHostMessage? {
            val r = PayloadReader(payload)
            val message: ScreenHostMessage = when (type) {
                0x01 -> {
                    val version = r.u16()
                    val tokenLen = r.u16()
                    val token = r.utf8(tokenLen)
                    Hello(version = version, token = token, maxWidth = r.u16(), maxHeight = r.u16())
                }
                0x10 -> Pointer(x = r.u16(), y = r.u16(), buttons = r.u8())
                0x11 -> Scroll(x = r.u16(), y = r.u16(), dx = r.u16().toShort().toInt(), dy = r.u16().toShort().toInt())
                0x12 -> Key(keysym = r.u32(), down = r.u8() != 0)
                0x13 -> Clipboard(text = r.utf8(r.remaining))
                0x14 -> Text(text = r.utf8(r.remaining))
                0x20 -> KeyframeRequest
                0x21 -> Ping(value = r.u64())
                0x22 -> {
                    val preset = r.u8()
                    val bps = r.u32()
                    val fps = r.u8()
                    Settings(preset = preset, maxBitsPerSecond = bps, maxFps = fps, maxWidth = r.u16(), maxHeight = r.u16())
                }
                0x23 -> Pause
                0x24 -> Resume
                0x25 -> RegionRequest(x = r.u16(), y = r.u16(), width = r.u16(), height = r.u16())
                0x26 -> Network(rttMillis = r.u16())
                0x27 -> CaretWatch(enabled = r.u8() != 0)
                0x28 -> UdpActivate(
                    sessionId = r.u64(),
                    generation = r.u16(),
                    probeNonce = r.u64(),
                    pathToken = r.u32(),
                )
                0x29 -> UdpDeactivate(sessionId = r.u64(), lastDecodedFrameSeq = r.u32(), reason = r.u8())
                0x2A -> TcpMediaFeedback(
                    lastDecodedFrameSeq = r.u32(),
                    ackedVideoBytes = r.u64(),
                    receivedKbps = r.u32(),
                    owdGradientUs = r.u32().toInt(),
                )
                0x80 -> Welcome(version = r.u16(), width = r.u16(), height = r.u16(), codec = r.codec())
                0x81 -> Pong(value = r.u64())
                0x82 -> {
                    val codec = r.codec()
                    val count = r.u8()
                    val sets = ArrayList<ByteArray>(count)
                    repeat(count) {
                        sets.add(r.bytes(r.u16()))
                    }
                    VideoFormat(codec = codec, parameterSets = sets)
                }
                0x83 -> {
                    val micros = r.u64()
                    val flags = r.u8()
                    val seq = if ((flags and HAS_FRAME_SEQ) != 0) r.u32() else null
                    VideoFrame(captureMicros = micros, keyframe = (flags and 1) == 1, frameSeq = seq, data = r.bytes(r.remaining))
                }
                0x84 -> HostClipboard(text = r.utf8(r.remaining))
                0x85 -> Stats(
                    ScreenHostStats(
                        targetBitsPerSecond = r.u32(),
                        width = r.u16(),
                        height = r.u16(),
                        refineMaxQP = r.u8(),
                        frames = r.u32(),
                        refines = r.u32(),
                        bytes = r.u64(),
                    ),
                )
                0x86 -> Accepted
                0x87 -> Cursor(x = r.u16(), y = r.u16(), visible = r.u8() != 0)
                0x88 -> CursorImage(
                    id = r.u32(),
                    hotX = r.u16(),
                    hotY = r.u16(),
                    width = r.u16(),
                    height = r.u16(),
                    png = r.bytes(r.remaining),
                )
                0x89 -> CursorShape(id = r.u32())
                0x8A -> Timing(
                    captureToEncodedMicros = r.u32(),
                    encodedToSentMicros = r.u32(),
                    rttMillis = r.u16(),
                    lowLatency = r.u8() != 0,
                    framesSent = r.u32(),
                    pictures = r.u32(),
                )
                0x8B -> Region(x = r.u16(), y = r.u16(), width = r.u16(), height = r.u16())
                0x8C -> InputBlocked(blocked = r.u8() != 0)
                0x8D -> Caret(x = r.u16(), y = r.u16(), width = r.u16(), height = r.u16(), source = r.u8())
                0x8E -> DesktopState(ScreenHostDesktopState.fromRaw(r.u8()) ?: ScreenHostDesktopState.SECURE)
                0x8F -> {
                    val reason = ScreenHostByeReason.fromRaw(r.u8())
                        ?: throw ScreenHostProtocolException(ScreenHostProtocolError.MALFORMED)
                    Bye(reason = reason, detail = r.utf8(r.remaining))
                }
                0x90 -> {
                    val version = r.u16()
                    val port = r.u16()
                    val session = r.u64()
                    val secret = r.bytes(32)
                    try {
                        UdpOffer(
                            ScreenUDPOffer(
                                udpVersion = version,
                                udpPort = port,
                                sessionId = session,
                                masterSecret = secret,
                                maxUdpPayload = r.u16(),
                                flags = r.u8(),
                            ),
                        )
                    } finally {
                        secret.fill(0)
                    }
                }
                0x91 -> HostUdpDeactivate(sessionId = r.u64(), lastDecodedFrameSeq = r.u32(), reason = r.u8())
                else -> return null
            }
            if (r.remaining != 0) throw ScreenHostProtocolException(ScreenHostProtocolError.MALFORMED)
            return message
        }
    }
}

/**
 * Incremental streaming decoder for Engine C TCP wire messages.
 */
class ScreenFrameDecoder(
    var maxPayload: Int = ScreenHostMessage.MAX_PAYLOAD,
) {
    private var buffer = ByteArray(0)
    private var start = 0
    private var end = 0

    fun feed(data: ByteArray, offset: Int = 0, length: Int = data.size - offset): List<ScreenHostMessage> {
        if (length > 0) {
            append(data, offset, length)
        }
        val out = ArrayList<ScreenHostMessage>()
        while (end - start >= 5) {
            val payloadLength = ((buffer[start + 1].toLong() and 0xFFL) shl 24) or
                ((buffer[start + 2].toLong() and 0xFFL) shl 16) or
                ((buffer[start + 3].toLong() and 0xFFL) shl 8) or
                (buffer[start + 4].toLong() and 0xFFL)
            if (payloadLength > maxPayload.toLong()) {
                throw ScreenHostProtocolException(ScreenHostProtocolError.TOO_LARGE)
            }
            val lenInt = payloadLength.toInt()
            if (end - start < 5 + lenInt) break
            val type = buffer[start].toInt() and 0xFF
            val payload = buffer.copyOfRange(start + 5, start + 5 + lenInt)
            start += 5 + lenInt
            val decoded = ScreenHostMessage.decode(type, payload)
            if (decoded != null) {
                out.add(decoded)
            }
        }
        compactIfNeeded()
        return out
    }

    private fun append(data: ByteArray, offset: Int, length: Int) {
        val buffered = end - start
        val needed = buffered + length
        if (buffer.size - end < length) {
            if (buffer.size >= needed) {
                buffer.copyInto(buffer, destinationOffset = 0, startIndex = start, endIndex = end)
                start = 0
                end = buffered
            } else {
                var newCap = maxOf(256, buffer.size * 2)
                while (newCap < needed) newCap *= 2
                val next = ByteArray(newCap)
                buffer.copyInto(next, destinationOffset = 0, startIndex = start, endIndex = end)
                buffer = next
                start = 0
                end = buffered
            }
        }
        data.copyInto(buffer, destinationOffset = end, startIndex = offset, endIndex = offset + length)
        end += length
    }

    private fun compactIfNeeded() {
        if (start == end) {
            start = 0
            end = 0
            if (buffer.size > 65536) {
                buffer = ByteArray(0)
            }
        } else if (start > 4096 && start * 2 >= buffer.size) {
            val remaining = end - start
            buffer.copyInto(buffer, destinationOffset = 0, startIndex = start, endIndex = end)
            start = 0
            end = remaining
        }
    }
}

typealias ScreenHostReader = ScreenFrameDecoder

/**
 * Per-session 32-byte lowercase hex token with constant-time comparison.
 */
object ScreenHostToken {
    private val rng = SecureRandom()

    fun make(): String {
        val bytes = ByteArray(32)
        rng.nextBytes(bytes)
        val sb = StringBuilder(64)
        for (b in bytes) {
            val v = b.toInt() and 0xFF
            sb.append(HEX_CHARS[v ushr 4])
            sb.append(HEX_CHARS[v and 0x0F])
        }
        return sb.toString()
    }

    fun matches(expected: String, given: String): Boolean {
        val a = expected.toByteArray(Charsets.UTF_8)
        val b = given.toByteArray(Charsets.UTF_8)
        if (a.isEmpty() || a.size != b.size) return false
        var diff = 0
        for (i in a.indices) {
            diff = diff or (a[i].toInt() xor b[i].toInt())
        }
        return diff == 0
    }

    private const val HEX_CHARS = "0123456789abcdef"
}

private class PayloadReader(private val data: ByteArray) {
    private var offset = 0
    val remaining: Int get() = data.size - offset

    fun bytes(n: Int): ByteArray {
        if (n < 0 || remaining < n) throw ScreenHostProtocolException(ScreenHostProtocolError.MALFORMED)
        val slice = data.copyOfRange(offset, offset + n)
        offset += n
        return slice
    }

    fun u8(): Int {
        if (remaining < 1) throw ScreenHostProtocolException(ScreenHostProtocolError.MALFORMED)
        return data[offset++].toInt() and 0xFF
    }

    fun u16(): Int {
        if (remaining < 2) throw ScreenHostProtocolException(ScreenHostProtocolError.MALFORMED)
        val v = ((data[offset].toInt() and 0xFF) shl 8) or (data[offset + 1].toInt() and 0xFF)
        offset += 2
        return v
    }

    fun u32(): Long {
        if (remaining < 4) throw ScreenHostProtocolException(ScreenHostProtocolError.MALFORMED)
        val v = ((data[offset].toLong() and 0xFFL) shl 24) or
            ((data[offset + 1].toLong() and 0xFFL) shl 16) or
            ((data[offset + 2].toLong() and 0xFFL) shl 8) or
            (data[offset + 3].toLong() and 0xFFL)
        offset += 4
        return v
    }

    fun u64(): ULong {
        val hi = u32().toULong()
        val lo = u32().toULong()
        return (hi shl 32) or lo
    }

    fun utf8(n: Int): String {
        val raw = bytes(n)
        return try {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(raw))
                .toString()
        } catch (_: CharacterCodingException) {
            throw ScreenHostProtocolException(ScreenHostProtocolError.MALFORMED)
        }
    }

    fun codec(): ScreenHostCodec =
        ScreenHostCodec.fromRaw(u8()) ?: throw ScreenHostProtocolException(ScreenHostProtocolError.MALFORMED)
}

private fun ByteArrayOutputStream.writeBe16(v: Int) {
    write((v ushr 8) and 0xFF)
    write(v and 0xFF)
}

private fun ByteArrayOutputStream.writeBe32(v: Long) {
    write(((v ushr 24) and 0xFFL).toInt())
    write(((v ushr 16) and 0xFFL).toInt())
    write(((v ushr 8) and 0xFFL).toInt())
    write((v and 0xFFL).toInt())
}

private fun ByteArrayOutputStream.writeBe64(v: ULong) {
    writeBe32((v shr 32).toLong())
    writeBe32((v and 0xFFFF_FFFFuL).toLong())
}
