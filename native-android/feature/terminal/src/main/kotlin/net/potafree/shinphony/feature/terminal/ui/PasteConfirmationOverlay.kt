package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.input.PendingPasteConfirmation
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window non-focusable monochrome confirmation card shown when PasteSafety
 * detects a multi-line or control-character unbracketed paste.
 */
@Composable
fun PasteConfirmationOverlay(
    pending: PendingPasteConfirmation,
    onConfirm: () -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
    adaptiveModal: Boolean = false,
) {
    val palette = ShinTheme.palette
    val cardShape = RoundedCornerShape(if (adaptiveModal) 20.dp else ShinRadius.card.dp)
    val previewShape = RoundedCornerShape(ShinRadius.control.dp)
    val cardBg = Color(if (ShinTheme.dark) palette.groupedCard else palette.surface)
    val warningColor = Color(palette.needsYou)
    val cardBorderColor = Color(if (adaptiveModal) palette.hairline else palette.border)

    Column(
        modifier = modifier
            .fillMaxWidth()
            .shadow(elevation = 6.dp, shape = cardShape, clip = false)
            .clip(cardShape)
            .background(cardBg)
            .border(0.5.dp, cardBorderColor, cardShape)
            .padding(ShinSpacing.lg.dp)
            .testTag("terminal-paste-confirmation-banner"),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(warningColor.copy(alpha = if (ShinTheme.dark) 0.16f else 0.11f)),
                contentAlignment = Alignment.Center,
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Warning,
                    contentDescription = null,
                    tint = warningColor,
                    size = 18.dp,
                )
            }
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = stringResource(ShinStrings.TerminalPasteConfirmTitle.resourceId, pending.lineCount),
                    color = Color(palette.text),
                    style = ShinTheme.typography.cardTitle,
                )
                Text(
                    text = stringResource(ShinStrings.TerminalPasteConfirmSubtitle.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.rowSubtitle,
                )
            }
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(previewShape)
                .background(Color(palette.pillBackground))
                .border(0.5.dp, Color(palette.hairline), previewShape)
                .padding(horizontal = ShinSpacing.md.dp, vertical = 10.dp),
        ) {
            Text(
                text = pending.previewSnippet,
                color = Color(palette.text),
                style = ShinTheme.typography.monoMeta.copy(fontFamily = FontFamily.Monospace),
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ShinSecondaryButton(
                text = stringResource(ShinStrings.TerminalCancel.resourceId),
                onClick = onCancel,
                modifier = Modifier
                    .weight(1f)
                    .testTag("paste-confirm-cancel"),
            )
            ShinPrimaryButton(
                text = stringResource(ShinStrings.TerminalPasteConfirmAction.resourceId),
                leadingIcon = ShinIcons.Paste,
                onClick = onConfirm,
                modifier = Modifier
                    .weight(1f)
                    .testTag("paste-confirm-accept"),
            )
        }
    }
}
