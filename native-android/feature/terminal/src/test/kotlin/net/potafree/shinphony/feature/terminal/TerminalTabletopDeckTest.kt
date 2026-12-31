package net.potafree.shinphony.feature.terminal

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.test.swipeUp
import net.potafree.shinphony.core.models.terminal.KeyBarItem
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierHold
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.input.CursorSteps
import net.potafree.shinphony.feature.terminal.input.InputMode
import net.potafree.shinphony.feature.terminal.ui.TerminalTabletopDeck
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w700dp-h408dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TerminalTabletopDeckTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun rendersStatusStripQuickControlsTwoRowKeyBarAndTrackpadAndDispatchesAllInteractions() {
        var filesClicks = 0
        var gitClicks = 0
        var monitorClicks = 0
        var screenClicks = 0
        var switcherClicks = 0
        var voiceClicks = 0
        val tappedItems = mutableListOf<KeyBarItem>()
        val lockedModifiers = mutableListOf<LockableModifier>()
        val pinnedActions = mutableListOf<TerminalAccessoryAction>()
        val trackpadSteps = mutableListOf<CursorSteps>()
        val scrollDeltas = mutableListOf<Float>()
        var trackpadTaps = 0

        compose.setContent {
            ShinTheme(dark = true) {
                TerminalTabletopDeck(
                    sessionTitle = "tidy error messages",
                    hostSubtitle = "studio-mac · fieldnotes",
                    inputMode = InputMode.COMPOSING,
                    config = TerminalWorkspaceController.defaultKeyBarConfig(),
                    modifierHolds = mapOf(LockableModifier.CONTROL to ModifierHold.LOCKED),
                    onItemTap = { tappedItems += it },
                    onModifierLongPress = { lockedModifiers += it },
                    onPinnedActionTap = { pinnedActions += it },
                    onOpenFiles = { filesClicks++ },
                    onOpenGit = { gitClicks++ },
                    onOpenHostMonitor = { monitorClicks++ },
                    onOpenRemoteScreen = { screenClicks++ },
                    onSwitcher = { switcherClicks++ },
                    onVoice = { voiceClicks++ },
                    onTrackpadCursorSteps = { trackpadSteps += it },
                    onTrackpadScroll = { scrollDeltas += it },
                    onTrackpadTap = { trackpadTaps++ },
                    hasNeedsYouBadge = true,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        // 1. Live status strip: session title, host, mode, active modifiers.
        compose.onNodeWithTag("tabletop-status-strip").assertIsDisplayed()
        compose.onNodeWithText("tidy error messages", substring = true).assertIsDisplayed()
        compose.onNodeWithText("studio-mac · fieldnotes", substring = true).assertIsDisplayed()
        compose.onNodeWithTag("tabletop-status-mode").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-status-modifiers").assertIsDisplayed()

        // 2. Quick Controls strip: Files, Git, Monitor, Remote Screen, Switcher, Voice.
        compose.onNodeWithTag("tabletop-quick-controls").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-quick-files").assertIsDisplayed().performClick()
        compose.onNodeWithTag("tabletop-quick-git").assertIsDisplayed().performClick()
        compose.onNodeWithTag("tabletop-quick-monitor").assertIsDisplayed().performClick()
        compose.onNodeWithTag("tabletop-quick-screen").assertIsDisplayed().performClick()
        compose.onNodeWithTag("tabletop-quick-switcher").assertIsDisplayed().performClick()
        compose.onNodeWithTag("tabletop-quick-voice").assertIsDisplayed().performClick()
        assertEquals(1, filesClicks)
        assertEquals(1, gitClicks)
        assertEquals(1, monitorClicks)
        assertEquals(1, screenClicks)
        assertEquals(1, switcherClicks)
        assertEquals(1, voiceClicks)

        // 3. Two-row expanded KeyBar: Row 1 & Row 2 present and dispatch taps + modifier long-press.
        compose.onNodeWithTag("tabletop-expanded-keybar").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-keybar-row-1").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-keybar-row-2").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-key-escape").assertIsDisplayed().performClick()
        compose.onNodeWithTag("tabletop-key-alt").assertIsDisplayed().performTouchInput { longClick(center) }
        compose.onNodeWithTag("tabletop-key-enter").assertIsDisplayed().performClick()
        assertTrue(tappedItems.contains(KeyBarItem.Action(TerminalAccessoryAction.ESCAPE)))
        assertEquals(listOf(LockableModifier.ALT), lockedModifiers)
        assertEquals(listOf(TerminalAccessoryAction.ENTER), pinnedActions)

        // 4. Dedicated Trackpad / Scroll pad: tap, swipe cursor, and vertical scroll strip.
        val pad = compose.onNodeWithTag("tabletop-trackpad-pad").assertIsDisplayed()
        pad.performClick()
        assertEquals(1, trackpadTaps)

        pad.performTouchInput {
            swipeRight(
                startX = left + width * 0.2f,
                endX = left + width * 0.7f,
                durationMillis = 120L,
            )
        }
        assertTrue("Expected positive horizontal cursor steps on trackpad swipe right", trackpadSteps.any { it.h > 0 })

        compose.onNodeWithTag("tabletop-scroll-strip").assertIsDisplayed().performTouchInput {
            swipeUp(
                startY = bottom - 16f,
                endY = top + 16f,
                durationMillis = 120L,
            )
        }
        assertTrue("Expected scroll events on vertical scroll strip drag", scrollDeltas.isNotEmpty())
    }
}
