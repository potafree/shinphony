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
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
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
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TerminalRoborazziRenderTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun terminalWorkspaceKeyBarLight() = renderWorkspaceKeyBar(dark = false, suffix = "light")

    @Test
    fun terminalWorkspaceKeyBarDark() = renderWorkspaceKeyBar(dark = true, suffix = "dark")

    @Test
    fun terminalAppearanceSheetLight() = renderAppearanceSheet(dark = false, suffix = "light")

    @Test
    fun terminalAppearanceSheetDark() = renderAppearanceSheet(dark = true, suffix = "dark")

    @Test
    fun terminalReadMessageLight() = renderReadMessageSheet(dark = false, suffix = "light")

    @Test
    fun terminalReadMessageDark() = renderReadMessageSheet(dark = true, suffix = "dark")

    @Test
    fun terminalSelectionPasteOverlayLight() = renderSelectionAndPasteOverlay(dark = false, suffix = "light")

    @Test
    fun terminalSelectionPasteOverlayDark() = renderSelectionAndPasteOverlay(dark = true, suffix = "dark")

    private fun renderWorkspaceKeyBar(dark: Boolean, suffix: String) {
        val bridge = FakeTerminalHostBridge()
        // Intentionally use Nord terminal palette while App Chrome stays monochrome Light/Dark.
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "dev-workstation",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.NORD),
        )
        controller.tapModifier(LockableModifier.CONTROL, atMs = 100L)

        compose.setContent {
            TerminalWorkspaceOverlay(controller = controller, darkChrome = dark) {
                SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                    showSelection = false,
                )
            }
        }
        compose.onNodeWithText("dev-workstation").assertIsDisplayed()
        compose.onNodeWithTag("terminal-keybar").assertIsDisplayed()
        compose.onNodeWithTag("terminal-key-keyboard").assertIsDisplayed()
        compose.onNodeWithTag("terminal-key-control").assertIsDisplayed()
        compose.onNodeWithTag("terminal-key-enter").assertIsDisplayed()

        capture("terminal-workspace-keybar-$suffix.png")

        compose.onNodeWithTag("terminal-key-alt").performScrollTo().assertIsDisplayed()

        // Verify tapping the top bar overflow button opens the anchored dropdown menu,
        // and choosing Customize KeyBar opens the in-window KeyBar reorder sheet.
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("terminal-more-dropdown").assertIsDisplayed()
        compose.onNodeWithTag("more-menu-keybar-reorder").performClick()
        assertEquals(TerminalOverlaySheet.KEYBAR_REORDER, controller.state.value.activeSheet)
        compose.onNodeWithTag("terminal-keybar-reorder-sheet").assertIsDisplayed()
    }

    private fun renderAppearanceSheet(dark: Boolean, suffix: String) {
        val bridge = FakeTerminalHostBridge()
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "dev-workstation",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.NORD),
        )
        controller.openAppearanceSheet()

        compose.setContent {
            TerminalWorkspaceOverlay(controller = controller, darkChrome = dark) {
                SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                    showSelection = false,
                )
            }
        }
        compose.onNodeWithTag("terminal-appearance-sheet").assertIsDisplayed()
        compose.onNodeWithText("Terminal Appearance").assertIsDisplayed()
        compose.onNodeWithText("JetBrains Mono").assertIsDisplayed()
        compose.onNodeWithText("Fira Code").assertIsDisplayed()

        capture("terminal-appearance-sheet-$suffix.png")

        // Verify interacting with font size stepper updates appearance and calls bridge.
        compose.onNodeWithTag("font-size-increase").performClick()
        assertEquals(13.5, controller.state.value.appearance.fontSize, 0.001)
        assertTrue(bridge.appliedAppearances.isNotEmpty())
    }

    private fun renderReadMessageSheet(dark: Boolean, suffix: String) {
        val sampleHc = """<hc from="devbox/t3g1 Astra" reach="hc send t3g1">Milestone 1 terminal UI checks passed. Ready for review &amp; merge.</hc>"""
        val copied = mutableListOf<String>()
        val bridge = FakeTerminalHostBridge(selectedTextProvider = { sampleHc })
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "dev-workstation",
            initialDarkChrome = dark,
            onCopyToClipboard = { copied.add(it) },
        )
        controller.openReadMessage(sampleHc)

        compose.setContent {
            TerminalWorkspaceOverlay(controller = controller, darkChrome = dark) {
                SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                    showSelection = false,
                )
            }
        }
        compose.onNodeWithTag("terminal-read-message-sheet").assertIsDisplayed()
        compose.onNodeWithText("From: Astra (devbox/t3g1)").assertIsDisplayed()
        compose.onNodeWithText("Milestone 1 terminal UI checks passed. Ready for review & merge.").assertIsDisplayed()

        capture("terminal-read-message-$suffix.png")

        compose.onNodeWithTag("read-message-copy-button").performClick()
        assertEquals("Milestone 1 terminal UI checks passed. Ready for review & merge.", copied.last())
    }

    private fun renderSelectionAndPasteOverlay(dark: Boolean, suffix: String) {
        val copied = mutableListOf<String>()
        val bridge = FakeTerminalHostBridge(
            selectedTextProvider = { "echo building module\n  and running tests" },
        )
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "dev-workstation",
            initialDarkChrome = dark,
            onCopyToClipboard = { copied.add(it) },
        )
        controller.updateSelection(TerminalSelectionRange(TerminalCellPos(1, 0), TerminalCellPos(2, 24)))
        controller.requestPaste("git status --short\ngradlew :feature:terminal:testDebugUnitTest\necho done")

        compose.setContent {
            TerminalWorkspaceOverlay(controller = controller, darkChrome = dark) {
                SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                    showSelection = true,
                )
            }
        }
        compose.onNodeWithTag("terminal-selection-action-bar").assertIsDisplayed()
        compose.onNodeWithTag("terminal-paste-confirmation-banner").assertIsDisplayed()
        compose.onNodeWithText("Copy as one line").assertIsDisplayed()
        compose.onNodeWithText("Clean up & copy").assertIsDisplayed()
        compose.onNodeWithText("Paste 3 lines?").assertIsDisplayed()

        capture("terminal-selection-paste-overlay-$suffix.png")

        compose.onNodeWithTag("selection-action-copy-one-line").performClick()
        assertEquals("echo building module and running tests", copied.last())

        compose.onNodeWithTag("paste-confirm-accept").performClick()
        assertEquals("git status --short\rgradlew :feature:terminal:testDebugUnitTest\recho done", bridge.sentUtf8())
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) { "Expected non-empty Roborazzi output at ${output.absolutePath}" }
    }
}

@Composable
private fun SampleTerminalCanvas(
    appearance: TerminalAppearance,
    darkChrome: Boolean,
    showSelection: Boolean,
) {
    val term = appearance.resolvePalette(darkChrome)
    val bg = Color(term.background)
    val fg = Color(term.foreground)
    val cursor = Color(term.cursor)
    val selection = Color(term.selection)
    val mono = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 19.sp)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(bg)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text("dev-host ~/shinphony % git status -sb", color = fg, style = mono)
        Text("## feat/android-m1-terminal-ui", color = Color(term.ansi[2]), style = mono)
        Box(
            modifier = if (showSelection) Modifier.background(selection) else Modifier,
        ) {
            Text(" M native-android/feature/terminal/src/main/...", color = fg, style = mono)
        }
        Text("16 tests completed, 0 failed (120 Hz ready)", color = Color(term.ansi[6]), style = mono)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("dev-host ~/shinphony % ", color = fg, style = mono)
            Box(Modifier.size(width = 8.dp, height = 16.dp).background(cursor))
        }
    }
}
