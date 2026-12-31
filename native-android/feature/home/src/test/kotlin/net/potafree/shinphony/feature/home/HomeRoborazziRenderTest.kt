package net.potafree.shinphony.feature.home

import androidx.compose.ui.test.MouseButton
import androidx.compose.ui.test.performMouseInput
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.core.inventory.HomeInventoryBuilder
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.session.HomePinRecord
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.routing.DiscoveredTarget
import net.potafree.shinphony.core.routing.QuickSwitcherPeer
import net.potafree.shinphony.core.routing.QuickSwitcherState
import net.potafree.shinphony.core.sessions.DiscoveredSession
import net.potafree.shinphony.core.sessions.DiscoveryManager
import net.potafree.shinphony.core.sessions.RemoteDiscoveryResult
import net.potafree.shinphony.core.sessions.RemoteShellCapabilities
import net.potafree.shinphony.core.sessions.TmuxWindowInfo
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class HomeRoborazziRenderTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeCompactLight() = renderCompact(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeCompactDark() = renderCompact(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h600dp-notnight-xhdpi")
    fun homeTablet2PaneLight() = renderTablet2Pane(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h600dp-notnight-xhdpi")
    fun homeTablet2PaneDark() = renderTablet2Pane(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeEmptyWelcomeLight() = renderEmptyWelcome(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeEmptyWelcomeDark() = renderEmptyWelcome(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeQuickSwitcherLight() = renderQuickSwitcher(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeQuickSwitcherDark() = renderQuickSwitcher(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w820dp-h1180dp-notnight-xhdpi")
    fun homeTabletPortraitLight() = renderTablet2Pane(false, "light", scene = "tablet-portrait")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w820dp-h1180dp-notnight-xhdpi")
    fun homeTabletPortraitDark() = renderTablet2Pane(true, "dark", scene = "tablet-portrait")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun homeTabletLandscapeLight() = renderTablet2Pane(false, "light", scene = "tablet-landscape")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun homeTabletLandscapeDark() = renderTablet2Pane(true, "dark", scene = "tablet-landscape")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun homeBookHingeLight() = renderTablet2Pane(false, "light", scene = "book-hinge", book = true)

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun homeBookHingeDark() = renderTablet2Pane(true, "dark", scene = "book-hinge", book = true)

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun secondaryClickOpensExistingSessionAndComputerMenus() {
        val controller = sampleController()
        compose.setContent { HomeScreen(controller, darkChrome = true) }
        compose.onNodeWithTag("home-card-t1").performMouseInput {
            moveTo(center)
            press(MouseButton.Secondary)
            release(MouseButton.Secondary)
        }
        compose.onNodeWithTag("context-menu-rename-t1").performClick()
        assertNotNull(controller.state.value.activeRename)
        compose.onNodeWithTag("session-rename-cancel").performClick()
        compose.onNodeWithTag("home-computer-srv-prod").performMouseInput {
            moveTo(center)
            press(MouseButton.Secondary)
            release(MouseButton.Secondary)
        }
        compose.onNodeWithTag("computer-menu-edit-srv-prod").performClick()
    }

    private fun renderCompact(dark: Boolean, suffix: String) {
        val controller = sampleController()
        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = dark,
                onOpenRemoteScreen = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenSettings = {},
            )
        }
        compose.onNodeWithTag("home-compact-layout").assertIsDisplayed()
        compose.onNodeWithTag("home-header-action-pill").assertIsDisplayed()
        compose.onNodeWithTag("home-open-switcher").assertDoesNotExist()
        compose.onNodeWithTag("home-needs-you-carousel").assertIsDisplayed()
        compose.onNodeWithTag("home-continue-working-grid").assertIsDisplayed()
        compose.onNodeWithText("Needs you").assertIsDisplayed()
        compose.onNodeWithText("Continue working").assertIsDisplayed()
        compose.onNodeWithText("tidy error messages").assertIsDisplayed()

        // Zero inline button soup on cards or computers.
        compose.onNodeWithTag("card-rename-t1").assertDoesNotExist()
        compose.onNodeWithTag("computer-files-srv-prod").assertDoesNotExist()

        capture("home-dashboard-$suffix.png")

        // Verify Computers section exists below the fold.
        compose.onNodeWithTag("home-computer-srv-prod").performScrollTo().assertIsDisplayed()

        // Verify long-pressing session card -> Rename opens in-window SessionRenameOverlay (zero Dialog).
        compose.onNodeWithTag("home-card-t1").performScrollTo().performTouchInput { longClick() }
        compose.onNodeWithTag("context-menu-rename-t1").performClick()
        compose.onNodeWithTag("session-rename-overlay").assertIsDisplayed()
        assertNotNull(controller.state.value.activeRename)
    }

    private fun renderTablet2Pane(dark: Boolean, suffix: String, scene: String = "tablet-2pane", book: Boolean = false) {
        val controller = sampleController()
        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = dark,
                onOpenRemoteScreen = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenSettings = {},
                bookHingeLeftDp = if (book) 408.dp else 0.dp,
                bookHingeWidthDp = if (book) 24.dp else 0.dp,
            )
        }
        compose.onNodeWithTag("home-wide-2pane-layout").assertIsDisplayed()
        compose.onNodeWithTag("home-sidebar-pane").assertIsDisplayed()
        compose.onNodeWithTag("home-dashboard-pane").assertIsDisplayed()
        compose.onNode(
            hasTestTag("home-computer-srv-prod") and hasText("Production", substring = true),
        ).assertIsDisplayed()
        compose.onNode(
            hasText("tidy error messages") and hasAnyAncestor(hasTestTag("home-dashboard-pane")),
        ).assertIsDisplayed()

        if (book) {
            val hinge = compose.onNodeWithTag("home-book-hinge-gap").fetchSemanticsNode().boundsInRoot
            val sidebar = compose.onNodeWithTag("home-sidebar-pane").fetchSemanticsNode().boundsInRoot
            val dashboard = compose.onNodeWithTag("home-dashboard-pane").fetchSemanticsNode().boundsInRoot
            assertTrue(sidebar.right <= hinge.left)
            assertTrue(dashboard.left >= hinge.right)
        }
        if (scene == "tablet-landscape") {
            val firstRow = listOf("t3", "t4", "t5").map {
                compose.onNodeWithTag("home-card-$it").fetchSemanticsNode().boundsInRoot
            }
            assertTrue(firstRow.all { it.top == firstRow.first().top })
        }
        capture("home-$scene-$suffix.png")
    }

    private fun renderEmptyWelcome(dark: Boolean, suffix: String) {
        val controller = HomeController()
        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = dark,
                onOpenSettings = {},
            )
        }
        compose.onNodeWithTag("home-empty-welcome").assertIsDisplayed()
        compose.onNodeWithText("Pair a Computer").assertIsDisplayed()
        compose.onNodeWithText("Connect with SSH instead").assertIsDisplayed()
        compose.onNodeWithTag("home-open-switcher").assertDoesNotExist()
        compose.onNodeWithTag("home-header-add-computer").assertDoesNotExist()

        capture("home-empty-$suffix.png")
    }

    private fun renderQuickSwitcher(dark: Boolean, suffix: String) {
        val controller = sampleController(openSwitcher = true)
        compose.setContent {
            HomeScreen(controller = controller, darkChrome = dark)
        }
        compose.onNodeWithTag("quick-switcher-overlay").assertIsDisplayed()
        compose.onNodeWithTag("quick-switcher-recent-section").assertIsDisplayed()
        compose.onNode(
            hasText("Quick switcher") and hasAnyAncestor(hasTestTag("quick-switcher-overlay")),
        ).assertIsDisplayed()
        compose.onNode(
            hasText("add search to notes") and hasAnyAncestor(hasTestTag("quick-switcher-list-section")),
        ).assertIsDisplayed()
        compose.onNode(
            hasText("work") and hasAnyAncestor(hasTestTag("quick-switcher-list-section")),
        ).assertIsDisplayed()

        capture("home-quick-switcher-$suffix.png")
    }

    private fun sampleController(openSwitcher: Boolean = false): HomeController {
        val nowMs = 1_735_000_600_000L
        val prod = ServerProfile(id = "srv-prod", name = "Production", host = "prod.example.test", username = "deploy")
        val staging = ServerProfile(id = "srv-staging", name = "Staging", host = "staging.example.test", username = "deploy")
        val devBox = ServerProfile(id = "srv-devbox", name = "Dev Box", host = "devbox.example.test", username = "dev")

        fun hcTarget(name: String, hcName: String, dir: String, created: Long) = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", name, created),
            name = name,
            directory = dir,
            hcName = hcName,
            hcSpace = "Fieldnotes",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = created,
        )

        val t1 = hcTarget("t1", "tidy error messages", "/srv/fieldnotes", 100L)
        val t2 = hcTarget("t2", "run schema migration", "/srv/fieldnotes", 110L)
        val t3 = hcTarget("t3", "add search to notes", "/srv/fieldnotes", 200L)
        val t4 = hcTarget("t4", "work", "/srv/fieldnotes", 210L)
        val t5 = hcTarget("t5", "benchmark fts query", "/srv/fieldnotes-bench", 220L)
        val t6 = hcTarget("t6", "api-logs", "/srv/gateway", 230L)
        val tmuxTarget = SessionTarget(
            provider = SessionProvider.TMUX,
            identity = SessionTarget.tmuxIdentity(4001, "\$2", 1730000100L),
            name = "deploy-check",
            directory = "/srv/ops",
            tmuxServerPid = 4001,
            tmuxSessionId = "\$2",
            tmuxSessionCreated = 1730000100L,
        )

        val prodDiscovery = RemoteDiscoveryResult(
            serverId = prod.id,
            platform = ServerPlatform.LINUX,
            capabilities = RemoteShellCapabilities(false, true, ServerPlatform.LINUX),
            targets = listOf(t1, t3, t4, t6),
            sessions = listOf(
                DiscoveredSession(
                    target = t1,
                    agent = "claude-code",
                    activity = "question",
                    message = "Keep the old error codes as aliases?",
                    observedAtMs = nowMs - 60_000L,
                    hcNameKnown = true,
                ),
                DiscoveredSession(
                    target = t3,
                    agent = "claude-code",
                    activity = "working",
                    observedAtMs = nowMs - 8_000L,
                    hcPinned = true,
                    hcNameKnown = true,
                ),
                DiscoveredSession(
                    target = t4,
                    agent = null,
                    activity = "working",
                    observedAtMs = nowMs - 60_000L,
                    hcPinned = true,
                    hcNameKnown = true,
                ),
                DiscoveredSession(
                    target = t6,
                    agent = null,
                    activity = "working",
                    observedAtMs = nowMs - 240_000L,
                    hcNameKnown = true,
                ),
            ),
        )
        val stagingDiscovery = RemoteDiscoveryResult(
            serverId = staging.id,
            platform = ServerPlatform.LINUX,
            capabilities = RemoteShellCapabilities(false, true, ServerPlatform.LINUX),
            targets = listOf(t2, t5),
            sessions = listOf(
                DiscoveredSession(
                    target = t2,
                    agent = "codex",
                    activity = "approval",
                    message = "Apply 004_notes_fts.sql to staging?",
                    observedAtMs = nowMs - 120_000L,
                    hcNameKnown = true,
                ),
                DiscoveredSession(
                    target = t5,
                    agent = "codex",
                    activity = "working",
                    observedAtMs = nowMs - 120_000L,
                    hcNameKnown = true,
                ),
            ),
        )
        val devBoxDiscovery = RemoteDiscoveryResult(
            serverId = devBox.id,
            platform = ServerPlatform.DARWIN,
            capabilities = RemoteShellCapabilities(false, true, ServerPlatform.DARWIN),
            targets = listOf(tmuxTarget),
            sessions = listOf(
                DiscoveredSession(
                    target = tmuxTarget,
                    manager = DiscoveryManager.TMUX,
                    activity = "working",
                    observedAtMs = nowMs - 300_000L,
                ),
            ),
            tmuxWindows = listOf(
                TmuxWindowInfo("deploy-check", 0, "zsh", active = true, paneCount = 1),
            ),
        )

        val openSessions = listOf(
            OpenSessionRecord(id = "tab-1", serverId = prod.id, title = "tidy error messages", target = t1),
            OpenSessionRecord(id = "tab-2", serverId = staging.id, title = "run schema migration", target = t2),
            OpenSessionRecord(id = "tab-3", serverId = prod.id, title = "add search to notes", target = t3),
            OpenSessionRecord(id = "tab-4", serverId = prod.id, title = "work", target = t4),
            OpenSessionRecord(id = "tab-5", serverId = staging.id, title = "benchmark fts query", target = t5),
            OpenSessionRecord(id = "tab-6", serverId = prod.id, title = "api-logs", target = t6),
            OpenSessionRecord(id = "tab-7", serverId = devBox.id, title = "deploy-check", target = tmuxTarget),
        )
        val snapshot = HomeInventoryBuilder.build(
            servers = listOf(prod, staging, devBox),
            discoveries = mapOf(
                prod.id to prodDiscovery,
                staging.id to stagingDiscovery,
                devBox.id to devBoxDiscovery,
            ),
            openSessions = openSessions,
            pins = listOf(
                HomePinRecord(serverId = prod.id, targetIdentity = t3.canonicalIdentity, rank = 0),
                HomePinRecord(serverId = prod.id, targetIdentity = t4.canonicalIdentity, rank = 1),
            ),
            connectedServerIds = setOf(prod.id, staging.id),
            snapshotTimestampsMs = mapOf(
                "tab-3" to (nowMs - 5_000L),
                "tab-4" to (nowMs - 10_000L),
                "tab-5" to (nowMs - 12_000L),
                "tab-6" to (nowMs - 18_000L),
                "tab-7" to (nowMs - 300_000L),
            ),
        )

        val peers = listOf(
            QuickSwitcherPeer(
                id = "tab-3",
                title = "add search to notes",
                hostName = "Production",
                isCurrent = false,
                isConnected = true,
                needsYou = true,
                harness = "Claude Code",
                address = "t3",
                lastFocusedMs = nowMs - 10_000L,
            ),
            QuickSwitcherPeer(
                id = "tab-4",
                title = "work",
                hostName = "Production",
                isCurrent = false,
                isConnected = true,
                address = "t4",
                lastFocusedMs = nowMs - 20_000L,
            ),
            QuickSwitcherPeer(
                id = "tab-1",
                title = "tidy error messages",
                hostName = "Production",
                isCurrent = true,
                isConnected = true,
                harness = "Claude Code",
                address = "t1",
                lastFocusedMs = nowMs - 30_000L,
            ),
            QuickSwitcherPeer(
                id = "tab-7",
                title = "deploy-check",
                hostName = "Home Lab",
                isCurrent = false,
                isConnected = true,
                address = "deploy-check",
                lastFocusedMs = nowMs - 40_000L,
            ),
            QuickSwitcherPeer(
                id = "tab-2",
                title = "run schema migration",
                hostName = "Staging",
                isCurrent = false,
                isConnected = true,
                harness = "Codex",
                address = "t2",
                lastFocusedMs = nowMs - 50_000L,
            ),
        )

        return HomeController(
            initialState = HomeUiState(
                snapshot = snapshot,
                openSessions = openSessions,
                discoveredTargets = listOf(
                    DiscoveredTarget(id = t1.canonicalIdentity, serverId = prod.id, target = t1, hcNameKnown = true, agent = "claude-code"),
                    DiscoveredTarget(id = t2.canonicalIdentity, serverId = staging.id, target = t2, hcNameKnown = true, agent = "codex"),
                    DiscoveredTarget(id = t3.canonicalIdentity, serverId = prod.id, target = t3, hcNameKnown = true, agent = "claude-code"),
                    DiscoveredTarget(id = t4.canonicalIdentity, serverId = prod.id, target = t4, hcNameKnown = true),
                    DiscoveredTarget(id = t5.canonicalIdentity, serverId = staging.id, target = t5, hcNameKnown = true, agent = "codex"),
                    DiscoveredTarget(id = t6.canonicalIdentity, serverId = prod.id, target = t6, hcNameKnown = true),
                    DiscoveredTarget(id = tmuxTarget.canonicalIdentity, serverId = devBox.id, target = tmuxTarget),
                ),
                quickSwitcher = QuickSwitcherState(
                    activePeerId = "tab-1",
                    highlightedPeerId = null,
                    isSheetOpen = openSwitcher,
                    peers = peers,
                ),
                nowMs = nowMs,
                thumbnails = mapOf(
                    "tab-3" to HomeSnapshotThumbnail(
                        capturedAtMs = nowMs - 5_000L,
                        previewLines = listOf(
                            "deploy:~/fieldnotes$ git pull --rebase",
                            "src/routes/notes.ts     | 42 ++++++++++---",
                            "src/components/Card.tsx | 18 +++++++---",
                            "",
                            "deploy:~/fieldnotes$ npm test",
                            "✓ src/routes/notes.test.ts (12)",
                            "✓ src/components/Card.test.tsx (9)",
                            "Tests 25 passed (25)  Duration 1.12s",
                        ),
                    ),
                    "tab-4" to HomeSnapshotThumbnail(
                        capturedAtMs = nowMs - 10_000L,
                        previewLines = listOf(
                            "deploy:~/fieldnotes$ git status -sb",
                            "## main...origin/main",
                            "M src/middleware/rateLimit.ts",
                            "M src/routes/uploads.ts",
                            "",
                            "deploy:~/fieldnotes$ pnpm check && pnpm dev",
                            "tsc --noEmit           0 errors",
                            "vitest rateLimit       14 passed (0.48s)",
                            "[watch] ready in 182 ms",
                        ),
                    ),
                    "tab-5" to HomeSnapshotThumbnail(
                        capturedAtMs = nowMs - 12_000L,
                        previewLines = listOf(
                            "deploy:~/fieldnotes$ psql -f bench/fts.sql",
                            "EXPLAIN ANALYZE SELECT id, rank FROM notes_fts",
                            "WHERE notes_fts MATCH 'search' LIMIT 25;",
                            "",
                            "-> Index Scan using notes_fts_idx (cost=0.42)",
                            "   Planning Time: 0.21 ms",
                            "   Execution Time: 1.84 ms (p99: 2.40 ms)",
                            "10,000 queries / 18.9s — 0 regressions",
                        ),
                    ),
                    "tab-6" to HomeSnapshotThumbnail(
                        capturedAtMs = nowMs - 18_000L,
                        previewLines = listOf(
                            "deploy:~/gateway$ tail -f logs/access.log",
                            "17:04:12 GET  /v1/notes?q=fts   200 OK  4.1ms",
                            "17:04:13 POST /v1/notes/sync    200 OK  6.0ms",
                            "17:04:14 GET  /v1/search/sug    200 OK  2.3ms",
                            "17:04:15 GET  /healthz          200 OK  0.6ms",
                            "",
                            "region   nodes  p95    error_rate",
                            "us-west  3/3    4.4ms  0.00%",
                            "status: all upstreams healthy",
                        ),
                    ),
                ),
            ),
        )
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) {
            "Expected non-empty Roborazzi output at ${output.absolutePath}"
        }
    }
}
