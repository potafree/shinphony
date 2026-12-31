package net.potafree.shinphony.feature.onboarding

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.compose.runtime.LaunchedEffect
import net.potafree.shinphony.core.models.server.OpenSshConfigParser
import net.potafree.shinphony.core.models.server.OpenSshParsedHost
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/** Convert host metadata to drafts without treating config identity paths as managed keys. */
fun List<OpenSshParsedHost>.toServerProfileDrafts(): List<ServerProfile> = map { it.toServerProfile() }

@Composable
fun OpenSshImportSheet(
    onImport: (List<OpenSshParsedHost>) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    initialText: String = "",
    onPickFile: (() -> Unit)? = null,
    defaultUsername: String = "",
    existingServers: List<ServerProfile> = emptyList(),
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    var text by rememberSaveable(initialText) { mutableStateOf(initialText.takeIf(OpenSshConfigParser::isWithinInputLimit).orEmpty()) }
    var hosts by remember { mutableStateOf(emptyList<OpenSshParsedHost>()) }
    var parsedText by remember { mutableStateOf<String?>(null) }
    var inputTooLarge by rememberSaveable(initialText) { mutableStateOf(!OpenSshConfigParser.isWithinInputLimit(initialText)) }
    val withinLimit = !inputTooLarge
    val duplicates = remember(hosts, existingServers) { OpenSshConfigParser.duplicateAliases(hosts, existingServers) }
    var excluded by rememberSaveable(initialText) { mutableStateOf(arrayListOf<String>()) }
    LaunchedEffect(text, defaultUsername) {
        val parsed = withContext(Dispatchers.Default) { OpenSshConfigParser.parse(text, defaultUsername) }
        hosts = parsed
        excluded = ArrayList(excluded.filter { name -> parsed.any { it.name == name } })
        parsedText = text
    }
    val selected = hosts.filter { it.name !in excluded && it.name !in duplicates }
    val selectable = hosts.filter { it.name !in duplicates }
    val allSelected = selectable.isNotEmpty() && selected.size == selectable.size
    val configLabel = stringResource(ShinStrings.OpensshImportPasteLabel.resourceId)

    ShinAdaptiveModalCard(
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onDismiss,
        modifier = modifier.imePadding(),
        cardModifier = Modifier.testTag("openssh-import-sheet"),
    ) {
        OnboardingSummaryHeader(
            title = stringResource(ShinStrings.OpensshImportTitle.resourceId),
            onDismiss = onDismiss,
        )
        Column(
            Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(stringResource(ShinStrings.OpensshImportSubtitle.resourceId), color = Color(palette.secondary), style = ShinTheme.typography.subheadline)
            ShinGroupedSection(header = configLabel, showBorder = !ShinTheme.dark) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val shape = RoundedCornerShape(12.dp)
                    var focused by remember { mutableStateOf(false) }
                    BasicTextField(
                        value = text,
                        onValueChange = {
                            inputTooLarge = !OpenSshConfigParser.isWithinInputLimit(it)
                            if (!inputTooLarge && it != text) {
                                text = it
                                hosts = emptyList()
                                parsedText = null
                            }
                        },
                        modifier = Modifier.fillMaxWidth().testTag("openssh-config")
                            .onFocusChanged { focused = it.isFocused }
                            .semantics { contentDescription = configLabel },
                        textStyle = ShinTheme.typography.monoMeta.copy(color = Color(palette.text)),
                        cursorBrush = SolidColor(Color(palette.text)),
                        minLines = 5,
                        maxLines = 6,
                        decorationBox = { inner ->
                            Box(
                                Modifier.fillMaxWidth().background(Color(palette.groupedBackground), shape)
                                    .border(if (focused) 1.5.dp else 0.5.dp, Color(if (focused) palette.accent else palette.border), shape).padding(12.dp),
                            ) {
                                if (text.isEmpty()) Text(
                                    stringResource(ShinStrings.OpensshImportPastePlaceholder.resourceId),
                                    color = Color(palette.tertiary),
                                    style = ShinTheme.typography.monoMeta,
                                )
                                inner()
                            }
                        },
                    )
                    if (!withinLimit) {
                        Text(stringResource(ShinStrings.OpensshImportTooLarge.resourceId), color = Color(palette.secondary))
                    }
                    if (onPickFile != null) {
                        ShinSecondaryButton(
                            text = stringResource(ShinStrings.OpensshImportPickFile.resourceId),
                            onClick = onPickFile,
                            leadingIcon = ShinIcons.FileText,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
            ShinGroupedSection(
                header = stringResource(ShinStrings.OpensshImportFoundHosts.resourceId, hosts.size),
                showBorder = !ShinTheme.dark,
            ) {
                if (hosts.isEmpty()) {
                    Text(
                        stringResource(ShinStrings.OpensshImportEmpty.resourceId),
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.subheadline,
                        modifier = Modifier.padding(16.dp),
                    )
                } else {
                    Row(
                        modifier = Modifier.fillMaxWidth().testTag("openssh-select-all")
                            .toggleable(value = allSelected, role = Role.Checkbox) {
                                excluded = if (allSelected) ArrayList(hosts.map { it.name }) else arrayListOf()
                            }.padding(horizontal = 16.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(stringResource(ShinStrings.OpensshImportSelectAll.resourceId), style = ShinTheme.typography.rowTitle, color = Color(palette.text))
                        if (allSelected) ShinIcon(ShinIcons.Check, contentDescription = null)
                    }
                    ShinHairline()
                    hosts.forEachIndexed { index, host ->
                        val checked = host.name !in excluded && host.name !in duplicates
                        val formattedHost = if (':' in host.host && !host.host.startsWith("[")) "[${host.host}]" else host.host
                        val address = "${host.username}@$formattedHost:${host.port}"
                        Row(
                            modifier = Modifier.fillMaxWidth().testTag("openssh-host-${host.name}")
                                .toggleable(value = checked, enabled = host.name !in duplicates, role = Role.Checkbox) {
                                    excluded = if (checked) ArrayList(excluded + host.name)
                                    else ArrayList(excluded - host.name)
                                }.padding(horizontal = 16.dp, vertical = 12.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(host.name, style = ShinTheme.typography.rowTitle, color = Color(palette.text))
                                Text(address, style = ShinTheme.typography.monoMeta, color = Color(palette.secondary))
                                if (host.name in duplicates) {
                                    Text(stringResource(ShinStrings.OpensshImportDuplicate.resourceId), color = Color(palette.secondary), style = ShinTheme.typography.caption)
                                }
                                val skipped = listOfNotNull(
                                    "ProxyCommand".takeIf { host.proxyCommand != null },
                                    "IdentityFile".takeIf { host.usesIdentityFile },
                                )
                                if (skipped.isNotEmpty()) {
                                    Text(stringResource(ShinStrings.OpensshImportSkippedFields.resourceId, skipped.joinToString(", ")), color = Color(palette.secondary), style = ShinTheme.typography.caption)
                                }
                                if (host.jumpChain.isNotEmpty()) {
                                    ShinBadge(text = stringResource(
                                        ShinStrings.OpensshImportViaJump.resourceId,
                                        OpenSshConfigParser.formatProxyJump(host.jumpChain),
                                    ))
                                }
                            }
                            if (checked) ShinIcon(ShinIcons.Check, contentDescription = null)
                        }
                        if (index != hosts.lastIndex) ShinHairline()
                    }
                }
            }
        }
        ShinPrimaryButton(
            text = stringResource(ShinStrings.OpensshImportAction.resourceId),
            enabled = withinLimit && parsedText == text && selected.isNotEmpty(),
            onClick = { onImport(selected) },
            modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 16.dp)
                .testTag("openssh-import-action"),
        )
    }
}


/** Allow localized titles to wrap inside narrow, hinge-separated panes. */
@Composable
internal fun OnboardingSummaryHeader(title: String, onDismiss: (() -> Unit)? = null) {
    val palette = ShinTheme.palette
    Column(Modifier.fillMaxWidth()) {
        Box(Modifier.fillMaxWidth().padding(top = 6.dp), contentAlignment = Alignment.Center) {
            Box(Modifier.size(36.dp, 4.dp).background(Color(palette.tertiary).copy(alpha = 0.36f), CircleShape))
        }
        Row(
            Modifier.fillMaxWidth().defaultMinSize(minHeight = 48.dp).padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (onDismiss != null) {
                ShinIconButton(
                    icon = ShinIcons.Close,
                    contentDescription = stringResource(ShinStrings.TerminalCancel.resourceId),
                    onClick = onDismiss,
                    elevated = true,
                    iconSize = 16.dp,
                )
            }
            Text(
                title,
                modifier = Modifier.weight(1f).padding(vertical = 8.dp, horizontal = 4.dp),
                textAlign = TextAlign.Center,
                color = Color(palette.text),
                style = ShinTheme.typography.headline,
            )
            if (onDismiss != null) Spacer(Modifier.size(48.dp))
        }
        if (onDismiss != null) ShinHairline()
    }
}
