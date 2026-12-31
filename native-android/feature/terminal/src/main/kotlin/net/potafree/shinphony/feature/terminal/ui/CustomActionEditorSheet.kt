package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.util.UUID
import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import net.potafree.shinphony.core.models.terminal.TerminalCustomActionKind
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinDestructiveButton
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinModalMaxWidth
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinSwitchControl
import net.potafree.shinphony.design.compose.ShinTextField
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window monochrome editor for creating or modifying a KeyBar custom action,
 * modeled on iOS CustomActionEditorViewController.
 * Uses ShinAdaptiveModalCard (<=560dp + Book hinge clearance) by default;
 * when embedded inline inside KeyBarReorderSheet, set [wrapInAdaptiveModal] = false.
 */
@Composable
fun CustomActionEditorSheet(
    existing: TerminalCustomAction? = null,
    onSave: (TerminalCustomAction) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    onDelete: ((String) -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    wrapInAdaptiveModal: Boolean = true,
) {
    if (wrapInAdaptiveModal) {
        ShinAdaptiveModalCard(
            maxWidth = ShinModalMaxWidth,
            bookHingeLeftDp = bookHingeLeftDp,
            bookHingeWidthDp = bookHingeWidthDp,
            onDismiss = onDismiss,
            modifier = modifier,
            cardModifier = Modifier.testTag("custom-action-editor-sheet"),
            maxHeight = 680.dp,
        ) {
            CustomActionEditorContent(
                existing = existing,
                onSave = onSave,
                onDelete = onDelete,
                onDismiss = onDismiss,
            )
        }
    } else {
        Column(
            modifier = modifier
                .fillMaxWidth()
                .testTag("custom-action-editor-sheet"),
        ) {
            CustomActionEditorContent(
                existing = existing,
                onSave = onSave,
                onDelete = onDelete,
                onDismiss = onDismiss,
            )
        }
    }
}

@Composable
private fun ColumnScope.CustomActionEditorContent(
    existing: TerminalCustomAction?,
    onSave: (TerminalCustomAction) -> Unit,
    onDelete: ((String) -> Unit)?,
    onDismiss: () -> Unit,
) {
    val palette = ShinTheme.palette
    var label by remember(existing?.id, existing?.label) { mutableStateOf(existing?.label.orEmpty()) }
    var sequence by remember(existing?.id, existing?.text) { mutableStateOf(existing?.text.orEmpty()) }
    var appendEnter by remember(existing?.id, existing?.appendEnter) {
        mutableStateOf(existing?.appendEnter ?: false)
    }

    val trimmedLabel = label.trim()
    val canSave = trimmedLabel.isNotEmpty() && sequence.isNotEmpty()
    val previewChipLabel = trimmedLabel.ifEmpty {
        stringResource(ShinStrings.CustomActionLabelPlaceholder.resourceId)
    }
    val previewCommand = sequence.ifEmpty {
        stringResource(ShinStrings.CustomActionSequencePlaceholder.resourceId)
    }

    ShinSheetHeader(
        title = stringResource(
            if (existing == null) {
                ShinStrings.CustomActionNewTitle.resourceId
            } else {
                ShinStrings.CustomActionEditTitle.resourceId
            },
        ),
        dismissLabel = stringResource(ShinStrings.TerminalCancel.resourceId),
        onDismiss = onDismiss,
    )

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .weight(1f, fill = false)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
    ) {
        // Live KeyBar chip preview strip (single clean card surface, zero nested borders).
        ShinGroupedSection(showBorder = !ShinTheme.dark) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = ShinSpacing.md.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
            ) {
                KeyBarPreviewChip(
                    label = previewChipLabel,
                    isPlaceholder = trimmedLabel.isEmpty(),
                    modifier = Modifier.testTag("custom-action-preview-chip"),
                )
                Text(
                    text = if (appendEnter && sequence.isNotEmpty()) "$previewCommand ↵" else previewCommand,
                    color = Color(if (sequence.isEmpty()) palette.tertiary else palette.secondary),
                    style = ShinTheme.typography.monoMeta.copy(fontFamily = FontFamily.Monospace),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }
        }

        // Action Label + monospace Command / Sequence fields.
        ShinTextField(
            value = label,
            onValueChange = { next ->
                label = next.take(TerminalCustomAction.MAX_LABEL_LENGTH)
            },
            label = stringResource(ShinStrings.CustomActionLabel.resourceId),
            placeholder = stringResource(ShinStrings.CustomActionLabelPlaceholder.resourceId),
            singleLine = true,
            inputTestTag = "custom-action-label-input",
        )

        ShinTextField(
            value = sequence,
            onValueChange = { next ->
                sequence = next.take(TerminalCustomAction.MAX_TEXT_LENGTH)
            },
            label = stringResource(ShinStrings.CustomActionSequence.resourceId),
            placeholder = stringResource(ShinStrings.CustomActionSequencePlaceholder.resourceId),
            singleLine = false,
            monospace = true,
            inputTestTag = "custom-action-sequence-input",
        )

        // Send Return toggle.
        ShinGroupedSection {
            ShinGroupedRow(
                title = stringResource(ShinStrings.CustomActionSendReturn.resourceId),
                leadingIcon = ShinIcons.CornerDownLeft,
                leadingIconInBadge = true,
                showChevron = false,
                trailingContent = {
                    ShinSwitchControl(
                        checked = appendEnter,
                        onCheckedChange = { appendEnter = it },
                        enforceMinTouchTarget = false,
                        modifier = Modifier.testTag("custom-action-return-switch"),
                    )
                },
                onClick = { appendEnter = !appendEnter },
            )
        }

        if (existing != null && onDelete != null) {
            ShinDestructiveButton(
                text = stringResource(ShinStrings.CustomActionDelete.resourceId),
                leadingIcon = ShinIcons.Trash,
                onClick = { onDelete(existing.id) },
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("custom-action-delete"),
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
            text = stringResource(ShinStrings.CustomActionSave.resourceId),
            leadingIcon = ShinIcons.Check,
            enabled = canSave,
            onClick = {
                val id = existing?.id ?: "custom-${UUID.randomUUID()}"
                val action = TerminalCustomAction(
                    id = id,
                    label = trimmedLabel,
                    kind = TerminalCustomActionKind.TEXT,
                    text = sequence,
                    appendEnter = appendEnter,
                ).normalized()
                onSave(action)
            },
            modifier = Modifier
                .fillMaxWidth()
                .testTag("custom-action-save"),
        )
    }
}

@Composable
private fun KeyBarPreviewChip(
    label: String,
    isPlaceholder: Boolean,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(10.dp)
    val bg = Color(if (ShinTheme.dark) palette.raised else palette.pillBackground)
    val fg = Color(if (isPlaceholder) palette.tertiary else palette.text)
    Box(
        modifier = modifier
            .defaultMinSize(minWidth = 44.dp)
            .height(36.dp)
            .clip(shape)
            .background(bg)
            .border(0.5.dp, Color(palette.hairline), shape)
            .padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = fg,
            style = ShinTheme.typography.footnote.copy(fontWeight = FontWeight.Medium),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
