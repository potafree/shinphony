package net.potafree.shinphony.core.mosh

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class MoshCompressionTest {

    @Test
    fun roundTripsZlibPayloadsIncludingLargeMoshMessages() {
        val codec = MoshCompression()
        val payload = ByteArray(256 * 1024) { (it and 0xFF).toByte() }

        val compressed = codec.compress(payload)
        assertTrue(compressed.isNotEmpty())
        assertTrue(compressed.size < payload.size)
        assertArrayEquals(payload, codec.decompress(compressed))
        assertArrayEquals(payload, codec.uncompress(compressed))
    }

    @Test
    fun handlesEmptyInputCleanly() {
        val codec = MoshCompression()
        assertEquals(0, codec.compress(ByteArray(0)).size)
        assertEquals(0, codec.decompress(ByteArray(0)).size)
    }

    @Test
    fun decodesStandardLibzBytes() {
        val codec = MoshCompression()
        val libzCompressed = byteArrayOf(
            0x78, 0x9C.toByte(), 0xCB.toByte(), 0x48, 0xCD.toByte(), 0xC9.toByte(), 0xC9.toByte(), 0x57,
            0x28, 0xCF.toByte(), 0x2F, 0xCA.toByte(), 0x49, 0x01, 0x00, 0x1A,
            0x0B, 0x04, 0x5D,
        )
        assertArrayEquals("hello world".toByteArray(Charsets.UTF_8), codec.decompress(libzCompressed))
    }

    @Test
    fun rejectsDecompressionBombExceedingMaxDecompressedBytes() {
        val codec = MoshCompression()
        val limit = MoshCompression.MAX_DECOMPRESSED_BYTES
        assertEquals(4 * 1024 * 1024, limit)

        // All-zeros payload compresses to a few KB (classic decompression bomb).
        val overLimitCompressed = codec.compress(ByteArray(limit + 1))
        assertTrue(overLimitCompressed.size < 32 * 1024)
        assertThrows(MoshCompressionException.DecompressedSizeLimitExceeded::class.java) {
            codec.decompress(overLimitCompressed)
        }

        // Exact limit succeeds cleanly.
        val exactCompressed = codec.compress(ByteArray(limit))
        assertEquals(limit, codec.decompress(exactCompressed).size)
    }

    @Test
    fun rejectsMalformedTruncatedAndEmptyDecodedZlibStreams() {
        val codec = MoshCompression()

        assertThrows(MoshCompressionException.InvalidCompressedData::class.java) {
            codec.decompress(byteArrayOf(0xFF.toByte(), 0xFE.toByte(), 0xFD.toByte(), 0xFC.toByte()))
        }

        val zlibEmpty = byteArrayOf(0x78, 0x9C.toByte(), 0x03, 0x00, 0x00, 0x00, 0x00, 0x01)
        assertThrows(MoshCompressionException.InvalidCompressedData::class.java) {
            codec.decompress(zlibEmpty)
        }

        // Corrupt Adler-32 trailer byte
        val valid = codec.compress("mosh payload".toByteArray())
        val corrupt = valid.copyOf().apply { this[lastIndex] = (this[lastIndex].toInt() xor 0xFF).toByte() }
        assertThrows(MoshCompressionException.InvalidCompressedData::class.java) {
            codec.decompress(corrupt)
        }
    }
}
