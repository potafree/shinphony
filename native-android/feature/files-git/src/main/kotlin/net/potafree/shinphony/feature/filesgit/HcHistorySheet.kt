package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.security.MessageDigest
import java.text.DateFormat
import java.time.Instant
import java.util.Date
import net.potafree.shinphony.core.hcformat.HcDocumentSegment
import net.potafree.shinphony.core.hcformat.HcMessageFormatter
import net.potafree.shinphony.core.models.HcHistoryEntry
import net.potafree.shinphony.design.compose.*
import net.potafree.shinphony.l10n.ShinStrings

private val hcOpeningTag = Regex("""^<hc(?:\s+[A-Za-z_][A-Za-z0-9_-]*=(?:"[^"]*"|'[^']*'))*\s*/?>""")
private val hcAttribute = Regex("""([A-Za-z_][A-Za-z0-9_-]*)=(?:"([^"]*)"|'([^']*)')""")

/**
 * Extract complete HC messages using the installed formatter backend. Only the metadata
 * absent from HcParsedMessage is read from its already-validated opening tag.
 * Missing timestamps are represented by zero. HC read is oldest-first; show the newest
 * messages first and count identical occurrences from the newest boundary.
 */
fun parseHcHistoryChunk(rawChunk: String): List<HcHistoryEntry> {
    val occurrences = mutableMapOf<String, Int>()
    return HcMessageFormatter.parseDocument(rawChunk)
        .filterIsInstance<HcDocumentSegment.HcMessage>()
        .asReversed()
        .map { segment ->
            val message = segment.message
            val raw = message.raw
            val opening = hcOpeningTag.find(raw)?.value.orEmpty()
            val attributes = hcAttribute.findAll(opening).associate { match ->
                match.groupValues[1] to HcMessageFormatter.cleanForCopy(
                    match.groups[2]?.value ?: match.groupValues[3],
                ).text
            }
            val rawBody = if (opening.endsWith("/>")) "" else
                raw.substring(opening.length, raw.length - "</hc>".length)
            val digest = MessageDigest.getInstance("SHA-256").digest(raw.toByteArray(Charsets.UTF_8))
                .joinToString("") { "%02x".format(it) }
            val occurrence = occurrences.getOrDefault(digest, 0)
            occurrences[digest] = occurrence + 1
            HcHistoryEntry(
                id = "$digest-$occurrence",
                sender = message.sender,
                recipient = attributes["to"].orEmpty(),
                kind = attributes["kind"].orEmpty(),
                timestampMs = parseHistoryTimestamp(attributes["timestamp"] ?: attributes["ts"] ?: attributes["time"]),
                rawText = raw,
                cleanedText = HcMessageFormatter.cleanForCopy(rawBody).text,
            )
        }
}

private fun parseHistoryTimestamp(value: String?): Long {
    if (value == null) return 0L
    value.toLongOrNull()?.let { return if (it in 1..9_999_999_999L) it * 1000 else it.coerceAtLeast(0) }
    return runCatching { Instant.parse(value).toEpochMilli() }.getOrDefault(0L)
}

/** The owner supplies newest-first pages and in-flight state; tapping the footer requests a single older page. */
@Composable
fun HcHistorySheet(
    entries: List<HcHistoryEntry>,
    modifier: Modifier = Modifier,
    hasMore: Boolean = false,
    isLoadingOlder: Boolean = false,
    onLoadOlder: () -> Unit = {},
    onCopyClean: ((String) -> Unit)? = null,
    onDismiss: () -> Unit = {},
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val clipboard = LocalClipboardManager.current
    var senderFilter by rememberSaveable { mutableStateOf<String?>(null) }
    val senders = remember(entries) { entries.map { it.sender }.distinct().filter { it.isNotBlank() } }
    val selectedSender = senderFilter?.takeIf { it in senders }
    val filtered = remember(entries, selectedSender) {
        entries.filter { selectedSender == null || selectedSender == it.sender }
    }
    // Equal raw messages can legitimately occur in separate pages. Keep their list keys distinct.
    val keyedEntries = remember(filtered) {
        val counts = mutableMapOf<String, Int>()
        filtered.map { entry ->
            val count = counts.getOrDefault(entry.id, 0)
            counts[entry.id] = count + 1
            (if (count == 0) entry.id else "${entry.id}:$count") to entry
        }
    }

    ShinBookPane(
        modifier = modifier.background(Color(palette.groupedBackground)),
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(Modifier.widthIn(max = ShinReadableWidth).fillMaxWidth().fillMaxHeight()
            .clipToBounds().testTag("hc-history-sheet")) {
            ShinSheetHeader(title = stringResource(ShinStrings.HcHistoryTitle.resourceId),
                onDismiss = onDismiss, dismissContentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                showHandle = false)
            if (senders.isNotEmpty()) {
                LazyRow(contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    item {
                        ShinActionPill(label = stringResource(ShinStrings.HcHistoryFilterAll.resourceId),
                            onClick = { senderFilter = null }, selected = selectedSender == null,
                            modifier = Modifier.testTag("hc-filter-all"))
                    }
                    itemsIndexed(senders, key = { _, sender -> sender }) { _, sender ->
                        ShinActionPill(label = sender, onClick = { senderFilter = sender },
                            selected = selectedSender == sender, modifier = Modifier.testTag("hc-filter-$sender"))
                    }
                }
            }
            if (filtered.isEmpty()) {
                Box(Modifier.weight(1f).fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                    Text(text = stringResource(ShinStrings.HcHistoryEmpty.resourceId),
                        color = Color(palette.secondary), style = ShinTheme.typography.body)
                }
            } else {
                LazyColumn(Modifier.weight(1f).fillMaxWidth(),
                    contentPadding = PaddingValues(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    itemsIndexed(keyedEntries, key = { _, item -> item.first }) { _, item ->
                        HcHistoryCard(item.first, item.second) { text ->
                            if (onCopyClean != null) onCopyClean(text) else clipboard.setText(AnnotatedString(text))
                        }
                    }
                }
            }
            if (hasMore) {
                ShinHairline()
                Box(Modifier.fillMaxWidth().padding(12.dp), contentAlignment = Alignment.Center) {
                    ShinActionPill(label = stringResource(ShinStrings.HcHistoryLoadOlder.resourceId),
                        onClick = onLoadOlder, enabled = !isLoadingOlder, modifier = Modifier.testTag("hc-load-older"))
                }
            }
        }
    }
}

@Composable
private fun HcHistoryCard(key: String, entry: HcHistoryEntry, onCopy: (String) -> Unit) {
    val palette = ShinTheme.palette
    var expanded by rememberSaveable(key) { mutableStateOf(entry.isExpanded) }
    var bodyOverflows by remember(entry.cleanedText) { mutableStateOf(false) }
    ShinGroupedSection(modifier = Modifier.testTag("hc-entry-$key")) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(text = entry.sender.ifBlank { stringResource(ShinStrings.TerminalReadMessageHcLabel.resourceId) },
                    style = ShinTheme.typography.headline, color = Color(palette.text), modifier = Modifier.weight(1f))
                if (entry.kind.isNotBlank()) ShinBadge(text = entry.kind)
            }
            if (entry.timestampMs > 0L || entry.recipient.isNotBlank()) {
                val timestamp = if (entry.timestampMs > 0L) remember(entry.timestampMs) {
                    DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(entry.timestampMs))
                } else ""
                Text(text = listOf(entry.recipient, timestamp).filter { it.isNotBlank() }.joinToString(" · "),
                    color = Color(palette.secondary), style = ShinTheme.typography.monoMeta)
            }
            Text(text = entry.cleanedText, color = Color(palette.text), style = ShinTheme.typography.body,
                maxLines = if (expanded) Int.MAX_VALUE else 3, overflow = TextOverflow.Ellipsis,
                onTextLayout = { if (!expanded) bodyOverflows = it.hasVisualOverflow })
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                if (bodyOverflows || expanded) {
                    ShinIconButton(
                        icon = if (expanded) ShinIcons.ChevronUpDown else ShinIcons.ChevronDown,
                        contentDescription = stringResource(ShinStrings.TerminalReadMessageTitle.resourceId),
                        onClick = { expanded = !expanded },
                        modifier = Modifier.testTag("hc-expand-$key").semantics { selected = expanded },
                    )
                }
                Spacer(Modifier.weight(1f))
                ShinActionPill(label = stringResource(ShinStrings.HcHistoryCopyClean.resourceId),
                    onClick = { onCopy(entry.cleanedText) }, modifier = Modifier.testTag("hc-copy-$key"), icon = ShinIcons.Copy)
            }
        }
    }
}
