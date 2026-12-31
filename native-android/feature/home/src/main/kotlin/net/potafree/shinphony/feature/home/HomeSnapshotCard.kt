package net.potafree.shinphony.feature.home

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import net.potafree.shinphony.core.inventory.HomeSessionCard
import net.potafree.shinphony.core.routing.SessionDisplayTitle
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.shinPointerHover
import net.potafree.shinphony.design.compose.shinSecondaryClick
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

internal val ShinPinIcon: ImageVector by lazy {
    ImageVector.Builder(
        name = "Shin.Pin",
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = 24f,
        viewportHeight = 24f,
    ).apply {
        path(
            fill = SolidColor(Color.Black),
            stroke = SolidColor(Color.Black),
            strokeLineWidth = 1.4f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(9f, 4f)
            lineTo(15f, 4f)
            lineTo(14f, 10f)
            lineTo(17f, 13f)
            lineTo(17f, 14.5f)
            lineTo(7f, 14.5f)
            lineTo(7f, 13f)
            lineTo(10f, 10f)
            close()
        }
        path(
            stroke = SolidColor(Color.Black),
            strokeLineWidth = 1.75f,
            strokeLineCap = StrokeCap.Round,
        ) {
            moveTo(12f, 14.5f)
            lineTo(12f, 20.5f)
        }
    }.build()
}

/**
 * iOS 1:1 Needs You carousel card (`home-dashboard.png`):
 * - Agent monogram + title + question subtitle (max 2 lines) + amber dot + `Needs you · time`.
 * - NO thumbnail, ZERO inline action buttons.
 * - Tap = open; Long-press = monochrome Context Menu `[Open, Rename, Pin/Unpin, Close (destructive)]`.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun HomeNeedsYouCard(
    card: HomeSessionCard,
    nowMs: Long,
    canRename: Boolean,
    onOpen: () -> Unit,
    onRename: () -> Unit,
    onTogglePin: () -> Unit,
    onCloseTab: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val haptics = LocalHapticFeedback.current
    val shape = RoundedCornerShape(ShinRadius.card.dp)
    val cardBg = Color(if (isDark) palette.groupedCard else palette.groupedCard)
    val cardKey = card.target?.name ?: card.id
    var menuExpanded by remember(cardKey) { mutableStateOf(false) }

    val harnessLabel = SessionDisplayTitle.harnessAliases(card.agent).firstOrNull()
        ?: card.agent?.takeIf { it.isNotBlank() }
    val monogram = harnessMonogram(card.agent ?: harnessLabel)
    val needsYouLabel = stringResource(ShinStrings.HomeNeedsYou.resourceId)
    val nowLabel = stringResource(R.string.home_age_now)
    val ageText = card.updatedAtMs?.let { formatCompactAge(nowMs - it, nowLabel) }
    val statusLine = if (ageText != null) "$needsYouLabel · $ageText" else needsYouLabel

    val openLabel = stringResource(R.string.home_open_session)
    val renameLabel = stringResource(ShinStrings.HomeRenameSession.resourceId)
    val pinLabel = stringResource(
        if (card.isPinned) ShinStrings.HomeUnpinSession.resourceId else ShinStrings.HomePinSession.resourceId,
    )
    val closeLabel = stringResource(ShinStrings.HomeCloseTab.resourceId)

    val a11yActions = remember(openLabel, renameLabel, pinLabel, closeLabel, canRename, card.isOpen) {
        buildList {
            add(CustomAccessibilityAction(openLabel) { onOpen(); true })
            if (canRename) {
                add(CustomAccessibilityAction(renameLabel) { onRename(); true })
            }
            add(CustomAccessibilityAction(pinLabel) { onTogglePin(); true })
            if (card.isOpen) {
                add(CustomAccessibilityAction(closeLabel) { onCloseTab(); true })
            }
        }
    }

    Box(modifier = modifier) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .clip(shape)
                .background(cardBg)
                .border(0.5.dp, Color(palette.hairline), shape)
                .semantics { customActions = a11yActions }
                .shinPointerHover(shape = shape)
                .shinSecondaryClick { menuExpanded = true }
                .combinedClickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = NoRippleIndication(Color(palette.text)),
                    role = Role.Button,
                    onClick = onOpen,
                    onLongClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        menuExpanded = true
                    },
                )
                .padding(horizontal = 14.dp, vertical = 14.dp)
                .testTag("home-card-$cardKey"),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SessionHarnessBadge(monogram = monogram, size = 22.dp)
                Text(
                    text = card.title,
                    color = Color(palette.text),
                    style = ShinTheme.typography.headline,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }

            card.message?.takeIf { it.isNotBlank() }?.let { question ->
                Text(
                    text = question,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.subheadline,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                ShinStatusDot(tone = ShinStatusTone.NeedsYou, size = 8.dp)
                Text(
                    text = statusLine,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.subheadline,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        SessionContextMenu(
            expanded = menuExpanded,
            cardKey = cardKey,
            card = card,
            canRename = canRename,
            onDismiss = { menuExpanded = false },
            onOpen = {
                menuExpanded = false
                onOpen()
            },
            onRename = {
                menuExpanded = false
                onRename()
            },
            onTogglePin = {
                menuExpanded = false
                onTogglePin()
            },
            onCloseTab = {
                menuExpanded = false
                onCloseTab()
            },
        )
    }
}

/**
 * iOS 1:1 Continue Working visual snapshot card (`home-dashboard.png`):
 * - Top 16:10 full-width dark terminal preview + top-right translucent dark relative-age pill.
 * - Bottom: agent monogram + optional pin icon + bold title (max 2 lines) + status dot +
 *   `Status · time` + monospace `dir · host` (truncating dir tail while keeping host visible).
 * - ZERO inline buttons. Tap = open; Long-press = monochrome Context Menu + semantics customActions.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun HomeSnapshotCard(
    card: HomeSessionCard,
    thumbnail: HomeSnapshotThumbnail?,
    nowMs: Long,
    canRename: Boolean,
    onOpen: () -> Unit,
    onRename: () -> Unit,
    onTogglePin: () -> Unit,
    onCloseTab: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val haptics = LocalHapticFeedback.current
    val shape = RoundedCornerShape(ShinRadius.card.dp)
    val cardBg = Color(if (isDark) palette.groupedCard else palette.groupedCard)
    val cardKey = card.target?.name ?: card.id
    var menuExpanded by remember(cardKey) { mutableStateOf(false) }

    val statusTone = sessionStatusTone(card)
    val statusLabel = sessionStatusLabel(card)
    val nowLabel = stringResource(R.string.home_age_now)
    val justNowLabel = stringResource(R.string.home_just_now)
    val ageSourceMs = card.updatedAtMs ?: thumbnail?.capturedAtMs ?: card.snapshotCapturedAtMs
    val ageText = ageSourceMs?.let { formatCompactAge(nowMs - it, nowLabel) }
    val statusLine = if (ageText != null) "$statusLabel · $ageText" else statusLabel

    val capturedAtMs = thumbnail?.capturedAtMs ?: card.snapshotCapturedAtMs
    val captureBadgeText = capturedAtMs?.let { captured ->
        val elapsed = (nowMs - captured).coerceAtLeast(0L)
        if (elapsed < 60_000L) justNowLabel else formatRelativeDuration(elapsed)
    }

    val harnessLabel = SessionDisplayTitle.harnessAliases(card.agent).firstOrNull()
        ?: card.agent?.takeIf { it.isNotBlank() }
    val monogram = harnessMonogram(card.agent ?: harnessLabel)
    val shortDir = shortDirectoryName(card.directory)
    val hostName = card.serverName.trim()

    val openLabel = stringResource(R.string.home_open_session)
    val renameLabel = stringResource(ShinStrings.HomeRenameSession.resourceId)
    val pinLabel = stringResource(
        if (card.isPinned) ShinStrings.HomeUnpinSession.resourceId else ShinStrings.HomePinSession.resourceId,
    )
    val closeLabel = stringResource(ShinStrings.HomeCloseTab.resourceId)

    val a11yActions = remember(openLabel, renameLabel, pinLabel, closeLabel, canRename, card.isOpen) {
        buildList {
            add(CustomAccessibilityAction(openLabel) { onOpen(); true })
            if (canRename) {
                add(CustomAccessibilityAction(renameLabel) { onRename(); true })
            }
            add(CustomAccessibilityAction(pinLabel) { onTogglePin(); true })
            if (card.isOpen) {
                add(CustomAccessibilityAction(closeLabel) { onCloseTab(); true })
            }
        }
    }

    Box(modifier = modifier) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .clip(shape)
                .background(cardBg)
                .border(0.5.dp, Color(palette.hairline), shape)
                .semantics { customActions = a11yActions }
                .shinPointerHover(shape = shape)
                .shinSecondaryClick { menuExpanded = true }
                .combinedClickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = NoRippleIndication(Color(palette.text)),
                    role = Role.Button,
                    onClick = onOpen,
                    onLongClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        menuExpanded = true
                    },
                )
                .testTag("home-card-$cardKey"),
        ) {
            // Top 16:10 full-width dark terminal preview with top-right age badge.
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(1.6f)
                    .background(if (thumbnail != null) Color(0xFF0E1012) else Color(palette.raised))
                    .testTag("card-preview-$cardKey"),
            ) {
                if (thumbnail != null) {
                    SnapshotPreviewSurface(
                        thumbnail = thumbnail,
                        modifier = Modifier
                            .fillMaxSize()
                            .testTag("card-thumbnail-$cardKey"),
                    )
                } else {
                    SnapshotPlaceholderSurface(
                        monogram = monogram,
                        modifier = Modifier.fillMaxSize(),
                    )
                }

                if (captureBadgeText != null && thumbnail != null) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(6.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(Color.Black.copy(alpha = 0.72f))
                            .padding(horizontal = 7.dp, vertical = 2.dp)
                            .testTag("card-stale-$cardKey"),
                    ) {
                        Text(
                            text = captureBadgeText,
                            color = Color.White,
                            style = ShinTheme.typography.badgeLabel.copy(
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                            ),
                            maxLines = 1,
                        )
                    }
                }
            }

            // Bottom metadata area.
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    SessionHarnessBadge(
                        monogram = monogram,
                        size = 20.dp,
                        modifier = Modifier.padding(top = 1.dp),
                    )
                    if (card.isPinned) {
                        ShinIcon(
                            imageVector = ShinPinIcon,
                            contentDescription = null,
                            tint = Color(palette.secondary),
                            size = 12.dp,
                            modifier = Modifier
                                .padding(top = 4.dp)
                                .testTag("card-pin-indicator-$cardKey"),
                        )
                    }
                    Text(
                        text = card.title,
                        color = Color(palette.text),
                        style = ShinTheme.typography.cardTitle.copy(fontWeight = FontWeight.Bold),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                }

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    ShinStatusDot(tone = statusTone, size = 7.dp)
                    Text(
                        text = statusLine,
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.rowSubtitle,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                if (shortDir != null || hostName.isNotEmpty()) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (shortDir != null) {
                            Text(
                                text = shortDir,
                                color = Color(palette.tertiary),
                                style = ShinTheme.typography.monoMeta,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false),
                            )
                        }
                        if (hostName.isNotEmpty()) {
                            val hostSuffix = if (shortDir != null) " · $hostName" else hostName
                            Text(
                                text = hostSuffix,
                                color = Color(palette.tertiary),
                                style = ShinTheme.typography.monoMeta,
                                maxLines = 1,
                                softWrap = false,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }

        SessionContextMenu(
            expanded = menuExpanded,
            cardKey = cardKey,
            card = card,
            canRename = canRename,
            onDismiss = { menuExpanded = false },
            onOpen = {
                menuExpanded = false
                onOpen()
            },
            onRename = {
                menuExpanded = false
                onRename()
            },
            onTogglePin = {
                menuExpanded = false
                onTogglePin()
            },
            onCloseTab = {
                menuExpanded = false
                onCloseTab()
            },
        )
    }
}

@Composable
internal fun SessionContextMenu(
    expanded: Boolean,
    cardKey: String,
    card: HomeSessionCard,
    canRename: Boolean,
    onDismiss: () -> Unit,
    onOpen: () -> Unit,
    onRename: () -> Unit,
    onTogglePin: () -> Unit,
    onCloseTab: () -> Unit,
) {
    val palette = ShinTheme.palette
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        containerColor = Color(palette.surface),
        shape = RoundedCornerShape(ShinRadius.groupedCard.dp),
        border = BorderStroke(0.5.dp, Color(palette.hairline)),
        modifier = Modifier.testTag("session-context-menu-$cardKey"),
    ) {
        DropdownMenuItem(
            text = {
                Text(
                    text = stringResource(R.string.home_open_session),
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
            onClick = onOpen,
            modifier = Modifier.testTag("context-menu-open-$cardKey"),
        )
        if (canRename) {
            DropdownMenuItem(
                text = {
                    Text(
                        text = stringResource(ShinStrings.HomeRenameSession.resourceId),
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
                onClick = onRename,
                modifier = Modifier.testTag("context-menu-rename-$cardKey"),
            )
        }
        DropdownMenuItem(
            text = {
                Text(
                    text = stringResource(
                        if (card.isPinned) {
                            ShinStrings.HomeUnpinSession.resourceId
                        } else {
                            ShinStrings.HomePinSession.resourceId
                        },
                    ),
                    color = Color(palette.text),
                    style = ShinTheme.typography.rowTitle,
                )
            },
            leadingIcon = {
                ShinIcon(
                    imageVector = ShinPinIcon,
                    contentDescription = null,
                    tint = Color(palette.text),
                    size = 18.dp,
                )
            },
            onClick = onTogglePin,
            modifier = Modifier.testTag("context-menu-pin-$cardKey"),
        )
        if (card.isOpen) {
            HorizontalDivider(thickness = 0.5.dp, color = Color(palette.hairline))
            DropdownMenuItem(
                text = {
                    Text(
                        text = stringResource(ShinStrings.HomeCloseTab.resourceId),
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
                onClick = onCloseTab,
                modifier = Modifier.testTag("context-menu-close-$cardKey"),
            )
        }
    }
}

@Composable
internal fun sessionStatusTone(card: HomeSessionCard): ShinStatusTone = when (card.activity) {
    "blocked", "question", "approval" -> ShinStatusTone.NeedsYou
    "error", "failed" -> ShinStatusTone.Danger
    "working" -> ShinStatusTone.Live
    else -> if (card.isConnected) ShinStatusTone.Live else ShinStatusTone.Idle
}

@Composable
internal fun sessionStatusLabel(card: HomeSessionCard): String = when (card.activity) {
    "blocked", "question", "approval" -> stringResource(ShinStrings.HomeNeedsYou.resourceId)
    "working" -> stringResource(ShinStrings.HomeWorking.resourceId)
    else -> stringResource(
        if (card.isConnected) ShinStrings.HomeConnected.resourceId else ShinStrings.HomeDisconnected.resourceId,
    )
}

internal fun formatCompactAge(elapsedMs: Long, nowLabel: String): String {
    val clamped = elapsedMs.coerceAtLeast(0L)
    return if (clamped < 60_000L) nowLabel else formatRelativeDuration(clamped)
}

internal fun shortDirectoryName(directory: String?): String? {
    val trimmed = directory?.trim()?.trimEnd('/')?.takeIf { it.isNotEmpty() } ?: return null
    val last = trimmed.substringAfterLast('/')
    return last.ifEmpty { trimmed }
}

@Composable
internal fun SessionHarnessBadge(
    monogram: String?,
    modifier: Modifier = Modifier,
    size: Dp = 22.dp,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(6.dp)
    Box(
        modifier = modifier
            .size(size)
            .clip(shape)
            .background(Color(palette.pillBackground))
            .border(0.5.dp, Color(palette.hairline), shape),
        contentAlignment = Alignment.Center,
    ) {
        if (monogram != null) {
            Text(
                text = monogram,
                color = Color(palette.secondary),
                style = ShinTheme.typography.badgeLabel.copy(
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = if (size <= 20.dp) 10.sp else 11.sp,
                ),
                maxLines = 1,
            )
        } else {
            ShinIcon(
                imageVector = ShinIcons.Terminal,
                contentDescription = null,
                tint = Color(palette.secondary),
                size = if (size <= 20.dp) 13.dp else 14.dp,
            )
        }
    }
}

internal fun harnessMonogram(agentOrHarness: String?): String? {
    val normalized = agentOrHarness?.trim()?.lowercase().orEmpty()
    return when {
        normalized.contains("claude") -> "Cl"
        normalized.contains("codex") -> "Cx"
        normalized.contains("gemini") || normalized.contains("agy") -> "Ge"
        normalized.contains("pi") -> "Pi"
        else -> null
    }
}

@Composable
private fun SnapshotPreviewSurface(
    thumbnail: HomeSnapshotThumbnail,
    modifier: Modifier = Modifier,
) {
    val thumbBg = Color(0xFF0E1012)
    val thumbFg = Color(0xFFDCE2DE)
    val thumbMuted = Color(0xFF8C9790)
    val thumbPass = Color(0xFF7FD193)
    val thumbAccent = Color(0xFF8EB8E5)
    val monoTiny = TextStyle(
        fontFamily = FontFamily.Monospace,
        fontSize = 6.2.sp,
        lineHeight = 8.4.sp,
    )
    val bmp = thumbnail.bitmap?.takeIf { !it.isRecycled }

    if (bmp != null) {
        Image(
            bitmap = bmp.asImageBitmap(),
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = modifier.background(thumbBg),
        )
    } else {
        Column(
            modifier = modifier
                .background(thumbBg)
                .padding(horizontal = 8.dp, vertical = 7.dp),
            verticalArrangement = Arrangement.spacedBy(1.5.dp),
        ) {
            thumbnail.previewLines.take(9).forEach { line ->
                val lineColor = when {
                    line.startsWith("✓") || line.contains("passed") || line.contains("healthy") -> thumbPass
                    line.startsWith("##") || line.startsWith("[") || line.startsWith("->") -> thumbAccent
                    line.contains("$ ") -> thumbFg
                    else -> thumbMuted
                }
                Text(
                    text = line,
                    color = lineColor,
                    style = monoTiny,
                    maxLines = 1,
                    softWrap = false,
                    overflow = TextOverflow.Clip,
                )
            }
        }
    }
}

@Composable
private fun SnapshotPlaceholderSurface(
    monogram: String?,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    Column(
        modifier = modifier
            .background(Color(palette.raised))
            .padding(ShinSpacing.md.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically),
    ) {
        SessionHarnessBadge(monogram = monogram, size = 32.dp)
        Text(
            text = stringResource(R.string.home_no_preview_yet),
            color = Color(palette.tertiary),
            style = ShinTheme.typography.caption,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun SnapshotThumbnailSlot(
    thumbnail: HomeSnapshotThumbnail,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(10.dp)
    Box(
        modifier = modifier
            .size(width = 80.dp, height = 50.dp)
            .clip(shape)
            .border(0.5.dp, Color(palette.hairline), shape),
    ) {
        SnapshotPreviewSurface(thumbnail = thumbnail, modifier = Modifier.fillMaxSize())
    }
}

@Composable
internal fun CardActionChip(
    label: String,
    testTag: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    ShinActionPill(
        label = label,
        onClick = onClick,
        modifier = modifier
            .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
            .testTag(testTag),
    )
}
