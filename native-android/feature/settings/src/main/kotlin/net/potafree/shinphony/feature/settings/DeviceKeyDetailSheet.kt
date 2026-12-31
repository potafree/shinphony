package net.potafree.shinphony.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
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
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinDestructiveButton
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Inline monochrome Device SSH Key detail view: label, algorithm, SHA-256 fingerprint,
 * StrongBox/TEE backing, copy public key, rename, and inline delete confirmation.
 */
@Composable
fun DeviceKeyDetailSheet(
    keyItem: DeviceSshKeyUi,
    onCopyPublicKey: (String) -> Unit,
    onRename: (alias: String, newLabel: String) -> Unit,
    onDelete: (alias: String) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    var copied by remember { mutableStateOf(false) }
    var renameDraft by remember(keyItem.keyId, keyItem.alias) { mutableStateOf("") }
    var confirmingDelete by remember { mutableStateOf(false) }
    val previewShape = RoundedCornerShape(10.dp)
    val badgeTone = if (keyItem.hardwareBackingLabel.equals("StrongBox", ignoreCase = true)) {
        ShinBadgeTone.Live
    } else {
        ShinBadgeTone.Neutral
    }

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-key-detail-sheet"),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            SettingsTopHeader(
                title = stringResource(ShinStrings.SettingsSshKeyDetailTitle.resourceId),
                onBack = onBack,
                backTestTag = "settings-subsheet-back",
            )
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(scrollState),
                contentAlignment = Alignment.TopCenter,
            ) {
                Column(
                    modifier = Modifier
                        .widthIn(max = SettingsReadableMaxWidth)
                        .fillMaxWidth()
                        .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
                    verticalArrangement = Arrangement.spacedBy(20.dp),
                ) {
                    ShinGroupedSection {
                        ShinGroupedRow(
                            title = keyItem.alias,
                            subtitle = keyItem.algorithm,
                            leadingIcon = ShinIcons.Key,
                            leadingIconInBadge = true,
                            trailingContent = {
                                ShinBadge(
                                    text = keyItem.hardwareBackingLabel,
                                    tone = badgeTone,
                                )
                            },
                            showChevron = false,
                            showDivider = true,
                        )
                        ShinGroupedRow(
                            title = stringResource(ShinStrings.SettingsSshKeyBacking.resourceId),
                            value = keyItem.hardwareBackingLabel,
                            leadingIcon = ShinIcons.Shield,
                            leadingIconInBadge = true,
                            showChevron = false,
                            showDivider = true,
                        )
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = ShinSpacing.lg.dp, vertical = 12.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = stringResource(ShinStrings.SettingsSshKeyFingerprint.resourceId),
                                    color = Color(palette.secondary),
                                    style = ShinTheme.typography.caption,
                                )
                                Text(
                                    text = keyItem.fingerprintSha256,
                                    color = Color(palette.text),
                                    style = ShinTheme.typography.monoMeta,
                                )
                            }

                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(
                                    text = stringResource(ShinStrings.SettingsSshKeysPublicKeyLabel.resourceId),
                                    color = Color(palette.secondary),
                                    style = ShinTheme.typography.caption,
                                )
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(previewShape)
                                        .background(Color(palette.pillBackground))
                                        .border(0.5.dp, Color(palette.hairline), previewShape)
                                        .padding(10.dp),
                                ) {
                                    Text(
                                        text = keyItem.openSshPublicKey,
                                        color = Color(palette.text),
                                        style = ShinTheme.typography.monoMeta,
                                    )
                                }
                            }

                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = stringResource(ShinStrings.SettingsSshKeysServersLabel.resourceId),
                                    color = Color(palette.secondary),
                                    style = ShinTheme.typography.caption,
                                )
                                Text(
                                    text = if (keyItem.serverNames.isNotEmpty()) {
                                        keyItem.serverNames.joinToString(" \u00B7 ")
                                    } else {
                                        stringResource(ShinStrings.SettingsSshKeysServersNone.resourceId)
                                    },
                                    color = Color(palette.text),
                                    style = ShinTheme.typography.rowSubtitle,
                                )
                            }

                            ShinPrimaryButton(
                                text = stringResource(
                                    if (copied) {
                                        ShinStrings.SettingsSshKeysCopied.resourceId
                                    } else {
                                        ShinStrings.SettingsSshKeysCopyPublicKey.resourceId
                                    },
                                ),
                                leadingIcon = if (copied) ShinIcons.Check else ShinIcons.Copy,
                                onClick = {
                                    onCopyPublicKey(keyItem.openSshPublicKey)
                                    copied = true
                                },
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .testTag("key-detail-copy-button"),
                            )
                        }
                    }

                    ShinGroupedSection(
                        header = stringResource(ShinStrings.SettingsSshKeyRename.resourceId),
                    ) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(ShinSpacing.lg.dp),
                            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                        ) {
                            SettingsTextField(
                                label = stringResource(ShinStrings.SettingsSshKeyRename.resourceId),
                                value = renameDraft,
                                onValueChange = { renameDraft = it },
                                placeholder = keyItem.alias,
                                leadingIcon = ShinIcons.Edit,
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                                testTag = "key-detail-rename-input",
                            )
                            ShinSecondaryButton(
                                text = stringResource(ShinStrings.SettingsSshKeyRename.resourceId),
                                leadingIcon = ShinIcons.Check,
                                onClick = {
                                    val next = renameDraft.trim()
                                    if (next.isNotEmpty()) {
                                        onRename(keyItem.keyId, next)
                                    }
                                },
                                enabled = renameDraft.trim().isNotEmpty(),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .testTag("key-detail-rename-button"),
                            )
                        }
                    }

                    if (keyItem.canDelete) {
                        ShinDestructiveButton(
                            text = stringResource(ShinStrings.SettingsSshKeyDelete.resourceId),
                            leadingIcon = ShinIcons.Trash,
                            onClick = { confirmingDelete = true },
                            modifier = Modifier
                                .fillMaxWidth()
                                .testTag("key-detail-delete-button"),
                        )
                    }
                }
            }
        }

        if (confirmingDelete) {
            SettingsInlineConfirmOverlay(
                message = stringResource(ShinStrings.SettingsSshKeyDeleteConfirm.resourceId),
                confirmLabel = stringResource(ShinStrings.SettingsSshKeyDelete.resourceId),
                cancelLabel = stringResource(ShinStrings.TerminalCancel.resourceId),
                onConfirm = {
                    confirmingDelete = false
                    onDelete(keyItem.keyId)
                },
                onCancel = { confirmingDelete = false },
                overlayTestTag = "key-detail-delete-confirm-overlay",
                confirmTestTag = "key-detail-delete-confirm-button",
                cancelTestTag = "key-detail-delete-cancel-button",
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}
