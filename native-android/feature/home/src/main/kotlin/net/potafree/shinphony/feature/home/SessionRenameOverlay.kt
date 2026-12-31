package net.potafree.shinphony.feature.home

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinTextField
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window Session Rename overlay (`Box`, NEVER `Dialog` or `Popup`).
 * Prefilled by [net.potafree.shinphony.core.routing.HomeRenameResolver] with Name-First display title.
 */
@Composable
fun SessionRenameOverlay(
    activeRename: ActiveRenameSession,
    onDraftChange: (String) -> Unit,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val canSave = SessionTitleSanitizer.sanitize(activeRename.draftTitle) != null

    ShinAdaptiveModalCard(
        maxWidth = 420.dp,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onDismiss,
        modifier = modifier.testTag("session-rename-overlay"),
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.HomeRenameSession.resourceId),
            showHandle = false,
            showBottomHairline = true,
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            ShinTextField(
                value = activeRename.draftTitle,
                onValueChange = onDraftChange,
                label = stringResource(ShinStrings.HomeRenamePlaceholder.resourceId),
                placeholder = stringResource(ShinStrings.HomeRenamePlaceholder.resourceId),
                leadingIcon = ShinIcons.Edit,
                singleLine = true,
                inputTestTag = "session-rename-input",
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ShinSecondaryButton(
                    text = stringResource(ShinStrings.TerminalCancel.resourceId),
                    onClick = onDismiss,
                    modifier = Modifier
                        .weight(1f)
                        .testTag("session-rename-cancel"),
                )
                ShinPrimaryButton(
                    text = stringResource(ShinStrings.CommonSave.resourceId),
                    onClick = onConfirm,
                    enabled = canSave,
                    modifier = Modifier
                        .weight(1f)
                        .testTag("session-rename-save"),
                )
            }
        }
    }
}
