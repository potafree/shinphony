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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

data class KnownHostEntryUi(
    val canonicalKey: String,
    val host: String,
    val port: Int,
    val keyType: String,
    val fingerprintSha256: String,
    val truncatedFingerprint: String,
    val trustedAtLabel: String = "",
)

fun truncateSha256Fingerprint(fingerprint: String): String {
    val trimmed = fingerprint.trim()
    if (trimmed.length <= 24) return trimmed
    return "${trimmed.take(14)}\u2026${trimmed.takeLast(6)}"
}

fun KnownHostEntry.toUi(): KnownHostEntryUi = KnownHostEntryUi(
    canonicalKey = canonicalHostKey,
    host = host,
    port = port,
    keyType = keyType.ifBlank { "ssh-host" },
    fingerprintSha256 = fingerprintSha256,
    truncatedFingerprint = truncateSha256Fingerprint(fingerprintSha256),
    trustedAtLabel = trustedAtIso.take(10),
)

/**
 * Inline monochrome Known Hosts Manager sheet matching iOS `KnownHostsViewController`
 * (single inset-grouped section with host:port, date, monospace SHA-256 fingerprint, key type,
 * 1-tap copy & inline removal confirmation; zero Material3 Dialog/Popup).
 */
@Composable
fun KnownHostsSheet(
    entries: List<KnownHostEntryUi>,
    onCopyFingerprint: (String) -> Unit,
    onRemoveHost: (String) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    var copiedKey by remember { mutableStateOf<String?>(null) }
    var pendingRemoveKey by remember { mutableStateOf<String?>(null) }

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-known-hosts-sheet"),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            SettingsTopHeader(
                title = stringResource(ShinStrings.SettingsKnownHostsTitle.resourceId),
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
                    if (entries.isEmpty()) {
                        ShinGroupedSection(
                            modifier = Modifier.testTag("known-hosts-empty"),
                        ) {
                            ShinEmptyState(
                                icon = ShinIcons.Shield,
                                title = stringResource(ShinStrings.SettingsKnownHostsTitle.resourceId),
                                subtitle = stringResource(ShinStrings.SettingsKnownHostsEmpty.resourceId),
                            )
                        }
                    } else {
                        ShinGroupedSection(
                            header = stringResource(ShinStrings.SettingsKnownHostsTitle.resourceId),
                            modifier = Modifier.testTag("settings-known-hosts-section"),
                        ) {
                            entries.forEachIndexed { index, entry ->
                                if (index > 0) ShinHairline(startIndent = ShinSpacing.lg.dp)
                                KnownHostRow(
                                    entry = entry,
                                    isCopied = copiedKey == entry.canonicalKey,
                                    onCopy = {
                                        onCopyFingerprint(entry.fingerprintSha256)
                                        copiedKey = entry.canonicalKey
                                    },
                                    onRequestRemove = { pendingRemoveKey = entry.canonicalKey },
                                )
                            }
                        }
                    }
                }
            }
        }

        val removeKey = pendingRemoveKey
        if (removeKey != null) {
            SettingsInlineConfirmOverlay(
                message = stringResource(ShinStrings.SettingsKnownHostsRemoveConfirm.resourceId),
                confirmLabel = stringResource(ShinStrings.SettingsKnownHostsRemove.resourceId),
                cancelLabel = stringResource(ShinStrings.TerminalCancel.resourceId),
                onConfirm = {
                    pendingRemoveKey = null
                    onRemoveHost(removeKey)
                },
                onCancel = { pendingRemoveKey = null },
                overlayTestTag = "known-host-remove-confirm-overlay",
                confirmTestTag = "known-host-remove-confirm-button",
                cancelTestTag = "known-host-remove-cancel-button",
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

@Composable
private fun KnownHostRow(
    entry: KnownHostEntryUi,
    isCopied: Boolean,
    onCopy: () -> Unit,
    onRequestRemove: () -> Unit,
) {
    val palette = ShinTheme.palette
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = ShinSpacing.lg.dp, vertical = 12.dp)
            .testTag("known-host-card-${entry.canonicalKey}"),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val endpointLabel = "${entry.host}:${entry.port}"
            Text(
                text = endpointLabel,
                color = Color(palette.text),
                style = ShinTheme.typography.headline,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (entry.trustedAtLabel.isNotBlank()) {
                Text(
                    text = entry.trustedAtLabel,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.footnote,
                    maxLines = 1,
                )
            }
        }

        Text(
            text = entry.fingerprintSha256,
            color = Color(palette.text),
            style = ShinTheme.typography.monoMeta,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )

        Text(
            text = entry.keyType,
            color = Color(palette.secondary),
            style = ShinTheme.typography.caption,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ShinActionPill(
                label = stringResource(
                    if (isCopied) {
                        ShinStrings.SettingsSshKeysCopied.resourceId
                    } else {
                        ShinStrings.SettingsKnownHostsCopyFp.resourceId
                    },
                ),
                icon = if (isCopied) ShinIcons.Check else ShinIcons.Copy,
                onClick = onCopy,
                modifier = Modifier.testTag("known-host-copy-${entry.canonicalKey}"),
            )
            ShinActionPill(
                label = stringResource(ShinStrings.SettingsKnownHostsRemove.resourceId),
                icon = ShinIcons.Trash,
                destructive = true,
                onClick = onRequestRemove,
                modifier = Modifier.testTag("known-host-remove-${entry.canonicalKey}"),
            )
        }
    }
}
