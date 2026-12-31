package net.potafree.shinphony.feature.home

import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.inventory.HomeComputerSummary
import net.potafree.shinphony.core.inventory.HomeInventorySnapshot
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.routing.QuickSwitcherPeer
import net.potafree.shinphony.core.routing.QuickSwitcherState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
class HomeVisualParityTest {

    @get:Rule
    val compose = createComposeRule()

    private fun sampleController(
        openSwitcher: Boolean = false,
        onCloseTab: (String) -> Unit = {},
    ): HomeController {
        val mac = ServerProfile(
            id = "srv-mac",
            name = "Studio Mac",
            host = "studio.example.test",
            username = "dev",
        )
        val snapshot = HomeInventorySnapshot(
            computers = listOf(
                HomeComputerSummary(
                    server = mac,
                    platform = ServerPlatform.DARWIN,
                    connected = true,
                ),
            ),
        )
        val openSessions = listOf(
            OpenSessionRecord(id = "tab-1", serverId = mac.id, title = "Auth Review"),
            OpenSessionRecord(id = "tab-2", serverId = mac.id, title = "Build Pipeline"),
        )
        val peers = listOf(
            QuickSwitcherPeer(
                id = "tab-1",
                title = "Auth Review",
                hostName = "Studio Mac",
                isCurrent = true,
                isConnected = true,
                needsYou = true,
                harness = "Claude Code",
                address = "t1",
                lastFocusedMs = 1_000L,
            ),
            QuickSwitcherPeer(
                id = "tab-2",
                title = "Build Pipeline",
                hostName = "Studio Mac",
                isCurrent = false,
                isConnected = true,
                harness = "Codex",
                address = "t2",
                lastFocusedMs = 2_000L,
            ),
        )
        return HomeController(
            initialState = HomeUiState(
                snapshot = snapshot,
                openSessions = openSessions,
                quickSwitcher = QuickSwitcherState(
                    activePeerId = "tab-1",
                    isSheetOpen = openSwitcher,
                    peers = peers,
                ),
            ),
            onCloseTab = onCloseTab,
        )
    }

    @Test
    fun homeHeaderUsesSingleCombinedSettingsAndAddPillWith48dpTouchTargets() {
        val controller = sampleController()
        var settingsClicks = 0

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = false,
                onOpenSettings = { settingsClicks += 1 },
            )
        }

        compose.onNodeWithTag("home-header-action-pill").assertIsDisplayed()
        compose.onNodeWithTag("home-open-switcher").assertDoesNotExist()
        compose.onNodeWithContentDescription("Quick switcher").assertDoesNotExist()

        compose.onNodeWithContentDescription("Add computer")
            .assertIsDisplayed()
            .assertHasClickAction()
            .assertWidthIsAtLeast(48.dp)
            .assertHeightIsAtLeast(48.dp)

        compose.onNodeWithContentDescription("Settings")
            .assertIsDisplayed()
            .assertHasClickAction()
            .assertWidthIsAtLeast(48.dp)
            .assertHeightIsAtLeast(48.dp)
            .performClick()

        assertEquals(1, settingsClicks)
    }

    @Test
    fun homeComputersSectionUsesCompactGroupedRowWithMonogramTrailingActionsAndContextMenu() {
        val controller = sampleController()
        val opened = mutableListOf<String>()

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = false,
                onOpenRemoteScreen = { opened += "screen:$it" },
                onOpenFiles = { opened += "files:$it" },
                onOpenGit = { opened += "git:$it" },
                onOpenHostMonitor = { opened += "monitor:$it" },
            )
        }

        compose.onNodeWithTag("home-computers-section").assertIsDisplayed()
        compose.onNodeWithTag("computer-monogram-srv-mac", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("computer-add-shell-srv-mac")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("computer-expand-srv-mac")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(48.dp)

        // Zero inline action pills on the Computer row.
        compose.onNodeWithTag("computer-new-shell-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-remote-screen-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-files-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-git-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-monitor-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-refresh-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-edit-srv-mac").assertDoesNotExist()

        // All 4 callbacks reachable cleanly via long-press context menu.
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-menu-remote-screen-srv-mac").assertIsDisplayed().performClick()
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-menu-files-srv-mac").assertIsDisplayed().performClick()
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-menu-git-srv-mac").assertIsDisplayed().performClick()
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-menu-monitor-srv-mac").assertIsDisplayed().performClick()

        assertEquals(
            listOf("screen:srv-mac", "files:srv-mac", "git:srv-mac", "monitor:srv-mac"),
            opened,
        )
    }

    @Test
    fun homeEmptyHeroUsesShinEmptyStateAndIconBackedSettingsButton() {
        val controller = HomeController()
        var settingsClicks = 0

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = true,
                onOpenSettings = { settingsClicks += 1 },
            )
        }

        compose.onNodeWithTag("home-empty-welcome").assertIsDisplayed()
        compose.onNodeWithTag("home-empty-state-hero").assertIsDisplayed()
        compose.onNodeWithContentDescription("Settings")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(48.dp)
            .performClick()

        assertEquals(1, settingsClicks)
    }

    @Test
    fun quickSwitcherUsesCleanGroupedRowsWithLongPressContextMenuAndZeroInlineButtons() {
        val closed = mutableListOf<String>()
        val controller = sampleController(openSwitcher = true, onCloseTab = { closed += it })

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = true,
            )
        }

        compose.onNodeWithTag("quick-switcher-header").assertIsDisplayed()
        compose.onNodeWithTag("quick-switcher-list-section").assertIsDisplayed()
        compose.onNodeWithTag("quick-switcher-active-check-tab-1", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithContentDescription("Close")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(48.dp)

        // Long-press peer opens Context Menu [Open, Rename, Close].
        compose.onNodeWithTag("quick-switcher-peer-tab-2").performTouchInput { longClick() }
        compose.onNodeWithTag("switcher-context-menu-tab-2").assertIsDisplayed()
        compose.onNodeWithTag("switcher-menu-open-tab-2").assertIsDisplayed()
        compose.onNodeWithTag("switcher-menu-rename-tab-2").assertIsDisplayed()
        compose.onNodeWithTag("switcher-menu-close-tab-2").assertIsDisplayed()

        compose.onNodeWithTag("switcher-menu-rename-tab-2").performClick()
        assertNotNull(controller.state.value.activeRename)
        controller.cancelRename()

        controller.openQuickSwitcher()
        compose.onNodeWithTag("quick-switcher-peer-tab-2").performTouchInput { longClick() }
        compose.onNodeWithTag("switcher-menu-close-tab-2").performClick()
        assertEquals(listOf("tab-2"), closed)
    }
}
