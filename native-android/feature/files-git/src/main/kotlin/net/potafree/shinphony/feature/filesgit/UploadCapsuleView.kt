package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import net.potafree.shinphony.core.files.UploadCapsuleState
import net.potafree.shinphony.core.files.UploadPhase
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

private const val AUTO_DISMISS_COMPLETED_MS = 600L
private const val AUTO_DISMISS_TERMINAL_MS = 2_000L

/**
 * Pure monochrome centered pill Upload Capsule (`DESIGN.md:486-493`) designed to sit inside
 * the non-focusable KeyBar host directly above KeyBar so it tracks 120 Hz IME translation
 * and never steals focus or dismisses IME.
 *
 * Layout: left 22dp circular progress ring (2dp stroke, foreground ink), center label +
 * language-neutral byte progress, right 28dp circular close button in a 44dp hit target.
 * Auto-dismisses once on terminal phases (600ms completed, 2000ms cancelled/failed/partial).
 */
@Composable
fun UploadCapsuleView(
    state: UploadCapsuleState,
    onCancel: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    if (state.phase == UploadPhase.IDLE) return

    LaunchedEffect(state.phase, state.batchId) {
        when (state.phase) {
            UploadPhase.COMPLETED -> {
                delay(AUTO_DISMISS_COMPLETED_MS)
                onDismiss()
            }
            UploadPhase.CANCELLED,
            UploadPhase.FAILED,
            UploadPhase.PARTIAL,
            -> {
                delay(AUTO_DISMISS_TERMINAL_MS)
                onDismiss()
            }
            UploadPhase.IDLE,
            UploadPhase.PREPARING,
            UploadPhase.UPLOADING,
            -> Unit
        }
    }

    val palette = ShinTheme.palette
    val pillShape = RoundedCornerShape(999.dp)
    val borderColor = when (state.phase) {
        UploadPhase.FAILED, UploadPhase.PARTIAL -> Color(palette.danger).copy(alpha = 0.55f)
        else -> Color(palette.hairline)
    }
    val fileName = state.currentFileName?.takeIf { it.isNotBlank() } ?: state.batchId

    val headline = when (state.phase) {
        UploadPhase.PREPARING -> stringResource(ShinStrings.FilesUploadPreparing.resourceId, fileName)
        UploadPhase.UPLOADING -> {
            val pct = ((state.fraction ?: 0.0) * 100.0).roundToInt().coerceIn(0, 100)
            stringResource(ShinStrings.FilesUploadProgress.resourceId, fileName, pct)
        }
        UploadPhase.COMPLETED -> stringResource(ShinStrings.FilesUploadComplete.resourceId, fileName)
        UploadPhase.PARTIAL -> stringResource(
            ShinStrings.FilesUploadPartial.resourceId,
            state.completedRemotePaths.size,
            state.totalFiles.coerceAtLeast(state.completedRemotePaths.size),
        )
        UploadPhase.CANCELLED -> stringResource(ShinStrings.FilesUploadCancelled.resourceId)
        UploadPhase.FAILED -> stringResource(ShinStrings.FilesUploadFailed.resourceId, fileName)
        UploadPhase.IDLE -> ""
    }

    val subtitleParts = buildList {
        if (state.totalFiles > 1 && state.phase == UploadPhase.UPLOADING) {
            val idx = state.currentFileIndex.coerceIn(1, state.totalFiles)
            add("$idx/${state.totalFiles}")
        }
        state.progressLabel?.takeIf { state.phase == UploadPhase.UPLOADING }?.let { add(it) }
        state.errorDetail?.takeIf {
            it.isNotBlank() && (state.phase == UploadPhase.FAILED || state.phase == UploadPhase.PARTIAL)
        }?.let { add(it) }
    }
    val subtitle = subtitleParts.joinToString(" · ")

    val ringFraction = when (state.phase) {
        UploadPhase.COMPLETED -> 1f
        UploadPhase.UPLOADING -> (state.fraction ?: 0.0).toFloat().coerceIn(0.05f, 1f)
        UploadPhase.PREPARING -> 0.12f
        else -> 0f
    }
    val ringInk = when (state.phase) {
        UploadPhase.FAILED, UploadPhase.PARTIAL -> Color(palette.danger)
        else -> Color(palette.text)
    }
    val ringTrack = Color(palette.hairline)

    val actionDesc = stringResource(
        if (state.isActive) ShinStrings.FilesUploadCancel.resourceId else ShinStrings.TerminalClose.resourceId,
    )
    val actionTag = if (state.isActive) "upload-capsule-cancel" else "upload-capsule-dismiss"

    BoxWithConstraints(
        modifier = modifier.fillMaxWidth().focusProperties { canFocus = false },
    ) {
        val hingeRight = bookHingeLeftDp + bookHingeWidthDp
        val clearance = when {
            !hasBookHinge(maxWidth, bookHingeLeftDp, bookHingeWidthDp) -> Modifier
            bookHingeLeftDp >= maxWidth - hingeRight -> Modifier.absolutePadding(right = maxWidth - bookHingeLeftDp)
            else -> Modifier.absolutePadding(left = hingeRight)
        }
        Box(Modifier.fillMaxWidth().then(clearance), contentAlignment = Alignment.Center) {
            Row(
                modifier = Modifier
                    .widthIn(max = 360.dp)
                    .fillMaxWidth()
                    .focusProperties { canFocus = false }
                    .clip(pillShape)
                    .background(Color(palette.groupedCard))
                    .border(0.5.dp, borderColor, pillShape)
                    .padding(start = ShinSpacing.md.dp, end = 6.dp, top = 4.dp, bottom = 4.dp)
                    .testTag("upload-capsule"),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Canvas(
                    modifier = Modifier
                        .size(22.dp)
                        .testTag("upload-capsule-progress"),
                ) {
                    val strokePx = 2.dp.toPx()
                    drawArc(
                        color = ringTrack,
                        startAngle = 0f,
                        sweepAngle = 360f,
                        useCenter = false,
                        style = Stroke(width = strokePx, cap = StrokeCap.Round),
                    )
                    if (ringFraction > 0f) {
                        drawArc(
                            color = ringInk,
                            startAngle = -90f,
                            sweepAngle = 360f * ringFraction,
                            useCenter = false,
                            style = Stroke(width = strokePx, cap = StrokeCap.Round),
                        )
                    }
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(1.dp),
                ) {
                    Text(
                        text = headline,
                        color = Color(
                            if (state.phase == UploadPhase.FAILED) palette.danger else palette.text,
                        ),
                        style = ShinTheme.typography.footnote.copy(fontWeight = FontWeight.SemiBold),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (subtitle.isNotEmpty()) {
                        Text(
                            text = subtitle,
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.monoMeta,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.testTag("upload-capsule-subtitle"),
                        )
                    }
                }

                Box(
                    modifier = Modifier
                        .sizeIn(minWidth = 44.dp, minHeight = 44.dp)
                        .focusProperties { canFocus = false }
                        .semantics { contentDescription = actionDesc }
                        .clip(CircleShape)
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            role = Role.Button,
                            onClick = if (state.isActive) onCancel else onDismiss,
                        )
                        .testTag(actionTag),
                    contentAlignment = Alignment.Center,
                ) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(CircleShape)
                            .background(Color(palette.pillBackground))
                            .border(0.5.dp, Color(palette.hairline), CircleShape),
                        contentAlignment = Alignment.Center,
                    ) {
                        ShinIcon(
                            imageVector = ShinIcons.Close,
                            contentDescription = null,
                            tint = Color(palette.text),
                            size = 14.dp,
                        )
                    }
                }
            }
        }
    }
}
