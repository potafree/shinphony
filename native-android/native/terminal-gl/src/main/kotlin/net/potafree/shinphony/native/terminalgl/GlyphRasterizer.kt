package net.potafree.shinphony.native.terminalgl

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.text.TextRunShaper
import android.os.Build
import android.util.TypedValue
import kotlin.math.ceil
import kotlin.math.max

/**
 * Cache-miss glyph rasterizer invoked exclusively on the GL render thread.
 *
 * Uses Android's native `Canvas` + `Paint` + `TextRunShaper` (API 31+ with graceful API 30 path),
 * respecting `Paint.textLocales` for 8-locale CJK Han unification and full Android 13-16 COLRv1
 * color emoji. Pixels are extracted in C++ via `AndroidBitmap_lockPixels` (`libjnigraphics.so`).
 */
internal class GlyphRasterizer(
    private val context: Context,
) {
    private val configLock = Any()

    // Used only under configLock for cell metric measurements on UI/caller thread.
    private val metricsPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        isSubpixelText = true
        isLinearText = true
    }

    // Used exclusively on the GL render thread inside rasterizeGlyph().
    private val renderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        isSubpixelText = true
        isLinearText = true
    }

    private var baseTypeface: Typeface = Typeface.MONOSPACE
    private var fontAssetName: String = ""
    private var fontSizeSp: Float = 13f
    private var textSizePx: Float = 26f
    private var cellWidthPx: Int = 18
    private var cellHeightPx: Int = 36
    private var baselineOffsetPx: Int = 28

    private var monoBitmap: Bitmap? = null
    private var monoCanvas: Canvas? = null
    private var colorBitmap: Bitmap? = null
    private var colorCanvas: Canvas? = null

    init {
        updateFont(TerminalGlPalette.DEFAULT_FONT_ASSET, 13f)
    }

    fun updateFont(assetName: String, sizeSp: Float): Boolean {
        synchronized(configLock) {
            val changed = assetName != fontAssetName || sizeSp != fontSizeSp
            if (!changed) return false
            fontAssetName = assetName
            fontSizeSp = sizeSp
            baseTypeface = runCatching {
                Typeface.createFromAsset(context.assets, assetName)
            }.getOrElse { Typeface.MONOSPACE }

            val sizePx = TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_SP,
                sizeSp,
                context.resources.displayMetrics,
            ).coerceAtLeast(8f)
            textSizePx = sizePx

            metricsPaint.typeface = baseTypeface
            metricsPaint.textSize = sizePx
            metricsPaint.textLocales = context.resources.configuration.locales

            val fm = metricsPaint.fontMetricsInt
            val measuredM = metricsPaint.measureText("M")
            cellWidthPx = max(6, ceil(measuredM.toDouble()).toInt())
            val rawHeight = (fm.descent - fm.ascent) + max(0, fm.leading)
            cellHeightPx = max(10, rawHeight)
            baselineOffsetPx = max(1, -fm.ascent)
            return true
        }
    }

    fun currentMetrics(surfaceWidthPx: Int, surfaceHeightPx: Int): CellMetrics =
        synchronized(configLock) {
            val cw = cellWidthPx
            val ch = cellHeightPx
            val cols = if (surfaceWidthPx > 0 && cw > 0) max(1, surfaceWidthPx / cw) else 0
            val rows = if (surfaceHeightPx > 0 && ch > 0) max(1, surfaceHeightPx / ch) else 0
            CellMetrics(
                cellWidthPx = cw,
                cellHeightPx = ch,
                cols = cols,
                rows = rows,
                baselineOffsetPx = baselineOffsetPx,
            )
        }

    /**
     * Called from C++ ONLY on atlas miss.
     * Writes `[widthPx, heightPx, isColor (0/1), offsetX, offsetY]` into [outMetrics].
     */
    @Suppress("unused")
    fun rasterizeGlyph(
        utf8: ByteArray,
        bold: Boolean,
        italic: Boolean,
        spanCols: Int,
        outMetrics: IntArray,
    ): Bitmap? {
        if (utf8.isEmpty()) {
            outMetrics[0] = 0
            outMetrics[1] = 0
            return null
        }

        val text = utf8.toString(Charsets.UTF_8)
        val isColor = isLikelyColorEmoji(text)

        val cellW: Int
        val cellH: Int
        val baseline: Int
        val targetTypeface: Typeface
        val sizePx: Float
        synchronized(configLock) {
            cellW = cellWidthPx
            cellH = cellHeightPx
            baseline = baselineOffsetPx
            targetTypeface = baseTypeface
            sizePx = textSizePx
        }

        val effectiveCols = max(1, spanCols)
        val glyphW = max(1, cellW * effectiveCols)
        val glyphH = max(1, cellH)

        renderPaint.typeface = targetTypeface
        renderPaint.textSize = sizePx
        renderPaint.isFakeBoldText = bold
        renderPaint.textSkewX = if (italic) -0.22f else 0f
        renderPaint.textLocales = context.resources.configuration.locales
        renderPaint.color = Color.WHITE

        val bitmap: Bitmap
        val canvas: Canvas
        if (isColor) {
            val b = ensureColorBitmap(glyphW, glyphH)
            b.eraseColor(Color.TRANSPARENT)
            bitmap = b
            canvas = colorCanvas!!
        } else {
            val b = ensureMonoBitmap(glyphW, glyphH)
            b.eraseColor(Color.TRANSPARENT)
            bitmap = b
            canvas = monoCanvas!!
        }

        val rawAdvance = renderPaint.measureText(text)
        val bounds = Rect()
        renderPaint.getTextBounds(text, 0, text.length, bounds)
        val visualWidth = if (!bounds.isEmpty) bounds.width().toFloat() else rawAdvance
        val leftBearing = if (!bounds.isEmpty && visualWidth >= rawAdvance) bounds.left.toFloat() else 0f
        val fit = computeGlyphFit(
            rawAdvancePx = rawAdvance,
            visualWidthPx = visualWidth,
            targetWidthPx = glyphW,
            baselinePx = baseline.toFloat(),
            isColor = isColor,
        )

        // Uniformly scale and center wide color emojis or oversized glyphs so they never clip on the right edge.
        if (isColor || fit.scale < 1f) {
            val saveCount = canvas.save()
            canvas.translate(fit.translateX - leftBearing * fit.scale, fit.translateY)
            canvas.scale(fit.scale, fit.scale)
            canvas.drawText(text, 0f, 0f, renderPaint)
            canvas.restoreToCount(saveCount)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && text.length <= 2) {
            // Use TextRunShaper on API 31+ for single-glyph monochrome text.
            val shaped = TextRunShaper.shapeTextRun(
                text,
                0,
                text.length,
                0,
                text.length,
                0f,
                baseline.toFloat(),
                false,
                renderPaint,
            )
            if (shaped.glyphCount() == 1) {
                val glyphIds = intArrayOf(shaped.getGlyphId(0))
                val positions = floatArrayOf(shaped.getGlyphX(0), shaped.getGlyphY(0))
                canvas.drawGlyphs(glyphIds, 0, positions, 0, 1, shaped.getFont(0), renderPaint)
            } else {
                canvas.drawText(text, 0f, baseline.toFloat(), renderPaint)
            }
        } else {
            canvas.drawText(text, 0f, baseline.toFloat(), renderPaint)
        }

        outMetrics[0] = glyphW
        outMetrics[1] = glyphH
        outMetrics[2] = if (isColor) 1 else 0
        outMetrics[3] = 0
        outMetrics[4] = 0
        return bitmap
    }

    fun release() {
        monoBitmap?.recycle()
        monoBitmap = null
        monoCanvas = null
        colorBitmap?.recycle()
        colorBitmap = null
        colorCanvas = null
    }

    private fun ensureMonoBitmap(minW: Int, minH: Int): Bitmap {
        val current = monoBitmap
        if (current != null && !current.isRecycled && current.width >= minW && current.height >= minH) {
            return current
        }
        current?.recycle()
        val allocW = max(minW, 128)
        val allocH = max(minH, 128)
        val created = Bitmap.createBitmap(allocW, allocH, Bitmap.Config.ALPHA_8)
        monoBitmap = created
        monoCanvas = Canvas(created)
        return created
    }

    private fun ensureColorBitmap(minW: Int, minH: Int): Bitmap {
        val current = colorBitmap
        if (current != null && !current.isRecycled && current.width >= minW && current.height >= minH) {
            return current
        }
        current?.recycle()
        val allocW = max(minW, 128)
        val allocH = max(minH, 128)
        val created = Bitmap.createBitmap(allocW, allocH, Bitmap.Config.ARGB_8888)
        colorBitmap = created
        colorCanvas = Canvas(created)
        return created
    }

    companion object {
        internal data class GlyphFitTransform(
            val scale: Float,
            val translateX: Float,
            val translateY: Float,
        )

        internal fun computeGlyphFit(
            rawAdvancePx: Float,
            visualWidthPx: Float,
            targetWidthPx: Int,
            baselinePx: Float,
            isColor: Boolean,
            horizontalPadPx: Float = 1f,
        ): GlyphFitTransform {
            val effectiveWidth = max(rawAdvancePx, visualWidthPx)
            if (targetWidthPx <= 0 || effectiveWidth <= 0f) {
                return GlyphFitTransform(scale = 1f, translateX = 0f, translateY = baselinePx)
            }
            val usableWidth = (targetWidthPx.toFloat() - horizontalPadPx * 2f).coerceAtLeast(1f)
            val scale = if (effectiveWidth > usableWidth) {
                (usableWidth / effectiveWidth).coerceIn(0.1f, 1f)
            } else {
                1f
            }
            val scaledWidth = effectiveWidth * scale
            val translateX = if (isColor || scale < 1f) {
                ((targetWidthPx.toFloat() - scaledWidth) * 0.5f).coerceAtLeast(0f)
            } else {
                0f
            }
            val translateY = if (scale < 1f) {
                baselinePx - (baselinePx * 0.35f) * (1f - scale)
            } else {
                baselinePx
            }
            return GlyphFitTransform(scale = scale, translateX = translateX, translateY = translateY)
        }

        internal fun isLikelyColorEmoji(text: String): Boolean {
            var i = 0
            while (i < text.length) {
                val cp = text.codePointAt(i)
                i += Character.charCount(cp)
                if (cp == 0xFE0F || cp == 0x200D || cp == 0x20E3) {
                    return true
                }
                if (cp in 0x1F000..0x1FAFF || cp in 0x1F1E6..0x1F1FF) {
                    return true
                }
                if (cp in 0x2600..0x27BF || cp in 0x231A..0x23FA) {
                    return true
                }
            }
            return false
        }
    }
}
