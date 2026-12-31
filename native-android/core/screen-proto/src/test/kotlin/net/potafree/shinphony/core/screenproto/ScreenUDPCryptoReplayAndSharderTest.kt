package net.potafree.shinphony.core.screenproto

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ScreenUDPCryptoReplayAndSharderTest {
    private val secret = ByteArray(32) { 0x5A }
    private val sessionId = 0x0123_4567_89AB_CDEFuL

    private class SplitMix64(private var state: ULong) {
        fun next(): ULong {
            state += 0x9E37_79B9_7F4A_7C15uL
            var z = state
            z = (z xor (z shr 30)) * 0xBF58_476D_1CE4_E5B9uL
            z = (z xor (z shr 27)) * 0x94D0_49BB_1331_11EBuL
            return z xor (z shr 31)
        }
    }

    @Test
    fun replayWindowBoundaries() {
        val w = ScreenUDPReplayWindow()
        assertFalse(w.check(0uL))
        assertTrue(w.check(1uL))
        w.accept(1uL)
        assertFalse(w.check(1uL))
        w.accept(200uL)
        assertEquals(200uL, w.highest)
        assertTrue(w.check(73uL))
        assertFalse(w.check(72uL))
        w.accept(73uL)
        assertFalse(w.check(73uL))
        w.accept(264uL)
        assertFalse(w.check(200uL))
        assertTrue(w.check(199uL))
        w.accept(400uL)
        assertTrue(w.check(399uL))
        assertFalse(w.check(272uL))
    }

    @Test
    fun tenThousandPacketsOutOfOrderForgedReplayedAndReflected() {
        val keys = ScreenUDPSessionKeys(secret, sessionId)
        val host = ScreenUDPSecureChannel(keys, sessionId, ScreenUDPSecureChannel.Side.HOST)
        val client = ScreenUDPSecureChannel(keys, sessionId, ScreenUDPSecureChannel.Side.CLIENT)

        val total = 10_000
        val sent = ArrayList<ByteArray>(total)
        for (i in 0 until total) {
            val inner = ByteArray(40)
            inner[0] = (i and 0xFF).toByte()
            inner[1] = ((i ushr 8) and 0xFF).toByte()
            sent.add(requireNotNull(host.seal(ScreenUDPPacketType.VIDEO_SHARD, inner)))
        }

        val rng = SplitMix64(42uL)
        val order = IntArray(total) { it }
        var start = 0
        while (start < total) {
            val end = minOf(total, start + 64)
            for (i in end - 1 downTo start + 1) {
                val j = start + (rng.next() % (i - start + 1).toULong()).toInt()
                val tmp = order[i]
                order[i] = order[j]
                order[j] = tmp
            }
            start = end
        }

        var accepted = 0
        var replayAccepted = 0
        var forgedAccepted = 0
        var forgedRejected = 0
        var reflectedAccepted = 0

        for ((n, idx) in order.withIndex()) {
            val datagram = sent[idx]
            val forged = datagram.copyOf()
            val pos = 20 + (rng.next() % (forged.size - 20).toULong()).toInt()
            forged[pos] = (forged[pos].toInt() xor (1 shl (rng.next() % 8uL).toInt())).toByte()
            val highestBefore = client.highestReceived
            if (client.open(forged) == ScreenUDPSecureChannel.OpenResult.OK) forgedAccepted++ else forgedRejected++
            assertEquals(highestBefore, client.highestReceived)

            if (client.open(datagram) == ScreenUDPSecureChannel.OpenResult.OK) accepted++
            if (client.open(datagram) == ScreenUDPSecureChannel.OpenResult.OK) replayAccepted++
            if (n > 10 && client.open(sent[order[n - 10]]) == ScreenUDPSecureChannel.OpenResult.OK) replayAccepted++
            if (n % 7 == 0 && host.open(datagram) == ScreenUDPSecureChannel.OpenResult.OK) reflectedAccepted++
        }

        val badHeader = requireNotNull(host.seal(ScreenUDPPacketType.HEARTBEAT, ByteArray(16) { 1 }))
        badHeader[3] = (badHeader[3].toInt() xor 0x01).toByte()
        if (client.open(badHeader) == ScreenUDPSecureChannel.OpenResult.OK) forgedAccepted++

        val other = ScreenUDPSecureChannel(keys, sessionId + 1uL, ScreenUDPSecureChannel.Side.CLIENT)
        assertEquals(ScreenUDPSecureChannel.OpenResult.WRONG_SESSION, other.open(sent[0]))

        assertEquals(total, accepted)
        assertEquals(0, replayAccepted)
        assertEquals(0, forgedAccepted)
        assertEquals(total, forgedRejected)
        assertEquals(0, reflectedAccepted)
        assertEquals(total.toULong(), client.highestReceived)
    }

    @Test
    fun wipeZeroesKeysAndRefusesFurtherTraffic() {
        val keys = ScreenUDPSessionKeys(secret, sessionId)
        val host = ScreenUDPSecureChannel(keys, sessionId, ScreenUDPSecureChannel.Side.HOST)
        val client = ScreenUDPSecureChannel(keys, sessionId, ScreenUDPSecureChannel.Side.CLIENT)
        val datagram = requireNotNull(host.seal(ScreenUDPPacketType.HEARTBEAT, byteArrayOf(1, 2, 3)))

        client.wipe()
        assertTrue(client.isWiped)
        assertNull(client.seal(ScreenUDPPacketType.HEARTBEAT, byteArrayOf()))
        assertEquals(ScreenUDPSecureChannel.OpenResult.MALFORMED, client.open(datagram))

        keys.wipe()
        assertTrue(keys.isWiped)
        assertArrayEquals(ByteArray(32), keys.c2hCopy())
        assertArrayEquals(ByteArray(32), keys.h2cCopy())
        assertArrayEquals(ByteArray(4), keys.saltC2hCopy())
        assertArrayEquals(ByteArray(4), keys.saltH2cCopy())
        assertArrayEquals(ByteArray(32), keys.tokenCopy())
        assertFalse(keys.toString().contains("5a"))
    }

    @Test
    fun reassemblerNacksAndReferenceTrackerGate() {
        val envelope = ByteArray(4000) { (it * 13).toByte() }
        val packets = ScreenUDPSharder.packetize(
            frame = ScreenUDPFrameInfo(frameSeq = 10L, flags = ScreenUDPWire.FLAG_KEYFRAME),
            envelope = envelope,
            fec = ScreenUDPFecParams(maxK = 4, m = 1),
        )
        val reassembler = ScreenUDPReassembler()
        // Deliver shard 0 and 1 only (drop 2, 3, and parity 4)
        assertTrue(reassembler.onShard(packets[0].inner, nowUs = 0L))
        assertTrue(reassembler.onShard(packets[1].inner, nowUs = 1_000L))
        assertTrue(reassembler.inProgress(10L))

        // Before 12ms stall, no NACKs
        assertTrue(reassembler.collectNacks(nowUs = 10_000L, rttMs = 20).isEmpty())
        // RTT > 120ms suppresses NACKs
        assertTrue(reassembler.collectNacks(nowUs = 20_000L, rttMs = 150).isEmpty())
        // At 20ms with RTT=20ms, requests 2 missing shards to reach k=4
        val nacks = reassembler.collectNacks(nowUs = 20_000L, rttMs = 20)
        assertEquals(2, nacks.size)
        assertTrue(reassembler.stillMissing(nacks.first()))

        // Expire old incomplete frame
        val expired = reassembler.expire(nowUs = 500_000L, deadlineUs = 200_000L)
        assertEquals(listOf(10L), expired)
        assertFalse(reassembler.inProgress(10L))

        // Decoder reference tracker
        val tracker = ScreenUDPDecoderReferenceTracker(reorderDeadlineUs = 250_000L)
        tracker.seed(lastDecoded = 9L)
        val p11 = ScreenUDPCompletedFrame(frameSeq = 11L, flags = 0, envelope = byteArrayOf(1))
        tracker.push(p11, nowUs = 100_000L)
        assertTrue(tracker.drain(nowUs = 150_000L).isEmpty())
        tracker.markLost(10L)
        assertTrue(tracker.drain(nowUs = 160_000L).isEmpty())
        assertTrue(tracker.waitingForKeyframe)
        assertTrue(tracker.keyframeRequestDue(nowUs = 160_000L, rttMs = 20))
        assertFalse(tracker.keyframeRequestDue(nowUs = 300_000L, rttMs = 20))
        assertTrue(tracker.keyframeRequestDue(nowUs = 410_000L, rttMs = 20))

        val kf12 = ScreenUDPCompletedFrame(frameSeq = 12L, flags = ScreenUDPWire.FLAG_KEYFRAME, envelope = byteArrayOf(2))
        tracker.push(kf12, nowUs = 420_000L)
        val drained = tracker.drain(nowUs = 420_000L)
        assertEquals(listOf(12L), drained.map { it.frameSeq })
        assertFalse(tracker.waitingForKeyframe)
    }

    @Test
    fun epochTrackerHandlesWraparoundIdempotently() {
        val tracker = ScreenUDPEpochTracker()
        assertTrue(tracker.offerFormat(0xFFFE))
        assertFalse(tracker.offerFormat(0xFFFE))
        assertTrue(tracker.offerFormat(0x0001))
        assertFalse(tracker.offerFormat(0xFFFE))
        assertNotNull(tracker.format)
    }

    @Test
    fun shardHeaderAndReassemblerRejectMalformedOomLengthsAndCapFramesMap() {
        // 1. Forged 1 GiB frameTotalLen must be rejected in header decode (OOM DoS guard).
        val oomHeader = ScreenUDPVideoShardHeader(
            frameSeq = 1L,
            frameTotalLen = 1_073_741_824L,
            totalBlocks = 1,
            blockIdx = 0,
            shardIdx = 0,
            blockK = 1,
            blockM = 0,
        ).encoded()
        assertNull(ScreenUDPVideoShardHeader.decode(oomHeader))

        // 2. Forged frameTotalLen exceeding totalBlocks * blockK * SHARD_STRIDE must be rejected.
        val overPlanHeader = ScreenUDPVideoShardHeader(
            frameSeq = 2L,
            frameTotalLen = 50_000L,
            totalBlocks = 1,
            blockIdx = 0,
            shardIdx = 0,
            blockK = 1,
            blockM = 0,
        ).encoded()
        assertNull(ScreenUDPVideoShardHeader.decode(overPlanHeader))

        // 3. Mismatched blockK on first shard must be rejected without leaking an entry into frames.
        val reassembler = ScreenUDPReassembler(maxSpan = 4)
        val badBlockK = ScreenUDPVideoShardHeader(
            frameSeq = 3L,
            frameTotalLen = 3_000L, // requires 3 data shards, so 1 block needs k=3, not k=1
            totalBlocks = 1,
            blockIdx = 0,
            shardIdx = 0,
            blockK = 1,
            blockM = 0,
        ).encoded() + ByteArray(ScreenUDPWire.SHARD_STRIDE)
        assertFalse(reassembler.onShard(badBlockK, nowUs = 1_000L))
        assertFalse(reassembler.inProgress(3L))
        assertEquals(0, reassembler.inProgressCount)

        // 4. Advancing newestFrame evicts old incomplete frames so inProgressCount <= maxSpan.
        for (seq in 10L..25L) {
            val pkt = ScreenUDPSharder.packetize(
                frame = ScreenUDPFrameInfo(frameSeq = seq),
                envelope = ByteArray(ScreenUDPWire.SHARD_STRIDE * 2) { 1 },
                fec = ScreenUDPFecParams(maxK = 4, m = 0),
            ).first()
            assertTrue(reassembler.onShard(pkt.inner, nowUs = seq * 1_000L))
            assertTrue(
                reassembler.inProgressCount <= 4,
                "Expected inProgressCount <= 4, got ${reassembler.inProgressCount}",
            )
        }
    }
}
