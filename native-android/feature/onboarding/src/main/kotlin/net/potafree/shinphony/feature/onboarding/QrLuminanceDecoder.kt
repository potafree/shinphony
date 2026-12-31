package net.potafree.shinphony.feature.onboarding

import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.NotFoundException
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.GlobalHistogramBinarizer
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader

object QrLuminanceDecoder {
    private val decodeHints: Map<DecodeHintType, Any> = mapOf(
        DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),
        DecodeHintType.TRY_HARDER to true,
        DecodeHintType.CHARACTER_SET to "UTF-8",
    )

    fun decodeYPlane(
        yPlane: ByteArray,
        width: Int,
        height: Int,
        rowStride: Int = width,
        pixelStride: Int = 1,
    ): String? {
        if (width <= 0 || height <= 0 || rowStride < width || pixelStride <= 0) return null
        val requiredLength = (height - 1).toLong() * rowStride.toLong() + (width - 1).toLong() * pixelStride.toLong() + 1L
        if (yPlane.size.toLong() < requiredLength) return null

        val source = if (pixelStride == 1) {
            PlanarYUVLuminanceSource(
                yPlane,
                rowStride,
                height,
                0,
                0,
                width,
                height,
                false,
            )
        } else {
            val packed = ByteArray(width * height)
            for (y in 0 until height) {
                val srcRow = y * rowStride
                val dstRow = y * width
                for (x in 0 until width) {
                    packed[dstRow + x] = yPlane[srcRow + x * pixelStride]
                }
            }
            PlanarYUVLuminanceSource(
                packed,
                width,
                height,
                0,
                0,
                width,
                height,
                false,
            )
        }

        val reader = QRCodeReader()
        return tryDecode(reader, BinaryBitmap(HybridBinarizer(source)))
            ?: tryDecode(reader, BinaryBitmap(GlobalHistogramBinarizer(source)))
    }

    private fun tryDecode(reader: QRCodeReader, bitmap: BinaryBitmap): String? =
        try {
            reader.decode(bitmap, decodeHints)?.text?.takeIf { it.isNotEmpty() }
        } catch (_: NotFoundException) {
            null
        } catch (_: Throwable) {
            null
        } finally {
            reader.reset()
        }
}
