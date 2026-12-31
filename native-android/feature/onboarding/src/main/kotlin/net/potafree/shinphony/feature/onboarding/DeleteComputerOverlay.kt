package net.potafree.shinphony.feature.onboarding

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinDestructiveButton
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Inline monochrome server delete confirmation overlay (zero Material3 Dialog/Popup/ModalBottomSheet).
 * Matches iOS `server-delete.png` with centered danger trash emblem, crisp copy,
 * and full-width stacked destructive + cancel actions.
 */
@Composable
fun DeleteComputerOverlay(
    serverName: String,
    onConfirmDelete: () -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val dangerColor = Color(palette.danger)

    ShinAdaptiveModalCard(
        maxWidth = 420.dp,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onCancel,
        modifier = modifier.testTag("delete-computer-overlay"),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(ShinSpacing.xl.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(56.dp)
                        .clip(RoundedCornerShape(16.dp))
                        .background(dangerColor.copy(alpha = if (isDark) 0.16f else 0.10f))
                        .border(0.5.dp, dangerColor.copy(alpha = 0.28f), RoundedCornerShape(16.dp))
                        .testTag("delete-computer-icon"),
                    contentAlignment = Alignment.Center,
                ) {
                    ShinIcon(
                        imageVector = ShinIcons.Trash,
                        contentDescription = null,
                        tint = dangerColor,
                        size = 28.dp,
                    )
                }

                Text(
                    text = stringResource(ShinStrings.ServerDeleteConfirmTitle.resourceId),
                    color = Color(palette.text),
                    style = ShinTheme.typography.title2,
                    textAlign = TextAlign.Center,
                )

                Text(
                    text = stringResource(ShinStrings.ServerDeleteConfirmMessage.resourceId, serverName),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.subheadline,
                    textAlign = TextAlign.Center,
                )
            }

            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            ) {
                ShinDestructiveButton(
                    text = stringResource(ShinStrings.CommonDelete.resourceId),
                    onClick = onConfirmDelete,
                    leadingIcon = ShinIcons.Trash,
                    filled = true,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("delete-computer-confirm"),
                )
                ShinSecondaryButton(
                    text = stringResource(ShinStrings.TerminalCancel.resourceId),
                    onClick = onCancel,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("delete-computer-cancel"),
                )
            }
        }
    }
}
