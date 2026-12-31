package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.hcformat.HcDocumentSegment
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window monochrome sheet matching iOS terminal-hc-inspect-sheet.png,
 * rendering structured HcMessageFormatter output with a high-contrast Copy CTA.
 */
@Composable
fun ReadMessageSheet(
    segments: List<HcDocumentSegment>,
    onCopyMessage: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    adaptiveModal: Boolean = false,
) {
    val palette = ShinTheme.palette
    val sheetShape = if (adaptiveModal) {
        RoundedCornerShape(20.dp)
    } else {
        RoundedCornerShape(topStart = ShinRadius.sheet.dp, topEnd = ShinRadius.sheet.dp)
    }
    val sheetBg = Color(palette.groupedBackground)
    val borderMod = if (adaptiveModal || !ShinTheme.dark) {
        Modifier.border(0.5.dp, Color(palette.hairline), sheetShape)
    } else {
        Modifier
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(max = 620.dp)
            .clip(sheetShape)
            .background(sheetBg)
            .then(borderMod)
            .testTag("terminal-read-message-sheet"),
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.TerminalReadMessageTitle.resourceId),
            actionLabel = stringResource(ShinStrings.TerminalDone.resourceId),
            onAction = onDismiss,
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            if (segments.isEmpty()) {
                ShinGroupedSection {
                    ShinEmptyState(
                        icon = ShinIcons.MessageSquare,
                        title = stringResource(ShinStrings.TerminalReadMessageTitle.resourceId),
                        subtitle = stringResource(ShinStrings.TerminalReadMessageEmpty.resourceId),
                        compact = true,
                    )
                }
            } else {
                segments.forEach { segment ->
                    when (segment) {
                        is HcDocumentSegment.HcMessage -> {
                            ShinGroupedSection(showBorder = true) {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(ShinSpacing.lg.dp),
                                    verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                                    ) {
                                        ShinBadge(
                                            text = stringResource(ShinStrings.TerminalReadMessageHcLabel.resourceId),
                                        )
                                        if (segment.message.sender.isNotBlank()) {
                                            Text(
                                                text = stringResource(
                                                    ShinStrings.TerminalReadMessageSender.resourceId,
                                                    segment.message.sender,
                                                ),
                                                color = Color(palette.text),
                                                style = ShinTheme.typography.cardTitle,
                                            )
                                        }
                                    }
                                    Text(
                                        text = segment.message.body,
                                        color = Color(palette.text),
                                        style = ShinTheme.typography.callout,
                                    )
                                }
                            }
                            if (segment.message.reach.isNotBlank()) {
                                ShinGroupedSection {
                                    ShinGroupedRow(
                                        title = stringResource(
                                            ShinStrings.TerminalReadMessageReach.resourceId,
                                            segment.message.reach,
                                        ),
                                        leadingIcon = ShinIcons.Info,
                                        leadingIconInBadge = true,
                                    )
                                }
                            }
                        }
                        is HcDocumentSegment.Plain -> {
                            if (segment.text.isNotBlank()) {
                                ShinGroupedSection(
                                    header = stringResource(ShinStrings.TerminalReadMessagePlainLabel.resourceId),
                                    showBorder = true,
                                ) {
                                    Text(
                                        text = segment.text.trim(),
                                        color = Color(palette.text),
                                        style = ShinTheme.typography.monoMeta.copy(
                                            fontFamily = FontFamily.Monospace,
                                        ),
                                        modifier = Modifier.padding(ShinSpacing.lg.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }

            ShinPrimaryButton(
                text = stringResource(ShinStrings.TerminalReadMessageCopy.resourceId),
                leadingIcon = ShinIcons.Copy,
                onClick = onCopyMessage,
                enabled = segments.isNotEmpty(),
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("read-message-copy-button"),
            )
        }
    }
}
