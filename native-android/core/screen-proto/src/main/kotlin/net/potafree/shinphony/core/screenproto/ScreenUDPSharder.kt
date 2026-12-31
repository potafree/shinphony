package net.potafree.shinphony.core.screenproto

/**
 * Frame sharding, FEC reassembly, NACK selection, and decoder reference chain guard.
 * Byte-for-byte parity with `ScreenUDPSharder.swift` and `udp_media_v1.json`.
 */
data class ScreenUDPFecParams(
    val maxK: Int = 16,
    val m: Int = 1,
)

data class ScreenUDPFrameInfo(
    val frameSeq: Long,
    val captureDelta100us: Int = 0,
    val formatEpoch: Int = 0,
    val regionEpoch: Int = 0,
    val flags: Int = 0,
)

class ScreenUDPShardPacket(
    val type: ScreenUDPPacketType,
    val header: ScreenUDPVideoShardHeader,
    inner: ByteArray,
) {
    val inner: ByteArray = inner.copyOf()

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ScreenUDPShardPacket) return false
        return type == other.type && header == other.header && inner.contentEquals(other.inner)
    }

    override fun hashCode(): Int {
        var result = type.hashCode()
        result = 31 * result + header.hashCode()
        result = 31 * result + inner.contentHashCode()
        return result
    }
}

object ScreenUDPSharder {
    fun fecTier(loss: Double): Int = when {
        loss < 0.003 -> 0
        loss <= 0.025 -> 1
        else -> 2
    }

    fun scheduleFec(loss: Double, keyframe: Boolean): ScreenUDPFecParams = when (fecTier(loss)) {
        0 -> if (keyframe) ScreenUDPFecParams(16, 2) else ScreenUDPFecParams(16, 1)
        1 -> if (keyframe) ScreenUDPFecParams(12, 4) else ScreenUDPFecParams(15, 3)
        else -> if (keyframe) ScreenUDPFecParams(8, 4) else ScreenUDPFecParams(10, 4)
    }

    internal fun blockStart(n: Int, blocks: Int, b: Int): Int = b * (n / blocks) + minOf(b, n % blocks)
    internal fun blockSize(n: Int, blocks: Int, b: Int): Int = n / blocks + if (b < n % blocks) 1 else 0
    internal fun dataShards(len: Int): Int = (len + ScreenUDPWire.SHARD_STRIDE - 1) / ScreenUDPWire.SHARD_STRIDE

    fun planBlocks(dataShards: Int, maxK: Int): List<Int> {
        if (dataShards <= 0) return emptyList()
        var k = maxK.coerceIn(1, ScreenUDPFEC.MAX_DATA_SHARDS)
        if ((dataShards + k - 1) / k > 255) {
            k = (dataShards + 254) / 255
        }
        if (k > ScreenUDPFEC.MAX_DATA_SHARDS) return emptyList()
        val blocks = (dataShards + k - 1) / k
        return List(blocks) { b -> blockSize(dataShards, blocks, b) }
    }

    fun packetize(
        frame: ScreenUDPFrameInfo,
        envelope: ByteArray,
        fec: ScreenUDPFecParams,
    ): List<ScreenUDPShardPacket> {
        if (envelope.isEmpty()) return emptyList()
        val n = dataShards(envelope.size)
        val plan = planBlocks(n, fec.maxK)
        if (plan.isEmpty()) return emptyList()
        val blocks = plan.size
        val m = fec.m.coerceIn(0, ScreenUDPFEC.MAX_PARITY_SHARDS)
        val stride = ScreenUDPWire.SHARD_STRIDE
        val out = ArrayList<ScreenUDPShardPacket>(n + blocks * m)

        for (b in 0 until blocks) {
            val k = plan[b]
            val start = blockStart(n, blocks, b)
            val data = ArrayList<ByteArray>(k)
            var shardLen = 0
            for (i in 0 until k) {
                val off = (start + i) * stride
                val endOff = minOf(envelope.size, off + stride)
                val chunk = envelope.copyOfRange(off, endOff)
                shardLen = maxOf(shardLen, chunk.size)
                val header = ScreenUDPVideoShardHeader(
                    frameSeq = frame.frameSeq,
                    frameTotalLen = envelope.size.toLong(),
                    sendMicros = 0L,
                    captureDelta100us = frame.captureDelta100us,
                    formatEpoch = frame.formatEpoch,
                    regionEpoch = frame.regionEpoch,
                    flags = frame.flags,
                    totalBlocks = blocks,
                    blockIdx = b,
                    shardIdx = i,
                    blockK = k,
                    blockM = m,
                )
                val inner = header.encoded() + chunk
                out.add(ScreenUDPShardPacket(ScreenUDPPacketType.VIDEO_SHARD, header, inner))
                data.add(chunk)
            }
            if (m > 0) {
                val parity = ScreenUDPFEC.encode(k, m, data, shardLen) ?: continue
                for (j in 0 until m) {
                    val header = ScreenUDPVideoShardHeader(
                        frameSeq = frame.frameSeq,
                        frameTotalLen = envelope.size.toLong(),
                        sendMicros = 0L,
                        captureDelta100us = frame.captureDelta100us,
                        formatEpoch = frame.formatEpoch,
                        regionEpoch = frame.regionEpoch,
                        flags = frame.flags,
                        totalBlocks = blocks,
                        blockIdx = b,
                        shardIdx = k + j,
                        blockK = k,
                        blockM = m,
                    )
                    out.add(ScreenUDPShardPacket(ScreenUDPPacketType.FEC_SHARD, header, header.encoded() + parity[j]))
                }
            }
        }
        return out
    }
}

class ScreenUDPCompletedFrame(
    val frameSeq: Long,
    val flags: Int,
    val formatEpoch: Int = 0,
    val regionEpoch: Int = 0,
    envelope: ByteArray = ByteArray(0),
    val lastSendMicros: Long = 0L,
    val lastArrivalUs: Long = 0L,
    val completedUs: Long = 0L,
    val usedParity: Boolean = false,
) {
    val envelope: ByteArray = envelope.copyOf()
    val isKeyframe: Boolean get() = (flags and ScreenUDPWire.FLAG_KEYFRAME) != 0

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ScreenUDPCompletedFrame) return false
        return frameSeq == other.frameSeq &&
            flags == other.flags &&
            formatEpoch == other.formatEpoch &&
            regionEpoch == other.regionEpoch &&
            envelope.contentEquals(other.envelope) &&
            lastSendMicros == other.lastSendMicros &&
            lastArrivalUs == other.lastArrivalUs &&
            completedUs == other.completedUs &&
            usedParity == other.usedParity
    }

    override fun hashCode(): Int {
        var result = frameSeq.hashCode()
        result = 31 * result + flags
        result = 31 * result + formatEpoch
        result = 31 * result + regionEpoch
        result = 31 * result + envelope.contentHashCode()
        result = 31 * result + lastSendMicros.hashCode()
        result = 31 * result + lastArrivalUs.hashCode()
        result = 31 * result + completedUs.hashCode()
        result = 31 * result + usedParity.hashCode()
        return result
    }
}

private fun serialAfter32(a: Long, b: Long): Boolean = ((a - b).toInt()) > 0
private fun serialDiff32(a: Long, b: Long): Int = (a - b).toInt()
private fun u32Add(a: Long, b: Long): Long = (a + b) and 0xFFFF_FFFFL

/**
 * Pure state machine reassembling UDP shards into frames with FEC recovery and NACK collection.
 * All time-dependent operations take explicit `nowUs: Long` (zero timers/loops).
 */
class ScreenUDPReassembler(
    private val maxSpan: Int = 256,
) {
    private class Block(
        val k: Int,
        val shardLen: Int,
    ) {
        var m: Int = -1
        val shards: Array<ByteArray?> = arrayOfNulls(k + ScreenUDPFEC.MAX_PARITY_SHARDS)
        val nackCount: IntArray = IntArray(k)
        val lastNackUs: LongArray = LongArray(k)
        var rounds: Int = 0
        var extraAsked: Boolean = false
        var received: Int = 0
        var done: Boolean = false
        var lastArrivalUs: Long = 0L
    }

    private class Frame(
        val first: ScreenUDPVideoShardHeader,
        val blocks: List<Block>,
        val firstArrivalUs: Long,
        var lastArrivalUs: Long,
    ) {
        var blocksDone: Int = 0
        var lastSendMicros: Long = 0L
        var usedParity: Boolean = false
    }

    private val frames = HashMap<Long, Frame>()
    private val finished = HashMap<Long, Boolean>()
    private val completed = ArrayList<ScreenUDPCompletedFrame>()

    var newestFrame: Long = 0L
        private set
    private var newestPosFrame: Long = 0L
    private var newestPosBlock: Int = -1
    var fecRecoveredBlocks: Long = 0L
        private set

    val inProgressCount: Int
        get() = frames.size

    fun onShard(inner: ByteArray, nowUs: Long): Boolean {
        val h = ScreenUDPVideoShardHeader.decode(inner) ?: return false
        val seq = h.frameSeq
        if (newestFrame != 0L && serialDiff32(newestFrame, seq) > maxSpan) return false
        if (finished.containsKey(seq)) return true
        if (h.frameTotalLen <= 0L || h.frameTotalLen > ScreenUDPWire.MAX_FRAME_PAYLOAD_BYTES) return false
        val total = h.frameTotalLen.toInt()
        val n = ScreenUDPSharder.dataShards(total)
        val stride = ScreenUDPWire.SHARD_STRIDE
        if (n < h.totalBlocks || n.toLong() > h.totalBlocks.toLong() * ScreenUDPFEC.MAX_DATA_SHARDS.toLong()) {
            return false
        }
        val expectedK = ScreenUDPSharder.blockSize(n, h.totalBlocks, h.blockIdx)
        if (h.blockK != expectedK) return false

        var f = frames[seq]
        if (f == null) {
            val blockCount = h.totalBlocks
            val blocks = List(blockCount) { b ->
                val k = ScreenUDPSharder.blockSize(n, blockCount, b)
                val start = ScreenUDPSharder.blockStart(n, blockCount, b)
                var sLen = 0
                for (i in 0 until k) {
                    sLen = maxOf(sLen, minOf(stride, total - (start + i) * stride))
                }
                Block(k = k, shardLen = sLen)
            }
            if (newestFrame == 0L || serialAfter32(seq, newestFrame)) {
                newestFrame = seq
                evictExpiredFrames()
            }
            while (frames.size >= maxSpan) {
                val oldest = frames.keys.minWithOrNull { a, b -> serialDiff32(a, b) } ?: break
                frames.remove(oldest)
            }
            f = Frame(first = h, blocks = blocks, firstArrivalUs = nowUs, lastArrivalUs = nowUs)
            frames[seq] = f
        }

        if (h.frameTotalLen != f.first.frameTotalLen ||
            h.totalBlocks != f.first.totalBlocks ||
            h.flags != f.first.flags ||
            h.formatEpoch != f.first.formatEpoch ||
            h.regionEpoch != f.first.regionEpoch
        ) {
            return false
        }
        val bi = h.blockIdx
        val blk = f.blocks[bi]
        if (h.blockK != blk.k) return false
        if (blk.m < 0) blk.m = h.blockM
        if (h.blockM != blk.m) return false
        if (blk.done) return true

        val payloadLen = inner.size - ScreenUDPWire.SHARD_HEADER_SIZE
        val si = h.shardIdx
        if (si >= blk.k) {
            if (payloadLen != blk.shardLen) return false
        } else {
            val start = ScreenUDPSharder.blockStart(n, h.totalBlocks, bi)
            if (payloadLen != minOf(stride, total - (start + si) * stride)) return false
        }
        if (blk.shards[si] != null) return true

        val slot = ByteArray(blk.shardLen)
        inner.copyInto(slot, destinationOffset = 0, startIndex = ScreenUDPWire.SHARD_HEADER_SIZE, endIndex = inner.size)
        blk.shards[si] = slot
        blk.received += 1
        blk.lastArrivalUs = nowUs
        f.lastArrivalUs = nowUs
        f.lastSendMicros = h.sendMicros

        if (serialAfter32(seq, newestPosFrame) || (seq == newestPosFrame && bi > newestPosBlock) || newestPosBlock < 0) {
            newestPosFrame = seq
            newestPosBlock = bi
        }

        if (blk.received >= blk.k) {
            val missingData = (0 until blk.k).any { blk.shards[it] == null }
            if (missingData) {
                val count = blk.k + blk.m
                val present = BooleanArray(count) { blk.shards[it] != null }
                val buffers = MutableList(count) { blk.shards[it] ?: ByteArray(blk.shardLen) }
                if (!ScreenUDPFEC.decode(blk.k, blk.m, buffers, present, blk.shardLen)) return false
                for (i in 0 until blk.k) blk.shards[i] = buffers[i]
                f.usedParity = true
                fecRecoveredBlocks += 1
            }
            blk.done = true
            f.blocksDone += 1
            if (f.blocksDone == f.blocks.size) {
                finish(seq, f, nowUs)
                frames.remove(seq)
            }
        }
        return true
    }

    private fun finish(seq: Long, f: Frame, nowUs: Long) {
        val total = f.first.frameTotalLen.toInt()
        val n = ScreenUDPSharder.dataShards(total)
        val stride = ScreenUDPWire.SHARD_STRIDE
        val envelope = ByteArray(total)
        var outPos = 0
        for ((b, blk) in f.blocks.withIndex()) {
            val start = ScreenUDPSharder.blockStart(n, f.blocks.size, b)
            for (i in 0 until blk.k) {
                val want = minOf(stride, total - (start + i) * stride)
                val shard = blk.shards[i] ?: ByteArray(want)
                shard.copyInto(envelope, destinationOffset = outPos, startIndex = 0, endIndex = want)
                outPos += want
            }
        }
        completed.add(
            ScreenUDPCompletedFrame(
                frameSeq = seq,
                flags = f.first.flags,
                formatEpoch = f.first.formatEpoch,
                regionEpoch = f.first.regionEpoch,
                envelope = envelope,
                lastSendMicros = f.lastSendMicros,
                lastArrivalUs = f.lastArrivalUs,
                completedUs = nowUs,
                usedParity = f.usedParity,
            ),
        )
        finished[seq] = true
        val it = finished.entries.iterator()
        while (it.hasNext()) {
            val key = it.next().key
            if (serialDiff32(newestFrame, key) > maxSpan) it.remove()
        }
    }

    fun takeCompleted(): List<ScreenUDPCompletedFrame> {
        if (completed.isEmpty()) return emptyList()
        val out = completed.toList()
        completed.clear()
        return out
    }

    fun collectNacks(nowUs: Long, rttMs: Int, max: Int = ScreenUDPWire.MAX_NACKS): List<ScreenUDPNackEntry> {
        val out = ArrayList<ScreenUDPNackEntry>()
        if (rttMs > 120) return out
        val retryUs = 1_500L * rttMs + 20_000L
        val sortedSeqs = frames.keys.sortedWith { a, b -> serialDiff32(a, b) }
        for (seq in sortedSeqs) {
            val f = frames[seq] ?: continue
            for (b in f.blocks.indices) {
                if (out.size >= max) break
                val blk = f.blocks[b]
                if (blk.done) continue
                val passed = serialAfter32(newestPosFrame, seq) || (newestPosFrame == seq && newestPosBlock > b)
                val last = if (blk.received > 0) blk.lastArrivalUs else f.lastArrivalUs
                if (!passed && nowUs - last < 12_000L) continue
                var outstanding = 0
                for (i in 0 until blk.k) {
                    if (blk.shards[i] == null && blk.nackCount[i] > 0 && nowUs - blk.lastNackUs[i] < retryUs) {
                        outstanding++
                    }
                }
                var need = blk.k - blk.received - outstanding
                if (need > 0 && blk.rounds > 0 && !blk.extraAsked) {
                    need += 1
                    blk.extraAsked = true
                }
                if (need > 0) blk.rounds += 1
                var i = 0
                while (i < blk.k && need > 0 && out.size < max) {
                    val shardIndex = i++
                    if (blk.shards[shardIndex] != null || blk.nackCount[shardIndex] >= MAX_NACKS_PER_SHARD) continue
                    if (blk.nackCount[shardIndex] > 0 && nowUs - blk.lastNackUs[shardIndex] < retryUs) continue
                    blk.nackCount[shardIndex] += 1
                    blk.lastNackUs[shardIndex] = nowUs
                    out.add(ScreenUDPNackEntry(seq, b, shardIndex))
                    need -= 1
                }
            }
            if (out.size >= max) break
        }
        return out
    }

    fun stillMissing(e: ScreenUDPNackEntry): Boolean {
        val f = frames[e.frameSeq] ?: return false
        if (e.blockIdx !in f.blocks.indices) return false
        val blk = f.blocks[e.blockIdx]
        return !blk.done && e.shardIdx in 0 until blk.k && blk.shards[e.shardIdx] == null
    }

    fun expire(nowUs: Long, deadlineUs: Long): List<Long> {
        val expired = frames.entries
            .filter { (_, f) -> nowUs - f.lastArrivalUs >= deadlineUs }
            .map { it.key }
            .sortedWith { a, b -> serialDiff32(a, b) }
        for (seq in expired) {
            frames.remove(seq)
            finished[seq] = false
        }
        return expired
    }

    fun inProgress(frameSeq: Long): Boolean = frames.containsKey(frameSeq)

    private fun evictExpiredFrames() {
        val it = frames.entries.iterator()
        while (it.hasNext()) {
            val key = it.next().key
            if (serialDiff32(newestFrame, key) > maxSpan) {
                it.remove()
            }
        }
        val finIt = finished.entries.iterator()
        while (finIt.hasNext()) {
            val key = finIt.next().key
            if (serialDiff32(newestFrame, key) > maxSpan) {
                finIt.remove()
            }
        }
    }

    companion object {
        private const val MAX_NACKS_PER_SHARD = 2
    }
}

class ScreenUDPDecoderReferenceTracker(
    reorderDeadlineUs: Long = 250_000L,
) {
    private var deadlineUs: Long = reorderDeadlineUs
    private class Pending(val frame: ScreenUDPCompletedFrame, val sinceUs: Long)

    private val pending = HashMap<Long, Pending>()
    private val lost = HashSet<Long>()

    var lastDecoded: Long = 0L
        private set
    private var started: Boolean = false
    var waitingForKeyframe: Boolean = true
        private set
    private var lastRequestUs: Long = Long.MIN_VALUE / 2
    var decoded: Long = 0L
        private set
    var discarded: Long = 0L
        private set
    var keyframeRequests: Long = 0L
        private set

    fun setReorderDeadline(us: Long) {
        deadlineUs = us
    }

    fun seed(lastDecoded: Long) {
        this.lastDecoded = lastDecoded
        started = true
        waitingForKeyframe = false
        val it = pending.keys.iterator()
        while (it.hasNext()) {
            if (!serialAfter32(it.next(), lastDecoded)) {
                it.remove()
                discarded += 1
            }
        }
        lost.retainAll { serialAfter32(it, lastDecoded) }
    }

    fun push(frame: ScreenUDPCompletedFrame, nowUs: Long) {
        val seq = frame.frameSeq
        if (started && !serialAfter32(seq, lastDecoded)) {
            discarded += 1
            return
        }
        if (pending.containsKey(seq)) return
        pending[seq] = Pending(frame, nowUs)
    }

    fun markLost(frameSeq: Long) {
        if (!started || serialAfter32(frameSeq, lastDecoded)) {
            lost.add(frameSeq)
        }
    }

    fun drain(nowUs: Long, inProgress: ((Long) -> Boolean)? = null): List<ScreenUDPCompletedFrame> {
        val out = ArrayList<ScreenUDPCompletedFrame>()
        fun ordered(): List<Long> = pending.keys.sortedWith { a, b -> serialDiff32(a, b) }
        fun take(seq: Long) {
            for (key in ordered()) {
                if (serialAfter32(seq, key)) {
                    pending.remove(key)
                    discarded += 1
                }
            }
            val p = pending.remove(seq) ?: return
            lastDecoded = seq
            started = true
            waitingForKeyframe = false
            decoded += 1
            out.add(p.frame)
            lost.retainAll { serialAfter32(it, lastDecoded) }
        }
        fun firstKeyframe(): Long? = ordered().firstOrNull { pending[it]?.frame?.isKeyframe == true }

        while (true) {
            if (waitingForKeyframe) {
                val key = firstKeyframe()
                if (key != null) {
                    take(key)
                    continue
                }
                val keys = ordered()
                if (keys.size > MAX_PENDING) {
                    for (drop in keys.take(keys.size - MAX_PENDING)) {
                        pending.remove(drop)
                        discarded += 1
                    }
                }
                break
            }
            val next = u32Add(lastDecoded, 1L)
            if (pending.containsKey(next)) {
                take(next)
                continue
            }
            val key = firstKeyframe()
            if (key != null) {
                take(key)
                continue
            }
            val oldestSince = ordered().firstOrNull()?.let { pending[it]?.sinceUs }
            val stale = oldestSince != null && (nowUs - oldestSince >= deadlineUs) && !(inProgress?.invoke(next) ?: false)
            if (next in lost || stale) {
                waitingForKeyframe = true
                continue
            }
            break
        }
        return out
    }

    fun keyframeRequestDue(nowUs: Long, rttMs: Int): Boolean {
        if (!waitingForKeyframe) return false
        if (!started && discarded == 0L && lost.isEmpty()) return false
        val interval = maxOf(250_000L, 2_000L * rttMs)
        if (nowUs - lastRequestUs < interval) return false
        lastRequestUs = nowUs
        keyframeRequests += 1
        return true
    }

    companion object {
        private const val MAX_PENDING = 256
    }
}
