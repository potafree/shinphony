package net.potafree.shinphony.feature.terminal

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.ui.TerminalKeyBar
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
@Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TerminalKeyBarHardwareModeTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun hardwareKeyboardAutoCompactsIntoToggleableSlimRailWithZeroPolling() {
        var switcherTaps = 0
        var voiceTaps = 0
        var attachTaps = 0

        compose.setContent {
            ShinTheme(dark = true) {
                TerminalKeyBar(
                    config = TerminalWorkspaceController.defaultKeyBarConfig(),
                    modifierHolds = emptyMap(),
                    onItemTap = { item ->
                        if (item is net.potafree.shinphony.core.models.terminal.KeyBarItem.Action &&
                            item.action == TerminalAccessoryAction.ATTACH
                        ) {
                            attachTaps++
                        }
                    },
                    onModifierLongPress = {},
                    onPinnedActionTap = { action ->
                        when (action) {
                            TerminalAccessoryAction.SWITCHER -> switcherTaps++
                            TerminalAccessoryAction.VOICE -> voiceTaps++
                            else -> Unit
                        }
                    },
                    centresKeys = true,
                    hasHardwareKeyboard = true,
                    forceExpandedInTabletop = false,
                )
            }
        }

        // Compact slim rail is displayed by default when hardware keyboard is attached.
        compose.onNodeWithTag("terminal-keybar-hw-slim-rail").assertIsDisplayed()
        compose.onNodeWithTag("terminal-key-attach").assertIsDisplayed().performClick()
        compose.onNodeWithTag("terminal-key-switcher").assertIsDisplayed().performClick()
        compose.onNodeWithTag("terminal-key-voice").assertIsDisplayed().performClick()
        compose.onNodeWithTag("terminal-key-escape").assertDoesNotExist()

        assertEquals(1, attachTaps)
        assertEquals(1, switcherTaps)
        assertEquals(1, voiceTaps)

        // Tap expand chevron -> expands full KeyBar with collapse chevron.
        compose.onNodeWithTag("terminal-keybar-hw-expand").assertIsDisplayed().performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("terminal-key-escape").assertIsDisplayed()
        compose.onNodeWithTag("terminal-keybar-hw-collapse").assertIsDisplayed().performClick()
        compose.waitForIdle()

        // Collapses cleanly back into slim rail.
        compose.onNodeWithTag("terminal-keybar-hw-slim-rail").assertIsDisplayed()
        compose.onNodeWithTag("terminal-key-escape").assertDoesNotExist()
    }

    @Test
    fun forceExpandedInTabletopKeepsFullKeyBarEvenWithHardwareKeyboard() {
        compose.setContent {
            ShinTheme(dark = true) {
                TerminalKeyBar(
                    config = TerminalWorkspaceController.defaultKeyBarConfig(),
                    modifierHolds = emptyMap(),
                    onItemTap = {},
                    onModifierLongPress = {},
                    onPinnedActionTap = {},
                    centresKeys = true,
                    hasHardwareKeyboard = true,
                    forceExpandedInTabletop = true,
                )
            }
        }

        compose.onNodeWithTag("terminal-keybar-hw-slim-rail").assertDoesNotExist()
        compose.onNodeWithTag("terminal-key-escape").assertIsDisplayed()
    }

    @Test
    fun centresKeysCentersShortKeyGroupInsideWideScrollArea() {
        val compactConfig = KeyBarConfig(
            actions = listOf(
                TerminalAccessoryAction.ESCAPE,
                TerminalAccessoryAction.TAB,
                TerminalAccessoryAction.PASTE,
            ),
            pinnedActions = listOf(
                TerminalAccessoryAction.SWITCHER,
                TerminalAccessoryAction.VOICE,
                TerminalAccessoryAction.ENTER,
            ),
        )

        compose.setContent {
            ShinTheme(dark = true) {
                TerminalKeyBar(
                    config = compactConfig,
                    modifierHolds = emptyMap(),
                    onItemTap = {},
                    onModifierLongPress = {},
                    onPinnedActionTap = {},
                    centresKeys = true,
                )
            }
        }

        val scrollBounds = compose.onNodeWithTag("terminal-keybar-scroll").getUnclippedBoundsInRoot()
        val firstKeyBounds = compose.onNodeWithTag("terminal-key-tmux").getUnclippedBoundsInRoot()
        assertTrue(
            "When centresKeys=true on 1180dp wide bar, first key (${firstKeyBounds.left}) must be inset well past scroll left (${scrollBounds.left})",
            firstKeyBounds.left > scrollBounds.left + 80.dp,
        )
    }
}
