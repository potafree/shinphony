package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window monochrome KeyBar settings & reorder sheet matching iOS terminal-keybar-settings.png.
 * Preserves KeyBarConfig invariants (Ctrl & Alt anchored at MODIFIER_SLOT = 3, max 3 pinned right).
 */
@Composable
fun KeyBarReorderSheet(
    config: KeyBarConfig,
    onMoveAction: (fromIndex: Int, toIndex: Int) -> Unit,
    onResetDefault: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    adaptiveModal: Boolean = false,
    customActions: List<TerminalCustomAction> = config.customActions,
    onSaveCustomAction: ((TerminalCustomAction) -> Unit)? = null,
    onDeleteCustomAction: ((String) -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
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
    val normalized = remember(config) { config.withNormalized() }
    var editingCustomAction by remember { mutableStateOf<TerminalCustomAction?>(null) }
    var creatingCustomAction by remember { mutableStateOf(false) }

    if (creatingCustomAction || editingCustomAction != null) {
        Column(
            modifier = modifier
                .fillMaxWidth()
                .heightIn(max = 680.dp)
                .clip(sheetShape)
                .background(sheetBg)
                .then(borderMod),
        ) {
            CustomActionEditorSheet(
                existing = editingCustomAction,
                onSave = { action ->
                    onSaveCustomAction?.invoke(action)
                    creatingCustomAction = false
                    editingCustomAction = null
                },
                onDelete = onDeleteCustomAction?.let { deleteCallback ->
                    { id ->
                        deleteCallback(id)
                        creatingCustomAction = false
                        editingCustomAction = null
                    }
                },
                onDismiss = {
                    creatingCustomAction = false
                    editingCustomAction = null
                },
                bookHingeLeftDp = bookHingeLeftDp,
                bookHingeWidthDp = bookHingeWidthDp,
                wrapInAdaptiveModal = false,
            )
        }
        return
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(max = 640.dp)
            .clip(sheetShape)
            .background(sheetBg)
            .then(borderMod)
            .testTag("terminal-keybar-reorder-sheet"),
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.TerminalKeyBarReorderTitle.resourceId),
            dismissContentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
            onDismiss = onDismiss,
            actionLabel = stringResource(ShinStrings.TerminalDone.resourceId),
            onAction = onDismiss,
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            ShinGroupedSection(
                header = stringResource(ShinStrings.TerminalKeyBarPinnedSection.resourceId),
            ) {
                normalized.pinnedActions.forEachIndexed { index, action ->
                    ShinGroupedRow(
                        title = keyBarSettingsLabel(action),
                        leadingIcon = keyBarIconFor(action) ?: ShinIcons.Keyboard,
                        leadingIconInBadge = true,
                        showDivider = index < normalized.pinnedActions.lastIndex,
                        modifier = Modifier.testTag("pinned-${action.rawValue}"),
                    )
                }
            }

            if (onSaveCustomAction != null || customActions.isNotEmpty()) {
                ShinGroupedSection(
                    header = stringResource(ShinStrings.CustomActionNewTitle.resourceId),
                ) {
                    customActions.forEachIndexed { index, action ->
                        ShinGroupedRow(
                            title = action.label,
                            subtitle = action.detail,
                            leadingIcon = ShinIcons.Code,
                            leadingIconInBadge = true,
                            showChevron = onSaveCustomAction != null,
                            showDivider = index < customActions.lastIndex || onSaveCustomAction != null,
                            onClick = if (onSaveCustomAction != null) {
                                {
                                    creatingCustomAction = false
                                    editingCustomAction = action
                                }
                            } else {
                                null
                            },
                            modifier = Modifier.testTag("keybar-custom-action-${action.id}"),
                        )
                    }
                    if (onSaveCustomAction != null) {
                        ShinGroupedRow(
                            title = stringResource(ShinStrings.CustomActionAdd.resourceId),
                            leadingIcon = ShinIcons.Plus,
                            leadingIconInBadge = true,
                            showChevron = false,
                            onClick = {
                                editingCustomAction = null
                                creatingCustomAction = true
                            },
                            modifier = Modifier.testTag("keybar-add-custom-action"),
                        )
                    }
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.xs.dp)) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = ShinSpacing.lg.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    androidx.compose.material3.Text(
                        text = stringResource(ShinStrings.TerminalKeyBarScrollableSection.resourceId),
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.sectionHeader,
                    )
                    ShinActionPill(
                        label = stringResource(ShinStrings.TerminalKeyBarReset.resourceId),
                        icon = ShinIcons.Refresh,
                        onClick = onResetDefault,
                        modifier = Modifier.testTag("keybar-reset-default"),
                    )
                }

                ShinGroupedSection {
                    normalized.actions.forEachIndexed { index, action ->
                        ShinGroupedRow(
                            title = keyBarSettingsLabel(action),
                            showDivider = index < normalized.actions.lastIndex,
                            trailingContent = {
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    ReorderDirectionButton(
                                        icon = ShinIcons.ArrowUp,
                                        description = stringResource(ShinStrings.TerminalKeyBarMoveUp.resourceId),
                                        enabled = index > 0,
                                        testTag = "reorder-up-${action.rawValue}",
                                        onClick = { onMoveAction(index, index - 1) },
                                    )
                                    ReorderDirectionButton(
                                        icon = ShinIcons.ArrowDown,
                                        description = stringResource(ShinStrings.TerminalKeyBarMoveDown.resourceId),
                                        enabled = index < normalized.actions.lastIndex,
                                        testTag = "reorder-down-${action.rawValue}",
                                        onClick = { onMoveAction(index, index + 1) },
                                    )
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun keyBarSettingsLabel(action: TerminalAccessoryAction): String = when (action) {
    TerminalAccessoryAction.SPACE,
    TerminalAccessoryAction.PASTE,
    TerminalAccessoryAction.ATTACH,
    TerminalAccessoryAction.SWITCHER,
    TerminalAccessoryAction.VOICE,
    -> localizedActionLabel(action)
    else -> action.label
}

@Composable
private fun ReorderDirectionButton(
    icon: ImageVector,
    description: String,
    enabled: Boolean,
    testTag: String,
    onClick: () -> Unit,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(10.dp)
    val fg = Color(if (enabled) palette.text else palette.tertiary)
    Box(
        modifier = Modifier
            .testTag(testTag)
            .defaultMinSize(minWidth = 40.dp, minHeight = 40.dp)
            .semantics { contentDescription = description }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fg),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(shape)
                .background(Color(palette.pillBackground))
                .border(0.5.dp, Color(palette.hairline), shape),
            contentAlignment = Alignment.Center,
        ) {
            ShinIcon(
                imageVector = icon,
                contentDescription = null,
                tint = fg,
                size = 15.dp,
            )
        }
    }
}
