package net.potafree.shinphony.feature.terminal

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.feature.terminal.links.TerminalLink
import net.potafree.shinphony.feature.terminal.links.TerminalLinkKind
import net.potafree.shinphony.feature.terminal.ui.NeedsYouAlert
import net.potafree.shinphony.feature.terminal.ui.TerminalOverlaySheet
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceOverlay
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TerminalM7VisualParityRoborazziTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun compactTopBarIconControlsAndOverflowMenuReachAllActions() {
        val bridge = FakeTerminalHostBridge(
            selectedTextProvider = { "❯ swift test --parallel\n> line wrapped" },
        )
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "tidy error messages",
            initialDarkChrome = true,
        )
        controller.updateSelection(TerminalSelectionRange(TerminalCellPos(0, 0), TerminalCellPos(1, 14)))

        var navigatedHome = 0
        var filesOpened = 0
        var gitOpened = 0
        var monitorOpened = 0
        var screenOpened = 0
        var renamed = 0

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = true,
                onNavigateHome = { navigatedHome++ },
                onRenameSession = { renamed++ },
                onOpenFiles = { filesOpened++ },
                onOpenGit = { gitOpened++ },
                onOpenHostMonitor = { monitorOpened++ },
                onOpenRemoteScreen = { screenOpened++ },
            ) {
                M7SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = true,
                )
            }
        }

        // Compact iOS top bar: icon-only Back, title + live status dot, compact tools pill, circular More button.
        compose.onNodeWithTag("top-bar-workspace")
            .assertIsDisplayed()
            .assertWidthIsAtLeast(44.dp)
            .assertHeightIsAtLeast(44.dp)
            .assertContentDescriptionEquals("Workspace")
        compose.onNodeWithTag("top-bar-status-dot", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("top-bar-tools")
            .assertIsDisplayed()
            .assertWidthIsAtLeast(44.dp)
            .assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("top-bar-more")
            .assertIsDisplayed()
            .assertWidthIsAtLeast(44.dp)
            .assertHeightIsAtLeast(44.dp)

        // Old cramped inline text buttons must be gone from the top bar.
        compose.onNodeWithTag("top-bar-appearance").assertDoesNotExist()
        compose.onNodeWithTag("top-bar-read-message").assertDoesNotExist()
        compose.onNodeWithTag("top-bar-reorder").assertDoesNotExist()

        // Back button callback preserved.
        compose.onNodeWithTag("top-bar-workspace").performClick()
        assertEquals(1, navigatedHome)

        // KeyBar icon buttons expose accessible labels and >= 44dp touch height.
        compose.onNodeWithTag("terminal-key-paste")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("terminal-key-switcher")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(44.dp)
            .assertContentDescriptionEquals("Switcher")
        compose.onNodeWithTag("terminal-key-voice")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(44.dp)
            .assertContentDescriptionEquals("Voice")
        compose.onNodeWithTag("terminal-key-enter")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(44.dp)
            .assertContentDescriptionEquals("Enter")

        // Anchored overflow dropdown opens in-window and exposes Appearance, Read Message, Clean up & copy, KeyBar, Tools, Rename.
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("terminal-more-dropdown").assertIsDisplayed()
        compose.onNodeWithTag("more-menu-appearance").assertIsDisplayed()
        compose.onNodeWithTag("more-menu-read-message").assertIsDisplayed()
        compose.onNodeWithTag("more-menu-clean-copy").assertIsDisplayed()
        compose.onNodeWithTag("more-menu-keybar-reorder").assertIsDisplayed()
        compose.onNodeWithTag("more-menu-files").assertIsDisplayed()
        compose.onNodeWithTag("more-menu-git").assertIsDisplayed()
        compose.onNodeWithTag("more-menu-monitor").assertIsDisplayed()
        compose.onNodeWithTag("more-menu-screen").assertIsDisplayed()

        // Tapping Appearance transitions directly to Appearance sheet.
        compose.onNodeWithTag("more-menu-appearance").performClick()
        assertEquals(TerminalOverlaySheet.APPEARANCE, controller.state.value.activeSheet)
        compose.onNodeWithTag("terminal-appearance-sheet").assertIsDisplayed()

        // Tapping Read Message from overflow opens Read Message sheet.
        controller.dismissSheet()
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("more-menu-read-message").performClick()
        assertEquals(TerminalOverlaySheet.READ_MESSAGE, controller.state.value.activeSheet)

        // Tapping Remote Screen from overflow triggers callback and dismisses sheet.
        controller.dismissSheet()
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("more-menu-screen").performClick()
        assertEquals(1, screenOpened)
        assertEquals(TerminalOverlaySheet.NONE, controller.state.value.activeSheet)

        // Tapping Rename from overflow triggers callback.
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("more-menu-rename").performClick()
        assertEquals(1, renamed)
        assertEquals(0, filesOpened + gitOpened + monitorOpened)
    }

    @Test
    fun terminalActiveTopBarAndKeyBarLight() = renderActive(dark = false, suffix = "light")

    @Test
    fun terminalActiveTopBarAndKeyBarDark() = renderActive(dark = true, suffix = "dark")

    @Test
    fun terminalNeedsYouCapsuleM7Light() = renderNeedsYouCapsule(dark = false, suffix = "light")

    @Test
    fun terminalNeedsYouCapsuleM7Dark() = renderNeedsYouCapsule(dark = true, suffix = "dark")

    @Test
    fun terminalLinkOverlayM7Light() = renderLinkOverlay(dark = false, suffix = "light")

    @Test
    fun terminalLinkOverlayM7Dark() = renderLinkOverlay(dark = true, suffix = "dark")

    @Test
    fun terminalAppearanceSheetM7Light() = renderAppearanceSheet(dark = false, suffix = "light")

    @Test
    fun terminalAppearanceSheetM7Dark() = renderAppearanceSheet(dark = true, suffix = "dark")

    @Test
    fun terminalMoreAndToolsSheetM7Light() = renderMoreMenuSheet(dark = false, suffix = "light")

    @Test
    fun terminalMoreAndToolsSheetM7Dark() = renderMoreMenuSheet(dark = true, suffix = "dark")

    @Test
    fun terminalReadMessageSheetM7Light() = renderReadMessageSheet(dark = false, suffix = "light")

    @Test
    fun terminalReadMessageSheetM7Dark() = renderReadMessageSheet(dark = true, suffix = "dark")

    @Test
    fun terminalKeyBarSettingsSheetM7Light() = renderKeyBarSettingsSheet(dark = false, suffix = "light")

    @Test
    fun terminalKeyBarSettingsSheetM7Dark() = renderKeyBarSettingsSheet(dark = true, suffix = "dark")

    @Test
    fun terminalCleanUpCopySheetM7Light() = renderCleanUpCopySheet(dark = false, suffix = "light")

    @Test
    fun terminalCleanUpCopySheetM7Dark() = renderCleanUpCopySheet(dark = true, suffix = "dark")

    private fun renderActive(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )
        controller.setSessionSubtitle("Production · fieldnotes")
        controller.tapModifier(LockableModifier.CONTROL, atMs = 100L)
        controller.lockModifier(LockableModifier.ALT)

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onNavigateHome = {},
                onRenameSession = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenRemoteScreen = {},
            ) {
                M7SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("top-bar-workspace").assertIsDisplayed()
        compose.onNodeWithTag("top-bar-tools").assertIsDisplayed()
        compose.onNodeWithTag("top-bar-more").assertIsDisplayed()
        compose.onNodeWithTag("terminal-keybar").assertIsDisplayed()
        capture("terminal-active-$suffix.png")
    }

    private fun renderNeedsYouCapsule(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )
        controller.showNeedsYouAlert(
            NeedsYouAlert(
                sessionId = "sess-1",
                title = "deploy-agent",
                summary = "Keep the old error codes as aliases?",
            ),
        )

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onNavigateHome = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenRemoteScreen = {},
            ) {
                M7SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-needs-you-capsule").assertIsDisplayed()
        compose.onNodeWithTag("needs-you-status-dot", useUnmergedTree = true).assertIsDisplayed()
        capture("terminal-capsule-$suffix.png")
    }

    private fun renderLinkOverlay(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )
        controller.showLinkActions(
            TerminalLink(
                text = "https://github.com/potafree/shinphony/pull/1154",
                kind = TerminalLinkKind.URL,
                url = "https://github.com/potafree/shinphony/pull/1154",
                startCol = 6,
                endCol = 53,
            ),
        )

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onNavigateHome = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenRemoteScreen = {},
            ) {
                M7SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-link-action-overlay").assertIsDisplayed()
        capture("terminal-link-overlay-$suffix.png")
    }

    private fun renderAppearanceSheet(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.NORD),
        )
        controller.openAppearanceSheet()

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onNavigateHome = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenRemoteScreen = {},
            ) {
                M7SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-appearance-sheet").assertIsDisplayed()
        compose.onNodeWithTag("cursor-segmented").assertIsDisplayed()
        compose.onNodeWithTag("fps-segmented").assertIsDisplayed()
        capture("terminal-appearance-sheet-$suffix.png")
    }

    private fun renderMoreMenuSheet(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onNavigateHome = {},
                onRenameSession = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenRemoteScreen = {},
            ) {
                M7SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("terminal-more-dropdown").assertIsDisplayed()
        capture("terminal-more-sheet-$suffix.png")
    }

    private fun renderReadMessageSheet(dark: Boolean, suffix: String) {
        val sampleHc = """<hc from="devbox/t7 reviewer" reach="hc send t7">UI Atlas parity checks passed. All 8 locales verified with zero idle wakeups.</hc>"""
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(selectedTextProvider = { sampleHc }),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
        )
        controller.openReadMessage(sampleHc)

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onNavigateHome = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenRemoteScreen = {},
            ) {
                M7SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-read-message-sheet").assertIsDisplayed()
        capture("terminal-read-message-sheet-$suffix.png")
    }

    private fun renderKeyBarSettingsSheet(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
        )
        controller.openKeyBarReorderSheet()

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onNavigateHome = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenRemoteScreen = {},
            ) {
                M7SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-keybar-reorder-sheet").assertIsDisplayed()
        capture("terminal-keybar-settings-sheet-$suffix.png")
    }

    private fun renderCleanUpCopySheet(dark: Boolean, suffix: String) {
        val sample = "❯ swift test --filter SyncPipelineTests --parallel\n  Sync Pipeline · Full Verification Suite\n> replayed 128 queued mutations"
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(selectedTextProvider = { sample }),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
        )
        controller.updateSelection(TerminalSelectionRange(TerminalCellPos(0, 0), TerminalCellPos(2, 30)))
        controller.openCleanUpCopySheet()

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onNavigateHome = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenRemoteScreen = {},
            ) {
                M7SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-cleanup-copy-sheet").assertIsDisplayed()
        capture("terminal-cleanup-copy-sheet-$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.m7.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        assertTrue("Expected non-empty Roborazzi PNG at ${output.absolutePath}", output.isFile && output.length() > 0)
    }
}

@Composable
private fun M7SampleTerminalCanvas(
    appearance: TerminalAppearance,
    darkChrome: Boolean,
) {
    val term = appearance.resolvePalette(darkChrome)
    val bg = Color(term.background)
    val fg = Color(term.foreground)
    val cursor = Color(term.cursor)
    val mono = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 19.sp)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(bg)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text("prod:~/fieldnotes$ git pull --rebase", color = fg, style = mono)
        Text("Successfully rebased and updated refs/heads/main.", color = fg, style = mono)
        Text("prod:~/fieldnotes$ npm test", color = Color(term.ansi[2]), style = mono)
        Text("  src/routes/notes.test.ts (12 tests)", color = Color(term.ansi[2]), style = mono)
        Text("  src/components/Card.test.ts (9 tests)", color = Color(term.ansi[2]), style = mono)
        Text("Test Files  2 passed (2)", color = Color(term.ansi[6]), style = mono)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("prod:~/fieldnotes$ ", color = Color(term.ansi[2]), style = mono)
            Box(Modifier.size(width = 8.dp, height = 16.dp).background(cursor))
        }
    }
}
