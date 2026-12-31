package net.potafree.shinphony.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

data class DeviceSshKeyUi(
    val alias: String,
    val algorithm: String,
    val openSshPublicKey: String,
    val fingerprintSha256: String,
    val hardwareBackingLabel: String,
    val serverNames: List<String>,
    val canDelete: Boolean = false,
    val keyId: String = alias,
)

/**
 * Inline monochrome Device SSH Public Key Manager sheet matching iOS `DeviceKeyListViewController`
 * (zero Dialog/AlertDialog/Popup/ModalBottomSheet).
 */
@Composable
fun SshKeysSheet(
    keys: List<DeviceSshKeyUi>,
    onCopyPublicKey: (String) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    onImportKey: (() -> Unit)? = null,
    onGenerateKey: (() -> Unit)? = null,
    onOpenKeyDetail: ((String) -> Unit)? = null,
    showBackButton: Boolean = true,
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    var copiedAlias by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-ssh-keys-sheet"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsSshKeysTitle.resourceId),
            onBack = onBack,
            backTestTag = "settings-subsheet-back",
            showBackButton = showBackButton,
            trailingActions = {
                if (onImportKey != null) {
                    ShinIconButton(
                        icon = ShinIcons.Plus,
                        contentDescription = stringResource(ShinStrings.SettingsSshKeyImport.resourceId),
                        onClick = onImportKey,
                        elevated = true,
                    )
                }
            },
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
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Text(
                    text = stringResource(ShinStrings.SettingsSshKeysSubtitle.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.footnote,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )

                if (onImportKey != null || onGenerateKey != null) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                    ) {
                        if (onImportKey != null) {
                            ShinSecondaryButton(
                                text = stringResource(ShinStrings.SettingsSshKeyImport.resourceId),
                                leadingIcon = ShinIcons.Paperclip,
                                onClick = onImportKey,
                                modifier = Modifier
                                    .weight(1f)
                                    .testTag("ssh-keys-import-button"),
                            )
                        }
                        if (onGenerateKey != null) {
                            ShinSecondaryButton(
                                text = stringResource(ShinStrings.SettingsSshKeyGenerate.resourceId),
                                leadingIcon = ShinIcons.Key,
                                onClick = onGenerateKey,
                                modifier = Modifier
                                    .weight(1f)
                                    .testTag("ssh-keys-generate-button"),
                            )
                        }
                    }
                }

                if (keys.isEmpty()) {
                    ShinGroupedSection(
                        modifier = Modifier.testTag("ssh-keys-empty"),
                    ) {
                        ShinEmptyState(
                            icon = ShinIcons.Key,
                            title = stringResource(ShinStrings.SettingsSshKeysEmptyTitle.resourceId),
                            subtitle = stringResource(ShinStrings.SettingsSshKeysEmptyMessage.resourceId),
                            primaryActionLabel = onImportKey?.let { stringResource(ShinStrings.SettingsSshKeyImport.resourceId) },
                            onPrimaryAction = onImportKey,
                            primaryActionIcon = ShinIcons.Plus,
                        )
                    }
                } else {
                    keys.forEach { keyItem ->
                        val isCopied = copiedAlias == keyItem.keyId
                        DeviceSshKeyCard(
                            keyItem = keyItem,
                            isCopied = isCopied,
                            onCopy = {
                                onCopyPublicKey(keyItem.openSshPublicKey)
                                copiedAlias = keyItem.keyId
                            },
                            onOpenDetail = onOpenKeyDetail?.let { handler -> { handler(keyItem.keyId) } },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun DeviceSshKeyCard(
    keyItem: DeviceSshKeyUi,
    isCopied: Boolean,
    onCopy: () -> Unit,
    onOpenDetail: (() -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val keyPreviewShape = RoundedCornerShape(10.dp)
    val badgeTone = if (keyItem.hardwareBackingLabel.equals("StrongBox", ignoreCase = true)) {
        ShinBadgeTone.Live
    } else {
        ShinBadgeTone.Neutral
    }

    ShinGroupedSection(
        modifier = Modifier.testTag("ssh-key-card-${keyItem.alias}"),
    ) {
        ShinGroupedRow(
            title = keyItem.alias,
            subtitle = keyItem.algorithm,
            leadingIcon = ShinIcons.Key,
            leadingIconInBadge = true,
            trailingContent = {
                ShinBadge(
                    text = keyItem.hardwareBackingLabel,
                    tone = badgeTone,
                    modifier = Modifier.testTag("ssh-key-badge-${keyItem.alias}"),
                )
            },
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
                    text = stringResource(ShinStrings.SettingsSshKeysFingerprintLabel.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.caption,
                )
                Text(
                    text = keyItem.fingerprintSha256,
                    color = Color(palette.text),
                    style = ShinTheme.typography.monoMeta,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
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
                        .clip(keyPreviewShape)
                        .background(Color(palette.pillBackground))
                        .border(0.5.dp, Color(palette.hairline), keyPreviewShape)
                        .padding(horizontal = 10.dp, vertical = 8.dp),
                ) {
                    Text(
                        text = keyItem.openSshPublicKey,
                        color = Color(palette.text),
                        style = ShinTheme.typography.monoMeta,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = stringResource(ShinStrings.SettingsSshKeysServersLabel.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.caption,
                )
                val serversText = if (keyItem.serverNames.isNotEmpty()) {
                    keyItem.serverNames.joinToString(" \u00B7 ")
                } else {
                    stringResource(ShinStrings.SettingsSshKeysServersNone.resourceId)
                }
                Text(
                    text = serversText,
                    color = Color(palette.text),
                    style = ShinTheme.typography.rowSubtitle,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            ShinPrimaryButton(
                text = stringResource(
                    if (isCopied) {
                        ShinStrings.SettingsSshKeysCopied.resourceId
                    } else {
                        ShinStrings.SettingsSshKeysCopyPublicKey.resourceId
                    },
                ),
                leadingIcon = if (isCopied) ShinIcons.Check else ShinIcons.Copy,
                onClick = onCopy,
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("ssh-key-copy-${keyItem.alias}"),
            )

            if (isCopied) {
                Text(
                    text = stringResource(ShinStrings.SettingsSshKeysCopiedNotice.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.footnote,
                    modifier = Modifier.testTag("ssh-key-copied-${keyItem.alias}"),
                )
            }
        }

        if (onOpenDetail != null) {
            ShinHairline(startIndent = ShinSpacing.lg.dp)
            SettingsNavRow(
                title = stringResource(ShinStrings.SettingsSshKeyDetailTitle.resourceId),
                leadingIcon = ShinIcons.Info,
                onClick = onOpenDetail,
                testTag = "ssh-key-detail-${keyItem.alias}",
            )
        }
    }
}
