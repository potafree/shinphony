package net.potafree.shinphony.feature.home

import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.height
import kotlin.math.abs
import net.potafree.shinphony.core.inventory.HomeComputerSummary
import net.potafree.shinphony.core.inventory.HomeInventorySnapshot
import net.potafree.shinphony.core.inventory.HomeSessionCard
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.routing.DiscoveredTarget
import net.potafree.shinphony.core.routing.QuickSwitcherPeer
import net.potafree.shinphony.core.routing.QuickSwitcherState
import net.potafree.shinphony.design.ShinSpacing
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class HomeUiInteractionTest {

    @get:Rule
    val compose = createComposeRule()

    private fun sampleRichController(
        onPinToggled: (HomeSessionCard, Boolean) -> Unit = { _, _ -> },
        onCloseTab: (String) -> Unit = {},
        onNewShell: (String) -> Unit = {},
        onRefreshComputer: (String) -> Unit = {},
        onEditComputer: (String) -> Unit = {},
        onAddComputer: () -> Unit = {},
        extraContinueCards: Int = 0,
    ): HomeController {
        val nowMs = 1_735_000_600_000L
        val mac = ServerProfile(
            id = "srv-mac",
            name = "Production",
            host = "prod.example.test",
            username = "deploy",
        )
        val t1 = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t1", 100L),
            name = "t1",
            directory = "/srv/work/fieldnotes",
            hcName = "tidy error messages",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 100L,
        )
        val t2 = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t2", 200L),
            name = "t2",
            directory = "/srv/work/fieldnotes",
            hcName = "add search to notes",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 200L,
        )
        val t3 = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t3", 300L),
            name = "t3",
            directory = "/srv/work/fieldnotes",
            hcName = "work",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 300L,
        )
        val needsCard = HomeSessionCard(
            id = t1.canonicalIdentity,
            serverId = mac.id,
            serverName = mac.name,
            title = "tidy error messages",
            target = t1,
            openSessionId = "tab-1",
            agent = "claude-code",
            activity = "question",
            message = "Keep the old error codes as aliases?",
            directory = "/srv/work/fieldnotes",
            updatedAtMs = nowMs - 60_000L,
            isOpen = true,
            isPinned = false,
            isConnected = true,
        )
        val continueCard1 = HomeSessionCard(
            id = t2.canonicalIdentity,
            serverId = mac.id,
            serverName = mac.name,
            title = "add search to notes",
            target = t2,
            openSessionId = "tab-2",
            agent = "claude-code",
            activity = "working",
            directory = "/srv/work/fieldnotes",
            updatedAtMs = nowMs - 10_000L,
            isOpen = true,
            isPinned = true,
            isConnected = true,
            snapshotCapturedAtMs = nowMs - 5_000L,
        )
        val continueCard2 = HomeSessionCard(
            id = t3.canonicalIdentity,
            serverId = mac.id,
            serverName = mac.name,
            title = "work",
            target = t3,
            openSessionId = "tab-3",
            agent = null,
            activity = "working",
            directory = "/srv/work/fieldnotes",
            updatedAtMs = nowMs - 60_000L,
            isOpen = true,
            isPinned = true,
            isConnected = true,
            snapshotCapturedAtMs = nowMs - 15_000L,
        )
        val extraCards = (1..extraContinueCards).map { idx ->
            val name = "t${idx + 3}"
            val target = SessionTarget(
                provider = SessionProvider.HC,
                identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", name, 300L + idx),
                name = name,
                directory = "/srv/work/extra-$idx",
                hcName = "extra session $idx",
                hcSocket = "/tmp/hc.sock",
                hcCoreId = "c1",
                hcCreatedMs = 300L + idx,
            )
            HomeSessionCard(
                id = target.canonicalIdentity,
                serverId = mac.id,
                serverName = mac.name,
                title = "extra session $idx",
                target = target,
                openSessionId = "tab-${idx + 3}",
                agent = "codex",
                activity = "working",
                directory = "/srv/work/extra-$idx",
                updatedAtMs = nowMs - (idx + 2) * 60_000L,
                isOpen = true,
                isConnected = true,
                snapshotCapturedAtMs = nowMs - 20_000L,
            )
        }

        val openSessions = listOf(
            OpenSessionRecord(id = "tab-1", serverId = mac.id, title = "tidy error messages", target = t1),
            OpenSessionRecord(id = "tab-2", serverId = mac.id, title = "add search to notes", target = t2),
            OpenSessionRecord(id = "tab-3", serverId = mac.id, title = "work", target = t3),
        ) + extraCards.mapNotNull { card ->
            card.openSessionId?.let { OpenSessionRecord(id = it, serverId = mac.id, title = card.title, target = card.target) }
        }
        val discovered = listOf(
            DiscoveredTarget(id = t1.canonicalIdentity, serverId = mac.id, target = t1, hcNameKnown = true, agent = "claude-code"),
            DiscoveredTarget(id = t2.canonicalIdentity, serverId = mac.id, target = t2, hcNameKnown = true, agent = "claude-code"),
            DiscoveredTarget(id = t3.canonicalIdentity, serverId = mac.id, target = t3, hcNameKnown = true),
        ) + extraCards.mapNotNull { card ->
            card.target?.let { DiscoveredTarget(id = it.canonicalIdentity, serverId = mac.id, target = it, hcNameKnown = true, agent = card.agent) }
        }

        val snapshot = HomeInventorySnapshot(
            needsYou = listOf(needsCard),
            continueWorking = listOf(continueCard1, continueCard2) + extraCards,
            computers = listOf(
                HomeComputerSummary(
                    server = mac,
                    platform = ServerPlatform.DARWIN,
                    connected = true,
                ),
            ),
        )
        return HomeController(
            initialState = HomeUiState(
                snapshot = snapshot,
                openSessions = openSessions,
                discoveredTargets = discovered,
                nowMs = nowMs,
                quickSwitcher = QuickSwitcherState(
                    activePeerId = "tab-1",
                    peers = listOf(
                        QuickSwitcherPeer(
                            id = "tab-1",
                            title = "tidy error messages",
                            hostName = "Production",
                            isCurrent = true,
                            isConnected = true,
                            needsYou = true,
                            harness = "Claude Code",
                            lastFocusedMs = nowMs - 5_000L,
                        ),
                        QuickSwitcherPeer(
                            id = "tab-2",
                            title = "add search to notes",
                            hostName = "Production",
                            isCurrent = false,
                            isConnected = true,
                            harness = "Claude Code",
                            lastFocusedMs = nowMs - 10_000L,
                        ),
                    ),
                ),
                thumbnails = mapOf(
                    "tab-1" to HomeSnapshotThumbnail(nowMs - 5_000L, listOf("$ npm test", "Waiting...")),
                    "tab-2" to HomeSnapshotThumbnail(nowMs - 5_000L, listOf("$ git status", "25 passed")),
                    "tab-3" to HomeSnapshotThumbnail(nowMs - 15_000L, listOf("$ pnpm dev", "ready")),
                ),
            ),
            onPinToggled = onPinToggled,
            onCloseTab = onCloseTab,
            onNewShell = onNewShell,
            onRefreshComputer = onRefreshComputer,
            onEditComputer = onEditComputer,
            onAddComputer = onAddComputer,
        )
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeCompactHeaderHasCombinedSettingsAndAddPillWithoutStandaloneQuickSwitcher() {
        var settingsClicks = 0
        var addClicks = 0
        var newShellServerId: String? = null
        var remoteScreenServerId: String? = null
        var monitorServerId: String? = null
        var editServerId: String? = null

        val controller = sampleRichController(
            onAddComputer = { addClicks += 1 },
            onNewShell = { newShellServerId = it },
            onEditComputer = { editServerId = it },
        )

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = false,
                onOpenSettings = { settingsClicks += 1 },
                onOpenRemoteScreen = { remoteScreenServerId = it },
                onOpenHostMonitor = { monitorServerId = it },
            )
        }

        // Combined [Settings | +] pill; standalone Quick Switcher button MUST NOT exist on Home top bar.
        compose.onNodeWithTag("home-header-action-pill").assertIsDisplayed()
        compose.onNodeWithTag("home-open-switcher").assertDoesNotExist()

        val settingsHeight = compose.onNodeWithTag("home-open-settings").assertIsDisplayed().getUnclippedBoundsInRoot().height
        val addHeight = compose.onNodeWithTag("home-header-add-computer").assertIsDisplayed().getUnclippedBoundsInRoot().height

        val minTouch = ShinSpacing.touch.dp - 0.5.dp
        assertTrue("Settings button height ($settingsHeight) must be >= 44.dp", settingsHeight >= minTouch)
        assertTrue("Add button height ($addHeight) must be >= 44.dp", addHeight >= minTouch)
        assertTrue(
            "Combined pill icons must share height: settings=$settingsHeight, add=$addHeight",
            abs(settingsHeight.value - addHeight.value) <= 0.5f,
        )

        compose.onNodeWithTag("home-open-settings").performClick()
        assertEquals(1, settingsClicks)

        // Tapping '+' opens monochrome DropdownMenu with Add computer / New shell / Remote screen / Quick switcher / Edit / Host monitor.
        compose.onNodeWithTag("home-header-add-computer").performClick()
        compose.onNodeWithTag("home-add-dropdown-menu").assertIsDisplayed()
        compose.onNodeWithTag("home-add-menu-add-computer").assertIsDisplayed()
        compose.onNodeWithTag("home-add-menu-new-shell").assertIsDisplayed()
        compose.onNodeWithTag("home-add-menu-remote-screen").assertIsDisplayed()
        compose.onNodeWithTag("home-add-menu-quick-switcher").assertIsDisplayed()
        compose.onNodeWithTag("home-add-menu-edit-computer").assertIsDisplayed()
        compose.onNodeWithTag("home-add-menu-host-monitor").assertIsDisplayed()

        compose.onNodeWithTag("home-add-menu-new-shell").performClick()
        assertEquals("srv-mac", newShellServerId)

        compose.onNodeWithTag("home-header-add-computer").performClick()
        compose.onNodeWithTag("home-add-menu-remote-screen").performClick()
        assertEquals("srv-mac", remoteScreenServerId)

        compose.onNodeWithTag("home-header-add-computer").performClick()
        compose.onNodeWithTag("home-add-menu-host-monitor").performClick()
        assertEquals("srv-mac", monitorServerId)

        compose.onNodeWithTag("home-header-add-computer").performClick()
        compose.onNodeWithTag("home-add-menu-edit-computer").performClick()
        assertEquals("srv-mac", editServerId)

        compose.onNodeWithTag("home-header-add-computer").performClick()
        compose.onNodeWithTag("home-add-menu-add-computer").performClick()
        assertEquals(1, addClicks)
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h600dp-notnight-xhdpi")
    fun homeWideHeaderHasCombinedPillWithoutStandaloneQuickSwitcher() {
        val controller = sampleRichController()

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = false,
                onOpenSettings = {},
            )
        }

        compose.onNodeWithTag("home-header-action-pill").assertIsDisplayed()
        compose.onNodeWithTag("home-open-switcher").assertDoesNotExist()
        compose.onNodeWithTag("home-open-settings").assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("home-header-add-computer").assertIsDisplayed().assertHeightIsAtLeast(44.dp)
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun sessionCardsHaveZeroInlineButtonsAndExposeContextMenuOnLongPress() {
        val pinEvents = mutableListOf<Pair<String, Boolean>>()
        val closedTabs = mutableListOf<String>()
        val controller = sampleRichController(
            onPinToggled = { card, pin -> pinEvents += card.title to pin },
            onCloseTab = { closedTabs += it },
        )

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = true,
                onOpenSettings = {},
            )
        }

        // Needs You carousel with NO thumbnail and ZERO inline action buttons.
        compose.onNodeWithTag("home-needs-you-carousel").assertIsDisplayed()
        compose.onNodeWithTag("card-thumbnail-t1").assertDoesNotExist()
        compose.onNodeWithTag("card-rename-t1").assertDoesNotExist()
        compose.onNodeWithTag("card-pin-t1").assertDoesNotExist()
        compose.onNodeWithTag("card-close-t1").assertDoesNotExist()

        // Continue Working cards have ZERO inline action buttons.
        compose.onNodeWithTag("card-rename-t2").assertDoesNotExist()
        compose.onNodeWithTag("card-pin-t2").assertDoesNotExist()
        compose.onNodeWithTag("card-close-t2").assertDoesNotExist()
        compose.onNodeWithText("Rename session").assertDoesNotExist()
        compose.onNodeWithText("Unpin session").assertDoesNotExist()
        compose.onNodeWithText("Close tab").assertDoesNotExist()

        // Long-press Needs You card opens Context Menu with Open / Rename / Pin / Close.
        compose.onNodeWithTag("home-card-t1").performTouchInput { longClick() }
        compose.onNodeWithTag("session-context-menu-t1").assertIsDisplayed()
        compose.onNodeWithTag("context-menu-open-t1").assertIsDisplayed()
        compose.onNodeWithTag("context-menu-rename-t1").assertIsDisplayed()
        compose.onNodeWithTag("context-menu-pin-t1").assertIsDisplayed()
        compose.onNodeWithTag("context-menu-close-t1").assertIsDisplayed()

        // Invoke Rename via context menu.
        compose.onNodeWithTag("context-menu-rename-t1").performClick()
        compose.onNodeWithTag("session-rename-overlay").assertIsDisplayed()
        assertNotNull(controller.state.value.activeRename)
        compose.onNodeWithTag("session-rename-cancel").performClick()

        // Long-press Continue Working card opens Context Menu; invoke Pin & Close.
        compose.onNodeWithTag("home-card-t2").performTouchInput { longClick() }
        compose.onNodeWithTag("session-context-menu-t2").assertIsDisplayed()
        compose.onNodeWithTag("context-menu-pin-t2").performClick()
        assertEquals(listOf("add search to notes" to false), pinEvents)

        compose.onNodeWithTag("home-card-t2").performTouchInput { longClick() }
        compose.onNodeWithTag("context-menu-close-t2").performClick()
        assertEquals(listOf("tab-2"), closedTabs)
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun continueWorkingRendersTwoColumnGridCappedAtFourWithShowAllFooter() {
        val controller = sampleRichController(extraContinueCards = 3)

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = true,
                onOpenSettings = {},
            )
        }

        compose.onNodeWithTag("home-continue-working-grid").assertIsDisplayed()
        val leftCardBounds = compose.onNodeWithTag("home-card-t2").assertIsDisplayed().getUnclippedBoundsInRoot()
        val rightCardBounds = compose.onNodeWithTag("home-card-t3").assertIsDisplayed().getUnclippedBoundsInRoot()

        assertTrue(
            "Continue Working must render 2 columns side-by-side: left=$leftCardBounds, right=$rightCardBounds",
            abs(leftCardBounds.top.value - rightCardBounds.top.value) <= 2f &&
                rightCardBounds.left >= leftCardBounds.right,
        )

        // 5th card (t6) is hidden when collapsed at 4 cards (2x2).
        compose.onNodeWithTag("home-card-t6").assertDoesNotExist()
        compose.onNodeWithTag("home-continue-show-all").performScrollTo().assertIsDisplayed().performClick()
        compose.onNodeWithTag("home-card-t6").performScrollTo().assertIsDisplayed()
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun computerRowHasZeroInlinePillsAndExposesAllActionsViaLongPressContextMenu() {
        val invoked = mutableListOf<String>()
        val controller = sampleRichController(
            onNewShell = { invoked += "shell:$it" },
            onRefreshComputer = { invoked += "refresh:$it" },
            onEditComputer = { invoked += "edit:$it" },
        )

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = true,
                onOpenRemoteScreen = { invoked += "screen:$it" },
                onOpenFiles = { invoked += "files:$it" },
                onOpenGit = { invoked += "git:$it" },
                onOpenHostMonitor = { invoked += "monitor:$it" },
                onOpenSettings = {},
            )
        }

        // ZERO inline button-soup pills before long-press!
        compose.onNodeWithTag("computer-new-shell-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-remote-screen-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-files-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-git-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-monitor-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-refresh-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("computer-edit-srv-mac").assertDoesNotExist()
        compose.onNodeWithText("Open Remote Screen").assertDoesNotExist()
        compose.onNodeWithText("Host monitor").assertDoesNotExist()
        compose.onNodeWithText("Edit computer").assertDoesNotExist()

        // Compact trailing '+' and expand chevron exist on the grouped computer row.
        compose.onNodeWithTag("home-computer-srv-mac").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("computer-add-shell-srv-mac")
            .assertIsDisplayed()
            .assertWidthIsAtLeast(48.dp)
            .assertHeightIsAtLeast(48.dp)
            .performClick()
        assertEquals(listOf("shell:srv-mac"), invoked)

        // Long-press computer row reveals full iOS-faithful Context Menu.
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-context-menu-srv-mac").assertIsDisplayed()
        compose.onNodeWithTag("computer-menu-new-shell-srv-mac").assertIsDisplayed()
        compose.onNodeWithTag("computer-menu-remote-screen-srv-mac").assertIsDisplayed()
        compose.onNodeWithTag("computer-menu-files-srv-mac").assertIsDisplayed()
        compose.onNodeWithTag("computer-menu-git-srv-mac").assertIsDisplayed()
        compose.onNodeWithTag("computer-menu-monitor-srv-mac").assertIsDisplayed()
        compose.onNodeWithTag("computer-menu-refresh-srv-mac").assertIsDisplayed()
        compose.onNodeWithTag("computer-menu-edit-srv-mac").assertIsDisplayed()
        compose.onNodeWithTag("computer-menu-delete-srv-mac").assertIsDisplayed()

        compose.onNodeWithTag("computer-menu-files-srv-mac").performClick()
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-menu-git-srv-mac").performClick()
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-menu-monitor-srv-mac").performClick()
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-menu-refresh-srv-mac").performClick()
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-menu-edit-srv-mac").performClick()

        assertEquals(
            listOf(
                "shell:srv-mac",
                "files:srv-mac",
                "git:srv-mac",
                "monitor:srv-mac",
                "refresh:srv-mac",
                "edit:srv-mac",
            ),
            invoked,
        )
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeEmptyStateWithSandboxSessionExposesManualSshAction() {
        var addClicks = 0
        var manualSshClicks = 0
        val controller = HomeController(
            initialState = HomeUiState(
                snapshot = HomeInventorySnapshot(),
                openSessions = listOf(
                    OpenSessionRecord(
                        id = "tab-local",
                        serverId = "local-sandbox",
                        title = "Terminal",
                    ),
                ),
            ),
            onAddComputer = { addClicks += 1 },
            onConnectSshManually = { manualSshClicks += 1 },
        )

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = false,
                onOpenSettings = {},
            )
        }

        compose.onNodeWithTag("home-empty-state").assertIsDisplayed()
        compose.onNodeWithTag("home-empty-add-computer").assertIsDisplayed().performClick()
        assertEquals(1, addClicks)

        compose.onNodeWithTag("home-empty-manual-ssh").assertIsDisplayed().performClick()
        assertEquals(1, manualSshClicks)
    }
}
