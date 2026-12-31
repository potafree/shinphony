package net.potafree.shinphony.feature.terminal

import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.feature.terminal.ui.TerminalOverlaySheet
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceOverlay
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w360dp-h780dp-notnight-xxhdpi")
class TerminalQuickToolsTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun localSandboxTabHidesQuickToolsButton() {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "Local Shell",
        )

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = false,
                onNavigateHome = {},
                onRenameSession = {},
            ) {}
        }

        compose.onNodeWithTag("terminal-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("top-bar-tools").assertDoesNotExist()
    }

    @Test
    fun remoteTabShowsToolsButtonAndInvokesFilesGitMonitorScreenCallbacks() {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "prod-web-01",
        )
        var filesClicks = 0
        var gitClicks = 0
        var monitorClicks = 0
        var screenClicks = 0

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = false,
                onNavigateHome = {},
                onRenameSession = {},
                onOpenFiles = { filesClicks++ },
                onOpenGit = { gitClicks++ },
                onOpenHostMonitor = { monitorClicks++ },
                onOpenRemoteScreen = { screenClicks++ },
            ) {}
        }

        // Sleek top bar on narrow 360dp phone: Tools button is >= 44dp and opens in-window sheet.
        compose.onNodeWithTag("top-bar-tools")
            .assertIsDisplayed()
            .assertWidthIsAtLeast(44.dp)
            .assertHeightIsAtLeast(44.dp)
            .performClick()
        compose.waitForIdle()

        assertEquals(TerminalOverlaySheet.TOOLS, controller.state.value.activeSheet)
        compose.onNodeWithTag("terminal-tools-sheet").assertIsDisplayed()

        // Files
        compose.onNodeWithTag("terminal-tool-files")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(44.dp)
            .performClick()
        compose.waitForIdle()
        assertEquals(1, filesClicks)
        assertEquals(TerminalOverlaySheet.NONE, controller.state.value.activeSheet)

        // Git
        controller.openToolsSheet()
        compose.waitForIdle()
        compose.onNodeWithTag("terminal-tool-git")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(44.dp)
            .performClick()
        compose.waitForIdle()
        assertEquals(1, gitClicks)
        assertEquals(TerminalOverlaySheet.NONE, controller.state.value.activeSheet)

        // Host Monitor
        controller.openToolsSheet()
        compose.waitForIdle()
        compose.onNodeWithTag("terminal-tool-monitor")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(44.dp)
            .performClick()
        compose.waitForIdle()
        assertEquals(1, monitorClicks)
        assertEquals(TerminalOverlaySheet.NONE, controller.state.value.activeSheet)

        // Remote Screen
        controller.openToolsSheet()
        compose.waitForIdle()
        compose.onNodeWithTag("terminal-tool-screen")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(44.dp)
            .performClick()
        compose.waitForIdle()
        assertEquals(1, screenClicks)
        assertEquals(TerminalOverlaySheet.NONE, controller.state.value.activeSheet)
    }
}
