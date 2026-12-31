package net.potafree.shinphony.feature.terminal.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import java.io.ByteArrayOutputStream
import java.util.Locale
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin
import net.potafree.shinphony.core.models.AttachmentQualityPreset
import net.potafree.shinphony.core.models.ImageAnnotationStroke
import net.potafree.shinphony.core.models.ImageCropRect

/**
 * Pure Android Canvas renderer & compressor for annotated terminal image attachments.
 * Crops to normalized [ImageCropRect], draws crisp red (#EF4444) boxes & arrows, downscales
 * to [AttachmentQualityPreset.maxDimensionPx] preserving aspect ratio, and encodes PNG/JPEG.
 */
object ImageAnnotationRenderer {
    const val ANNOTATION_COLOR_ARGB: Int = 0xFFEF4444.toInt()

    fun renderAndCompress(
        source: Bitmap,
        strokes: List<ImageAnnotationStroke>,
        crop: ImageCropRect?,
        quality: AttachmentQualityPreset,
    ): ByteArray {
        val srcWidth = source.width.coerceAtLeast(1)
        val srcHeight = source.height.coerceAtLeast(1)
        val effectiveCrop = crop ?: ImageCropRect()

        val cropLeft = (effectiveCrop.left * srcWidth).roundToInt().coerceIn(0, srcWidth - 1)
        val cropTop = (effectiveCrop.top * srcHeight).roundToInt().coerceIn(0, srcHeight - 1)
        val cropRight = (effectiveCrop.right * srcWidth).roundToInt().coerceIn(cropLeft + 1, srcWidth)
        val cropBottom = (effectiveCrop.bottom * srcHeight).roundToInt().coerceIn(cropTop + 1, srcHeight)
        val cropWidth = (cropRight - cropLeft).coerceAtLeast(1)
        val cropHeight = (cropBottom - cropTop).coerceAtLeast(1)

        val longestSide = maxOf(cropWidth, cropHeight)
        val scale = if (quality.maxDimensionPx != Int.MAX_VALUE && longestSide > quality.maxDimensionPx) {
            quality.maxDimensionPx.toFloat() / longestSide.toFloat()
        } else {
            1f
        }
        val outWidth = (cropWidth * scale).roundToInt().coerceAtLeast(1)
        val outHeight = (cropHeight * scale).roundToInt().coerceAtLeast(1)

        val output = Bitmap.createBitmap(outWidth, outHeight, Bitmap.Config.ARGB_8888)
        try {
            val canvas = Canvas(output)
            val bitmapPaint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.DITHER_FLAG)
            canvas.drawBitmap(
                source,
                Rect(cropLeft, cropTop, cropRight, cropBottom),
                Rect(0, 0, outWidth, outHeight),
                bitmapPaint,
            )

            if (strokes.isNotEmpty()) {
                val strokeWidth = (minOf(outWidth, outHeight) * 0.012f).coerceIn(3f, 18f)
                val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = ANNOTATION_COLOR_ARGB
                    style = Paint.Style.STROKE
                    this.strokeWidth = strokeWidth
                    strokeJoin = Paint.Join.ROUND
                    strokeCap = Paint.Cap.ROUND
                }
                val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = ANNOTATION_COLOR_ARGB
                    style = Paint.Style.FILL
                }

                for (stroke in strokes) {
                    val x1 = (stroke.startX * srcWidth - cropLeft) * scale
                    val y1 = (stroke.startY * srcHeight - cropTop) * scale
                    val x2 = (stroke.endX * srcWidth - cropLeft) * scale
                    val y2 = (stroke.endY * srcHeight - cropTop) * scale

                    when (stroke.kind) {
                        ImageAnnotationStroke.Kind.BOX -> {
                            canvas.drawRect(
                                minOf(x1, x2),
                                minOf(y1, y2),
                                maxOf(x1, x2),
                                maxOf(y1, y2),
                                strokePaint,
                            )
                        }
                        ImageAnnotationStroke.Kind.ARROW -> {
                            drawArrow(canvas, x1, y1, x2, y2, strokeWidth, strokePaint, fillPaint)
                        }
                    }
                }
            }

            val stream = ByteArrayOutputStream()
            val format = if (quality == AttachmentQualityPreset.ORIGINAL) {
                Bitmap.CompressFormat.PNG
            } else {
                Bitmap.CompressFormat.JPEG
            }
            check(output.compress(format, quality.jpegQuality, stream)) { "Image encoding failed" }
            return stream.toByteArray()
        } finally {
            output.recycle()
        }
    }

    /**
     * Pure deterministic size estimator for live quality selector display (zero encoding on UI thread).
     */
    fun estimateOutputBytes(
        width: Int,
        height: Int,
        crop: ImageCropRect?,
        quality: AttachmentQualityPreset,
        sourceByteSize: Int? = null,
    ): Long {
        val safeW = width.coerceAtLeast(1)
        val safeH = height.coerceAtLeast(1)
        val c = crop ?: ImageCropRect()
        val cropW = (safeW * (c.right - c.left).coerceIn(0.01f, 1f)).roundToInt().coerceAtLeast(1)
        val cropH = (safeH * (c.bottom - c.top).coerceIn(0.01f, 1f)).roundToInt().coerceAtLeast(1)
        val longest = maxOf(cropW, cropH)
        val scale = if (quality.maxDimensionPx != Int.MAX_VALUE && longest > quality.maxDimensionPx) {
            quality.maxDimensionPx.toFloat() / longest.toFloat()
        } else {
            1f
        }
        val outPixels = (cropW * scale).toDouble() * (cropH * scale).toDouble()
        if (quality == AttachmentQualityPreset.ORIGINAL && sourceByteSize != null && sourceByteSize > 0) {
            val areaFraction = ((c.right - c.left) * (c.bottom - c.top)).coerceIn(0.05f, 1f)
            return (sourceByteSize * areaFraction).toLong().coerceAtLeast(1024L)
        }
        val bytesPerPixel = when (quality) {
            AttachmentQualityPreset.ORIGINAL -> 0.85
            AttachmentQualityPreset.BALANCED -> 0.24
            AttachmentQualityPreset.COMPACT -> 0.11
        }
        return (outPixels * bytesPerPixel).toLong().coerceAtLeast(1024L)
    }

    fun formatByteSize(bytes: Long): String {
        val safe = bytes.coerceAtLeast(0L)
        return when {
            safe < 1024L -> "$safe B"
            safe < 1024L * 1024L -> "${(safe / 1024.0).roundToInt()} KB"
            else -> String.format(Locale.US, "%.1f MB", safe / (1024.0 * 1024.0))
        }
    }

    private fun drawArrow(
        canvas: Canvas,
        x1: Float,
        y1: Float,
        x2: Float,
        y2: Float,
        strokeWidth: Float,
        strokePaint: Paint,
        fillPaint: Paint,
    ) {
        val dx = x2 - x1
        val dy = y2 - y1
        val length = hypot(dx.toDouble(), dy.toDouble()).toFloat()
        if (length < 1f) return

        val angle = atan2(dy.toDouble(), dx.toDouble())
        val headLength = (maxOf(strokeWidth * 3.4f, length * 0.16f)).coerceAtMost(length * 0.45f)
        val spreadRad = Math.toRadians(28.0)

        val leftX = x2 - (headLength * cos(angle - spreadRad)).toFloat()
        val leftY = y2 - (headLength * sin(angle - spreadRad)).toFloat()
        val rightX = x2 - (headLength * cos(angle + spreadRad)).toFloat()
        val rightY = y2 - (headLength * sin(angle + spreadRad)).toFloat()

        val shaftEndX = x2 - (headLength * 0.65f * cos(angle)).toFloat()
        val shaftEndY = y2 - (headLength * 0.65f * sin(angle)).toFloat()

        canvas.drawLine(x1, y1, shaftEndX, shaftEndY, strokePaint)

        val headPath = Path().apply {
            moveTo(x2, y2)
            lineTo(leftX, leftY)
            lineTo(rightX, rightY)
            close()
        }
        canvas.drawPath(headPath, fillPaint)
    }
}
