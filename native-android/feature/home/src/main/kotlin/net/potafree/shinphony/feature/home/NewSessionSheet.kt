package net.potafree.shinphony.feature.home

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.NewSessionDraft
import net.potafree.shinphony.core.models.NewSessionPreset
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.sessions.RemoteShellPlatform
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinTextField
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.design.compose.shinPointerHover
import net.potafree.shinphony.l10n.ShinStrings

/** Compose a directory change followed by the chosen tool. Custom commands are user-entered shell text. */
fun buildNewSessionCommand(
    draft: NewSessionDraft,
    platform: ServerPlatform? = null,
    windowsCmdShell: Boolean = false,
): String {
    val command = when (draft.preset) {
        NewSessionPreset.SHELL -> ""
        NewSessionPreset.CLAUDE -> "claude"
        NewSessionPreset.CODEX -> "codex"
        NewSessionPreset.CUSTOM -> draft.customCommand.trim()
    }
    val directory = draft.directory
    if (directory.isBlank()) return command
    if (platform == ServerPlatform.WINDOWS) {
        val change = "Set-Location -LiteralPath ${RemoteShellPlatform.psQuote(directory)}"
        val script = if (command.isEmpty()) change else "$change; $command"
        return if (windowsCmdShell) RemoteShellPlatform.powerShellCommand(script, interactive = true)
        else script
    }
    // A positional pathname beginning with "-" must not become an option to cd.
    val path = if (directory.startsWith("-")) "./$directory" else directory
    val change = "cd '${path.replace("'", "'\\''")}'"
    return if (command.isEmpty()) change else "$change && $command"
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun NewSessionSheet(
    servers: List<ServerProfile>,
    onStart: (NewSessionDraft) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    recentDirectories: List<String> = emptyList(),
    initialDraft: NewSessionDraft? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    var serverId by rememberSaveable { mutableStateOf(initialDraft?.serverId ?: servers.firstOrNull()?.id.orEmpty()) }
    val server = servers.firstOrNull { it.id == serverId }
    var directory by rememberSaveable { mutableStateOf(initialDraft?.directory ?: server?.workspacePath.orEmpty()) }
    var preset by rememberSaveable { mutableStateOf(initialDraft?.preset ?: NewSessionPreset.SHELL) }
    var customCommand by rememberSaveable { mutableStateOf(initialDraft?.customCommand.orEmpty()) }
    var title by rememberSaveable { mutableStateOf(initialDraft?.title.orEmpty()) }
    val canStart = server != null && (preset != NewSessionPreset.CUSTOM || customCommand.isNotBlank())
    val labels = listOf(
        ShinStrings.NewSessionToolShell,
        ShinStrings.NewSessionToolClaude,
        ShinStrings.NewSessionToolCodex,
        ShinStrings.NewSessionToolCustom,
    )

    ShinAdaptiveModalCard(
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onDismiss,
        modifier = modifier.imePadding(),
        cardModifier = Modifier.testTag("new-session-sheet"),
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.NewSessionTitle.resourceId),
            onDismiss = onDismiss,
            dismissContentDescription = stringResource(ShinStrings.TerminalCancel.resourceId),
        )
        Column(
            Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            ShinGroupedSection(header = stringResource(ShinStrings.NewSessionComputer.resourceId), showBorder = !ShinTheme.dark) {
                if (servers.isEmpty()) {
                    Text(
                        stringResource(ShinStrings.HomeNoComputersTitle.resourceId),
                        color = Color(ShinTheme.palette.secondary),
                        style = ShinTheme.typography.subheadline,
                        modifier = Modifier.padding(16.dp),
                    )
                }
                servers.forEachIndexed { index, profile ->
                    val selected = server?.id == profile.id
                    ShinGroupedRow(
                        title = profile.name,
                        subtitle = profile.address,
                        modifier = Modifier.semantics { this.selected = selected },
                        leadingIcon = ShinIcons.Computer,
                        showDivider = index < servers.lastIndex,
                        trailingContent = {
                            if (selected) ShinIcon(ShinIcons.Check, contentDescription = null)
                        },
                        onClick = {
                            if (server?.id != profile.id) {
                                serverId = profile.id
                                directory = profile.workspacePath.orEmpty()
                            }
                        },
                    )
                }
            }
            ShinGroupedSection(showBorder = !ShinTheme.dark) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    ShinTextField(
                        value = directory,
                        onValueChange = { directory = it },
                        label = stringResource(ShinStrings.NewSessionDirectory.resourceId),
                        placeholder = stringResource(ShinStrings.NewSessionDirectoryPlaceholder.resourceId),
                        leadingIcon = ShinIcons.Folder,
                        monospace = true,
                        inputTestTag = "new-session-directory",
                    )
                    if (recentDirectories.any { it.isNotBlank() }) {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            recentDirectories.filter { it.isNotBlank() }.distinct().forEach { path ->
                                ShinActionPill(label = path, onClick = { directory = path })
                            }
                        }
                    }
                }
            }
            ShinGroupedSection(header = stringResource(ShinStrings.NewSessionTool.resourceId), showBorder = !ShinTheme.dark) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    // Wrapping pills preserve all localized labels on narrow panes and at large font scales.
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        NewSessionPreset.entries.forEach { option ->
                            PresetPill(
                                label = stringResource(labels[option.ordinal].resourceId),
                                selected = option == preset,
                                onClick = { preset = option },
                            )
                        }
                    }
                    if (preset == NewSessionPreset.CUSTOM) {
                        ShinTextField(
                            value = customCommand,
                            onValueChange = { customCommand = it },
                            label = stringResource(ShinStrings.NewSessionToolCustom.resourceId),
                            placeholder = stringResource(ShinStrings.NewSessionCommandPlaceholder.resourceId),
                            monospace = true,
                            inputTestTag = "new-session-command",
                        )
                    }
                }
            }
            ShinGroupedSection(showBorder = !ShinTheme.dark) {
                ShinTextField(
                    value = title,
                    onValueChange = { title = it },
                    label = stringResource(ShinStrings.NewSessionLabelOptional.resourceId),
                    modifier = Modifier.padding(12.dp),
                    inputTestTag = "new-session-label",
                )
            }
        }
        ShinPrimaryButton(
            text = stringResource(ShinStrings.NewSessionStart.resourceId),
            enabled = canStart,
            onClick = {
                server?.let {
                    onStart(NewSessionDraft(
                        it.id, directory, preset,
                        if (preset == NewSessionPreset.CUSTOM) customCommand.trim() else "",
                        title.trim(),
                    ))
                }
            },
            modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 16.dp)
                .clip(CircleShape).testTag("new-session-start"),
        )
    }
}


/** A neutral filled selection chip, sized independently of the other localized labels. */
@Composable
private fun PresetPill(label: String, selected: Boolean, onClick: () -> Unit) {
    val palette = ShinTheme.palette
    Box(
        modifier = Modifier.defaultMinSize(minHeight = 48.dp)
            .clip(CircleShape).selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .shinPointerHover(shape = CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        val fill = if (selected) Modifier.background(Color(palette.accentSubtle), CircleShape)
        else Modifier.border(0.5.dp, Color(palette.hairline), CircleShape)
        Row(
            modifier = fill.padding(horizontal = 12.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (selected) ShinIcon(ShinIcons.Check, contentDescription = null, size = 14.dp)
            Text(
                label,
                color = Color(if (selected) palette.text else palette.secondary),
                style = ShinTheme.typography.footnote.copy(
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                ),
            )
        }
    }
}
