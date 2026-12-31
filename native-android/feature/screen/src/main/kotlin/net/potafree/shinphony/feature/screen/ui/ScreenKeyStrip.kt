package net.potafree.shinphony.feature.screen.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme

/** X11 / Engine C keysyms matching iOS `ScreenKeysym`. */
object ScreenKeysym {
    const val BACKSPACE: Long = 0xFF08L
    const val TAB: Long = 0xFF09L
    const val ENTER: Long = 0xFF0DL
    const val ESCAPE: Long = 0xFF1BL
    const val HOME: Long = 0xFF50L
    const val LEFT: Long = 0xFF51L
    const val UP: Long = 0xFF52L
    const val RIGHT: Long = 0xFF53L
    const val DOWN: Long = 0xFF54L
    const val PAGE_UP: Long = 0xFF55L
    const val PAGE_DOWN: Long = 0xFF56L
    const val END: Long = 0xFF57L
    const val DELETE: Long = 0xFFFFL
    const val SHIFT: Long = 0xFFE1L
    const val CONTROL: Long = 0xFFE3L
    const val ALT: Long = 0xFFE7L
    const val COMMAND: Long = 0xFFEDL
}

/** One Engine C key press or release event. */
data class ScreenKeyEvent(
    val keysym: Long,
    val down: Boolean,
)

/** Sticky state of a modifier key on the floating key strip. */
enum class ScreenModifierState {
    OFF,
    ONCE,
    LOCKED,
}

/** Special keys shown in the 2-row floating key strip (1:1 with iOS `ScreenSpecialKey`). */
enum class ScreenSpecialKey(
    val label: String,
    val keysym: Long,
    val isModifier: Boolean,
) {
    ESCAPE("Esc", ScreenKeysym.ESCAPE, false),
    TAB("Tab", ScreenKeysym.TAB, false),
    CONTROL("Ctrl", ScreenKeysym.CONTROL, true),
    ALT("Alt", ScreenKeysym.ALT, true),
    COMMAND("Cmd", ScreenKeysym.COMMAND, true),
    LEFT("\u2190", ScreenKeysym.LEFT, false),
    UP("\u2191", ScreenKeysym.UP, false),
    DOWN("\u2193", ScreenKeysym.DOWN, false),
    RIGHT("\u2192", ScreenKeysym.RIGHT, false),
}

/** Sticky modifier state machine (`OFF -> ONCE`, long-press -> `LOCKED`, tap active -> `OFF`). */
class ScreenStickyModifiers {
    private val states = linkedMapOf<ScreenSpecialKey, ScreenModifierState>()

    fun stateOf(key: ScreenSpecialKey): ScreenModifierState =
        states[key] ?: ScreenModifierState.OFF

    fun snapshot(): Map<ScreenSpecialKey, ScreenModifierState> =
        if (states.isEmpty()) emptyMap() else LinkedHashMap(states)

    fun tap(key: ScreenSpecialKey) {
        if (!key.isModifier) return
        when (stateOf(key)) {
            ScreenModifierState.OFF -> states[key] = ScreenModifierState.ONCE
            ScreenModifierState.ONCE, ScreenModifierState.LOCKED -> states.remove(key)
        }
    }

    fun lock(key: ScreenSpecialKey) {
        if (!key.isModifier) return
        states[key] = ScreenModifierState.LOCKED
    }

    fun consume(): List<Long> {
        val held = states.keys.map { it.keysym }
        val toRemove = states.filterValues { it == ScreenModifierState.ONCE }.keys.toList()
        toRemove.forEach { states.remove(it) }
        return held
    }

    fun clear() {
        states.clear()
    }
}

/** Builds key press/release chords around active modifiers (press mods -> key -> release mods reversed). */
object ScreenKeyChordBuilder {
    fun chord(modifiers: List<Long>, keysym: Long): List<ScreenKeyEvent> {
        val out = ArrayList<ScreenKeyEvent>(modifiers.size * 2 + 2)
        for (mod in modifiers) {
            out.add(ScreenKeyEvent(keysym = mod, down = true))
        }
        out.add(ScreenKeyEvent(keysym = keysym, down = true))
        out.add(ScreenKeyEvent(keysym = keysym, down = false))
        for (mod in modifiers.asReversed()) {
            out.add(ScreenKeyEvent(keysym = mod, down = false))
        }
        return out
    }
}

/**
 * 2-row floating special-keys strip matching iOS `ScreenKeyStripView`:
 * - Row 1: `[Esc | Tab | Ctrl | Alt | Cmd]`
 * - Row 2: `[← | ↑ | ↓ | →]`
 * Modifier keys support tap (once) and long-press (locked with accent fill + 4dp dot + haptic).
 */
@Composable
fun ScreenKeyStrip(
    modifiers: Map<ScreenSpecialKey, ScreenModifierState>,
    onKeyTap: (ScreenSpecialKey) -> Unit,
    onModifierLongPress: (ScreenSpecialKey) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val containerShape = RoundedCornerShape(18.dp)
    val containerBg = Color(if (isDark) palette.groupedCard else palette.surface).copy(alpha = 0.96f)

    val row1 = remember {
        listOf(
            ScreenSpecialKey.ESCAPE,
            ScreenSpecialKey.TAB,
            ScreenSpecialKey.CONTROL,
            ScreenSpecialKey.ALT,
            ScreenSpecialKey.COMMAND,
        )
    }
    val row2 = remember {
        listOf(
            ScreenSpecialKey.LEFT,
            ScreenSpecialKey.UP,
            ScreenSpecialKey.DOWN,
            ScreenSpecialKey.RIGHT,
        )
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(containerShape)
            .background(containerBg)
            .border(0.5.dp, Color(palette.hairline), containerShape)
            .padding(8.dp)
            .testTag("screen-key-strip"),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .testTag("screen-keystrip-row-1"),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            for (key in row1) {
                ScreenKeyCapButton(
                    key = key,
                    modifierState = if (key.isModifier) {
                        modifiers[key] ?: ScreenModifierState.OFF
                    } else {
                        ScreenModifierState.OFF
                    },
                    onTap = { onKeyTap(key) },
                    onLongPress = if (key.isModifier) ({ onModifierLongPress(key) }) else null,
                    modifier = Modifier.weight(1f),
                )
            }
        }

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .testTag("screen-keystrip-row-2"),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            for (key in row2) {
                ScreenKeyCapButton(
                    key = key,
                    modifierState = ScreenModifierState.OFF,
                    onTap = { onKeyTap(key) },
                    onLongPress = null,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ScreenKeyCapButton(
    key: ScreenSpecialKey,
    modifierState: ScreenModifierState,
    onTap: () -> Unit,
    onLongPress: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val haptics = LocalHapticFeedback.current
    val isActive = modifierState != ScreenModifierState.OFF
    val isLocked = modifierState == ScreenModifierState.LOCKED

    val shape = RoundedCornerShape(10.dp)
    val bgColor = if (isActive) {
        Color(palette.accent)
    } else {
        Color(if (isDark) palette.pillBackground else palette.raised)
    }
    val fgColor = if (isActive) Color(palette.onAccent) else Color(palette.text)
    val borderMod = if (isActive) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), shape)
    val interactionSource = remember { MutableInteractionSource() }

    val clickMod = if (onLongPress != null) {
        Modifier.combinedClickable(
            interactionSource = interactionSource,
            indication = NoRippleIndication(fgColor),
            role = Role.Button,
            onClick = onTap,
            onLongClick = {
                haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                onLongPress()
            },
        )
    } else {
        Modifier.clickable(
            interactionSource = interactionSource,
            indication = NoRippleIndication(fgColor),
            role = Role.Button,
            onClick = onTap,
        )
    }

    Box(
        modifier = modifier
            .defaultMinSize(minHeight = 46.dp)
            .clip(shape)
            .background(bgColor)
            .then(borderMod)
            .pointerHoverIcon(PointerIcon.Hand)
            .then(clickMod)
            .semantics {
                if (key.isModifier) {
                    selected = isActive
                }
            }
            .testTag("screen-key-${key.name.lowercase()}"),
        contentAlignment = Alignment.Center,
    ) {
        val arrowIcon = when (key) {
            ScreenSpecialKey.LEFT -> ShinIcons.ArrowLeft
            ScreenSpecialKey.UP -> ShinIcons.ArrowUp
            ScreenSpecialKey.DOWN -> ShinIcons.ArrowDown
            ScreenSpecialKey.RIGHT -> ShinIcons.ArrowRight
            else -> null
        }
        if (arrowIcon != null) {
            ShinIcon(
                imageVector = arrowIcon,
                contentDescription = key.label,
                tint = fgColor,
                size = 16.dp,
            )
        } else {
            Text(
                text = key.label,
                color = fgColor,
                style = ShinTheme.typography.subheadline.copy(
                    fontWeight = if (isActive) FontWeight.SemiBold else FontWeight.Medium,
                ),
                maxLines = 1,
                textAlign = TextAlign.Center,
            )
        }
        if (isLocked) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 5.dp)
                    .size(4.dp)
                    .clip(CircleShape)
                    .background(fgColor)
                    .testTag("screen-key-lock-dot-${key.name.lowercase()}"),
            )
        }
    }
}
