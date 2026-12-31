package net.potafree.shinphony.native.screencodec

import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenPoint
import net.potafree.shinphony.core.screenproto.ScreenSize
import net.potafree.shinphony.core.screenproto.ScreenViewport
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenCodecContractTest {
    @Test
    fun aspectFitViewportProjectsNormalizedFrameAndLetterboxUv() {
        // 1920x1080 (16:9) frame inside a 1080x1080 (1:1) view:
        // fitScale = 1080 / 1920 = 0.5625 -> frameRect = (0, 236.25, 1080, 607.5).
        val viewport = ScreenViewport(
            viewSize = ScreenSize(1080f, 1080f),
            frameSize = ScreenSize(1920f, 1080f),
        )
        val rectNorm = ScreenGlViewportMath.computeFrameRectNorm(viewport)
        assertEquals(0f, rectNorm.x, 1e-4f)
        assertEquals(236.25f / 1080f, rectNorm.y, 1e-4f)
        assertEquals(1f, rectNorm.width, 1e-4f)
        assertEquals(607.5f / 1080f, rectNorm.height, 1e-4f)

        // Center of view maps to center of video frame (0.5, 0.5).
        val (centerU, centerV) = ScreenGlViewportMath.mapViewNormToFrameUv(0.5f, 0.5f, rectNorm)
        assertEquals(0.5f, centerU, 1e-4f)
        assertEquals(0.5f, centerV, 1e-4f)

        // Top letterbox pixel maps outside [0, 1].
        val (_, topLetterboxV) = ScreenGlViewportMath.mapViewNormToFrameUv(0.5f, 0.05f, rectNorm)
        assertTrue("Expected top letterbox V < 0, got $topLetterboxV", topLetterboxV < 0f)
    }

    @Test
    fun zoomedAndPannedViewportProjectsCorrectFrameAndCursorRects() {
        val viewport = ScreenViewport(
            viewSize = ScreenSize(1000f, 500f),
            frameSize = ScreenSize(1000f, 500f),
        )
        viewport.zoomTo(
            newZoom = 2f,
            anchor = ScreenPoint(500f, 250f),
            atViewPoint = ScreenPoint(500f, 250f),
        )
        val frameNorm = ScreenGlViewportMath.computeFrameRectNorm(viewport)
        assertEquals(-0.5f, frameNorm.x, 1e-4f)
        assertEquals(-0.5f, frameNorm.y, 1e-4f)
        assertEquals(2f, frameNorm.width, 1e-4f)
        assertEquals(2f, frameNorm.height, 1e-4f)

        // Cursor at normalized center (0.5, 0.5) with 20x20 sprite and hotspot (4, 6):
        // tip in view = (500, 250); scale = 2.0 -> cursor rect = (500 - 8, 250 - 12, 40, 40).
        val cursorNorm = ScreenGlViewportMath.computeCursorRectNorm(
            viewport = viewport,
            normX = 0.5f,
            normY = 0.5f,
            cursorWidthPx = 20,
            cursorHeightPx = 20,
            hotspotX = 4,
            hotspotY = 6,
        )
        assertEquals(492f / 1000f, cursorNorm.x, 1e-4f)
        assertEquals(238f / 500f, cursorNorm.y, 1e-4f)
        assertEquals(40f / 1000f, cursorNorm.width, 1e-4f)
        assertEquals(40f / 500f, cursorNorm.height, 1e-4f)
    }

    @Test
    fun invalidOrZeroViewportFallsBackToFullFrameNormalizedRect() {
        val zeroViewport = ScreenViewport(ScreenSize.ZERO, ScreenSize.ZERO)
        val rect = ScreenGlViewportMath.computeFrameRectNorm(zeroViewport)
        assertEquals(0f, rect.x, 1e-4f)
        assertEquals(0f, rect.y, 1e-4f)
        assertEquals(1f, rect.width, 1e-4f)
        assertEquals(1f, rect.height, 1e-4f)
    }

    @Test
    fun annexBFramingPreservesStartCodesAndWrapsParameterSets() {
        val sps = byteArrayOf(0x67, 0x42, 0x00, 0x1E)
        val pps = byteArrayOf(0x68, 0xCE.toByte(), 0x3C, 0x80.toByte())
        val annexB = ScreenAnnexB.parameterSetsToAnnexB(listOf(sps, pps))
        assertArrayEquals(
            byteArrayOf(
                0, 0, 0, 1, 0x67, 0x42, 0x00, 0x1E,
                0, 0, 0, 1, 0x68, 0xCE.toByte(), 0x3C, 0x80.toByte(),
            ),
            annexB,
        )

        // Already Annex-B must remain untouched.
        assertArrayEquals(annexB, ScreenAnnexB.ensureAnnexB(annexB))

        // Raw single NAL gets a 4-byte Annex-B start code prepended.
        val rawIdr = byteArrayOf(0x65, 0x88.toByte(), 0x01, 0x02)
        assertArrayEquals(
            byteArrayOf(0, 0, 0, 1, 0x65, 0x88.toByte(), 0x01, 0x02),
            ScreenAnnexB.ensureAnnexB(rawIdr),
        )

        // MIME types match Android MediaCodec standards.
        assertEquals("video/avc", ScreenAnnexB.mimeTypeFor(ScreenHostCodec.H264))
        assertEquals("video/hevc", ScreenAnnexB.mimeTypeFor(ScreenHostCodec.HEVC))
    }

    @Test
    fun accessUnitQueueEnforcesBoundsPreservesConfigAndPrioritizesKeyframes() {
        val queue = ScreenVideoAuQueue(maxCapacity = 3)
        val cfg = ScreenVideoAccessUnit(
            codec = ScreenHostCodec.H264,
            width = 640,
            height = 368,
            data = byteArrayOf(0, 0, 0, 1, 0x67),
            ptsUs = 0L,
            isKeyFrame = false,
            isConfig = true,
        )
        queue.enqueue(cfg)
        assertNotNull(queue.lastConfigFor(ScreenHostCodec.H264))

        // Enqueue 4 delta frames into a capacity-3 queue (1 config + 2 deltas fit; oldest deltas drop).
        for (i in 1..4) {
            queue.enqueue(
                ScreenVideoAccessUnit(
                    codec = ScreenHostCodec.H264,
                    width = 640,
                    height = 368,
                    data = byteArrayOf(0, 0, 0, 1, 0x41, i.toByte()),
                    ptsUs = i * 16_666L,
                    isKeyFrame = false,
                    isConfig = false,
                ),
            )
        }
        assertTrue("Expected queue size <= 3, got ${queue.size}", queue.size <= 3)
        assertTrue("Expected dropped frames > 0", queue.droppedCount > 0L)

        // Config frame must still be at the head of the queue.
        val first = queue.poll()
        assertNotNull(first)
        assertTrue(first!!.isConfig)

        // Keyframe clears stale queued delta frames for minimum glass-to-glass latency.
        val keyframe = ScreenVideoAccessUnit(
            codec = ScreenHostCodec.H264,
            width = 640,
            height = 368,
            data = byteArrayOf(0, 0, 0, 1, 0x65),
            ptsUs = 100_000L,
            isKeyFrame = true,
            isConfig = false,
        )
        queue.enqueue(keyframe)
        val next = queue.poll()
        assertNotNull(next)
        assertTrue(next!!.isKeyFrame)
        assertEquals(100_000L, next.ptsUs)
        assertNull(queue.poll())

        // Overflowing delta frames must never evict a queued IDR keyframe.
        queue.enqueue(keyframe)
        for (i in 1..6) {
            queue.enqueue(
                ScreenVideoAccessUnit(
                    codec = ScreenHostCodec.H264,
                    width = 640,
                    height = 368,
                    data = byteArrayOf(0, 0, 0, 1, 0x41, i.toByte()),
                    ptsUs = 100_000L + i * 16_666L,
                    isKeyFrame = false,
                    isConfig = false,
                ),
            )
        }
        assertEquals(3, queue.size)
        val preservedIdr = queue.poll()
        assertNotNull(preservedIdr)
        assertTrue("Queued IDR keyframe must never be evicted by trailing delta frames", preservedIdr!!.isKeyFrame)
    }

    @Test
    fun udpSocketContractValidatesParametersBeforeJni() {
        assertTrue(ScreenUdpSocketContract.isValidPort(1))
        assertTrue(ScreenUdpSocketContract.isValidPort(65535))
        assertFalse(ScreenUdpSocketContract.isValidPort(0))
        assertFalse(ScreenUdpSocketContract.isValidPort(65536))

        assertTrue(ScreenUdpSocketContract.isValidBindPort(0))
        assertTrue(ScreenUdpSocketContract.isValidBindPort(45678))
        assertFalse(ScreenUdpSocketContract.isValidBindPort(-1))
        assertFalse(ScreenUdpSocketContract.isValidBindPort(70000))

        assertThrows(IllegalArgumentException::class.java) {
            ScreenUdpSocketContract.validateSendArgs(
                host = "",
                port = 5000,
                dataLength = 10,
                offset = 0,
                length = 10,
            )
        }
        assertThrows(IllegalArgumentException::class.java) {
            ScreenUdpSocketContract.validateSendArgs(
                host = "127.0.0.1",
                port = 0,
                dataLength = 10,
                offset = 0,
                length = 10,
            )
        }
        assertThrows(IllegalArgumentException::class.java) {
            ScreenUdpSocketContract.validateSendArgs(
                host = "127.0.0.1",
                port = 5000,
                dataLength = 10,
                offset = 8,
                length = 5,
            )
        }
        assertThrows(IllegalArgumentException::class.java) {
            ScreenUdpSocketContract.validateRecvMaxBytes(0)
        }
        assertEquals(
            65535,
            ScreenUdpSocketContract.validateRecvMaxBytes(65535),
        )
    }

    @Test
    fun decodeGateDropsPreKeyframeDeltasUntilIdrAndResetsAfterPause() {
        val gate = ScreenVideoDecodeGate()
        assertTrue(gate.awaitingKeyframe)

        val csd = ScreenVideoAccessUnit(ScreenHostCodec.H264, 640, 368, byteArrayOf(0, 0, 0, 1, 0x67), 0L, false, true)
        val delta1 = ScreenVideoAccessUnit(ScreenHostCodec.H264, 640, 368, byteArrayOf(0, 0, 0, 1, 0x41), 16_000L, false, false)
        val idr = ScreenVideoAccessUnit(ScreenHostCodec.H264, 640, 368, byteArrayOf(0, 0, 0, 1, 0x65), 32_000L, true, false)
        val delta2 = ScreenVideoAccessUnit(ScreenHostCodec.H264, 640, 368, byteArrayOf(0, 0, 0, 1, 0x41), 48_000L, false, false)

        // Codec config always passes while still awaiting keyframe.
        assertTrue(gate.shouldQueueToCodec(csd))
        assertTrue(gate.awaitingKeyframe)

        // Delta before IDR must be dropped to avoid green corruption / CodecException.
        assertFalse(gate.shouldQueueToCodec(delta1))
        assertTrue(gate.awaitingKeyframe)

        // IDR clears awaitingKeyframe and allows subsequent deltas.
        assertTrue(gate.shouldQueueToCodec(idr))
        assertFalse(gate.awaitingKeyframe)
        assertTrue(gate.shouldQueueToCodec(delta2))

        // Reset (pause/reconfigure) restores awaitingKeyframe = true.
        gate.onCodecReset()
        assertTrue(gate.awaitingKeyframe)
        assertFalse(gate.shouldQueueToCodec(delta2))
    }

    @Test
    fun udpSocketContractStripsIpv6Brackets() {
        assertEquals("2001:db8::1", ScreenUdpSocketContract.normalizeHost("[2001:db8::1]"))
        assertEquals("::1", ScreenUdpSocketContract.normalizeHost("[::1]"))
        assertEquals("127.0.0.1", ScreenUdpSocketContract.normalizeHost("127.0.0.1"))
        assertEquals("host.example.test", ScreenUdpSocketContract.normalizeHost(" host.example.test "))
    }
}
