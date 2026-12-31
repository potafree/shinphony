package net.potafree.shinphony.native.screencodec

import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenCodecModelsTest {

    private fun lengthPrefixed(vararg nals: ByteArray): ByteArray {
        val total = nals.sumOf { 4 + it.size }
        val out = ByteArray(total)
        var pos = 0
        for (nal in nals) {
            val len = nal.size
            out[pos] = ((len ushr 24) and 0xFF).toByte()
            out[pos + 1] = ((len ushr 16) and 0xFF).toByte()
            out[pos + 2] = ((len ushr 8) and 0xFF).toByte()
            out[pos + 3] = (len and 0xFF).toByte()
            nal.copyInto(out, pos + 4)
            pos += 4 + len
        }
        return out
    }

    private fun annexB(vararg nals: ByteArray): ByteArray {
        val total = nals.sumOf { 4 + it.size }
        val out = ByteArray(total)
        var pos = 0
        for (nal in nals) {
            out[pos] = 0x00
            out[pos + 1] = 0x00
            out[pos + 2] = 0x00
            out[pos + 3] = 0x01
            nal.copyInto(out, pos + 4)
            pos += 4 + nal.size
        }
        return out
    }

    @Test
    fun ensureAnnexBConvertsSingleNalAvccIdrWithExactSameLength() {
        val idrNal = byteArrayOf(0x65, 0x88.toByte(), 0x84.toByte(), 0x21, 0xA0.toByte())
        val avcc = lengthPrefixed(idrNal)
        val expected = annexB(idrNal)

        val converted = ScreenAnnexB.ensureAnnexB(avcc)
        assertEquals(avcc.size, converted.size)
        assertArrayEquals(expected, converted)
    }

    @Test
    fun ensureAnnexBConvertsMultiNalAvccSeiAndIdrSlice() {
        val seiNal = byteArrayOf(0x06, 0x05, 0x04, 0xAA.toByte(), 0xBB.toByte())
        val idrNal = byteArrayOf(0x65, 0x88.toByte(), 0x01, 0x02, 0x03, 0x04)
        val avcc = lengthPrefixed(seiNal, idrNal)
        val expected = annexB(seiNal, idrNal)

        val converted = ScreenAnnexB.ensureAnnexB(avcc)
        assertEquals(avcc.size, converted.size)
        assertArrayEquals(expected, converted)
    }

    @Test
    fun ensureAnnexBConvertsMultiNalHvccHevcIrap() {
        // HEVC prefix SEI (NAL type 39 -> (39 << 1) = 0x4E, layer/tid = 0x01)
        val hevcSei = byteArrayOf(0x4E, 0x01, 0x05, 0x10)
        // HEVC IDR_W_RADL (NAL type 19 -> (19 << 1) = 0x26, layer/tid = 0x01)
        val hevcIrap = byteArrayOf(0x26, 0x01, 0xAF.toByte(), 0x08, 0x12, 0x34, 0x56)
        val hvcc = lengthPrefixed(hevcSei, hevcIrap)
        val expected = annexB(hevcSei, hevcIrap)

        val converted = ScreenAnnexB.ensureAnnexB(hvcc)
        assertEquals(hvcc.size, converted.size)
        assertArrayEquals(expected, converted)
    }

    @Test
    fun ensureAnnexBConvertsAvccFrameWith256To511ByteLengthPrefixNotMisreadAs3ByteStartCode() {
        // Length = 300 (0x0000012C): first 3 bytes are 00 00 01, which must NOT be misclassified
        // as a 3-byte Annex-B start code when the buffer is exact 4-byte length-prefixed AVCC.
        val pSlice = ByteArray(300) { idx -> if (idx == 0) 0x41 else (idx and 0xFF).toByte() }
        val avcc = lengthPrefixed(pSlice)
        assertEquals(0x00.toByte(), avcc[0])
        assertEquals(0x00.toByte(), avcc[1])
        assertEquals(0x01.toByte(), avcc[2])
        assertEquals(0x2C.toByte(), avcc[3])

        val converted = ScreenAnnexB.ensureAnnexB(avcc)
        assertEquals(avcc.size, converted.size)
        assertArrayEquals(annexB(pSlice), converted)
    }

    @Test
    fun ensureAnnexBPreservesAlreadyAnnexBAndFallsBackForRawBareNalu() {
        val annexB4 = byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x65, 0x88.toByte(), 0x01)
        val out4 = ScreenAnnexB.ensureAnnexB(annexB4)
        assertArrayEquals(annexB4, out4)
        assertNotSame(annexB4, out4)

        val annexB3 = byteArrayOf(0x00, 0x00, 0x01, 0x65, 0x88.toByte(), 0x01)
        assertArrayEquals(annexB3, ScreenAnnexB.ensureAnnexB(annexB3))

        val bareRaw = byteArrayOf(0x65, 0x88.toByte(), 0x01, 0x02)
        assertArrayEquals(
            byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x65, 0x88.toByte(), 0x01, 0x02),
            ScreenAnnexB.ensureAnnexB(bareRaw),
        )

        // Zero-length prefix is invalid AVCC and falls back safely.
        val zeroLen = byteArrayOf(0x00, 0x00, 0x00, 0x00, 0x65)
        assertArrayEquals(
            byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x65),
            ScreenAnnexB.ensureAnnexB(zeroLen),
        )

        assertEquals(0, ScreenAnnexB.ensureAnnexB(ByteArray(0)).size)
    }

    @Test
    fun auQueueCachesAnnexBConfigForBothH264AndHevcAndDecodeGateStillAwaitsIdr() {
        val queue = ScreenVideoAuQueue()
        val gate = ScreenVideoDecodeGate()

        val h264Sps = byteArrayOf(0x67, 0x42, 0x00, 0x1E)
        val h264Pps = byteArrayOf(0x68, 0xCE.toByte(), 0x3C, 0x80.toByte())
        val h264AvccCsd = lengthPrefixed(h264Sps, h264Pps)
        val h264Cfg = ScreenVideoAccessUnit(
            codec = ScreenHostCodec.H264,
            width = 1920,
            height = 1080,
            data = h264AvccCsd,
            ptsUs = 0L,
            isKeyFrame = false,
            isConfig = true,
        )
        queue.enqueue(h264Cfg)
        assertArrayEquals(annexB(h264Sps, h264Pps), queue.lastConfigFor(ScreenHostCodec.H264))
        assertTrue(gate.shouldQueueToCodec(h264Cfg))
        assertTrue("Config alone must not unlock decodeGate before first IDR", gate.awaitingKeyframe)

        val hevcVps = byteArrayOf(0x40, 0x01, 0x0C, 0x01)
        val hevcSps = byteArrayOf(0x42, 0x01, 0x01, 0x01)
        val hevcPps = byteArrayOf(0x44, 0x01, 0xC1.toByte(), 0x73)
        val hevcHvccCsd = lengthPrefixed(hevcVps, hevcSps, hevcPps)
        val hevcCfg = ScreenVideoAccessUnit(
            codec = ScreenHostCodec.HEVC,
            width = 1920,
            height = 1080,
            data = hevcHvccCsd,
            ptsUs = 0L,
            isKeyFrame = false,
            isConfig = true,
        )
        queue.enqueue(hevcCfg)
        assertArrayEquals(annexB(hevcVps, hevcSps, hevcPps), queue.lastConfigFor(ScreenHostCodec.HEVC))

        val hevcIdr = ScreenVideoAccessUnit(
            codec = ScreenHostCodec.HEVC,
            width = 1920,
            height = 1080,
            data = lengthPrefixed(byteArrayOf(0x26, 0x01, 0xAF.toByte(), 0x08)),
            ptsUs = 16_666L,
            isKeyFrame = true,
            isConfig = false,
        )
        assertTrue(gate.shouldQueueToCodec(hevcIdr))
        assertFalse(gate.awaitingKeyframe)
    }
}
