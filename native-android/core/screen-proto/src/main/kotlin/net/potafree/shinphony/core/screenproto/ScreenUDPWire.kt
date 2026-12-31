package net.potafree.shinphony.core.screenproto

import java.io.ByteArrayOutputStream

/**
 * Engine C UDP media v1 datagram wire format (max 1200 bytes):
 *   20 B cleartext outer header (AEAD AAD)
 *   0..1164 B ChaCha20-Poly1305 ciphertext
 *   16 B Poly1305 tag
 */
enum class ScreenUDPPacketType(val rawValue: Int) {
    PROBE_REQ(0x1),
    PROBE_ACK(0x2),
    VIDEO_SHARD(0x3),
    FEC_SHARD(0x4),
    MEDIA_FEEDBACK(0x5),
    HEARTBEAT(0x6),
    ;

    companion object {
        fun fromRaw(raw: Int): ScreenUDPPacketType? = entries.firstOrNull { it.rawValue == raw }
    }
}

data class ScreenUDPOuterHeader(
    val type: ScreenUDPPacketType,
    val generation: Int,
    val sessionId: ULong,
    val seq: ULong,
)

object ScreenUDPWire {
    const val MAGIC: Int = 0x53
    const val VERSION: Int = 1
    const val MAX_DATAGRAM: Int = 1200
    const val OUTER_HEADER_SIZE: Int = 20
    const val OVERHEAD: Int = OUTER_HEADER_SIZE + ScreenUDPCrypto.TAG_SIZE // 36
    const val MAX_INNER: Int = MAX_DATAGRAM - OVERHEAD // 1164
    const val SHARD_HEADER_SIZE: Int = 24
    const val SHARD_STRIDE: Int = MAX_INNER - SHARD_HEADER_SIZE // 1140
    const val MAX_FRAME_PAYLOAD_BYTES: Long = 4L * 1024L * 1024L
    const val PROBE_INNER_SIZE: Int = 64
    const val MAX_NACKS: Int = 16
    val LAST_PACKET_SEQ: ULong = ULong.MAX_VALUE - 1uL

    const val FLAG_KEYFRAME: Int = 0x01
    const val FLAG_REFINE: Int = 0x02
    const val FLAG_INLINE_META: Int = 0x04

    fun encodeOuterHeader(h: ScreenUDPOuterHeader): ByteArray {
        val out = ByteArray(OUTER_HEADER_SIZE)
        out[0] = MAGIC.toByte()
        out[1] = (((VERSION shl 4) or (h.type.rawValue and 0x0F)) and 0xFF).toByte()
        out.putBe16(2, h.generation)
        out.putBe64(4, h.sessionId)
        out.putBe64(12, h.seq)
        return out
    }

    fun decodeOuterHeader(d: ByteArray): ScreenUDPOuterHeader? {
        if (d.size < OVERHEAD || d.size > MAX_DATAGRAM) return null
        if ((d[0].toInt() and 0xFF) != MAGIC) return null
        val verType = d[1].toInt() and 0xFF
        if ((verType ushr 4) != VERSION) return null
        val type = ScreenUDPPacketType.fromRaw(verType and 0x0F) ?: return null
        return ScreenUDPOuterHeader(
            type = type,
            generation = d.getBe16(2),
            sessionId = d.getBe64(4),
            seq = d.getBe64(12),
        )
    }

    fun sealDatagram(
        key: ByteArray,
        salt: ByteArray,
        header: ScreenUDPOuterHeader,
        inner: ByteArray,
    ): ByteArray? {
        if (inner.size > MAX_INNER) return null
        val aad = encodeOuterHeader(header)
        val nonce = ScreenUDPCrypto.nonce(salt, header.seq)
        val sealed = ScreenUDPCrypto.seal(key, nonce, aad, inner) ?: return null
        val out = ByteArray(aad.size + sealed.size)
        aad.copyInto(out, 0)
        sealed.copyInto(out, aad.size)
        return out
    }

    fun openDatagram(
        key: ByteArray,
        salt: ByteArray,
        datagram: ByteArray,
    ): Pair<ScreenUDPOuterHeader, ByteArray>? {
        val header = decodeOuterHeader(datagram) ?: return null
        val aad = datagram.copyOfRange(0, OUTER_HEADER_SIZE)
        val nonce = ScreenUDPCrypto.nonce(salt, header.seq)
        val inner = ScreenUDPCrypto.open(
            key = key,
            nonce = nonce,
            aad = aad,
            sealed = datagram,
            offset = OUTER_HEADER_SIZE,
            length = datagram.size - OUTER_HEADER_SIZE,
        ) ?: return null
        return header to inner
    }

    /** True when 16-bit epoch [a] is newer than [b] in RFC 1982 serial arithmetic. */
    fun epochNewer(a: Int, b: Int): Boolean {
        val d = (a - b) and 0xFFFF
        return d != 0 && d < 0x8000
    }
}

class ScreenUDPSecureChannel(
    keys: ScreenUDPSessionKeys,
    val sessionId: ULong,
    side: Side,
) {
    enum class Side { HOST, CLIENT }
    enum class OpenResult { OK, MALFORMED, WRONG_SESSION, REPLAYED, FORGED }

    sealed class Opened {
        data class Ok(val header: ScreenUDPOuterHeader, val inner: ByteArray) : Opened()
        data class Failed(val result: OpenResult) : Opened()

        val resultOrOk: OpenResult
            get() = when (this) {
                is Ok -> OpenResult.OK
                is Failed -> result
            }
    }

    private val sendKey: ByteArray
    private val sendSalt: ByteArray
    private val recvKey: ByteArray
    private val recvSalt: ByteArray
    private val replay = ScreenUDPReplayWindow()

    var generation: Int = 1
    var nextSeq: ULong = 1uL
        private set
    var isWiped: Boolean = false
        private set

    init {
        val host = side == Side.HOST
        sendKey = if (host) keys.h2cCopy() else keys.c2hCopy()
        sendSalt = if (host) keys.saltH2cCopy() else keys.saltC2hCopy()
        recvKey = if (host) keys.c2hCopy() else keys.h2cCopy()
        recvSalt = if (host) keys.saltC2hCopy() else keys.saltH2cCopy()
    }

    val highestReceived: ULong get() = replay.highest

    fun seal(type: ScreenUDPPacketType, inner: ByteArray): ByteArray? {
        if (isWiped || nextSeq > ScreenUDPWire.LAST_PACKET_SEQ || inner.size > ScreenUDPWire.MAX_INNER) return null
        val header = ScreenUDPOuterHeader(type = type, generation = generation, sessionId = sessionId, seq = nextSeq)
        val datagram = ScreenUDPWire.sealDatagram(sendKey, sendSalt, header, inner) ?: return null
        nextSeq += 1uL
        return datagram
    }

    fun open(datagram: ByteArray): OpenResult = openDetailed(datagram).resultOrOk

    fun openDetailed(datagram: ByteArray): Opened {
        if (isWiped) return Opened.Failed(OpenResult.MALFORMED)
        val header = ScreenUDPWire.decodeOuterHeader(datagram) ?: return Opened.Failed(OpenResult.MALFORMED)
        if (header.sessionId != sessionId) return Opened.Failed(OpenResult.WRONG_SESSION)
        if (!replay.check(header.seq)) return Opened.Failed(OpenResult.REPLAYED)
        val opened = ScreenUDPWire.openDatagram(recvKey, recvSalt, datagram) ?: return Opened.Failed(OpenResult.FORGED)
        replay.accept(header.seq)
        return Opened.Ok(opened.first, opened.second)
    }

    fun wipe() {
        sendKey.fill(0)
        sendSalt.fill(0)
        recvKey.fill(0)
        recvSalt.fill(0)
        isWiped = true
    }
}

data class ScreenUDPProbeReq(
    val probeNonce: ULong,
    val clientMonoUs: ULong,
    val maxUdpPayload: Int = ScreenUDPWire.MAX_DATAGRAM,
) {
    fun encoded(): ByteArray {
        val out = ByteArray(ScreenUDPWire.PROBE_INNER_SIZE)
        out.putBe64(0, probeNonce)
        out.putBe64(8, clientMonoUs)
        out.putBe16(16, maxUdpPayload)
        return out
    }

    companion object {
        fun decode(d: ByteArray): ScreenUDPProbeReq? {
            if (d.size != ScreenUDPWire.PROBE_INNER_SIZE) return null
            return ScreenUDPProbeReq(
                probeNonce = d.getBe64(0),
                clientMonoUs = d.getBe64(8),
                maxUdpPayload = d.getBe16(16),
            )
        }
    }
}

data class ScreenUDPProbeAck(
    val probeNonce: ULong,
    val clientMonoUs: ULong,
    val hostMonoUs: ULong,
    val pathToken: Long,
) {
    fun encoded(): ByteArray {
        val out = ByteArray(ScreenUDPWire.PROBE_INNER_SIZE)
        out.putBe64(0, probeNonce)
        out.putBe64(8, clientMonoUs)
        out.putBe64(16, hostMonoUs)
        out.putBe32(24, pathToken)
        return out
    }

    companion object {
        fun decode(d: ByteArray): ScreenUDPProbeAck? {
            if (d.size != ScreenUDPWire.PROBE_INNER_SIZE) return null
            return ScreenUDPProbeAck(
                probeNonce = d.getBe64(0),
                clientMonoUs = d.getBe64(8),
                hostMonoUs = d.getBe64(16),
                pathToken = d.getBe32(24),
            )
        }
    }
}

data class ScreenUDPHeartbeat(
    val senderMonoUs: ULong,
    val echoedPeerMonoUs: ULong,
) {
    fun encoded(): ByteArray {
        val out = ByteArray(16)
        out.putBe64(0, senderMonoUs)
        out.putBe64(8, echoedPeerMonoUs)
        return out
    }

    companion object {
        fun decode(d: ByteArray): ScreenUDPHeartbeat? {
            if (d.size != 16) return null
            return ScreenUDPHeartbeat(
                senderMonoUs = d.getBe64(0),
                echoedPeerMonoUs = d.getBe64(8),
            )
        }
    }
}

data class ScreenUDPVideoShardHeader(
    val frameSeq: Long = 0L,
    val frameTotalLen: Long = 0L,
    val sendMicros: Long = 0L,
    val captureDelta100us: Int = 0,
    val formatEpoch: Int = 0,
    val regionEpoch: Int = 0,
    val flags: Int = 0,
    val totalBlocks: Int = 0,
    val blockIdx: Int = 0,
    val shardIdx: Int = 0,
    val blockK: Int = 0,
    val blockM: Int = 0,
) {
    fun encoded(): ByteArray {
        val out = ByteArray(ScreenUDPWire.SHARD_HEADER_SIZE)
        out.putBe32(0, frameSeq)
        out.putBe32(4, frameTotalLen)
        out.putBe32(8, sendMicros)
        out.putBe16(12, captureDelta100us)
        out.putBe16(14, formatEpoch)
        out.putBe16(16, regionEpoch)
        out[18] = (flags and 0xFF).toByte()
        out[19] = (totalBlocks and 0xFF).toByte()
        out[20] = (blockIdx and 0xFF).toByte()
        out[21] = (shardIdx and 0xFF).toByte()
        out[22] = (blockK and 0xFF).toByte()
        out[23] = (blockM and 0xFF).toByte()
        return out
    }

    companion object {
        fun decode(d: ByteArray): ScreenUDPVideoShardHeader? {
            if (d.size < ScreenUDPWire.SHARD_HEADER_SIZE) return null
            val h = ScreenUDPVideoShardHeader(
                frameSeq = d.getBe32(0),
                frameTotalLen = d.getBe32(4),
                sendMicros = d.getBe32(8),
                captureDelta100us = d.getBe16(12),
                formatEpoch = d.getBe16(14),
                regionEpoch = d.getBe16(16),
                flags = d[18].toInt() and 0xFF,
                totalBlocks = d[19].toInt() and 0xFF,
                blockIdx = d[20].toInt() and 0xFF,
                shardIdx = d[21].toInt() and 0xFF,
                blockK = d[22].toInt() and 0xFF,
                blockM = d[23].toInt() and 0xFF,
            )
            if (h.totalBlocks == 0 ||
                h.blockIdx >= h.totalBlocks ||
                h.blockK == 0 ||
                h.blockK > ScreenUDPFEC.MAX_DATA_SHARDS ||
                h.blockM > ScreenUDPFEC.MAX_PARITY_SHARDS ||
                h.shardIdx >= h.blockK + h.blockM ||
                h.frameTotalLen <= 0L ||
                h.frameTotalLen > ScreenUDPWire.MAX_FRAME_PAYLOAD_BYTES
            ) {
                return null
            }
            val stride = ScreenUDPWire.SHARD_STRIDE.toLong()
            val dataShards = (h.frameTotalLen + stride - 1L) / stride
            val maxShardsForBlocks = h.totalBlocks.toLong() * ScreenUDPFEC.MAX_DATA_SHARDS.toLong()
            if (dataShards < h.totalBlocks.toLong() || dataShards > maxShardsForBlocks) {
                return null
            }
            val expectedK = (dataShards / h.totalBlocks.toLong()) +
                if (h.blockIdx.toLong() < (dataShards % h.totalBlocks.toLong())) 1L else 0L
            if (h.blockK.toLong() != expectedK) {
                return null
            }
            val maxBytesForPlan = h.totalBlocks.toLong() * h.blockK.toLong() * stride +
                (if (h.blockIdx.toLong() >= (dataShards % h.totalBlocks.toLong())) (dataShards % h.totalBlocks.toLong()) * stride else 0L)
            if (h.frameTotalLen > maxBytesForPlan) {
                return null
            }
            return h
        }

        fun stampSendMicros(shard: ByteArray, micros: Long) {
            if (shard.size < 12) return
            shard.putBe32(8, micros)
        }
    }
}

class ScreenUDPInlineMeta(
    val regionX: Int,
    val regionY: Int,
    val regionW: Int,
    val regionH: Int,
    val codec: Int,
    parameterSets: List<ByteArray>,
) {
    val parameterSets: List<ByteArray> = parameterSets.map { it.copyOf() }

    fun encoded(): ByteArray {
        val out = ByteArrayOutputStream()
        out.writeBe16(regionX)
        out.writeBe16(regionY)
        out.writeBe16(regionW)
        out.writeBe16(regionH)
        out.write(codec and 0xFF)
        val sets = parameterSets.take(255)
        out.write(sets.size)
        for (ps in sets) {
            val len = minOf(ps.size, 0xFFFF)
            out.writeBe16(len)
            out.write(ps, 0, len)
        }
        return out.toByteArray()
    }

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ScreenUDPInlineMeta) return false
        if (regionX != other.regionX ||
            regionY != other.regionY ||
            regionW != other.regionW ||
            regionH != other.regionH ||
            codec != other.codec ||
            parameterSets.size != other.parameterSets.size
        ) {
            return false
        }
        for (i in parameterSets.indices) {
            if (!parameterSets[i].contentEquals(other.parameterSets[i])) return false
        }
        return true
    }

    override fun hashCode(): Int {
        var result = regionX
        result = 31 * result + regionY
        result = 31 * result + regionW
        result = 31 * result + regionH
        result = 31 * result + codec
        for (ps in parameterSets) {
            result = 31 * result + ps.contentHashCode()
        }
        return result
    }

    companion object {
        fun decode(d: ByteArray): Pair<ScreenUDPInlineMeta, Int>? {
            var pos = 0
            if (d.size < 10) return null
            val x = d.getBe16(pos); pos += 2
            val y = d.getBe16(pos); pos += 2
            val w = d.getBe16(pos); pos += 2
            val h = d.getBe16(pos); pos += 2
            val codec = d[pos++].toInt() and 0xFF
            val count = d[pos++].toInt() and 0xFF
            val sets = ArrayList<ByteArray>(count)
            repeat(count) {
                if (pos + 2 > d.size) return null
                val len = d.getBe16(pos); pos += 2
                if (pos + len > d.size) return null
                sets.add(d.copyOfRange(pos, pos + len))
                pos += len
            }
            return ScreenUDPInlineMeta(x, y, w, h, codec, sets) to pos
        }
    }
}

object ScreenUDPEnvelope {
    fun build(meta: ScreenUDPInlineMeta?, sample: ByteArray): ByteArray {
        val header = meta?.encoded() ?: return sample.copyOf()
        val out = ByteArray(header.size + sample.size)
        header.copyInto(out, 0)
        sample.copyInto(out, header.size)
        return out
    }

    fun split(flags: Int, envelope: ByteArray): Pair<ScreenUDPInlineMeta?, ByteArray>? {
        if ((flags and ScreenUDPWire.FLAG_INLINE_META) == 0) {
            return null to envelope.copyOf()
        }
        val (meta, consumed) = ScreenUDPInlineMeta.decode(envelope) ?: return null
        return meta to envelope.copyOfRange(consumed, envelope.size)
    }
}

class ScreenUDPEpochTracker {
    var format: Int = 0
        private set
    var region: Int = 0
        private set
    private var haveFormat = false
    private var haveRegion = false

    fun offerFormat(epoch: Int): Boolean {
        val e = epoch and 0xFFFF
        if (haveFormat && !ScreenUDPWire.epochNewer(e, format)) return false
        haveFormat = true
        format = e
        return true
    }

    fun offerRegion(epoch: Int): Boolean {
        val e = epoch and 0xFFFF
        if (haveRegion && !ScreenUDPWire.epochNewer(e, region)) return false
        haveRegion = true
        region = e
        return true
    }
}

data class ScreenUDPNackEntry(
    val frameSeq: Long,
    val blockIdx: Int,
    val shardIdx: Int,
)

data class ScreenUDPMediaFeedback(
    val lastDecodedFrameSeq: Long = 0L,
    val lastCompleteFrameSeq: Long = 0L,
    val receivedKbps: Long = 0L,
    val owdUs: Int = 0,
    val lossQ16: Int = 0,
    val sshRttMs: Int = 0,
    val ackSeq: Long = 0L,
    val flags: Int = 0,
    val nacks: List<ScreenUDPNackEntry> = emptyList(),
) {
    fun encoded(): ByteArray {
        val list = nacks.take(ScreenUDPWire.MAX_NACKS)
        val out = ByteArray(26 + list.size * 6)
        out.putBe32(0, lastDecodedFrameSeq)
        out.putBe32(4, lastCompleteFrameSeq)
        out.putBe32(8, receivedKbps)
        out.putBe32(12, owdUs.toLong() and 0xFFFF_FFFFL)
        out.putBe16(16, lossQ16)
        out.putBe16(18, sshRttMs)
        out.putBe32(20, ackSeq)
        out[24] = (flags and 0xFF).toByte()
        out[25] = list.size.toByte()
        var pos = 26
        for (e in list) {
            out.putBe32(pos, e.frameSeq)
            out[pos + 4] = (e.blockIdx and 0xFF).toByte()
            out[pos + 5] = (e.shardIdx and 0xFF).toByte()
            pos += 6
        }
        return out
    }

    companion object {
        const val KEYFRAME_REQUEST: Int = 0x01

        fun decode(d: ByteArray): ScreenUDPMediaFeedback? {
            if (d.size < 26) return null
            val n = d[25].toInt() and 0xFF
            if (n > ScreenUDPWire.MAX_NACKS || d.size != 26 + n * 6) return null
            val nacks = ArrayList<ScreenUDPNackEntry>(n)
            var pos = 26
            repeat(n) {
                val seq = d.getBe32(pos)
                val block = d[pos + 4].toInt() and 0xFF
                val shard = d[pos + 5].toInt() and 0xFF
                nacks.add(ScreenUDPNackEntry(seq, block, shard))
                pos += 6
            }
            return ScreenUDPMediaFeedback(
                lastDecodedFrameSeq = d.getBe32(0),
                lastCompleteFrameSeq = d.getBe32(4),
                receivedKbps = d.getBe32(8),
                owdUs = d.getBe32(12).toInt(),
                lossQ16 = d.getBe16(16),
                sshRttMs = d.getBe16(18),
                ackSeq = d.getBe32(20),
                flags = d[24].toInt() and 0xFF,
                nacks = nacks,
            )
        }
    }
}

private fun ByteArray.putBe16(offset: Int, v: Int) {
    this[offset] = ((v ushr 8) and 0xFF).toByte()
    this[offset + 1] = (v and 0xFF).toByte()
}

private fun ByteArray.putBe32(offset: Int, v: Long) {
    this[offset] = ((v ushr 24) and 0xFFL).toByte()
    this[offset + 1] = ((v ushr 16) and 0xFFL).toByte()
    this[offset + 2] = ((v ushr 8) and 0xFFL).toByte()
    this[offset + 3] = (v and 0xFFL).toByte()
}

private fun ByteArray.putBe64(offset: Int, v: ULong) {
    putBe32(offset, (v shr 32).toLong())
    putBe32(offset + 4, (v and 0xFFFF_FFFFuL).toLong())
}

private fun ByteArray.getBe16(offset: Int): Int =
    ((this[offset].toInt() and 0xFF) shl 8) or (this[offset + 1].toInt() and 0xFF)

private fun ByteArray.getBe32(offset: Int): Long =
    ((this[offset].toLong() and 0xFFL) shl 24) or
        ((this[offset + 1].toLong() and 0xFFL) shl 16) or
        ((this[offset + 2].toLong() and 0xFFL) shl 8) or
        (this[offset + 3].toLong() and 0xFFL)

private fun ByteArray.getBe64(offset: Int): ULong =
    (getBe32(offset).toULong() shl 32) or getBe32(offset + 4).toULong()

private fun ByteArrayOutputStream.writeBe16(v: Int) {
    write((v ushr 8) and 0xFF)
    write(v and 0xFF)
}
