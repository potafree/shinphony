package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.KeyBarItem
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierHold
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.input.CursorSteps
import net.potafree.shinphony.feature.terminal.input.CursorTrackpadTracker
import net.potafree.shinphony.feature.terminal.input.InputMode
import net.potafree.shinphony.feature.terminal.input.KeyRepeater
import net.potafree.shinphony.l10n.ShinStrings

private val TABLETOP_KEY_SHAPE = RoundedCornerShape(10.dp)
private val TABLETOP_CONTROL_SHAPE = RoundedCornerShape(10.dp)
private val TABLETOP_PAD_SHAPE = RoundedCornerShape(16.dp)

private val TABLETOP_ROW_1_ITEMS: List<KeyBarItem> = listOf(
    KeyBarItem.Action(TerminalAccessoryAction.ESCAPE),
    KeyBarItem.Action(TerminalAccessoryAction.TAB),
    KeyBarItem.Modifier(LockableModifier.CONTROL),
    KeyBarItem.Modifier(LockableModifier.ALT),
    KeyBarItem.Action(TerminalAccessoryAction.PASTE),
    KeyBarItem.Action(TerminalAccessoryAction.ATTACH),
    KeyBarItem.Action(TerminalAccessoryAction.CTRL_C),
    KeyBarItem.Action(TerminalAccessoryAction.CTRL_D),
    KeyBarItem.Action(TerminalAccessoryAction.CTRL_Z),
    KeyBarItem.Action(TerminalAccessoryAction.CTRL_L),
    KeyBarItem.Action(TerminalAccessoryAction.BACKSPACE),
)

private val TABLETOP_ROW_2_ITEMS: List<KeyBarItem> = listOf(
    KeyBarItem.Action(TerminalAccessoryAction.HOME),
    KeyBarItem.Action(TerminalAccessoryAction.END),
    KeyBarItem.Action(TerminalAccessoryAction.PAGE_UP),
    KeyBarItem.Action(TerminalAccessoryAction.PAGE_DOWN),
    KeyBarItem.Action(TerminalAccessoryAction.TMUX),
    KeyBarItem.Action(TerminalAccessoryAction.ARROW_LEFT),
    KeyBarItem.Action(TerminalAccessoryAction.ARROW_DOWN),
    KeyBarItem.Action(TerminalAccessoryAction.ARROW_UP),
    KeyBarItem.Action(TerminalAccessoryAction.ARROW_RIGHT),
    KeyBarItem.Action(TerminalAccessoryAction.SPACE),
)

/**
 * Monochrome lower-deck control console rendered strictly below the horizontal fold crease
 * in Foldable TABLETOP posture (INTERACTION_MAP.md Section 12.2).
 *
 * Includes:
 * 1. Live status strip (session title, host/subtitle, input mode, active modifier holds)
 * 2. Quick Controls strip (Files, Git, Host Monitor, Remote Screen, Switcher, Voice)
 * 3. 2-row expanded monochrome KeyBar (zero horizontal cramming for core terminal chords)
 * 4. Dedicated 2D Trackpad + trailing vertical Scroll strip (zero timers, zero polling)
 */
@Composable
fun TerminalTabletopDeck(
    sessionTitle: String,
    hostSubtitle: String,
    inputMode: InputMode,
    config: KeyBarConfig,
    modifierHolds: Map<LockableModifier, ModifierHold>,
    onItemTap: (KeyBarItem) -> Unit,
    onModifierLongPress: (LockableModifier) -> Unit,
    onPinnedActionTap: (TerminalAccessoryAction) -> Unit,
    modifier: Modifier = Modifier,
    onOpenFiles: (() -> Unit)? = null,
    onOpenGit: (() -> Unit)? = null,
    onOpenHostMonitor: (() -> Unit)? = null,
    onOpenRemoteScreen: (() -> Unit)? = null,
    onSwitcher: (() -> Unit)? = null,
    onVoice: (() -> Unit)? = null,
    onTrackpadCursorSteps: ((CursorSteps) -> Unit)? = null,
    onTrackpadScroll: ((Float) -> Unit)? = null,
    onTrackpadTap: (() -> Unit)? = null,
    onTrackpadActiveChanged: ((Boolean) -> Unit)? = null,
    trackpadCellWidthPx: Float = 18f,
    trackpadCellHeightPx: Float = 36f,
    hasNeedsYouBadge: Boolean = false,
    voiceEnabled: Boolean = true,
) {
    val palette = ShinTheme.palette
    val resolvedTitle = sessionTitle.ifBlank {
        stringResource(ShinStrings.TerminalDefaultTitle.resourceId)
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(Color(palette.background))
            .testTag("terminal-tabletop-deck"),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
    ) {
        TabletopStatusStrip(
            sessionTitle = resolvedTitle,
            hostSubtitle = hostSubtitle,
            inputMode = inputMode,
            modifierHolds = modifierHolds,
        )

        TabletopQuickControlsStrip(
            onOpenFiles = onOpenFiles,
            onOpenGit = onOpenGit,
            onOpenHostMonitor = onOpenHostMonitor,
            onOpenRemoteScreen = onOpenRemoteScreen,
            onSwitcher = onSwitcher,
            onVoice = if (voiceEnabled) onVoice else null,
            hasNeedsYouBadge = hasNeedsYouBadge,
        )

        TabletopTwoRowKeyBar(
            config = config,
            modifierHolds = modifierHolds,
            onItemTap = onItemTap,
            onModifierLongPress = onModifierLongPress,
            onPinnedActionTap = onPinnedActionTap,
        )

        TabletopTrackpadSurface(
            onTrackpadCursorSteps = onTrackpadCursorSteps,
            onTrackpadScroll = onTrackpadScroll,
            onTrackpadTap = onTrackpadTap,
            onTrackpadActiveChanged = onTrackpadActiveChanged,
            trackpadCellWidthPx = trackpadCellWidthPx,
            trackpadCellHeightPx = trackpadCellHeightPx,
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .padding(horizontal = ShinSpacing.md.dp)
                .padding(bottom = ShinSpacing.md.dp),
        )
    }
}

@Composable
private fun TabletopStatusStrip(
    sessionTitle: String,
    hostSubtitle: String,
    inputMode: InputMode,
    modifierHolds: Map<LockableModifier, ModifierHold>,
) {
    val palette = ShinTheme.palette
    val modeLabel = when (inputMode) {
        InputMode.COMPOSING -> stringResource(ShinStrings.TerminalModeComposing.resourceId)
        InputMode.DIRECT -> stringResource(ShinStrings.TerminalModeDirect.resourceId)
    }
    val activeModifiers = LockableModifier.entries.mapNotNull { mod ->
        val hold = modifierHolds[mod] ?: ModifierHold.OFF
        if (hold == ModifierHold.OFF) null else mod to hold
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(Color(palette.sidebar))
            .testTag("tabletop-status-strip"),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = ShinSpacing.md.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
        ) {
            ShinStatusDot(
                tone = ShinStatusTone.Live,
                size = 7.dp,
            )
            Text(
                text = sessionTitle,
                color = Color(palette.text),
                style = ShinTheme.typography.footnote.copy(fontWeight = FontWeight.SemiBold),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (hostSubtitle.isNotBlank()) {
                val hostLine = remember(hostSubtitle) { "\u00B7  $hostSubtitle" }
                Text(
                    text = hostLine,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.monoMeta,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            } else {
                Box(Modifier.weight(1f))
            }

            Row(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.testTag("tabletop-status-modifiers"),
            ) {
                activeModifiers.forEach { (mod, hold) ->
                    val modText = when (mod) {
                        LockableModifier.CONTROL -> "CTRL"
                        LockableModifier.ALT -> "ALT"
                    }
                    val locked = hold == ModifierHold.LOCKED
                    val badgeShape = RoundedCornerShape(6.dp)
                    Row(
                        modifier = Modifier
                            .clip(badgeShape)
                            .background(Color(if (locked) palette.accent else palette.accentSubtle))
                            .then(
                                if (locked) {
                                    Modifier
                                } else {
                                    Modifier.border(1.dp, Color(palette.accent), badgeShape)
                                },
                            )
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Text(
                            text = modText,
                            color = Color(if (locked) palette.onAccent else palette.text),
                            style = ShinTheme.typography.caption.copy(fontWeight = FontWeight.SemiBold),
                            maxLines = 1,
                        )
                        if (locked) {
                            Box(
                                Modifier
                                    .size(4.dp)
                                    .clip(CircleShape)
                                    .background(Color(palette.onAccent)),
                            )
                        }
                    }
                }
            }

            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .background(Color(palette.pillBackground))
                    .border(0.5.dp, Color(palette.hairline), RoundedCornerShape(6.dp))
                    .padding(horizontal = 8.dp, vertical = 2.dp)
                    .testTag("tabletop-status-mode"),
            ) {
                Text(
                    text = modeLabel,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.caption.copy(fontWeight = FontWeight.Medium),
                    maxLines = 1,
                )
            }
        }
        ShinHairline()
    }
}

private data class QuickControlSpec(
    val label: String,
    val icon: ImageVector,
    val testTag: String,
    val showNeedsYouDot: Boolean = false,
    val onClick: () -> Unit,
)

@Composable
private fun TabletopQuickControlsStrip(
    onOpenFiles: (() -> Unit)?,
    onOpenGit: (() -> Unit)?,
    onOpenHostMonitor: (() -> Unit)?,
    onOpenRemoteScreen: (() -> Unit)?,
    onSwitcher: (() -> Unit)?,
    onVoice: (() -> Unit)?,
    hasNeedsYouBadge: Boolean,
) {
    val filesLabel = stringResource(ShinStrings.FilesTitle.resourceId)
    val gitLabel = stringResource(ShinStrings.GitTitle.resourceId)
    val monitorLabel = stringResource(ShinStrings.MonitorTitle.resourceId)
    val screenLabel = stringResource(ShinStrings.ScreenTitle.resourceId)
    val switcherLabel = stringResource(ShinStrings.TerminalKeySwitcher.resourceId)
    val voiceLabel = stringResource(ShinStrings.TerminalKeyVoice.resourceId)

    val controls = buildList {
        onOpenFiles?.let { add(QuickControlSpec(filesLabel, ShinIcons.Folder, "tabletop-quick-files", onClick = it)) }
        onOpenGit?.let { add(QuickControlSpec(gitLabel, ShinIcons.GitBranch, "tabletop-quick-git", onClick = it)) }
        onOpenHostMonitor?.let { add(QuickControlSpec(monitorLabel, ShinIcons.Activity, "tabletop-quick-monitor", onClick = it)) }
        onOpenRemoteScreen?.let { add(QuickControlSpec(screenLabel, ShinIcons.RemoteScreen, "tabletop-quick-screen", onClick = it)) }
        onSwitcher?.let {
            add(
                QuickControlSpec(
                    switcherLabel,
                    ShinIcons.Layers,
                    "tabletop-quick-switcher",
                    showNeedsYouDot = hasNeedsYouBadge,
                    onClick = it,
                ),
            )
        }
        onVoice?.let { add(QuickControlSpec(voiceLabel, ShinIcons.Mic, "tabletop-quick-voice", onClick = it)) }
    }

    if (controls.isEmpty()) return

    val palette = ShinTheme.palette
    val pillBg = Color(if (ShinTheme.dark) palette.raised else palette.pillBackground)
    val hairline = Color(palette.hairline)

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = ShinSpacing.md.dp),
    ) {
        val stripWidth = maxWidth
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .widthIn(min = stripWidth)
                .testTag("tabletop-quick-controls"),
            horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            controls.forEach { spec ->
                Box(
                    modifier = Modifier
                        .defaultMinSize(minWidth = 72.dp, minHeight = 40.dp)
                        .clip(TABLETOP_CONTROL_SHAPE)
                        .background(pillBg)
                        .border(0.5.dp, hairline, TABLETOP_CONTROL_SHAPE)
                        .semantics(mergeDescendants = true) {
                            role = Role.Button
                            contentDescription = spec.label
                        }
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            role = Role.Button,
                            onClick = spec.onClick,
                        )
                        .padding(horizontal = 12.dp, vertical = 8.dp)
                        .testTag(spec.testTag),
                    contentAlignment = Alignment.Center,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                    ) {
                        ShinIcon(
                            imageVector = spec.icon,
                            contentDescription = null,
                            tint = Color(palette.text),
                            size = 15.dp,
                        )
                        Text(
                            text = spec.label,
                            color = Color(palette.text),
                            style = ShinTheme.typography.caption.copy(fontWeight = FontWeight.Medium),
                            maxLines = 1,
                            softWrap = false,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (spec.showNeedsYouDot) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .offset(x = 2.dp, y = (-2).dp)
                                .size(6.dp)
                                .clip(CircleShape)
                                .background(Color(palette.needsYou))
                                .testTag("tabletop-quick-switcher-needs-you-dot"),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun TabletopTwoRowKeyBar(
    config: KeyBarConfig,
    modifierHolds: Map<LockableModifier, ModifierHold>,
    onItemTap: (KeyBarItem) -> Unit,
    onModifierLongPress: (LockableModifier) -> Unit,
    onPinnedActionTap: (TerminalAccessoryAction) -> Unit,
) {
    val haptic = LocalHapticFeedback.current
    val customItems = remember(config) {
        config.items().filterIsInstance<KeyBarItem.Custom>()
    }
    val row1Items = remember(customItems) { TABLETOP_ROW_1_ITEMS }
    val row2Items = remember(customItems) { TABLETOP_ROW_2_ITEMS + customItems }

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = ShinSpacing.md.dp),
    ) {
        val fullWidth = maxWidth
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .testTag("tabletop-expanded-keybar"),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .widthIn(min = fullWidth)
                    .testTag("tabletop-keybar-row-1"),
                horizontalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                row1Items.forEach { item ->
                    TabletopKeyCap(
                        item = item,
                        modifierHolds = modifierHolds,
                        onTap = { onItemTap(item) },
                        onModifierLongPress = { mod ->
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            onModifierLongPress(mod)
                        },
                    )
                }
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("tabletop-keybar-row-2"),
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    row2Items.forEach { item ->
                        TabletopKeyCap(
                            item = item,
                            modifierHolds = modifierHolds,
                            onTap = { onItemTap(item) },
                            onModifierLongPress = { mod ->
                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                onModifierLongPress(mod)
                            },
                        )
                    }
                }

                TabletopEnterKeyCap(
                    onClick = { onPinnedActionTap(TerminalAccessoryAction.ENTER) },
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TabletopKeyCap(
    item: KeyBarItem,
    modifierHolds: Map<LockableModifier, ModifierHold>,
    onTap: () -> Unit,
    onModifierLongPress: (LockableModifier) -> Unit,
) {
    val palette = ShinTheme.palette
    val hold = if (item is KeyBarItem.Modifier) {
        modifierHolds[item.modifier] ?: ModifierHold.OFF
    } else {
        ModifierHold.OFF
    }
    val action = (item as? KeyBarItem.Action)?.action
    val icon = action?.let(::keyBarIconFor)
    val label = localizedKeyBarItemLabel(item)
    val repeatable = action != null && KeyRepeater.isRepeatable(action)
    val tag = item.identifier.replaceFirst("terminal-key-", "tabletop-key-")

    val capBg = when (hold) {
        ModifierHold.OFF -> Color(if (ShinTheme.dark) palette.raised else palette.pillBackground)
        ModifierHold.ONCE -> Color(palette.accentSubtle)
        ModifierHold.LOCKED -> Color(palette.accent)
    }
    val fgColor = when (hold) {
        ModifierHold.LOCKED -> Color(palette.onAccent)
        else -> Color(palette.text)
    }
    val borderMod = when (hold) {
        ModifierHold.OFF -> Modifier.border(0.5.dp, Color(palette.hairline), TABLETOP_KEY_SHAPE)
        ModifierHold.ONCE -> Modifier.border(1.5.dp, Color(palette.accent), TABLETOP_KEY_SHAPE)
        ModifierHold.LOCKED -> Modifier
    }
    val stateDescription = when (hold) {
        ModifierHold.ONCE -> stringResource(ShinStrings.TerminalKeyBarModifierOnce.resourceId, label)
        ModifierHold.LOCKED -> stringResource(ShinStrings.TerminalKeyBarModifierLocked.resourceId, label)
        ModifierHold.OFF -> label
    }

    val interactionMod = if (repeatable) {
        Modifier
            .semantics(mergeDescendants = true) {
                role = Role.Button
                selected = hold != ModifierHold.OFF
                contentDescription = stateDescription
                onClick {
                    onTap()
                    true
                }
            }
            .pointerInput(onTap) {
                coroutineScope {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val touchSlop = viewConfiguration.touchSlop
                        val startPos = down.position
                        var repeatFired = false
                        val repeater = KeyRepeater()
                        val holdJob = launch {
                            repeater.repeatAfterInitialDelay {
                                repeatFired = true
                                onTap()
                            }
                        }
                        try {
                            while (true) {
                                val event = awaitPointerEvent()
                                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                if (!change.pressed) {
                                    if (!repeatFired && !change.isConsumed) {
                                        change.consume()
                                        onTap()
                                    }
                                    break
                                }
                                if (change.isConsumed) break
                                if (!repeatFired && (change.position - startPos).getDistance() > touchSlop) {
                                    break
                                }
                            }
                        } finally {
                            holdJob.cancel()
                            repeater.release()
                        }
                    }
                }
            }
    } else {
        Modifier
            .semantics(mergeDescendants = true) {
                selected = hold != ModifierHold.OFF
                contentDescription = stateDescription
            }
            .combinedClickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fgColor),
                role = Role.Button,
                onClick = onTap,
                onLongClick = if (item is KeyBarItem.Modifier) {
                    { onModifierLongPress(item.modifier) }
                } else {
                    null
                },
            )
    }

    Box(
        modifier = Modifier
            .testTag(tag)
            .defaultMinSize(minWidth = if (icon != null) 42.dp else 46.dp, minHeight = 40.dp)
            .clip(TABLETOP_KEY_SHAPE)
            .background(capBg)
            .then(borderMod)
            .then(interactionMod)
            .padding(horizontal = if (icon != null) 10.dp else 11.dp),
        contentAlignment = Alignment.Center,
    ) {
        if (icon != null) {
            ShinIcon(
                imageVector = icon,
                contentDescription = null,
                tint = fgColor,
                size = 16.dp,
            )
        } else {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(1.dp),
            ) {
                Text(
                    text = label,
                    color = fgColor,
                    style = ShinTheme.typography.footnote.copy(
                        fontWeight = when (hold) {
                            ModifierHold.OFF -> FontWeight.Medium
                            ModifierHold.ONCE -> FontWeight.SemiBold
                            ModifierHold.LOCKED -> FontWeight.Bold
                        },
                    ),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (hold == ModifierHold.LOCKED) {
                    Box(
                        Modifier
                            .size(4.dp)
                            .clip(CircleShape)
                            .background(Color(palette.onAccent))
                            .testTag("$tag-lock-dot"),
                    )
                }
            }
        }
    }
}

@Composable
private fun TabletopEnterKeyCap(
    onClick: () -> Unit,
) {
    val palette = ShinTheme.palette
    val fg = Color(palette.onAccent)
    Box(
        modifier = Modifier
            .testTag("tabletop-key-enter")
            .defaultMinSize(minWidth = 58.dp, minHeight = 40.dp)
            .clip(TABLETOP_KEY_SHAPE)
            .background(Color(palette.accent))
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = TerminalAccessoryAction.ENTER.label
            }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fg),
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = 14.dp),
        contentAlignment = Alignment.Center,
    ) {
        ShinIcon(
            imageVector = ShinIcons.CornerDownLeft,
            contentDescription = null,
            tint = fg,
            size = 17.dp,
        )
    }
}

@Composable
private fun TabletopTrackpadSurface(
    onTrackpadCursorSteps: ((CursorSteps) -> Unit)?,
    onTrackpadScroll: ((Float) -> Unit)?,
    onTrackpadTap: (() -> Unit)?,
    onTrackpadActiveChanged: ((Boolean) -> Unit)?,
    trackpadCellWidthPx: Float,
    trackpadCellHeightPx: Float,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val padBg = Color(if (ShinTheme.dark) palette.groupedCard else palette.pillBackground)
    val borderColor = Color(palette.border)
    val trackpadTitle = stringResource(ShinStrings.ScreenToolbarTrackpad.resourceId)
    val trackpadHint = stringResource(ShinStrings.TerminalCursorTrackpadHint.resourceId)
    val trackpadDescription = remember(trackpadTitle, trackpadHint) { "$trackpadTitle: $trackpadHint" }

    Row(
        modifier = modifier
            .defaultMinSize(minHeight = 96.dp)
            .clip(TABLETOP_PAD_SHAPE)
            .background(padBg)
            .border(0.5.dp, borderColor, TABLETOP_PAD_SHAPE),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Main 2D Trackpad pad: horizontal/vertical swipe -> cursor steps, tap -> click/focus.
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight()
                .testTag("tabletop-trackpad-pad")
                .semantics(mergeDescendants = true) {
                    role = Role.Button
                    contentDescription = trackpadDescription
                    onClick {
                        onTrackpadTap?.invoke()
                        true
                    }
                }
                .pointerInput(
                    onTrackpadCursorSteps,
                    onTrackpadScroll,
                    onTrackpadTap,
                    onTrackpadActiveChanged,
                    trackpadCellWidthPx,
                    trackpadCellHeightPx,
                ) {
                    val tracker = CursorTrackpadTracker()
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val touchSlop = viewConfiguration.touchSlop
                        val startPos = down.position
                        var moved = false
                        var twoFingerScroll = false
                        var lastScrollY = startPos.y
                        try {
                            while (true) {
                                val event = awaitPointerEvent()
                                val pressed = event.changes.filter { it.pressed }
                                if (pressed.isEmpty()) {
                                    if (!moved && !twoFingerScroll && !down.isConsumed) {
                                        onTrackpadTap?.invoke()
                                    }
                                    break
                                }
                                if (pressed.size >= 2) {
                                    val centroidY = pressed.map { it.position.y }.average().toFloat()
                                    if (!twoFingerScroll) {
                                        twoFingerScroll = true
                                        lastScrollY = centroidY
                                    } else {
                                        val deltaY = lastScrollY - centroidY
                                        lastScrollY = centroidY
                                        if (deltaY != 0f) {
                                            onTrackpadScroll?.invoke(deltaY)
                                        }
                                    }
                                    pressed.forEach { it.consume() }
                                    continue
                                }
                                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                if (!moved && (change.position - startPos).getDistance() >= touchSlop) {
                                    moved = true
                                    tracker.begin(startPos.x, startPos.y)
                                    onTrackpadActiveChanged?.invoke(true)
                                }
                                if (moved) {
                                    change.consume()
                                    val steps = tracker.update(
                                        xPx = change.position.x,
                                        yPx = change.position.y,
                                        cellWidthPx = trackpadCellWidthPx,
                                        cellHeightPx = trackpadCellHeightPx,
                                        requireVerticalDominance = false,
                                    )
                                    if (steps != CursorSteps.ZERO) {
                                        onTrackpadCursorSteps?.invoke(steps)
                                    }
                                }
                            }
                        } finally {
                            if (moved) {
                                onTrackpadActiveChanged?.invoke(false)
                            }
                            tracker.reset()
                        }
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Touchpad,
                    contentDescription = null,
                    tint = Color(palette.tertiary),
                    size = 20.dp,
                )
                Text(
                    text = trackpadHint,
                    color = Color(palette.tertiary),
                    style = ShinTheme.typography.caption.copy(fontWeight = FontWeight.Medium),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        // Hairline separator between 2D cursor pad and dedicated vertical scroll strip.
        Box(
            modifier = Modifier
                .width(0.5.dp)
                .fillMaxHeight()
                .background(borderColor),
        )

        // Dedicated vertical Scroll strip (single-finger drag scrolls terminal scrollback / alt screen).
        Column(
            modifier = Modifier
                .width(56.dp)
                .fillMaxHeight()
                .background(Color(palette.sidebar).copy(alpha = 0.55f))
                .testTag("tabletop-scroll-strip")
                .pointerInput(onTrackpadScroll) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        var lastY = down.position.y
                        while (true) {
                            val event = awaitPointerEvent()
                            val change = event.changes.firstOrNull { it.id == down.id } ?: break
                            if (!change.pressed) break
                            val deltaY = lastY - change.position.y
                            lastY = change.position.y
                            if (deltaY != 0f) {
                                change.consume()
                                onTrackpadScroll?.invoke(deltaY)
                            }
                        }
                    }
                }
                .padding(vertical = ShinSpacing.sm.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            ShinIcon(
                imageVector = ShinIcons.ArrowUp,
                contentDescription = null,
                tint = Color(palette.tertiary),
                size = 13.dp,
            )
            ShinIcon(
                imageVector = ShinIcons.ChevronUpDown,
                contentDescription = null,
                tint = Color(palette.secondary),
                size = 14.dp,
            )
            ShinIcon(
                imageVector = ShinIcons.ArrowDown,
                contentDescription = null,
                tint = Color(palette.tertiary),
                size = 13.dp,
            )
        }
    }
}
