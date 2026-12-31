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
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.feature.terminal.links.TerminalLineRange
import net.potafree.shinphony.feature.terminal.links.TerminalLink
import net.potafree.shinphony.feature.terminal.links.TerminalLinkKind
import net.potafree.shinphony.feature.terminal.ui.NeedsYouAlert
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceOverlay
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TerminalM6RoborazziRenderTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun terminalNeedsYouCapsuleLight() = renderNeedsYouCapsule(dark = false, suffix = "light")

    @Test
    fun terminalNeedsYouCapsuleDark() = renderNeedsYouCapsule(dark = true, suffix = "dark")

    @Test
    fun terminalLinkActionOverlayLight() = renderLinkActionOverlay(dark = false, suffix = "light")

    @Test
    fun terminalLinkActionOverlayDark() = renderLinkActionOverlay(dark = true, suffix = "dark")

    private fun renderNeedsYouCapsule(dark: Boolean, suffix: String) {
        val bridge = FakeTerminalHostBridge()
        val jumped = mutableListOf<String>()
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "dev-workstation",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.NORD),
        )
        controller.showNeedsYouAlert(
            NeedsYouAlert(
                sessionId = "sess-deploy-1",
                title = "deploy-agent",
                summary = "Approve production migration",
            ),
        )

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onJumpToSession = { jumped.add(it) },
            ) {
                M6SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-needs-you-capsule").assertIsDisplayed()
        compose.onNodeWithText("deploy-agent needs you").assertIsDisplayed()
        compose.onNodeWithTag("needs-you-agent-mark", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("needs-you-chevron", useUnmergedTree = true).assertIsDisplayed()

        capture("terminal-needs-you-capsule-$suffix.png")

        compose.onNodeWithTag("terminal-needs-you-capsule").performClick()
        assertEquals(listOf("sess-deploy-1"), jumped)
        assertNull(controller.state.value.needsYouAlert)
    }

    private fun renderLinkActionOverlay(dark: Boolean, suffix: String) {
        val bridge = FakeTerminalHostBridge()
        val copied = mutableListOf<String>()
        val openedUrls = mutableListOf<TerminalLink>()
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "dev-workstation",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.NORD),
            onCopyToClipboard = { copied.add(it) },
        )
        val sampleLink = TerminalLink(
            text = "https://github.com/potafree/shinphony/pull/1137",
            kind = TerminalLinkKind.URL,
            url = "https://github.com/potafree/shinphony/pull/1137",
            startCol = 6,
            endCol = 53,
        )
        controller.showLinkActions(sampleLink)

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                onOpenUrl = { openedUrls.add(it) },
            ) {
                M6SampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-link-action-overlay").assertIsDisplayed()
        compose.onNodeWithText("Open link").assertIsDisplayed()
        compose.onNodeWithText("Copy link").assertIsDisplayed()

        capture("terminal-link-action-overlay-$suffix.png")

        compose.onNodeWithTag("link-action-copy").performClick()
        assertEquals("https://github.com/potafree/shinphony/pull/1137", copied.last())
        assertNull(controller.state.value.activeLink)

        // Also verify file link shows Open file action.
        controller.showLinkActions(
            TerminalLink(
                text = "src/Foo.kt:42",
                kind = TerminalLinkKind.FILE_PATH,
                filePath = "src/Foo.kt",
                lineRange = TerminalLineRange(startLine = 42),
                startCol = 0,
                endCol = 13,
            ),
        )
        compose.onNodeWithText("Open file").assertIsDisplayed()
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.m6.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) { "Expected non-empty Roborazzi output at ${output.absolutePath}" }
    }
}

@Composable
private fun M6SampleTerminalCanvas(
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
        Text("dev-host ~/shinphony % gh pr view 1137", color = fg, style = mono)
        Text("PR:   https://github.com/potafree/shinphony/pull/1137", color = Color(term.ansi[6]), style = mono)
        Text("File: native-android/feature/terminal/src/Foo.kt:42", color = Color(term.ansi[2]), style = mono)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("dev-host ~/shinphony % ", color = fg, style = mono)
            Box(Modifier.size(width = 8.dp, height = 16.dp).background(cursor))
        }
    }
}
