package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import kotlinx.coroutines.CancellationException
import net.potafree.shinphony.core.models.HerdrHelperNode
import net.potafree.shinphony.core.models.SessionState
import net.potafree.shinphony.design.compose.*
import net.potafree.shinphony.l10n.ShinStrings

private data class HelperTreeItem(
    val node: HerdrHelperNode,
    val parents: List<HerdrHelperNode>,
)

/** Render parent-first even when snapshots arrive out of order. Orphans and cycles remain visible. */
private fun helperTree(helpers: List<HerdrHelperNode>): List<HelperTreeItem> {
    val byId = helpers.associateBy { it.id }
    val children = byId.values.groupBy { it.parentId }
    val visited = mutableSetOf<String>()
    val result = mutableListOf<HelperTreeItem>()
    fun visit(node: HerdrHelperNode, parents: List<HerdrHelperNode>) {
        if (!visited.add(node.id)) return
        result.add(HelperTreeItem(node, parents))
        children[node.id].orEmpty().forEach { visit(it, parents + node) }
    }
    byId.values.filter { it.parentId !in byId }.forEach { visit(it, emptyList()) }
    byId.values.forEach { visit(it, emptyList()) }
    return result
}

/** In-window helper viewer. All snapshots and remote actions are supplied by the owning session. */
@Composable
fun HerdrHelpersSheet(
    helpers: List<HerdrHelperNode>,
    modifier: Modifier = Modifier,
    initialSelectionId: String? = null,
    onSelect: (HerdrHelperNode) -> Unit = {},
    onJumpToSession: (HerdrHelperNode) -> Unit = {},
    onSendMessage: suspend (HerdrHelperNode, String) -> Boolean = { _, _ -> false },
    onDismiss: () -> Unit = {},
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val tree = remember(helpers) { helperTree(helpers) }
    val palette = ShinTheme.palette
    var selectedId by rememberSaveable { mutableStateOf(initialSelectionId) }
    var draft by rememberSaveable { mutableStateOf("") }
    var draftOwner by rememberSaveable { mutableStateOf<String?>(null) }
    var sending by remember { mutableStateOf(false) }
    var sendFailed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val send: (HerdrHelperNode, String) -> Unit = { node, message ->
        if (!sending) {
            sending = true
            sendFailed = false
            scope.launch {
                try {
                    val sent = onSendMessage(node, message)
                    if (draftOwner == node.id) {
                        if (sent && draft.trim() == message) draft = ""
                        sendFailed = !sent
                    }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    if (draftOwner == node.id) sendFailed = true
                } finally {
                    sending = false
                }
            }
        }
    }

    BoxWithConstraints(modifier.fillMaxSize().background(Color(palette.groupedBackground))) {
        val book = hasBookHinge(maxWidth, bookHingeLeftDp, bookHingeWidthDp)
        val split = book || maxWidth >= 700.dp
        val selected = tree.firstOrNull { it.node.id == selectedId }
            ?: if (split) tree.firstOrNull() else null
        val choose: (HerdrHelperNode) -> Unit = { node ->
            if (draftOwner != node.id) {
                draft = ""
                sendFailed = false
            }
            selectedId = node.id
            onSelect(node)
        }
        val selectedDraft = draft.takeIf { draftOwner == selected?.node?.id }.orEmpty()
        val changeDraft: (String) -> Unit = { value ->
            draftOwner = selected?.node?.id
            draft = value
        }
        if (split) {
            val treeWidth = if (book) bookHingeLeftDp else (maxWidth * 0.40f).coerceIn(280.dp, 360.dp)
            Row(Modifier.fillMaxSize()) {
                HelperListPane(tree, selected?.node?.id, choose, onDismiss,
                    Modifier.width(treeWidth).fillMaxHeight().clipToBounds())
                FilesGitPaneDivider(book, bookHingeWidthDp)
                HelperDetailPane(selected, selectedDraft, changeDraft, onJumpToSession,
                    send, sending, sendFailed,
                    onBack = null, modifier = Modifier.weight(1f).fillMaxHeight().clipToBounds())
            }
        } else if (selected != null) {
            HelperDetailPane(selected, selectedDraft, changeDraft, onJumpToSession,
                send, sending, sendFailed,
                onBack = { selectedId = null }, modifier = Modifier.fillMaxSize())
        } else {
            HelperListPane(tree, null, choose, onDismiss, Modifier.fillMaxSize())
        }
    }
}

@Composable
private fun HelperListPane(
    tree: List<HelperTreeItem>,
    selectedId: String?,
    onSelect: (HerdrHelperNode) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier,
) {
    val palette = ShinTheme.palette
    Column(modifier.testTag("herdr-helper-tree")) {
        ShinSheetHeader(title = stringResource(ShinStrings.HelpersSheetTitle.resourceId),
            onDismiss = onDismiss, dismissContentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
            showHandle = false)
        if (tree.isEmpty()) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                Text(text = stringResource(ShinStrings.HelpersEmpty.resourceId),
                    color = Color(palette.secondary), style = ShinTheme.typography.body,
                    modifier = Modifier.padding(16.dp).testTag("herdr-empty"))
            }
        } else {
            Text(text = stringResource(ShinStrings.HelperCount.resourceId, tree.size),
                color = Color(palette.secondary), style = ShinTheme.typography.footnote,
                modifier = Modifier.padding(start = 16.dp, top = 16.dp, bottom = 8.dp))
            LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(tree, key = { it.node.id }) { item ->
                    HelperSheetRow(item, item.node.id == selectedId, { onSelect(item.node) })
                }
            }
        }
    }
}

@Composable
private fun HelperSheetRow(item: HelperTreeItem, selected: Boolean, onClick: () -> Unit) {
    val node = item.node
    val palette = ShinTheme.palette
    val indentation = (item.parents.size.coerceAtMost(5) * 14).dp
    val shape = RoundedCornerShape(14.dp)
    val selectionBorder = if (selected) Modifier.border(1.dp, Color(palette.border), shape) else Modifier
    Row(
        Modifier.fillMaxWidth()
            .padding(start = indentation)
            .clip(shape)
            .background(Color(if (selected) palette.raised else palette.groupedCard))
            .then(selectionBorder)
            .shinPointerHover()
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { this.selected = selected }
            .testTag("herdr-helper-${node.id}")
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(text = node.name, style = ShinTheme.typography.headline, color = Color(palette.text),
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(text = node.address, style = ShinTheme.typography.monoMeta, color = Color(palette.secondary))
                node.role?.takeIf { it.isNotBlank() }?.let { ShinBadge(text = it, modifier = Modifier.weight(1f, fill = false)) }
            }
            HelperStatus(node.status)
            if (item.parents.isNotEmpty()) {
                Text(text = item.parents.joinToString(" / ") { it.address },
                    style = ShinTheme.typography.caption, color = Color(palette.secondary),
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            node.lastMessage?.takeIf { it.isNotBlank() }?.let {
                Text(text = it, style = ShinTheme.typography.rowSubtitle, color = Color(palette.secondary),
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        ShinIcon(imageVector = ShinIcons.ChevronRight, contentDescription = null,
            size = 14.dp, tint = Color(palette.secondary))
    }
}

@Composable
private fun HelperStatus(status: SessionState) {
    val tone = when (status) {
        SessionState.WORKING, SessionState.DONE -> ShinStatusTone.Live
        SessionState.NEEDS_YOU -> ShinStatusTone.NeedsYou
        SessionState.ERROR -> ShinStatusTone.Danger
        SessionState.IDLE, SessionState.UNKNOWN -> ShinStatusTone.Idle
    }
    val description = when (status) {
        SessionState.WORKING -> stringResource(ShinStrings.HomeWorking.resourceId)
        SessionState.NEEDS_YOU -> stringResource(ShinStrings.HomeNeedsYou.resourceId)
        SessionState.DONE -> stringResource(ShinStrings.TerminalDone.resourceId)
        SessionState.IDLE -> stringResource(ShinStrings.MonitorLivePausedIdle.resourceId)
        SessionState.ERROR -> stringResource(ShinStrings.NotifyPreviewGenericError.resourceId)
        SessionState.UNKNOWN -> null
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        ShinStatusDot(tone = tone)
        if (description != null) {
            Text(text = description, style = ShinTheme.typography.caption, color = Color(ShinTheme.palette.secondary))
        }
    }
}

@Composable
private fun HelperDetailPane(
    item: HelperTreeItem?,
    draft: String,
    onDraftChange: (String) -> Unit,
    onJump: (HerdrHelperNode) -> Unit,
    onSend: (HerdrHelperNode, String) -> Unit,
    sending: Boolean,
    sendFailed: Boolean,
    onBack: (() -> Unit)?,
    modifier: Modifier,
) {
    val palette = ShinTheme.palette
    Column(modifier.testTag("herdr-transcript-pane").background(Color(palette.groupedBackground))) {
        if (onBack != null) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                ShinIconButton(icon = ShinIcons.Back, contentDescription = stringResource(ShinStrings.SettingsBack.resourceId),
                    onClick = onBack, modifier = Modifier.testTag("herdr-back"))
                Text(text = stringResource(ShinStrings.HelpersSheetTitle.resourceId),
                    style = ShinTheme.typography.headline, color = Color(palette.text))
            }
            ShinHairline()
        }
        if (item == null) {
            Box(Modifier.fillMaxSize().padding(16.dp), contentAlignment = Alignment.Center) {
                Text(text = stringResource(ShinStrings.HelpersSelectPrompt.resourceId),
                    style = ShinTheme.typography.body, color = Color(palette.secondary))
            }
            return
        }
        val node = item.node
        Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            ShinGroupedSection {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(text = node.name, style = ShinTheme.typography.title2, color = Color(palette.text))
                    HelperStatus(node.status)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(text = node.address, style = ShinTheme.typography.monoMeta, color = Color(palette.secondary))
                        node.role?.takeIf { it.isNotBlank() }?.let { ShinBadge(text = it) }
                    }
                    if (item.parents.isNotEmpty()) {
                        Text(text = stringResource(ShinStrings.HelpersLineageParent.resourceId),
                            style = ShinTheme.typography.caption, color = Color(palette.secondary))
                        Text(text = item.parents.joinToString(" / ") { "${it.name} (${it.address})" },
                            style = ShinTheme.typography.rowSubtitle, color = Color(palette.text))
                    }
                    node.lastMessage?.takeIf { it.isNotBlank() }?.let {
                        Text(text = it, style = ShinTheme.typography.body, color = Color(palette.secondary))
                    }
                    ShinActionPill(label = stringResource(ShinStrings.HelpersJumpSession.resourceId),
                        onClick = { onJump(node) }, modifier = Modifier.testTag("herdr-jump"))
                }
            }
            ShinGroupedSection(header = stringResource(ShinStrings.VoicePreviewRaw.resourceId)) {
                Text(text = node.transcriptPreview ?: stringResource(ShinStrings.HcHistoryEmpty.resourceId),
                    color = Color(palette.text), style = ShinTheme.typography.monoMeta,
                    modifier = Modifier.fillMaxWidth().padding(16.dp))
            }
        }
        ShinHairline()
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val sendLabel = stringResource(ShinStrings.HelpersSendMessage.resourceId)
            ShinTextField(value = draft, onValueChange = onDraftChange, label = sendLabel,
                singleLine = false, modifier = Modifier.heightIn(max = 136.dp), inputTestTag = "herdr-message-input")
            if (sendFailed) {
                Text(stringResource(ShinStrings.HelpersSendFailed.resourceId), color = Color(palette.secondary),
                    style = ShinTheme.typography.footnote, modifier = Modifier.testTag("herdr-send-failed"))
            }
            ShinActionPill(label = sendLabel, enabled = draft.isNotBlank() && !sending, selected = true,
                onClick = { onSend(node, draft.trim()) }, modifier = Modifier.align(Alignment.End).testTag("herdr-send"))
        }
    }
}
