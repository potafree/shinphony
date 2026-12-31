package net.potafree.shinphony.feature.home

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.routing.QuickSwitcherPeer
import net.potafree.shinphony.core.routing.QuickSwitcherState
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.design.compose.shinPointerHover
import net.potafree.shinphony.design.compose.shinSecondaryClick
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window Quick Switcher sheet (`Box`, NEVER `Popup`, `Dialog`, or `ModalBottomSheet`).
 * Matches iOS `home-session-switcher.png` 1:1:
 * - Search bar pill + grouped `Recent` and per-computer sections.
 * - Clean compact rows with ZERO inline buttons and trailing Checkmark ONLY on current session.
 * - Tap = switch; Long-press = Context Menu `[Open, Rename, Close (destructive)]` + semantics customActions.
 */
@Composable
fun QuickSwitcherOverlay(
    state: QuickSwitcherState,
    thumbnails: Map<String, HomeSnapshotThumbnail>,
    nowMs: Long,
    onSelectPeer: (String) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    onRenamePeer: ((QuickSwitcherPeer) -> Unit)? = null,
    onClosePeer: ((QuickSwitcherPeer) -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    var searchQuery by remember { mutableStateOf("") }

    val crossFadeProgress = state.crossFade?.progress(nowMs)
    val overlayAlpha = crossFadeProgress?.let { 0.85f + 0.15f * it } ?: 1f
    val overlayScale = crossFadeProgress?.let { 0.985f + 0.015f * it } ?: 1f

    val filteredPeers = remember(state.peers, searchQuery) {
        val q = searchQuery.trim()
        if (q.isEmpty()) {
            state.peers
        } else {
            state.peers.filter { peer ->
                peer.title.contains(q, ignoreCase = true) ||
                    peer.hostName.contains(q, ignoreCase = true) ||
                    (peer.harness?.contains(q, ignoreCase = true) == true)
            }
        }
    }

    val recentPeers = remember(filteredPeers, searchQuery) {
        if (searchQuery.isNotBlank() || filteredPeers.size < 3) {
            emptyList()
        } else {
            filteredPeers
                .filterNot { it.isCurrent }
                .sortedWith(
                    compareByDescending<QuickSwitcherPeer> { it.needsYou }
                        .thenByDescending { it.isConnected }
                        .thenByDescending { it.lastFocusedMs },
                )
                .take(4)
        }
    }

    val groupedByHost = remember(filteredPeers) {
        val order = LinkedHashMap<String, MutableList<QuickSwitcherPeer>>()
        filteredPeers.forEach { peer ->
            val key = peer.hostName.ifBlank { "" }
            order.getOrPut(key) { mutableListOf() }.add(peer)
        }
        order.entries.toList()
    }

    ShinAdaptiveModalCard(
        maxWidth = 480.dp,
        maxHeight = 640.dp,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onDismiss,
        modifier = modifier.testTag("quick-switcher-overlay"),
        cardModifier = Modifier.graphicsLayer {
            alpha = overlayAlpha
            scaleX = overlayScale
            scaleY = overlayScale
        },
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.HomeQuickSwitcher.resourceId),
            showHandle = true,
            showBottomHairline = true,
            trailingAction = {
                ShinIconButton(
                    icon = ShinIcons.Close,
                    contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                    onClick = onDismiss,
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("quick-switcher-close"),
                )
            },
            modifier = Modifier.testTag("quick-switcher-header"),
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            // Search pill matching iOS home-session-switcher.png
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = 44.dp)
                    .clip(CircleShape)
                    .background(Color(palette.pillBackground))
                    .border(0.5.dp, Color(palette.hairline), CircleShape)
                    .padding(horizontal = 14.dp, vertical = 10.dp)
                    .testTag("quick-switcher-search"),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Search,
                    contentDescription = null,
                    tint = Color(palette.secondary),
                    size = 18.dp,
                )
                Box(modifier = Modifier.weight(1f)) {
                    if (searchQuery.isEmpty()) {
                        Text(
                            text = stringResource(R.string.home_search_sessions),
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.body,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    BasicTextField(
                        value = searchQuery,
                        onValueChange = { searchQuery = it },
                        singleLine = true,
                        textStyle = ShinTheme.typography.body.copy(color = Color(palette.text)),
                        cursorBrush = SolidColor(Color(palette.text)),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }

            if (filteredPeers.isEmpty()) {
                ShinGroupedSection(
                    showBorder = !isDark,
                    modifier = Modifier.testTag("quick-switcher-list-section"),
                ) {
                    ShinEmptyState(
                        icon = ShinIcons.Layers,
                        title = stringResource(ShinStrings.EmptyTitle.resourceId),
                        subtitle = stringResource(ShinStrings.EmptyMessage.resourceId),
                        compact = true,
                    )
                }
            } else {
                if (recentPeers.isNotEmpty()) {
                    ShinGroupedSection(
                        header = stringResource(R.string.home_recent_section),
                        showBorder = !isDark,
                        modifier = Modifier.testTag("quick-switcher-recent-section"),
                    ) {
                        recentPeers.forEachIndexed { index, peer ->
                            QuickSwitcherPeerRow(
                                peer = peer,
                                isHighlighted = peer.id == state.highlightedPeerId,
                                showHostInSubtitle = true,
                                showDivider = index < recentPeers.lastIndex,
                                rowTag = "quick-switcher-recent-${peer.id}",
                                onClick = { onSelectPeer(peer.id) },
                                onRename = onRenamePeer?.let { cb -> { cb(peer) } },
                                onClose = onClosePeer?.let { cb -> { cb(peer) } },
                            )
                        }
                    }
                }

                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("quick-switcher-list-section"),
                    verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
                ) {
                    groupedByHost.forEach { (hostName, hostPeers) ->
                        ShinGroupedSection(
                            header = hostName.takeIf { it.isNotEmpty() },
                            showBorder = !isDark,
                        ) {
                            hostPeers.forEachIndexed { index, peer ->
                                QuickSwitcherPeerRow(
                                    peer = peer,
                                    isHighlighted = peer.id == state.highlightedPeerId,
                                    showHostInSubtitle = false,
                                    showDivider = index < hostPeers.lastIndex,
                                    rowTag = "quick-switcher-peer-${peer.id}",
                                    onClick = { onSelectPeer(peer.id) },
                                    onRename = onRenamePeer?.let { cb -> { cb(peer) } },
                                    onClose = onClosePeer?.let { cb -> { cb(peer) } },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun QuickSwitcherPeerRow(
    peer: QuickSwitcherPeer,
    isHighlighted: Boolean,
    showHostInSubtitle: Boolean,
    showDivider: Boolean,
    rowTag: String,
    onClick: () -> Unit,
    onRename: (() -> Unit)? = null,
    onClose: (() -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val haptics = LocalHapticFeedback.current
    var menuExpanded by remember(peer.id, rowTag) { mutableStateOf(false) }

    val rowBg = when {
        isHighlighted -> Color(palette.raised)
        peer.isCurrent -> Color(palette.raised).copy(alpha = 0.45f)
        else -> Color.Transparent
    }
    val statusTone = when {
        peer.needsYou -> ShinStatusTone.NeedsYou
        peer.isConnected -> ShinStatusTone.Live
        else -> ShinStatusTone.Idle
    }
    val statusWord = when {
        peer.needsYou -> stringResource(ShinStrings.HomeNeedsYou.resourceId)
        peer.isConnected -> stringResource(ShinStrings.HomeWorking.resourceId)
        else -> stringResource(ShinStrings.HomeDisconnected.resourceId)
    }

    val metaText = buildList {
        add(statusWord)
        if (showHostInSubtitle && peer.hostName.isNotBlank()) {
            add(peer.hostName)
        }
        peer.disambiguator?.takeIf { it.isNotBlank() }?.let { add(it) }
    }.joinToString(" · ")

    val openLabel = stringResource(R.string.home_open_session)
    val renameLabel = stringResource(ShinStrings.HomeRenameSession.resourceId)
    val closeLabel = stringResource(ShinStrings.HomeCloseTab.resourceId)

    val a11yActions = remember(openLabel, renameLabel, closeLabel, onRename, onClose) {
        buildList {
            add(CustomAccessibilityAction(openLabel) { onClick(); true })
            if (onRename != null) {
                add(CustomAccessibilityAction(renameLabel) { onRename(); true })
            }
            if (onClose != null) {
                add(CustomAccessibilityAction(closeLabel) { onClose(); true })
            }
        }
    }

    Box(modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.fillMaxWidth()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = 58.dp)
                    .background(rowBg)
                    .semantics { customActions = a11yActions }
                    .shinPointerHover()
                    .shinSecondaryClick { menuExpanded = true }
                    .combinedClickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        role = Role.Button,
                        onClick = onClick,
                        onLongClick = {
                            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                            menuExpanded = true
                        },
                    )
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp)
                    .testTag(rowTag),
                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SessionHarnessBadge(monogram = harnessMonogram(peer.harness), size = 24.dp)

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Text(
                        text = peer.title,
                        color = Color(palette.text),
                        style = ShinTheme.typography.cardTitle.copy(
                            fontWeight = if (isHighlighted || peer.isCurrent) FontWeight.Bold else FontWeight.SemiBold,
                        ),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        ShinStatusDot(tone = statusTone, size = 7.dp)
                        Text(
                            text = metaText,
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.rowSubtitle,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }

                if (peer.isCurrent) {
                    ShinIcon(
                        imageVector = ShinIcons.Check,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                        modifier = Modifier.testTag("quick-switcher-active-check-${peer.id}"),
                    )
                }
            }
            if (showDivider) {
                ShinHairline(startIndent = 52.dp)
            }
        }

        DropdownMenu(
            expanded = menuExpanded,
            onDismissRequest = { menuExpanded = false },
            containerColor = Color(palette.surface),
            shape = RoundedCornerShape(ShinRadius.groupedCard.dp),
            border = BorderStroke(0.5.dp, Color(palette.hairline)),
            modifier = Modifier.testTag("switcher-context-menu-${peer.id}"),
        ) {
            DropdownMenuItem(
                text = {
                    Text(
                        text = openLabel,
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Terminal,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = {
                    menuExpanded = false
                    onClick()
                },
                modifier = Modifier.testTag("switcher-menu-open-${peer.id}"),
            )
            if (onRename != null) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = renameLabel,
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                        )
                    },
                    leadingIcon = {
                        ShinIcon(
                            imageVector = ShinIcons.Edit,
                            contentDescription = null,
                            tint = Color(palette.text),
                            size = 18.dp,
                        )
                    },
                    onClick = {
                        menuExpanded = false
                        onRename()
                    },
                    modifier = Modifier.testTag("switcher-menu-rename-${peer.id}"),
                )
            }
            if (onClose != null) {
                HorizontalDivider(thickness = 0.5.dp, color = Color(palette.hairline))
                DropdownMenuItem(
                    text = {
                        Text(
                            text = closeLabel,
                            color = Color(palette.danger),
                            style = ShinTheme.typography.rowTitle,
                        )
                    },
                    leadingIcon = {
                        ShinIcon(
                            imageVector = ShinIcons.Close,
                            contentDescription = null,
                            tint = Color(palette.danger),
                            size = 18.dp,
                        )
                    },
                    onClick = {
                        menuExpanded = false
                        onClose()
                    },
                    modifier = Modifier.testTag("switcher-menu-close-${peer.id}"),
                )
            }
        }
    }
}
