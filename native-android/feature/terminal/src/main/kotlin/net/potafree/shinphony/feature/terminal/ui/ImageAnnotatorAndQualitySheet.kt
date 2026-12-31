package net.potafree.shinphony.feature.terminal.ui

import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin
import net.potafree.shinphony.core.models.AttachmentQualityPreset
import net.potafree.shinphony.core.models.ImageAnnotationStroke
import net.potafree.shinphony.core.models.ImageCropRect
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinModalMaxWidth
import net.potafree.shinphony.design.compose.ShinSegmentedControl
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

enum class ImageAnnotatorTool {
    BOX,
    ARROW,
    CROP,
}

private data class AnnotationSnapshot(
    val strokes: List<ImageAnnotationStroke>,
    val crop: ImageCropRect?,
)

private val ANNOTATION_RED = Color(0xFFEF4444)

/**
 * Unified in-window image markup & quality selector modal modeled on iOS
 * ImageEditorViewController + AttachmentQualitySheetViewController.
 * Uses ShinAdaptiveModalCard (<=560dp + Book hinge clearance), native Compose Canvas,
 * ZERO OS Dialog/Popup windows, and ZERO timers.
 */
@Composable
fun ImageAnnotatorAndQualitySheet(
    bitmap: Bitmap?,
    onSend: (strokes: List<ImageAnnotationStroke>, crop: ImageCropRect?, quality: AttachmentQualityPreset) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    initialStrokes: List<ImageAnnotationStroke> = emptyList(),
    initialCrop: ImageCropRect? = null,
    initialQuality: AttachmentQualityPreset = AttachmentQualityPreset.BALANCED,
    sourceByteSize: Int? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val imageBitmap = remember(bitmap) { bitmap?.asImageBitmap() }
    val sourceWidth = bitmap?.width ?: 1920
    val sourceHeight = bitmap?.height ?: 1200

    var selectedTool by remember { mutableStateOf(ImageAnnotatorTool.BOX) }
    var strokes by remember(bitmap, initialStrokes) { mutableStateOf(initialStrokes) }
    var crop by remember(bitmap, initialCrop) { mutableStateOf(initialCrop) }
    var history by remember(bitmap, initialStrokes, initialCrop) {
        mutableStateOf(emptyList<AnnotationSnapshot>())
    }
    var selectedQuality by remember(initialQuality) { mutableStateOf(initialQuality) }

    var activeDragStart by remember { mutableStateOf<Offset?>(null) }
    var activeDragCurrent by remember { mutableStateOf<Offset?>(null) }

    val canUndo = history.isNotEmpty() || strokes.isNotEmpty() || crop != null
    val canClear = strokes.isNotEmpty() || crop != null

    val estimatedBytes = remember(sourceWidth, sourceHeight, crop, selectedQuality, sourceByteSize) {
        ImageAnnotationRenderer.estimateOutputBytes(
            width = sourceWidth,
            height = sourceHeight,
            crop = crop,
            quality = selectedQuality,
            sourceByteSize = sourceByteSize,
        )
    }
    val formattedSize = remember(estimatedBytes) {
        ImageAnnotationRenderer.formatByteSize(estimatedBytes)
    }

    val toolEntries = ImageAnnotatorTool.entries
    val toolLabels = listOf(
        stringResource(ShinStrings.ImageEditorToolBox.resourceId),
        stringResource(ShinStrings.ImageEditorToolArrow.resourceId),
        stringResource(ShinStrings.ImageEditorToolCrop.resourceId),
    )

    val qualityEntries = AttachmentQualityPreset.entries
    val qualityLabels = listOf(
        stringResource(ShinStrings.ImageEditorQualityOriginal.resourceId),
        stringResource(ShinStrings.ImageEditorQualityBalanced.resourceId),
        stringResource(ShinStrings.ImageEditorQualityCompact.resourceId),
    )

    fun pushHistory() {
        history = (history + AnnotationSnapshot(strokes, crop)).takeLast(32)
    }

    fun performUndo() {
        when {
            history.isNotEmpty() -> {
                val previous = history.last()
                history = history.dropLast(1)
                strokes = previous.strokes
                crop = previous.crop
            }
            strokes.isNotEmpty() -> {
                strokes = strokes.dropLast(1)
            }
            crop != null -> {
                crop = null
            }
        }
    }

    fun performClear() {
        if (!canClear) return
        pushHistory()
        strokes = emptyList()
        crop = null
    }

    ShinAdaptiveModalCard(
        maxWidth = ShinModalMaxWidth,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onDismiss,
        modifier = modifier,
        cardModifier = Modifier.testTag("image-annotator-sheet"),
        maxHeight = 740.dp,
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.ImageEditorTitle.resourceId),
            dismissLabel = stringResource(ShinStrings.TerminalCancel.resourceId),
            onDismiss = onDismiss,
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            // Interactive native Compose Canvas over Bitmap or clean placeholder frame.
            val stageShape = RoundedCornerShape(ShinRadius.card.dp)
            val stageBg = if (ShinTheme.dark) Color(0xFF101211) else Color(0xFF1B1F1D)
            val aspectRatio = sourceWidth.toFloat() / sourceHeight.toFloat()

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(228.dp)
                    .clip(stageShape)
                    .background(stageBg)
                    .border(0.5.dp, Color(palette.hairline), stageShape)
                    .testTag("image-annotator-canvas"),
            ) {
                Canvas(
                    modifier = Modifier
                        .fillMaxSize()
                        .pointerInput(bitmap, selectedTool, aspectRatio) {
                            if (bitmap == null) return@pointerInput
                            var startNorm: Offset? = null
                            var endNorm: Offset? = null
                            detectDragGestures(
                                onDragStart = { offset ->
                                    val fit = computeFittedRect(size.width.toFloat(), size.height.toFloat(), aspectRatio)
                                    val norm = fit.toNormalized(offset)
                                    startNorm = norm
                                    endNorm = norm
                                    activeDragStart = norm
                                    activeDragCurrent = norm
                                },
                                onDrag = { change, _ ->
                                    change.consume()
                                    val fit = computeFittedRect(size.width.toFloat(), size.height.toFloat(), aspectRatio)
                                    val norm = fit.toNormalized(change.position)
                                    endNorm = norm
                                    activeDragCurrent = norm
                                },
                                onDragEnd = {
                                    val s = startNorm
                                    val e = endNorm
                                    if (s != null && e != null) {
                                        val dx = kotlin.math.abs(e.x - s.x)
                                        val dy = kotlin.math.abs(e.y - s.y)
                                        when (selectedTool) {
                                            ImageAnnotatorTool.BOX -> if (dx >= 0.015f || dy >= 0.015f) {
                                                pushHistory()
                                                strokes = strokes + ImageAnnotationStroke(
                                                    kind = ImageAnnotationStroke.Kind.BOX,
                                                    startX = s.x,
                                                    startY = s.y,
                                                    endX = e.x,
                                                    endY = e.y,
                                                )
                                            }
                                            ImageAnnotatorTool.ARROW -> if (hypot(dx.toDouble(), dy.toDouble()) >= 0.02) {
                                                pushHistory()
                                                strokes = strokes + ImageAnnotationStroke(
                                                    kind = ImageAnnotationStroke.Kind.ARROW,
                                                    startX = s.x,
                                                    startY = s.y,
                                                    endX = e.x,
                                                    endY = e.y,
                                                )
                                            }
                                            ImageAnnotatorTool.CROP -> if (dx >= 0.05f && dy >= 0.05f) {
                                                pushHistory()
                                                crop = ImageCropRect(
                                                    left = minOf(s.x, e.x),
                                                    top = minOf(s.y, e.y),
                                                    right = maxOf(s.x, e.x),
                                                    bottom = maxOf(s.y, e.y),
                                                )
                                            }
                                        }
                                    }
                                    startNorm = null
                                    endNorm = null
                                    activeDragStart = null
                                    activeDragCurrent = null
                                },
                                onDragCancel = {
                                    startNorm = null
                                    endNorm = null
                                    activeDragStart = null
                                    activeDragCurrent = null
                                },
                            )
                        },
                ) {
                    val fit = computeFittedRect(size.width, size.height, aspectRatio)
                    if (imageBitmap == null) return@Canvas
                    drawImage(
                        image = imageBitmap,
                        dstOffset = IntOffset(fit.left.roundToInt(), fit.top.roundToInt()),
                        dstSize = IntSize(fit.width.roundToInt().coerceAtLeast(1), fit.height.roundToInt().coerceAtLeast(1)),
                    )

                    // Draw committed annotations.
                    strokes.forEach { stroke ->
                        drawNormalizedStroke(stroke, fit)
                    }

                    // Draw live drag preview.
                    val dragS = activeDragStart
                    val dragE = activeDragCurrent
                    if (dragS != null && dragE != null) {
                        when (selectedTool) {
                            ImageAnnotatorTool.BOX -> drawNormalizedStroke(
                                ImageAnnotationStroke(
                                    ImageAnnotationStroke.Kind.BOX,
                                    dragS.x,
                                    dragS.y,
                                    dragE.x,
                                    dragE.y,
                                ),
                                fit,
                            )
                            ImageAnnotatorTool.ARROW -> drawNormalizedStroke(
                                ImageAnnotationStroke(
                                    ImageAnnotationStroke.Kind.ARROW,
                                    dragS.x,
                                    dragS.y,
                                    dragE.x,
                                    dragE.y,
                                ),
                                fit,
                            )
                            ImageAnnotatorTool.CROP -> {
                                val previewCrop = ImageCropRect(
                                    left = minOf(dragS.x, dragE.x),
                                    top = minOf(dragS.y, dragE.y),
                                    right = maxOf(dragS.x, dragE.x),
                                    bottom = maxOf(dragS.y, dragE.y),
                                )
                                drawCropOverlay(previewCrop, fit, emphasizeHandles = true)
                            }
                        }
                    } else if (crop != null) {
                        drawCropOverlay(crop!!, fit, emphasizeHandles = selectedTool == ImageAnnotatorTool.CROP)
                    }
                }
                if (imageBitmap == null) {
                    Text(
                        stringResource(ShinStrings.ImageEditorDecodeFailed.resourceId),
                        color = Color.White,
                        modifier = Modifier.align(Alignment.Center).padding(16.dp),
                    )
                }
            }

            // Tool selector pill (Box / Arrow / Crop) + Undo & Clear row.
            Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp)) {
                ShinSegmentedControl(
                    options = toolLabels,
                    selectedIndex = toolEntries.indexOf(selectedTool).coerceAtLeast(0),
                    onSelect = { index -> selectedTool = toolEntries[index] },
                    enabled = bitmap != null,
                    modifier = Modifier.testTag("image-editor-tool-selector"),
                )

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    ShinActionPill(
                        label = stringResource(ShinStrings.ImageEditorUndo.resourceId),
                        enabled = bitmap != null && canUndo,
                        onClick = ::performUndo,
                        modifier = Modifier.testTag("image-editor-undo"),
                    )
                    ShinActionPill(
                        label = stringResource(ShinStrings.ImageEditorClear.resourceId),
                        icon = ShinIcons.Trash,
                        enabled = bitmap != null && canClear,
                        onClick = ::performClear,
                        modifier = Modifier.testTag("image-editor-clear"),
                    )
                }
            }

            // Quality segmented selector (Original / Balanced / Compact) + estimated output byte size.
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = stringResource(ShinStrings.ImageEditorQualityTitle.resourceId),
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.sectionHeader,
                    )
                    Text(
                        text = stringResource(ShinStrings.ImageEditorEstimatedSize.resourceId, formattedSize),
                        color = Color(palette.text),
                        style = ShinTheme.typography.monoMeta.copy(fontWeight = FontWeight.Medium),
                        modifier = Modifier.testTag("image-quality-estimated-size"),
                    )
                }

                ShinSegmentedControl(
                    options = qualityLabels,
                    selectedIndex = qualityEntries.indexOf(selectedQuality).coerceAtLeast(0),
                    onSelect = { index -> selectedQuality = qualityEntries[index] },
                    enabled = bitmap != null,
                    modifier = Modifier.testTag("image-quality-segmented"),
                )
            }
        }

        ShinHairline()

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
        ) {
            TerminalPrimaryPillButton(
                text = stringResource(ShinStrings.ImageEditorSend.resourceId),
                leadingIcon = ShinIcons.Image,
                onClick = { onSend(strokes, crop, selectedQuality) },
                enabled = bitmap != null,
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("image-editor-send"),
            )
        }
    }
}

private data class FittedStageRect(
    val left: Float,
    val top: Float,
    val width: Float,
    val height: Float,
) {
    fun toCanvas(normX: Float, normY: Float): Offset = Offset(
        x = left + normX.coerceIn(0f, 1f) * width,
        y = top + normY.coerceIn(0f, 1f) * height,
    )

    fun toNormalized(point: Offset): Offset = Offset(
        x = ((point.x - left) / width.coerceAtLeast(1f)).coerceIn(0f, 1f),
        y = ((point.y - top) / height.coerceAtLeast(1f)).coerceIn(0f, 1f),
    )
}

private fun computeFittedRect(canvasW: Float, canvasH: Float, aspectRatio: Float): FittedStageRect {
    val safeRatio = aspectRatio.takeIf { it.isFinite() && it > 0f } ?: 1f
    val pad = 10f
    val availW = (canvasW - pad * 2f).coerceAtLeast(1f)
    val availH = (canvasH - pad * 2f).coerceAtLeast(1f)
    val drawW: Float
    val drawH: Float
    if (availW / availH > safeRatio) {
        drawH = availH
        drawW = drawH * safeRatio
    } else {
        drawW = availW
        drawH = drawW / safeRatio
    }
    return FittedStageRect(
        left = (canvasW - drawW) / 2f,
        top = (canvasH - drawH) / 2f,
        width = drawW,
        height = drawH,
    )
}

private fun DrawScope.drawNormalizedStroke(stroke: ImageAnnotationStroke, fit: FittedStageRect) {
    val start = fit.toCanvas(stroke.startX, stroke.startY)
    val end = fit.toCanvas(stroke.endX, stroke.endY)
    val strokePx = 3.dp.toPx()

    when (stroke.kind) {
        ImageAnnotationStroke.Kind.BOX -> {
            val left = minOf(start.x, end.x)
            val top = minOf(start.y, end.y)
            val width = kotlin.math.abs(end.x - start.x)
            val height = kotlin.math.abs(end.y - start.y)
            drawRect(
                color = ANNOTATION_RED,
                topLeft = Offset(left, top),
                size = Size(width, height),
                style = Stroke(width = strokePx, cap = StrokeCap.Round, join = StrokeJoin.Round),
            )
        }
        ImageAnnotationStroke.Kind.ARROW -> {
            val dx = end.x - start.x
            val dy = end.y - start.y
            val length = hypot(dx.toDouble(), dy.toDouble()).toFloat()
            if (length < 1f) return
            val angle = atan2(dy.toDouble(), dx.toDouble())
            val headLen = (maxOf(strokePx * 3.6f, length * 0.18f)).coerceAtMost(length * 0.45f)
            val spread = Math.toRadians(28.0)

            val shaftEnd = Offset(
                x = end.x - (headLen * 0.65f * cos(angle)).toFloat(),
                y = end.y - (headLen * 0.65f * sin(angle)).toFloat(),
            )
            drawLine(
                color = ANNOTATION_RED,
                start = start,
                end = shaftEnd,
                strokeWidth = strokePx,
                cap = StrokeCap.Round,
            )
            val headPath = Path().apply {
                moveTo(end.x, end.y)
                lineTo(
                    end.x - (headLen * cos(angle - spread)).toFloat(),
                    end.y - (headLen * sin(angle - spread)).toFloat(),
                )
                lineTo(
                    end.x - (headLen * cos(angle + spread)).toFloat(),
                    end.y - (headLen * sin(angle + spread)).toFloat(),
                )
                close()
            }
            drawPath(path = headPath, color = ANNOTATION_RED)
        }
    }
}

private fun DrawScope.drawCropOverlay(
    crop: ImageCropRect,
    fit: FittedStageRect,
    emphasizeHandles: Boolean,
) {
    val tl = fit.toCanvas(crop.left, crop.top)
    val br = fit.toCanvas(crop.right, crop.bottom)
    val cropW = (br.x - tl.x).coerceAtLeast(1f)
    val cropH = (br.y - tl.y).coerceAtLeast(1f)
    val scrim = Color.Black.copy(alpha = 0.50f)

    // Top scrim
    if (tl.y > fit.top) {
        drawRect(scrim, topLeft = Offset(fit.left, fit.top), size = Size(fit.width, tl.y - fit.top))
    }
    // Bottom scrim
    val fitBottom = fit.top + fit.height
    if (br.y < fitBottom) {
        drawRect(scrim, topLeft = Offset(fit.left, br.y), size = Size(fit.width, fitBottom - br.y))
    }
    // Left scrim
    if (tl.x > fit.left) {
        drawRect(scrim, topLeft = Offset(fit.left, tl.y), size = Size(tl.x - fit.left, cropH))
    }
    // Right scrim
    val fitRight = fit.left + fit.width
    if (br.x < fitRight) {
        drawRect(scrim, topLeft = Offset(br.x, tl.y), size = Size(fitRight - br.x, cropH))
    }

    // Crop outline
    drawRect(
        color = Color.White,
        topLeft = tl,
        size = Size(cropW, cropH),
        style = Stroke(width = if (emphasizeHandles) 2.dp.toPx() else 1.25.dp.toPx()),
    )

    // Corner handles
    val handleLen = minOf(14.dp.toPx(), cropW * 0.28f, cropH * 0.28f)
    val handleStroke = if (emphasizeHandles) 3.dp.toPx() else 2.dp.toPx()
    val corners = listOf(
        Pair(tl, Offset(1f, 1f)),
        Pair(Offset(br.x, tl.y), Offset(-1f, 1f)),
        Pair(Offset(tl.x, br.y), Offset(1f, -1f)),
        Pair(br, Offset(-1f, -1f)),
    )
    corners.forEach { (pt, dir) ->
        drawLine(Color.White, pt, Offset(pt.x + dir.x * handleLen, pt.y), strokeWidth = handleStroke, cap = StrokeCap.Round)
        drawLine(Color.White, pt, Offset(pt.x, pt.y + dir.y * handleLen), strokeWidth = handleStroke, cap = StrokeCap.Round)
    }
}
