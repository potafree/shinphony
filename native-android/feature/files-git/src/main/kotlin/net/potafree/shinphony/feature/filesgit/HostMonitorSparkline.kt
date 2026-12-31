package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.compose.ShinTheme

/**
 * Lightweight 1.5 dp monochrome polyline sparkline drawn directly on Compose [Canvas]
 * (mirroring iOS `HostMonitorSparklineView`: stroked polyline + subtle top-to-bottom area wash +
 * crisp baseline hairline, zero infinite animations, 0 GPU submits when idle).
 */
@Composable
fun HostMonitorSparkline(
    samples: List<Double>,
    modifier: Modifier = Modifier,
    fixedMax: Double? = 100.0,
    height: Dp = 28.dp,
    lineColor: Color = Color(ShinTheme.palette.text),
    secondarySamples: List<Double> = emptyList(),
    secondaryColor: Color = Color(ShinTheme.palette.secondary),
) {
    val hairline = Color(ShinTheme.palette.hairline)
    Canvas(
        modifier = modifier
            .fillMaxWidth()
            .height(height),
    ) {
        val padY = 2.dp.toPx()
        val drawHeight = (size.height - padY * 2f).coerceAtLeast(1f)
        val drawWidth = size.width
        if (drawWidth <= 0f) return@Canvas

        // Subtle baseline rule matching iOS sparkline track
        drawLine(
            color = hairline,
            start = Offset(0f, padY + drawHeight),
            end = Offset(drawWidth, padY + drawHeight),
            strokeWidth = 0.5.dp.toPx(),
        )

        val maxVal = fixedMax ?: run {
            val peak = maxOf(
                samples.maxOrNull() ?: 0.0,
                secondarySamples.maxOrNull() ?: 0.0,
            )
            if (peak <= 0.0) 1.0 else peak
        }

        fun drawSeries(values: List<Double>, ink: Color, fillArea: Boolean, strokeDp: Float) {
            val pts = if (values.size >= 2) values else listOf(values.firstOrNull() ?: 0.0, values.firstOrNull() ?: 0.0)
            val step = drawWidth / (pts.size - 1).coerceAtLeast(1).toFloat()
            val linePath = Path()
            var lastX = 0f
            for (index in pts.indices) {
                val frac = (pts[index] / maxVal).coerceIn(0.0, 1.0).toFloat()
                val x = step * index
                val y = padY + drawHeight * (1f - frac)
                if (index == 0) linePath.moveTo(x, y) else linePath.lineTo(x, y)
                lastX = x
            }
            if (fillArea) {
                val areaPath = Path().apply {
                    addPath(linePath)
                    lineTo(lastX, padY + drawHeight)
                    lineTo(0f, padY + drawHeight)
                    close()
                }
                drawPath(
                    path = areaPath,
                    brush = Brush.verticalGradient(
                        colors = listOf(ink.copy(alpha = 0.14f), ink.copy(alpha = 0.01f)),
                        startY = padY,
                        endY = padY + drawHeight,
                    ),
                )
            }
            drawPath(
                path = linePath,
                color = ink,
                style = Stroke(
                    width = strokeDp.dp.toPx(),
                    cap = StrokeCap.Round,
                    join = StrokeJoin.Round,
                ),
            )
        }

        if (secondarySamples.isNotEmpty()) {
            drawSeries(secondarySamples, secondaryColor, fillArea = false, strokeDp = 1.0f)
        }
        drawSeries(samples, lineColor, fillArea = true, strokeDp = 1.5f)
    }
}
