package net.potafree.shinphony.feature.onboarding

import android.graphics.Bitmap
import android.graphics.Color
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class QrBitmapDecoderTest {
    @Test
    fun decodesQrPhotoAndRejectsBlankImage() {
        val payload = "shinphony://pair/test"
        val matrix = QRCodeWriter().encode(payload, BarcodeFormat.QR_CODE, 256, 256)
        val bitmap = Bitmap.createBitmap(256, 256, Bitmap.Config.ARGB_8888)
        try {
            for (y in 0 until 256) for (x in 0 until 256) {
                bitmap.setPixel(x, y, if (matrix[x, y]) Color.BLACK else Color.WHITE)
            }
            assertEquals(payload, QrBitmapDecoder.decodeQrFromBitmap(bitmap))
            bitmap.eraseColor(Color.WHITE)
            assertNull(QrBitmapDecoder.decodeQrFromBitmap(bitmap))
        } finally {
            bitmap.recycle()
        }
    }
}
