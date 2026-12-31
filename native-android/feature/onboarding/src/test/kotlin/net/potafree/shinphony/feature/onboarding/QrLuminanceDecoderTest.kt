package net.potafree.shinphony.feature.onboarding

import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class QrLuminanceDecoderTest {
    private fun encodeToYPlane(
        content: String,
        size: Int = 256,
        rowStridePadding: Int = 0,
    ): Triple<ByteArray, Int, Int> {
        val matrix = QRCodeWriter().encode(
            content,
            BarcodeFormat.QR_CODE,
            size,
            size,
            mapOf(EncodeHintType.MARGIN to 2),
        )
        val stride = size + rowStridePadding
        val yPlane = ByteArray(stride * size) { 0xE0.toByte() }
        for (y in 0 until size) {
            for (x in 0 until size) {
                yPlane[y * stride + x] = if (matrix.get(x, y)) 0x10.toByte() else 0xF0.toByte()
            }
        }
        return Triple(yPlane, size, stride)
    }

    @Test
    fun decodesTightlyPackedSyntheticQrYPlane() {
        val payload = "shinphony://ssh-pair#eyJ2IjoxLCJtb2RlIjoicXIifQ"
        val (bytes, size, stride) = encodeToYPlane(payload, size = 260, rowStridePadding = 0)
        assertEquals(payload, QrLuminanceDecoder.decodeYPlane(bytes, size, size, stride))
    }

    @Test
    fun decodesRowStridePaddedSyntheticQrYPlane() {
        val payload = "shinphony://ssh-pair#eyJ2IjoxLCJpZCI6ImFiY2QiLCJtb2RlIjoicXIifQ"
        val (bytes, size, stride) = encodeToYPlane(payload, size = 280, rowStridePadding = 37)
        assertEquals(payload, QrLuminanceDecoder.decodeYPlane(bytes, size, size, stride))
    }

    @Test
    fun returnsNullForBlankFrameOrInvalidDimensions() {
        val blank = ByteArray(200 * 200) { 0xFF.toByte() }
        assertNull(QrLuminanceDecoder.decodeYPlane(blank, 200, 200, 200))
        assertNull(QrLuminanceDecoder.decodeYPlane(ByteArray(0), 0, 0, 0))
        assertNull(QrLuminanceDecoder.decodeYPlane(ByteArray(10), 10, 10, 10))
    }
}
