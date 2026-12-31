package net.potafree.shinphony.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

data class PushServerStatusUi(
    val serverId: String,
    val serverName: String,
    val isRegistered: Boolean,
    val statusDetail: String? = null,
)

data class PushSetupUiState(
    val fcmConfigured: Boolean = false,
    val fcmTokenPreview: String? = null,
    val servers: List<PushServerStatusUi> = emptyList(),
    val lastActionMessage: String? = null,
    val isBusy: Boolean = false,
    val relayUrl: String = "",
    val relayRegistered: Boolean = false,
    val offlineCacheCount: Int = 0,
)

/**
 * Inline monochrome Push Registration & Local Live Update Test UI matching iOS `NotificationsViewController`
 * (zero Dialog/AlertDialog/Popup/ModalBottomSheet).
 */
@Composable
fun PushSetupSheet(
    state: PushSetupUiState,
    onRegisterServer: (String) -> Unit,
    onSendTestNotification: () -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    onRegisterRelay: ((String) -> Unit)? = null,
    onRegisterRelayWithInvite: ((relayUrl: String, invite: String) -> Unit)? = null,
    onSyncRelayInventory: (() -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    var relayUrlDraft by remember(state.relayUrl) { mutableStateOf(state.relayUrl) }
    var inviteDraft by remember { mutableStateOf("") }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-push-setup-sheet"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsPushSetupTitle.resourceId),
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
                // Honest FCM runtime status
                ShinGroupedSection(
                    header = stringResource(ShinStrings.SettingsPushFcmSection.resourceId),
                    footer = stringResource(
                        if (state.fcmConfigured) {
                            ShinStrings.SettingsPushFcmStatusReadyDesc.resourceId
                        } else {
                            ShinStrings.SettingsPushFcmStatusNotConfiguredDesc.resourceId
                        },
                    ),
                    modifier = Modifier.testTag("push-fcm-status-card"),
                ) {
                    ShinGroupedRow(
                        title = stringResource(ShinStrings.SettingsPushFcmStatusLabel.resourceId),
                        leadingIcon = ShinIcons.Bell,
                        leadingIconInBadge = true,
                        trailingContent = {
                            ShinBadge(
                                text = stringResource(
                                    if (state.fcmConfigured) {
                                        ShinStrings.SettingsPushFcmStatusReady.resourceId
                                    } else {
                                        ShinStrings.SettingsPushFcmStatusNotConfigured.resourceId
                                    },
                                ),
                                tone = if (state.fcmConfigured) ShinBadgeTone.Live else ShinBadgeTone.Neutral,
                                leadingDot = true,
                                modifier = Modifier.testTag("push-fcm-status-badge"),
                            )
                        },
                        showChevron = false,
                        showDivider = !state.fcmTokenPreview.isNullOrBlank(),
                    )

                    if (!state.fcmTokenPreview.isNullOrBlank()) {
                        ShinGroupedRow(
                            title = stringResource(ShinStrings.SettingsPushTokenLabel.resourceId),
                            leadingIcon = ShinIcons.Key,
                            leadingIconInBadge = true,
                            trailingContent = {
                                Text(
                                    text = state.fcmTokenPreview,
                                    color = Color(palette.secondary),
                                    style = ShinTheme.typography.monoMeta,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.testTag("push-fcm-token-preview"),
                                )
                            },
                            showChevron = false,
                        )
                    }
                }

                // Relay URL registration & offline inventory sync
                val effectiveRegisterRelay = onRegisterRelayWithInvite != null || onRegisterRelay != null
                if (effectiveRegisterRelay || onSyncRelayInventory != null) {
                    ShinGroupedSection(
                        header = stringResource(ShinStrings.PushRelayUrlLabel.resourceId),
                    ) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(ShinSpacing.lg.dp),
                            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                        ) {
                            if (state.relayRegistered) {
                                ShinBadge(
                                    text = stringResource(ShinStrings.PushRelayRegistered.resourceId),
                                    tone = ShinBadgeTone.Live,
                                    leadingDot = true,
                                    modifier = Modifier.testTag("push-relay-registered-badge"),
                                )
                            }
                            SettingsTextField(
                                label = stringResource(ShinStrings.PushRelayUrlLabel.resourceId),
                                value = relayUrlDraft,
                                onValueChange = { relayUrlDraft = it },
                                placeholder = stringResource(ShinStrings.PushRelayUrlHint.resourceId),
                                monospace = true,
                                leadingIcon = ShinIcons.Link,
                                keyboardOptions = KeyboardOptions(
                                    keyboardType = KeyboardType.Uri,
                                    autoCorrectEnabled = false,
                                    imeAction = ImeAction.Next,
                                ),
                                testTag = "push-relay-url-input",
                            )
                            SettingsTextField(
                                label = stringResource(ShinStrings.PushRelayInviteLabel.resourceId),
                                value = inviteDraft,
                                onValueChange = { inviteDraft = it },
                                monospace = true,
                                leadingIcon = ShinIcons.Key,
                                keyboardOptions = KeyboardOptions(
                                    keyboardType = KeyboardType.Ascii,
                                    autoCorrectEnabled = false,
                                    imeAction = ImeAction.Done,
                                ),
                                testTag = "push-relay-invite-input",
                            )
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                            ) {
                                if (effectiveRegisterRelay) {
                                    ShinSecondaryButton(
                                        text = stringResource(ShinStrings.PushRelayRegister.resourceId),
                                        leadingIcon = ShinIcons.Link,
                                        onClick = {
                                            val url = relayUrlDraft.trim()
                                            val inv = inviteDraft.trim()
                                            if (onRegisterRelayWithInvite != null) {
                                                onRegisterRelayWithInvite(url, inv)
                                            } else {
                                                onRegisterRelay?.invoke(url)
                                            }
                                        },
                                        enabled = !state.isBusy && relayUrlDraft.isNotBlank(),
                                        modifier = Modifier
                                            .weight(1f)
                                            .testTag("push-relay-register-button"),
                                    )
                                }
                                if (onSyncRelayInventory != null) {
                                    ShinSecondaryButton(
                                        text = stringResource(ShinStrings.PushRelaySyncInventory.resourceId),
                                        leadingIcon = ShinIcons.Refresh,
                                        onClick = onSyncRelayInventory,
                                        enabled = !state.isBusy,
                                        modifier = Modifier
                                            .weight(1f)
                                            .testTag("push-relay-sync-button"),
                                    )
                                }
                            }
                        }
                    }
                }

                // Local E2E notification + Live Update + Pulse Widget test
                ShinGroupedSection(
                    header = stringResource(ShinStrings.SettingsPushTestSection.resourceId),
                    footer = stringResource(ShinStrings.SettingsPushTestDesc.resourceId),
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(ShinSpacing.lg.dp),
                        verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                    ) {
                        ShinPrimaryButton(
                            text = stringResource(ShinStrings.SettingsPushSendTestAction.resourceId),
                            leadingIcon = ShinIcons.Bell,
                            onClick = onSendTestNotification,
                            enabled = !state.isBusy,
                            modifier = Modifier
                                .fillMaxWidth()
                                .testTag("push-send-test-notification"),
                        )
                        if (!state.lastActionMessage.isNullOrBlank()) {
                            Text(
                                text = state.lastActionMessage,
                                color = Color(palette.secondary),
                                style = ShinTheme.typography.footnote,
                                modifier = Modifier.testTag("push-last-action-message"),
                            )
                        }
                    }
                }

                // Saved servers SSH push key registration
                if (state.servers.isEmpty()) {
                    ShinGroupedSection(
                        header = stringResource(ShinStrings.SettingsPushServersSection.resourceId),
                        modifier = Modifier.testTag("push-servers-empty"),
                    ) {
                        ShinEmptyState(
                            icon = ShinIcons.Computer,
                            title = stringResource(ShinStrings.SettingsPushNoServersTitle.resourceId),
                            subtitle = stringResource(ShinStrings.SettingsPushNoServersMessage.resourceId),
                            compact = true,
                        )
                    }
                } else {
                    ShinGroupedSection(
                        header = stringResource(ShinStrings.SettingsPushServersSection.resourceId),
                    ) {
                        state.servers.forEachIndexed { index, server ->
                            if (index > 0) ShinHairline(startIndent = ShinSpacing.lg.dp)
                            PushServerRow(
                                server = server,
                                enabled = !state.isBusy,
                                onRegister = { onRegisterServer(server.serverId) },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PushServerRow(
    server: PushServerStatusUi,
    enabled: Boolean,
    onRegister: () -> Unit,
) {
    val palette = ShinTheme.palette
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = ShinSpacing.lg.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            ShinStatusDot(
                tone = if (server.isRegistered) ShinStatusTone.Live else ShinStatusTone.Idle,
                size = 7.dp,
            )
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = server.serverName,
                    color = Color(palette.text),
                    style = ShinTheme.typography.rowTitle,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (!server.statusDetail.isNullOrBlank()) {
                    Text(
                        text = server.statusDetail,
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.rowSubtitle,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            ShinBadge(
                text = stringResource(
                    if (server.isRegistered) {
                        ShinStrings.SettingsPushServerRegistered.resourceId
                    } else {
                        ShinStrings.SettingsPushServerNotRegistered.resourceId
                    },
                ),
                tone = if (server.isRegistered) ShinBadgeTone.Live else ShinBadgeTone.Neutral,
                modifier = Modifier.testTag("push-server-status-${server.serverId}"),
            )
        }

        ShinSecondaryButton(
            text = stringResource(ShinStrings.SettingsPushRegisterViaSsh.resourceId),
            leadingIcon = ShinIcons.Key,
            onClick = onRegister,
            enabled = enabled,
            modifier = Modifier
                .fillMaxWidth()
                .testTag("push-register-server-${server.serverId}"),
        )
    }
}
