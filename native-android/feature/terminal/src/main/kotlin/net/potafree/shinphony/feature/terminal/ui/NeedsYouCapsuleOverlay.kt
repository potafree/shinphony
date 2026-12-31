package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

data class NeedsYouAlert(
    val sessionId: String,
    val title: String,
    val summary: String = "",
)

private val SWIPE_UP_DISMISS_THRESHOLD = 24.dp

/**
 * Compact floating glass/surface capsule matching iOS terminal-capsule.png & NeedsYouCapsuleViewController.swift 1:1.
 * Layout: circular agent mark + amber 6dp dot + headline + optional 1-line preview + trailing chevron-right.
 * Whole-capsule tap jumps to the needs-you session; swipe up (dy < -24dp) dismisses cleanly.
 * Purely reactive to StateFlow — zero polling.
 */
@Composable
fun NeedsYouCapsuleOverlay(
    alert: NeedsYouAlert,
    onJumpToSession: (String) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    if (bookHingeLeftDp > 0.dp && bookHingeWidthDp > 0.dp) {
        BoxWithConstraints(
            modifier = modifier.fillMaxWidth(),
        ) {
            val hingeRight = (bookHingeLeftDp + bookHingeWidthDp).coerceAtMost(maxWidth)
            val hasHinge = bookHingeLeftDp < maxWidth && hingeRight < maxWidth
            val leftPaneWidth = bookHingeLeftDp
            val rightPaneWidth = (maxWidth - hingeRight).coerceAtLeast(0.dp)
            val paneMargin = ShinSpacing.lg.dp
            val clearance = when {
                !hasHinge -> Modifier.padding(horizontal = paneMargin)
                rightPaneWidth >= leftPaneWidth -> Modifier.absolutePadding(
                    left = hingeRight + paneMargin,
                    right = paneMargin,
                )
                else -> Modifier.absolutePadding(
                    left = paneMargin,
                    right = (maxWidth - bookHingeLeftDp) + paneMargin,
                )
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .then(clearance),
                contentAlignment = Alignment.TopCenter,
            ) {
                NeedsYouCapsuleContent(
                    alert = alert,
                    onJumpToSession = onJumpToSession,
                    onDismiss = onDismiss,
                )
            }
        }
    } else {
        NeedsYouCapsuleContent(
            alert = alert,
            onJumpToSession = onJumpToSession,
            onDismiss = onDismiss,
            modifier = modifier,
        )
    }
}

@Composable
private fun NeedsYouCapsuleContent(
    alert: NeedsYouAlert,
    onJumpToSession: (String) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val pillShape = CircleShape
    val capsuleBg = Color(if (ShinTheme.dark) palette.surface else palette.groupedCard).copy(
        alpha = if (ShinTheme.dark) 0.90f else 0.96f,
    )
    val borderColor = Color(palette.border)
    val dismissLabel = stringResource(ShinStrings.TerminalNeedsYouDismiss.resourceId)
    val dismissThresholdPx = with(LocalDensity.current) { SWIPE_UP_DISMISS_THRESHOLD.toPx() }
    var dragOffsetPx by remember(alert.sessionId) { mutableFloatStateOf(0f) }
    val monogram = remember(alert.title) { deriveAgentMonogram(alert.title) }

    Row(
        modifier = modifier
            .widthIn(max = 360.dp)
            .defaultMinSize(minHeight = 48.dp)
            .graphicsLayer {
                translationY = dragOffsetPx.coerceIn(-dismissThresholdPx * 1.5f, 0f)
            }
            .testTag("terminal-needs-you-capsule")
            .shadow(elevation = 8.dp, shape = pillShape, clip = false)
            .clip(pillShape)
            .background(capsuleBg)
            .border(0.5.dp, borderColor, pillShape)
            .semantics(mergeDescendants = true) {
                customActions = listOf(
                    CustomAccessibilityAction(label = dismissLabel) {
                        onDismiss()
                        true
                    },
                )
            }
            .pointerInput(alert.sessionId, dismissThresholdPx, onDismiss) {
                var totalDy = 0f
                detectVerticalDragGestures(
                    onDragStart = {
                        totalDy = 0f
                        dragOffsetPx = 0f
                    },
                    onVerticalDrag = { change, dragAmount ->
                        totalDy += dragAmount
                        if (totalDy < 0f) {
                            change.consume()
                            dragOffsetPx = totalDy
                        }
                    },
                    onDragEnd = {
                        if (totalDy < -dismissThresholdPx) {
                            dragOffsetPx = 0f
                            onDismiss()
                        } else {
                            dragOffsetPx = 0f
                        }
                    },
                    onDragCancel = {
                        totalDy = 0f
                        dragOffsetPx = 0f
                    },
                )
            }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                role = Role.Button,
                onClick = { onJumpToSession(alert.sessionId) },
            )
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(24.dp)
                .clip(CircleShape)
                .border(0.5.dp, borderColor, CircleShape)
                .testTag("needs-you-agent-mark"),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = monogram,
                color = Color(palette.text),
                style = ShinTheme.typography.caption.copy(fontWeight = FontWeight.Medium),
                maxLines = 1,
                overflow = TextOverflow.Clip,
            )
        }

        Column(
            modifier = Modifier.weight(1f, fill = false),
            verticalArrangement = Arrangement.spacedBy(1.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                ShinStatusDot(
                    tone = ShinStatusTone.NeedsYou,
                    size = 6.dp,
                    showRing = false,
                    modifier = Modifier.testTag("needs-you-status-dot"),
                )
                Text(
                    text = stringResource(ShinStrings.TerminalNeedsYouCapsule.resourceId, alert.title),
                    color = Color(palette.text),
                    style = ShinTheme.typography.subheadline.copy(fontWeight = FontWeight.SemiBold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (alert.summary.isNotBlank()) {
                Text(
                    text = alert.summary,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.footnote,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        ShinIcon(
            imageVector = ShinIcons.ChevronRight,
            contentDescription = null,
            tint = Color(palette.secondary),
            size = 15.dp,
            modifier = Modifier.testTag("needs-you-chevron"),
        )
    }
}

private fun deriveAgentMonogram(title: String): String {
    val cleaned = title.trim().filter { it.isLetterOrDigit() }
    if (cleaned.isEmpty()) return "SH"
    return cleaned.take(2).uppercase()
}
