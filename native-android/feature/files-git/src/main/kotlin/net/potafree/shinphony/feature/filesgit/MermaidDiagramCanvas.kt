package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import net.potafree.shinphony.core.markdown.MermaidColorRole
import net.potafree.shinphony.core.markdown.MermaidCommand
import net.potafree.shinphony.core.markdown.MermaidDrawList
import net.potafree.shinphony.core.markdown.MermaidLayout
import net.potafree.shinphony.core.markdown.MermaidLayoutOptions
import net.potafree.shinphony.core.markdown.MermaidResult
import net.potafree.shinphony.core.markdown.MermaidStrokeStyle
import net.potafree.shinphony.core.markdown.MermaidTextAlign
import net.potafree.shinphony.core.markdown.MermaidTextMeasurer
import net.potafree.shinphony.core.markdown.MermaidTextMetrics
import net.potafree.shinphony.design.ShinPalette
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

internal fun mermaidColorFor(role: MermaidColorRole, palette: ShinPalette, dark: Boolean): Color = when (role) {
    MermaidColorRole.SURFACE -> Color(palette.pillBackground)
    MermaidColorRole.SUBGRAPH_FILL -> Color(palette.groupedBackground).copy(alpha = if (dark) 0.65f else 0.75f)
    MermaidColorRole.SUBGRAPH_STROKE -> Color(palette.border).copy(alpha = if (dark) 0.55f else 0.70f)
    MermaidColorRole.SUBGRAPH_TITLE -> Color(palette.secondary)
    MermaidColorRole.NODE_FILL -> Color(palette.surface)
    MermaidColorRole.NODE_STROKE -> Color(palette.text).copy(alpha = if (dark) 0.42f else 0.32f)
    MermaidColorRole.NODE_TEXT -> Color(palette.text)
    MermaidColorRole.ACCENT_FILL -> Color(palette.raised)
    MermaidColorRole.ACCENT_STROKE -> Color(palette.text).copy(alpha = 0.85f)
    MermaidColorRole.ACCENT_TEXT -> Color(palette.text)
    MermaidColorRole.EDGE_STROKE -> Color(palette.secondary).copy(alpha = 0.85f)
    MermaidColorRole.EDGE_ARROW -> Color(palette.text).copy(alpha = 0.88f)
    MermaidColorRole.EDGE_LABEL_BG -> Color(palette.pillBackground)
    MermaidColorRole.EDGE_LABEL_TEXT -> Color(palette.secondary)
}

@Composable
internal fun rememberMermaidResult(source: String): MermaidResult {
    val textMeasurer = rememberTextMeasurer()
    val density = LocalDensity.current
    return remember(source, density.density, density.fontScale) {
        val measurer = MermaidTextMeasurer { text, fontSize, maxWidth ->
            val maxPx = if (maxWidth > 0f) ceil(maxWidth * density.density).toInt().coerceAtLeast(1) else Constraints.Infinity
            val layout = textMeasurer.measure(
                text = text,
                style = TextStyle(
                    fontSize = fontSize.sp,
                    fontWeight = FontWeight.Medium,
                    lineHeight = (fontSize * 1.28f).sp,
                ),
                constraints = Constraints(maxWidth = maxPx),
            )
            MermaidTextMetrics(
                width = (layout.size.width / density.density).coerceAtLeast(1f),
                height = (layout.size.height / density.density).coerceAtLeast(fontSize * 1.2f),
                lineCount = layout.lineCount.coerceAtLeast(1),
            )
        }
        MermaidLayout.layout(
            source = source,
            options = MermaidLayoutOptions(
                fontSize = 13f,
                edgeLabelFontSize = 11f,
                nodePaddingX = 12f,
                nodePaddingY = 8f,
                rankGap = 40f,
                nodeGap = 24f,
                maxLabelWidth = 180f,
                padding = 10f,
                measurer = measurer,
            ),
        )
    }
}

/**
 * Inline monochrome Mermaid card drawn directly on Compose [Canvas] with zero WebView.
 * Tapping opens [MermaidFullscreenSheet]. Unsupported/invalid diagrams fall back cleanly
 * to a monochrome notice plus source block.
 */
@Composable
fun MermaidDiagramCard(
    source: String,
    onOpenFullscreen: (String, MermaidDrawList) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val result = rememberMermaidResult(source)
    val shape = RoundedCornerShape(ShinRadius.control.dp)

    when (result) {
        is MermaidResult.Success -> {
            val dl = result.drawList
            val displayHeight = dl.height.coerceIn(170f, 340f).dp
            Column(
                modifier = modifier
                    .fillMaxWidth()
                    .clip(shape)
                    .background(Color(palette.pillBackground))
                    .border(0.5.dp, Color(palette.hairline), shape)
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        role = Role.Button,
                        onClick = { onOpenFullscreen(source, dl) },
                    )
                    .testTag("mermaid-diagram-canvas"),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = ShinSpacing.md.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val badge = "MERMAID"
                    Text(
                        text = badge,
                        color = Color(palette.tertiary),
                        style = ShinTheme.typography.monoMeta.copy(fontWeight = FontWeight.SemiBold),
                    )
                    Row(
                        modifier = Modifier.testTag("mermaid-fullscreen-trigger"),
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        ShinIcon(
                            imageVector = ShinIcons.Maximize,
                            contentDescription = stringResource(ShinStrings.FilesMermaidFullscreen.resourceId),
                            tint = Color(palette.secondary),
                            size = 14.dp,
                        )
                        Text(
                            text = stringResource(ShinStrings.FilesMermaidFullscreen.resourceId),
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.caption.copy(fontWeight = FontWeight.Medium),
                        )
                    }
                }
                ShinHairline()
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(displayHeight)
                        .padding(ShinSpacing.sm.dp)
                        .clipToBounds(),
                ) {
                    MermaidDrawListCanvas(
                        drawList = dl,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
            }
        }

        is MermaidResult.UnsupportedDiagram, is MermaidResult.ParseError -> {
            Column(
                modifier = modifier
                    .fillMaxWidth()
                    .clip(shape)
                    .background(Color(palette.pillBackground))
                    .border(0.5.dp, Color(palette.hairline), shape)
                    .padding(ShinSpacing.md.dp)
                    .testTag("mermaid-unsupported-card"),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = stringResource(ShinStrings.FilesMermaidUnsupported.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.footnote.copy(fontWeight = FontWeight.SemiBold),
                )
                Text(
                    text = source,
                    color = Color(palette.text),
                    style = ShinTheme.typography.monoMeta.copy(fontFamily = FontFamily.Monospace),
                )
            }
        }
    }
}

@Composable
fun MermaidDrawListCanvas(
    drawList: MermaidDrawList,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val dark = ShinTheme.dark
    val textMeasurer = rememberTextMeasurer()

    Canvas(modifier = modifier) {
        if (drawList.width <= 0f || drawList.height <= 0f || size.width <= 0f || size.height <= 0f) {
            return@Canvas
        }
        val scale = min(size.width / drawList.width, size.height / drawList.height)
        if (!scale.isFinite() || scale <= 0f) return@Canvas
        val offsetX = (size.width - drawList.width * scale) / 2f
        val offsetY = (size.height - drawList.height * scale) / 2f

        withTransform({
            translate(left = offsetX, top = offsetY)
            scale(scaleX = scale, scaleY = scale, pivot = Offset.Zero)
        }) {
            for (cmd in drawList.commands) {
                if (cmd.role == MermaidColorRole.SURFACE) continue
                val color = mermaidColorFor(cmd.role, palette, dark)
                drawMermaidCommand(cmd, color, textMeasurer)
            }
        }
    }
}

private fun DrawScope.drawMermaidCommand(
    cmd: MermaidCommand,
    color: Color,
    textMeasurer: TextMeasurer,
) {
    when (cmd) {
        is MermaidCommand.FillRoundedRect -> {
            val r = min(cmd.radius, min(cmd.width, cmd.height) / 2f).coerceAtLeast(0f)
            drawRoundRect(
                color = color,
                topLeft = Offset(cmd.x, cmd.y),
                size = Size(cmd.width, cmd.height),
                cornerRadius = CornerRadius(r, r),
            )
        }
        is MermaidCommand.StrokeRoundedRect -> {
            val r = min(cmd.radius, min(cmd.width, cmd.height) / 2f).coerceAtLeast(0f)
            drawRoundRect(
                color = color,
                topLeft = Offset(cmd.x, cmd.y),
                size = Size(cmd.width, cmd.height),
                cornerRadius = CornerRadius(r, r),
                style = strokeStyle(cmd.lineWidth, cmd.style),
            )
        }
        is MermaidCommand.FillEllipse -> {
            drawOval(
                color = color,
                topLeft = Offset(cmd.x, cmd.y),
                size = Size(cmd.width, cmd.height),
            )
        }
        is MermaidCommand.StrokeEllipse -> {
            drawOval(
                color = color,
                topLeft = Offset(cmd.x, cmd.y),
                size = Size(cmd.width, cmd.height),
                style = strokeStyle(cmd.lineWidth, cmd.style),
            )
        }
        is MermaidCommand.FillPolygon -> {
            if (cmd.points.size < 2) return
            val path = Path().apply {
                moveTo(cmd.points[0].x, cmd.points[0].y)
                for (i in 1 until cmd.points.size) lineTo(cmd.points[i].x, cmd.points[i].y)
                close()
            }
            drawPath(path = path, color = color)
        }
        is MermaidCommand.StrokePolygon -> {
            if (cmd.points.size < 2) return
            val path = Path().apply {
                moveTo(cmd.points[0].x, cmd.points[0].y)
                for (i in 1 until cmd.points.size) lineTo(cmd.points[i].x, cmd.points[i].y)
                close()
            }
            drawPath(path = path, color = color, style = strokeStyle(cmd.lineWidth, cmd.style))
        }
        is MermaidCommand.StrokePolyline -> {
            if (cmd.points.size < 2) return
            val path = Path().apply {
                moveTo(cmd.points[0].x, cmd.points[0].y)
                for (i in 1 until cmd.points.size) lineTo(cmd.points[i].x, cmd.points[i].y)
            }
            drawPath(path = path, color = color, style = strokeStyle(cmd.lineWidth, cmd.style))
        }
        is MermaidCommand.StrokeCubic -> {
            if (cmd.points.size < 4) return
            val path = Path().apply {
                moveTo(cmd.points[0].x, cmd.points[0].y)
                var idx = 1
                while (idx + 2 < cmd.points.size) {
                    cubicTo(
                        cmd.points[idx].x, cmd.points[idx].y,
                        cmd.points[idx + 1].x, cmd.points[idx + 1].y,
                        cmd.points[idx + 2].x, cmd.points[idx + 2].y,
                    )
                    idx += 3
                }
            }
            drawPath(path = path, color = color, style = strokeStyle(cmd.lineWidth, cmd.style))
        }
        is MermaidCommand.Text -> {
            if (cmd.text.isEmpty()) return
            val align = when (cmd.align) {
                MermaidTextAlign.CENTER -> TextAlign.Center
                MermaidTextAlign.LEFT -> TextAlign.Left
                MermaidTextAlign.RIGHT -> TextAlign.Right
            }
            val fontSizePx = (if (cmd.fontSize > 0f) cmd.fontSize else 13f)
            val fontSp = (fontSizePx / density).sp
            val maxW = max(1, ceil(cmd.width + 6f).toInt())
            val layout = textMeasurer.measure(
                text = cmd.text,
                style = TextStyle(
                    color = color,
                    fontSize = fontSp,
                    fontWeight = FontWeight.Medium,
                    textAlign = align,
                    lineHeight = (fontSizePx * 1.25f / density).sp,
                ),
                constraints = Constraints(maxWidth = maxW),
            )
            val drawX = when (cmd.align) {
                MermaidTextAlign.CENTER -> cmd.x + (cmd.width - layout.size.width) / 2f
                MermaidTextAlign.LEFT -> cmd.x
                MermaidTextAlign.RIGHT -> cmd.x + (cmd.width - layout.size.width)
            }
            val drawY = cmd.y + (cmd.height - layout.size.height) / 2f
            drawText(
                textLayoutResult = layout,
                color = color,
                topLeft = Offset(drawX, drawY),
            )
        }
    }
}

private fun strokeStyle(lineWidth: Float, style: MermaidStrokeStyle): Stroke {
    val width = if (lineWidth > 0f) lineWidth else if (style == MermaidStrokeStyle.THICK) 2.2f else 1.2f
    val effect = if (style == MermaidStrokeStyle.DASHED) {
        PathEffect.dashPathEffect(floatArrayOf(6f, 4f), 0f)
    } else {
        null
    }
    return Stroke(
        width = width,
        cap = StrokeCap.Round,
        join = StrokeJoin.Round,
        pathEffect = effect,
    )
}
