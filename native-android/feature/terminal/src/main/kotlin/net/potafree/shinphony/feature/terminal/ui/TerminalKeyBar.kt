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
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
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
import kotlin.math.abs
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.KeyBarItem
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierHold
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.input.CursorSteps
import net.potafree.shinphony.feature.terminal.input.CursorTrackpadTracker
import net.potafree.shinphony.feature.terminal.input.KeyRepeater
import net.potafree.shinphony.l10n.ShinStrings

@Composable
internal fun localizedActionLabel(action: TerminalAccessoryAction): String = when (action) {
    TerminalAccessoryAction.SPACE -> stringResource(ShinStrings.TerminalKeySpace.resourceId)
    TerminalAccessoryAction.PASTE -> stringResource(ShinStrings.TerminalKeyPaste.resourceId)
    TerminalAccessoryAction.ATTACH -> stringResource(ShinStrings.TerminalKeyAttach.resourceId)
    TerminalAccessoryAction.SWITCHER -> stringResource(ShinStrings.TerminalKeySwitcher.resourceId)
    TerminalAccessoryAction.VOICE -> stringResource(ShinStrings.TerminalKeyVoice.resourceId)
    else -> KeyBarItem.Action(action).title
}

@Composable
internal fun localizedKeyBarItemLabel(item: KeyBarItem): String = when (item) {
    is KeyBarItem.Action -> localizedActionLabel(item.action)
    is KeyBarItem.Modifier -> item.title
    is KeyBarItem.Custom -> item.label
}

/**
 * Icon mapping matching iOS TerminalKeyBarView 1:1:
 * Esc, Tab, Paste, Ctrl, Alt render as crisp text keycaps; tool & directional actions render icons.
 */
internal fun keyBarIconFor(action: TerminalAccessoryAction): ImageVector? = when (action) {
    TerminalAccessoryAction.ATTACH -> ShinIcons.Paperclip
    TerminalAccessoryAction.SWITCHER -> ShinIcons.Layers
    TerminalAccessoryAction.VOICE -> ShinIcons.Mic
    TerminalAccessoryAction.ARROW_UP -> ShinIcons.ArrowUp
    TerminalAccessoryAction.ARROW_DOWN -> ShinIcons.ArrowDown
    TerminalAccessoryAction.ARROW_LEFT -> ShinIcons.ArrowLeft
    TerminalAccessoryAction.ARROW_RIGHT -> ShinIcons.ArrowRight
    TerminalAccessoryAction.ENTER -> ShinIcons.CornerDownLeft
    else -> null
}

private val KEY_CAP_SHAPE = RoundedCornerShape(10.dp)
private val KEY_CAP_HEIGHT = 36.dp
private val KEY_TOUCH_HEIGHT = 44.dp

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun TerminalKeyBar(
    config: KeyBarConfig,
    modifierHolds: Map<LockableModifier, ModifierHold>,
    onItemTap: (KeyBarItem) -> Unit,
    onModifierLongPress: (LockableModifier) -> Unit,
    onPinnedActionTap: (TerminalAccessoryAction) -> Unit,
    modifier: Modifier = Modifier,
    voiceEnabled: Boolean = true,
    onSwitcherPointerDown: ((Long) -> Unit)? = null,
    onSwitcherHoldThreshold: ((Long) -> Unit)? = null,
    onSwitcherPointerMove: ((Long, Float) -> Unit)? = null,
    onSwitcherPointerUp: ((Long) -> Unit)? = null,
    onSwitcherPointerCancel: (() -> Unit)? = null,
    onTrackpadCursorSteps: ((CursorSteps) -> Unit)? = null,
    onTrackpadActiveChanged: ((Boolean) -> Unit)? = null,
    trackpadCellWidthPx: Float = 18f,
    trackpadCellHeightPx: Float = 36f,
    isPrimaryScreen: Boolean = true,
    isKeyboardVisible: Boolean = false,
    onToggleKeyboard: (() -> Unit)? = null,
    hasNeedsYouBadge: Boolean = false,
    centresKeys: Boolean = false,
    hasHardwareKeyboard: Boolean = false,
    forceExpandedInTabletop: Boolean = false,
) {
    val palette = ShinTheme.palette
    val barBg = Color(palette.background)
    val haptic = LocalHapticFeedback.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val items = remember(config) { config.items() }
    val pinned = remember(config, voiceEnabled) {
        val base = config.normalizedPinned()
        if (voiceEnabled) base else base.filterNot { it == TerminalAccessoryAction.VOICE }
    }
    var userExpandedHwKeyBar by remember(hasHardwareKeyboard, forceExpandedInTabletop) {
        mutableStateOf(false)
    }
    val canCompactForHardwareKeyboard = hasHardwareKeyboard && !forceExpandedInTabletop
    val showSlimRail = canCompactForHardwareKeyboard && !userExpandedHwKeyBar

    val handleKeyboardToggle: () -> Unit = {
        if (onToggleKeyboard != null) {
            onToggleKeyboard()
        } else if (isKeyboardVisible) {
            keyboardController?.hide()
        } else {
            keyboardController?.show()
        }
    }

    if (showSlimRail) {
        HardwareKeyboardSlimRail(
            modifierHolds = modifierHolds,
            voiceEnabled = voiceEnabled,
            hasNeedsYouBadge = hasNeedsYouBadge,
            centresKeys = centresKeys,
            onAttach = { onItemTap(KeyBarItem.Action(TerminalAccessoryAction.ATTACH)) },
            onSwitcher = { onPinnedActionTap(TerminalAccessoryAction.SWITCHER) },
            onVoice = { onPinnedActionTap(TerminalAccessoryAction.VOICE) },
            onExpandFullBar = { userExpandedHwKeyBar = true },
            onSwitcherPointerDown = onSwitcherPointerDown,
            onSwitcherHoldThreshold = onSwitcherHoldThreshold,
            onSwitcherPointerMove = onSwitcherPointerMove,
            onSwitcherPointerUp = onSwitcherPointerUp,
            onSwitcherPointerCancel = onSwitcherPointerCancel,
            modifier = modifier,
        )
        return
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(barBg)
            .testTag("terminal-keybar"),
    ) {
        ShinHairline()
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = ShinSpacing.xs.dp, vertical = 2.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            // Fixed far-left item #0 (outside scroll): Keyboard toggle button matching iOS TerminalKeyBarView.
            KeyboardToggleKeyButton(
                isKeyboardVisible = isKeyboardVisible,
                onClick = handleKeyboardToggle,
            )

            BoxWithConstraints(
                modifier = Modifier.weight(1f),
                contentAlignment = Alignment.CenterEnd,
            ) {
                val scrollState = rememberScrollState()
                val viewportWidth = maxWidth
                val showTrailingFade = !centresKeys || scrollState.canScrollForward
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(scrollState)
                        .then(if (centresKeys) Modifier.widthIn(min = viewportWidth) else Modifier)
                        .padding(end = if (showTrailingFade) 14.dp else 0.dp)
                        .testTag("terminal-keybar-scroll"),
                    horizontalArrangement = if (centresKeys) {
                        Arrangement.spacedBy(5.dp, Alignment.CenterHorizontally)
                    } else {
                        Arrangement.spacedBy(5.dp)
                    },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    items.forEach { item ->
                        val hold = if (item is KeyBarItem.Modifier) {
                            modifierHolds[item.modifier] ?: ModifierHold.OFF
                        } else {
                            ModifierHold.OFF
                        }
                        val action = (item as? KeyBarItem.Action)?.action
                        val repeatable = action != null && KeyRepeater.isRepeatable(action)
                        val isSpaceTrackpad = action == TerminalAccessoryAction.SPACE && onTrackpadCursorSteps != null
                        val icon = action?.let(::keyBarIconFor)
                        KeyBarChip(
                            label = localizedKeyBarItemLabel(item),
                            icon = icon,
                            identifier = item.identifier,
                            hold = hold,
                            repeatable = repeatable,
                            onClick = { onItemTap(item) },
                            onLongClick = if (item is KeyBarItem.Modifier) {
                                {
                                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                    onModifierLongPress(item.modifier)
                                }
                            } else {
                                null
                            },
                            onTrackpadCursorSteps = if (isSpaceTrackpad) onTrackpadCursorSteps else null,
                            onTrackpadActiveChanged = if (isSpaceTrackpad) onTrackpadActiveChanged else null,
                            trackpadCellWidthPx = trackpadCellWidthPx,
                            trackpadCellHeightPx = trackpadCellHeightPx,
                            isPrimaryScreen = isPrimaryScreen,
                        )
                    }
                }
                // Subtle iOS-style trailing fade cue when more keys lie off-screen.
                if (showTrailingFade) {
                    Box(
                        modifier = Modifier
                            .width(18.dp)
                            .height(KEY_TOUCH_HEIGHT)
                            .background(
                                Brush.horizontalGradient(
                                    colors = listOf(Color.Transparent, barBg),
                                ),
                            ),
                    )
                }
            }

            if (canCompactForHardwareKeyboard) {
                HardwareRailToggleButton(
                    expanded = true,
                    onClick = { userExpandedHwKeyBar = false },
                )
            }

            if (pinned.isNotEmpty()) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .padding(end = ShinSpacing.xs.dp)
                        .testTag("terminal-keybar-trailing"),
                ) {
                    pinned.forEach { action ->
                        val isEnter = action == TerminalAccessoryAction.ENTER
                        val isSwitcher = action == TerminalAccessoryAction.SWITCHER
                        val isVoice = action == TerminalAccessoryAction.VOICE
                        PinnedKeyChip(
                            label = localizedActionLabel(action),
                            accessibilityLabel = if (isEnter) action.label else localizedActionLabel(action),
                            icon = keyBarIconFor(action),
                            identifier = KeyBarItem.Action(action).identifier,
                            prominent = isEnter,
                            circular = isVoice,
                            showNeedsYouDot = isSwitcher && hasNeedsYouBadge,
                            onClick = { onPinnedActionTap(action) },
                            onPointerDown = if (isSwitcher) onSwitcherPointerDown else null,
                            onHoldThreshold = if (isSwitcher) onSwitcherHoldThreshold else null,
                            onPointerMove = if (isSwitcher) onSwitcherPointerMove else null,
                            onPointerUp = if (isSwitcher) onSwitcherPointerUp else null,
                            onPointerCancel = if (isSwitcher) onSwitcherPointerCancel else null,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun HardwareKeyboardSlimRail(
    modifierHolds: Map<LockableModifier, ModifierHold>,
    voiceEnabled: Boolean,
    hasNeedsYouBadge: Boolean,
    centresKeys: Boolean,
    onAttach: () -> Unit,
    onSwitcher: () -> Unit,
    onVoice: () -> Unit,
    onExpandFullBar: () -> Unit,
    onSwitcherPointerDown: ((Long) -> Unit)? = null,
    onSwitcherHoldThreshold: ((Long) -> Unit)? = null,
    onSwitcherPointerMove: ((Long, Float) -> Unit)? = null,
    onSwitcherPointerUp: ((Long) -> Unit)? = null,
    onSwitcherPointerCancel: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val barBg = Color(palette.background)
    val activeModifiers = LockableModifier.entries.mapNotNull { mod ->
        val hold = modifierHolds[mod] ?: ModifierHold.OFF
        if (hold == ModifierHold.OFF) null else mod to hold
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(barBg)
            .testTag("terminal-keybar"),
    ) {
        ShinHairline()
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = ShinSpacing.md.dp, vertical = 2.dp)
                .testTag("terminal-keybar-hw-slim-rail"),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = if (centresKeys) {
                Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)
            } else {
                Arrangement.spacedBy(8.dp)
            },
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Keyboard,
                    contentDescription = stringResource(ShinStrings.ScreenToolbarKeyboard.resourceId),
                    tint = Color(palette.tertiary),
                    size = 16.dp,
                )
                activeModifiers.forEach { (mod, hold) ->
                    val shape = RoundedCornerShape(6.dp)
                    val locked = hold == ModifierHold.LOCKED
                    Box(
                        modifier = Modifier
                            .clip(shape)
                            .background(Color(if (locked) palette.accent else palette.accentSubtle))
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    ) {
                        Text(
                            text = if (mod == LockableModifier.CONTROL) "Ctrl" else "Alt",
                            color = Color(if (locked) palette.onAccent else palette.text),
                            style = ShinTheme.typography.caption.copy(fontWeight = FontWeight.SemiBold),
                            maxLines = 1,
                        )
                    }
                }
            }

            if (!centresKeys) {
                Spacer(Modifier.weight(1f))
            }

            PinnedKeyChip(
                label = localizedActionLabel(TerminalAccessoryAction.ATTACH),
                accessibilityLabel = localizedActionLabel(TerminalAccessoryAction.ATTACH),
                icon = ShinIcons.Paperclip,
                identifier = KeyBarItem.Action(TerminalAccessoryAction.ATTACH).identifier,
                prominent = false,
                circular = false,
                onClick = onAttach,
            )

            PinnedKeyChip(
                label = localizedActionLabel(TerminalAccessoryAction.SWITCHER),
                accessibilityLabel = localizedActionLabel(TerminalAccessoryAction.SWITCHER),
                icon = ShinIcons.Layers,
                identifier = KeyBarItem.Action(TerminalAccessoryAction.SWITCHER).identifier,
                prominent = false,
                circular = false,
                showNeedsYouDot = hasNeedsYouBadge,
                onClick = onSwitcher,
                onPointerDown = onSwitcherPointerDown,
                onHoldThreshold = onSwitcherHoldThreshold,
                onPointerMove = onSwitcherPointerMove,
                onPointerUp = onSwitcherPointerUp,
                onPointerCancel = onSwitcherPointerCancel,
            )

            if (voiceEnabled) {
                PinnedKeyChip(
                    label = localizedActionLabel(TerminalAccessoryAction.VOICE),
                    accessibilityLabel = localizedActionLabel(TerminalAccessoryAction.VOICE),
                    icon = ShinIcons.Mic,
                    identifier = KeyBarItem.Action(TerminalAccessoryAction.VOICE).identifier,
                    prominent = false,
                    circular = true,
                    onClick = onVoice,
                )
            }

            HardwareRailToggleButton(
                expanded = false,
                onClick = onExpandFullBar,
            )
        }
    }
}

@Composable
private fun HardwareRailToggleButton(
    expanded: Boolean,
    onClick: () -> Unit,
) {
    val palette = ShinTheme.palette
    val bg = Color(if (ShinTheme.dark) palette.raised else palette.pillBackground)
    val fg = Color(palette.secondary)
    val description = stringResource(
        if (expanded) ShinStrings.HelperCollapse.resourceId else ShinStrings.HelperExpand.resourceId,
    )
    Box(
        modifier = Modifier
            .testTag(if (expanded) "terminal-keybar-hw-collapse" else "terminal-keybar-hw-expand")
            .defaultMinSize(minWidth = 38.dp, minHeight = KEY_TOUCH_HEIGHT)
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = description
            }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fg),
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .defaultMinSize(minWidth = 34.dp)
                .height(KEY_CAP_HEIGHT)
                .clip(KEY_CAP_SHAPE)
                .background(bg)
                .border(0.5.dp, Color(palette.hairline), KEY_CAP_SHAPE)
                .padding(horizontal = 8.dp),
            contentAlignment = Alignment.Center,
        ) {
            ShinIcon(
                imageVector = if (expanded) ShinIcons.ChevronDown else ShinIcons.ChevronUpDown,
                contentDescription = null,
                tint = fg,
                size = 15.dp,
            )
        }
    }
}

@Composable
private fun KeyboardToggleKeyButton(
    isKeyboardVisible: Boolean,
    onClick: () -> Unit,
) {
    val palette = ShinTheme.palette
    val tint = Color(if (isKeyboardVisible) palette.text else palette.secondary)
    val label = stringResource(ShinStrings.ScreenToolbarKeyboard.resourceId)
    Box(
        modifier = Modifier
            .testTag("terminal-key-keyboard")
            .defaultMinSize(minWidth = 42.dp, minHeight = KEY_TOUCH_HEIGHT)
            .clip(KEY_CAP_SHAPE)
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = label
            }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(tint),
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        ShinIcon(
            imageVector = ShinIcons.Keyboard,
            contentDescription = null,
            tint = tint,
            size = 20.dp,
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun KeyBarChip(
    label: String,
    icon: ImageVector?,
    identifier: String,
    hold: ModifierHold,
    onClick: () -> Unit,
    onLongClick: (() -> Unit)?,
    repeatable: Boolean = false,
    onTrackpadCursorSteps: ((CursorSteps) -> Unit)? = null,
    onTrackpadActiveChanged: ((Boolean) -> Unit)? = null,
    trackpadCellWidthPx: Float = 18f,
    trackpadCellHeightPx: Float = 36f,
    isPrimaryScreen: Boolean = true,
) {
    val palette = ShinTheme.palette
    val capBg = when (hold) {
        ModifierHold.OFF -> Color(if (ShinTheme.dark) palette.raised else palette.pillBackground)
        ModifierHold.ONCE -> Color(palette.accentSubtle)
        ModifierHold.LOCKED -> Color(palette.accent)
    }
    val fgColor = when (hold) {
        ModifierHold.LOCKED -> Color(palette.onAccent)
        else -> Color(palette.text)
    }
    val weight = when (hold) {
        ModifierHold.OFF -> FontWeight.Medium
        ModifierHold.ONCE -> FontWeight.SemiBold
        ModifierHold.LOCKED -> FontWeight.Bold
    }
    val stateDescription = when (hold) {
        ModifierHold.ONCE -> stringResource(ShinStrings.TerminalKeyBarModifierOnce.resourceId, label)
        ModifierHold.LOCKED -> stringResource(ShinStrings.TerminalKeyBarModifierLocked.resourceId, label)
        ModifierHold.OFF -> label
    }
    val borderMod = when (hold) {
        ModifierHold.OFF -> Modifier.border(0.5.dp, Color(palette.hairline), KEY_CAP_SHAPE)
        ModifierHold.ONCE -> Modifier.border(1.5.dp, Color(palette.accent), KEY_CAP_SHAPE)
        ModifierHold.LOCKED -> Modifier
    }

    val interactionMod = when {
        onTrackpadCursorSteps != null -> {
            Modifier
                .semantics(mergeDescendants = true) {
                    role = Role.Button
                    selected = hold != ModifierHold.OFF
                    contentDescription = stateDescription
                    onClick {
                        onClick()
                        true
                    }
                }
                .pointerInput(
                    onClick,
                    onTrackpadCursorSteps,
                    onTrackpadActiveChanged,
                    trackpadCellWidthPx,
                    trackpadCellHeightPx,
                    isPrimaryScreen,
                ) {
                    val tracker = CursorTrackpadTracker()
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val touchSlop = viewConfiguration.touchSlop
                        val startPos = down.position
                        var trackpadStarted = false
                        try {
                            while (true) {
                                val event = awaitPointerEvent()
                                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                if (!change.pressed) {
                                    if (!trackpadStarted && !change.isConsumed) {
                                        change.consume()
                                        onClick()
                                    }
                                    break
                                }
                                if (change.isConsumed) break
                                if (!trackpadStarted && (change.position - startPos).getDistance() >= touchSlop) {
                                    trackpadStarted = true
                                    tracker.begin(startPos.x, startPos.y)
                                    onTrackpadActiveChanged?.invoke(true)
                                }
                                if (trackpadStarted) {
                                    change.consume()
                                    val steps = tracker.update(
                                        xPx = change.position.x,
                                        yPx = change.position.y,
                                        cellWidthPx = trackpadCellWidthPx,
                                        cellHeightPx = trackpadCellHeightPx,
                                        requireVerticalDominance = isPrimaryScreen,
                                    )
                                    if (steps != CursorSteps.ZERO) {
                                        onTrackpadCursorSteps.invoke(steps)
                                    }
                                }
                            }
                        } finally {
                            if (trackpadStarted) {
                                onTrackpadActiveChanged?.invoke(false)
                            }
                            tracker.reset()
                        }
                    }
                }
        }
        repeatable -> {
            Modifier
                .semantics(mergeDescendants = true) {
                    role = Role.Button
                    selected = hold != ModifierHold.OFF
                    contentDescription = stateDescription
                    onClick {
                        onClick()
                        true
                    }
                }
                .pointerInput(onClick) {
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
                                    onClick()
                                }
                            }
                            try {
                                while (true) {
                                    val event = awaitPointerEvent()
                                    val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                    if (!change.pressed) {
                                        if (!repeatFired && !change.isConsumed) {
                                            change.consume()
                                            onClick()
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
        }
        else -> {
            Modifier
                .semantics(mergeDescendants = true) {
                    selected = hold != ModifierHold.OFF
                    contentDescription = stateDescription
                }
                .combinedClickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = NoRippleIndication(fgColor),
                    role = Role.Button,
                    onClick = onClick,
                    onLongClick = onLongClick,
                )
        }
    }

    Box(
        modifier = Modifier
            .testTag(identifier)
            .defaultMinSize(minWidth = if (icon != null) 38.dp else 42.dp, minHeight = KEY_TOUCH_HEIGHT)
            .then(interactionMod),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .defaultMinSize(minWidth = if (icon != null) 36.dp else 40.dp)
                .height(KEY_CAP_HEIGHT)
                .clip(KEY_CAP_SHAPE)
                .background(capBg)
                .then(borderMod)
                .padding(horizontal = if (icon != null) 9.dp else 11.dp),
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
                        style = ShinTheme.typography.footnote.copy(fontWeight = weight),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (hold == ModifierHold.LOCKED) {
                        Box(
                            Modifier
                                .size(4.dp)
                                .clip(CircleShape)
                                .background(Color(palette.onAccent))
                                .testTag("$identifier-lock-dot"),
                        )
                    }
                }
            }
        }
    }
}

private const val SWITCHER_HOLD_THRESHOLD_MS = 180L

@Composable
private fun PinnedKeyChip(
    label: String,
    accessibilityLabel: String,
    icon: ImageVector?,
    identifier: String,
    prominent: Boolean,
    circular: Boolean,
    showNeedsYouDot: Boolean = false,
    onClick: () -> Unit,
    onPointerDown: ((Long) -> Unit)? = null,
    onHoldThreshold: ((Long) -> Unit)? = null,
    onPointerMove: ((Long, Float) -> Unit)? = null,
    onPointerUp: ((Long) -> Unit)? = null,
    onPointerCancel: (() -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val capShape = if (circular) CircleShape else KEY_CAP_SHAPE
    val bgColor = when {
        prominent -> Color(palette.accent)
        else -> Color(if (ShinTheme.dark) palette.raised else palette.pillBackground)
    }
    val fgColor = if (prominent) Color(palette.onAccent) else Color(palette.text)
    val borderMod = if (prominent) {
        Modifier
    } else {
        Modifier.border(0.5.dp, Color(palette.hairline), capShape)
    }
    val interactionMod = if (onPointerDown != null) {
        Modifier
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = accessibilityLabel
                onClick {
                    onClick()
                    true
                }
            }
            .pointerInput(onPointerDown, onHoldThreshold, onPointerMove, onPointerUp, onPointerCancel) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val downUptimeMs = down.uptimeMillis
                    val downWallMs = System.currentTimeMillis()
                    val startY = down.position.y
                    val touchSlop = viewConfiguration.touchSlop
                    var lastUptimeMs = downUptimeMs
                    var holdFired = false
                    var finished = false
                    var cancelled = false

                    fun eventEpochMs(uptimeMs: Long): Long =
                        maxOf(System.currentTimeMillis(), downWallMs + (uptimeMs - downUptimeMs).coerceAtLeast(0L))

                    onPointerDown(downWallMs)

                    // Phase 1: Wait up to 180 ms for short tap release, movement, or stationary hold threshold.
                    while (!holdFired && !finished) {
                        val elapsedSoFar = maxOf(
                            (lastUptimeMs - downUptimeMs).coerceAtLeast(0L),
                            (System.currentTimeMillis() - downWallMs).coerceAtLeast(0L),
                        )
                        val remainingMs = SWITCHER_HOLD_THRESHOLD_MS - elapsedSoFar
                        if (remainingMs <= 0L) {
                            holdFired = true
                            onHoldThreshold?.invoke(maxOf(System.currentTimeMillis(), downWallMs + SWITCHER_HOLD_THRESHOLD_MS))
                            break
                        }
                        val timedEvent = withTimeoutOrNull(remainingMs) {
                            awaitPointerEvent()
                        }
                        if (timedEvent == null) {
                            holdFired = true
                            onHoldThreshold?.invoke(maxOf(System.currentTimeMillis(), downWallMs + SWITCHER_HOLD_THRESHOLD_MS))
                            break
                        }
                        val change = timedEvent.changes.firstOrNull { it.id == down.id }
                        if (change == null) {
                            cancelled = true
                            finished = true
                            break
                        }
                        lastUptimeMs = change.uptimeMillis
                        val nowMs = eventEpochMs(change.uptimeMillis)
                        if (!change.pressed) {
                            finished = true
                            if (change.isConsumed) {
                                cancelled = true
                            } else {
                                if (nowMs - downWallMs >= SWITCHER_HOLD_THRESHOLD_MS && !holdFired) {
                                    holdFired = true
                                    onHoldThreshold?.invoke(nowMs)
                                }
                                change.consume()
                                onPointerUp?.invoke(nowMs)
                            }
                            break
                        }
                        if (change.isConsumed) {
                            cancelled = true
                            finished = true
                            break
                        }
                        val deltaY = change.position.y - startY
                        if (nowMs - downWallMs >= SWITCHER_HOLD_THRESHOLD_MS) {
                            holdFired = true
                            onHoldThreshold?.invoke(nowMs)
                            change.consume()
                            onPointerMove?.invoke(nowMs, deltaY)
                            break
                        } else if (abs(deltaY) >= touchSlop) {
                            onPointerMove?.invoke(nowMs, deltaY)
                        }
                    }

                    // Phase 2: Continue tracking down.id regardless of chip bounds (never cancel on Exit).
                    while (!finished) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull { it.id == down.id }
                        if (change == null) {
                            cancelled = true
                            finished = true
                            break
                        }
                        val nowMs = eventEpochMs(change.uptimeMillis)
                        if (!change.pressed) {
                            finished = true
                            if (change.isConsumed) {
                                cancelled = true
                            } else {
                                change.consume()
                                onPointerUp?.invoke(nowMs)
                            }
                            break
                        }
                        if (change.isConsumed) {
                            cancelled = true
                            finished = true
                            break
                        }
                        change.consume()
                        onPointerMove?.invoke(nowMs, change.position.y - startY)
                    }

                    if (cancelled) {
                        onPointerCancel?.invoke()
                    }
                }
            }
    } else {
        Modifier
            .semantics(mergeDescendants = true) {
                contentDescription = accessibilityLabel
            }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fgColor),
                role = Role.Button,
                onClick = onClick,
            )
    }

    val capWidth = when {
        circular -> KEY_CAP_HEIGHT
        prominent -> 44.dp
        icon != null -> 36.dp
        else -> 40.dp
    }

    Box(
        modifier = Modifier
            .testTag(identifier)
            .defaultMinSize(minWidth = if (prominent) 44.dp else 38.dp, minHeight = KEY_TOUCH_HEIGHT)
            .then(interactionMod),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .defaultMinSize(minWidth = capWidth)
                .height(KEY_CAP_HEIGHT)
                .clip(capShape)
                .background(bgColor)
                .then(borderMod)
                .padding(horizontal = if (circular) 0.dp else if (icon != null) 10.dp else 11.dp),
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
                Text(
                    text = label,
                    color = fgColor,
                    style = ShinTheme.typography.footnote.copy(
                        fontWeight = if (prominent) FontWeight.SemiBold else FontWeight.Medium,
                    ),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (showNeedsYouDot) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .offset(x = (-3).dp, y = 4.dp)
                    .size(6.dp)
                    .clip(CircleShape)
                    .background(Color(palette.needsYou))
                    .testTag("$identifier-needs-you-dot"),
            )
        }
    }
}
