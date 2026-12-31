package net.potafree.shinphony.core.models.terminal

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class KeyBarTest {

    @Test
    fun defaultBarInsertsCtrlAltAtModifierSlot3AndExcludesPinnedAndCmd() {
        val bar = KeyBarItem.bar()
        assertEquals(KeyBarItem.Action(TerminalAccessoryAction.ESCAPE), bar[0])
        assertEquals(KeyBarItem.Action(TerminalAccessoryAction.TAB), bar[1])
        assertEquals(KeyBarItem.Action(TerminalAccessoryAction.PASTE), bar[2])
        assertEquals(KeyBarItem.Modifier(LockableModifier.CONTROL), bar[3])
        assertEquals(KeyBarItem.Modifier(LockableModifier.ALT), bar[4])
        assertEquals(KeyBarItem.Action(TerminalAccessoryAction.ATTACH), bar[5])

        assertFalse(bar.contains(KeyBarItem.Action(TerminalAccessoryAction.SWITCHER)))
        assertFalse(bar.contains(KeyBarItem.Action(TerminalAccessoryAction.VOICE)))
        assertFalse(bar.contains(KeyBarItem.Action(TerminalAccessoryAction.ENTER)))
        assertFalse(bar.contains(KeyBarItem.Action(TerminalAccessoryAction.COMMAND_MODIFIER)))
        assertTrue(bar.contains(KeyBarItem.Action(TerminalAccessoryAction.TMUX)))
        assertTrue(bar.contains(KeyBarItem.Action(TerminalAccessoryAction.PAGE_UP)))
        assertTrue(bar.contains(KeyBarItem.Action(TerminalAccessoryAction.PAGE_DOWN)))

        assertEquals(listOf(TerminalAccessoryAction.SWITCHER, TerminalAccessoryAction.VOICE, TerminalAccessoryAction.ENTER), TerminalAccessoryAction.defaultPinnedActions)
        assertEquals("↵", KeyBarItem.Action(TerminalAccessoryAction.ENTER).title)
        assertEquals("Ctrl", KeyBarItem.Modifier(LockableModifier.CONTROL).title)
        assertEquals("Alt", KeyBarItem.Modifier(LockableModifier.ALT).title)
    }

    @Test
    fun spaceAndCustomActionsAreSupportedWithinMaxSlots() {
        val custom = TerminalCustomAction(id = "c1", label = "  Build Now  ", kind = TerminalCustomActionKind.TEXT, text = "gradle test", appendEnter = true)
        assertTrue(custom.isRunnable)
        assertEquals("gradle test\r", custom.inputText)
        assertEquals("Build Now", custom.normalized().label)

        val emptyMacro = TerminalCustomAction(id = "c2", label = "", kind = TerminalCustomActionKind.TEXT, text = "")
        assertFalse(emptyMacro.isRunnable)
        assertEquals("Macro", emptyMacro.normalized().label)

        val bar = KeyBarItem.bar(
            actions = listOf(TerminalAccessoryAction.ESCAPE, TerminalAccessoryAction.SPACE, TerminalAccessoryAction.TAB),
            customActions = listOf(custom, emptyMacro),
        )
        assertTrue(bar.contains(KeyBarItem.Action(TerminalAccessoryAction.SPACE)))
        assertTrue(bar.contains(KeyBarItem.Custom("c1", "Build Now")))
        assertFalse(bar.any { it is KeyBarItem.Custom && it.id == "c2" })
    }

    @Test
    fun pinnedActionsCapAtThreeAndExcludeCommandModifier() {
        val normalized = TerminalAccessoryAction.normalizePinnedActions(
            listOf(
                TerminalAccessoryAction.COMMAND_MODIFIER,
                TerminalAccessoryAction.SWITCHER,
                TerminalAccessoryAction.SWITCHER,
                TerminalAccessoryAction.VOICE,
                TerminalAccessoryAction.ENTER,
                TerminalAccessoryAction.ATTACH,
            ),
        )
        assertEquals(
            listOf(
                TerminalAccessoryAction.SWITCHER,
                TerminalAccessoryAction.VOICE,
                TerminalAccessoryAction.ENTER,
            ),
            normalized,
        )
    }

    @Test
    fun dragReorderPreservesInvariantsAndKeepsModifiersAnchoredAtSlot3() {
        val config = KeyBarConfig()
        val movedAcross = config.reorderBarItem(fromBarIndex = 0, toBarIndex = 6)
        val bar = movedAcross.items()
        assertEquals(KeyBarItem.Modifier(LockableModifier.CONTROL), bar[KeyBarItem.MODIFIER_SLOT])
        assertEquals(KeyBarItem.Modifier(LockableModifier.ALT), bar[KeyBarItem.MODIFIER_SLOT + 1])
        assertEquals(KeyBarItem.Action(TerminalAccessoryAction.TAB), bar[0])
        assertEquals(bar.size, bar.toSet().size)

        // Attempting to drag a modifier key itself is a no-op.
        assertEquals(config.items(), config.reorderBarItem(fromBarIndex = 3, toBarIndex = 0).items())

        // Reordering actions directly preserves required defaults and uniqueness.
        val reordered = config.reorderAction(fromIndex = 2, toIndex = 0)
        assertEquals(TerminalAccessoryAction.PASTE, reordered.actions[0])
        assertTrue(reordered.actions.containsAll(TerminalAccessoryAction.requiredDefaultActions))
    }

    @Test
    fun modifierLockHandlesOneShotDoubleTapLockLongPressAndConsume() {
        val lock = ModifierLock()
        assertTrue(lock.isEmpty)

        // Single tap -> ONCE
        lock.tap(LockableModifier.CONTROL, atMs = 1000L)
        assertEquals(ModifierHold.ONCE, lock.holdOf(LockableModifier.CONTROL))
        assertEquals(setOf(LockableModifier.CONTROL), lock.consume())
        assertEquals(ModifierHold.OFF, lock.holdOf(LockableModifier.CONTROL))

        // Tap outside lock window -> toggles OFF
        lock.tap(LockableModifier.CONTROL, atMs = 2000L)
        lock.tap(LockableModifier.CONTROL, atMs = 2500L)
        assertEquals(ModifierHold.OFF, lock.holdOf(LockableModifier.CONTROL))

        // Double tap within 350ms -> LOCKED (survives consume)
        lock.tap(LockableModifier.ALT, atMs = 3000L)
        lock.tap(LockableModifier.ALT, atMs = 3350L)
        assertEquals(ModifierHold.LOCKED, lock.holdOf(LockableModifier.ALT))
        assertEquals(setOf(LockableModifier.ALT), lock.consume())
        assertEquals(ModifierHold.LOCKED, lock.holdOf(LockableModifier.ALT))

        // Tap while locked -> OFF
        lock.tap(LockableModifier.ALT, atMs = 4000L)
        assertEquals(ModifierHold.OFF, lock.holdOf(LockableModifier.ALT))

        // Long press locks directly; clear removes all
        lock.lock(LockableModifier.CONTROL)
        lock.tap(LockableModifier.ALT, atMs = 5000L)
        assertEquals(setOf(LockableModifier.CONTROL, LockableModifier.ALT), lock.consume())
        assertEquals(ModifierHold.LOCKED, lock.holdOf(LockableModifier.CONTROL))
        assertEquals(ModifierHold.OFF, lock.holdOf(LockableModifier.ALT))
        lock.clear()
        assertTrue(lock.isEmpty)
    }

    @Test
    fun tmuxPrefixAndCopyModeSequencesMatchIos() {
        assertEquals("\u0002", TerminalAccessoryAction.tmuxPrefixSequence(null))
        assertEquals("\u0001", TerminalAccessoryAction.tmuxPrefixSequence("Ctrl+A"))
        assertEquals("\u001b", TerminalAccessoryAction.tmuxPrefixSequence("esc"))
        assertEquals("\t", TerminalAccessoryAction.tmuxPrefixSequence("tab"))
        assertEquals("", TerminalAccessoryAction.tmuxPrefixSequence("none"))
        assertEquals("\u0002[", TerminalAccessoryAction.tmuxCopyModeSequence(null))
        assertEquals("\u0001[", TerminalAccessoryAction.tmuxCopyModeSequence("C-a"))
        assertEquals("", TerminalAccessoryAction.tmuxCopyModeSequence("off"))
    }
}
