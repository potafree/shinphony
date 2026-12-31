package net.potafree.shinphony.feature.terminal

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.width
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierHold
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.input.InputMode
import net.potafree.shinphony.feature.terminal.ui.TerminalTabletopDeck
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceOverlay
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
class TerminalWave9BAdaptiveRoborazziTest {

    @get:Rule
    val compose = createComposeRule()

    // 1. Tablet Landscape (1180x820dp): wide centered KeyBar
    @Test
    fun renderTerminalTabletLandscapeDark() = renderTabletLandscape(dark = true, suffix = "dark")

    @Test
    fun renderTerminalTabletLandscapeLight() = renderTabletLandscape(dark = false, suffix = "light")

    // 2. Tablet Landscape (1180x820dp): hardware keyboard compacted slim rail
    @Test
    fun renderTerminalTabletHwKeyboardDark() = renderTabletHwKeyboard(dark = true, suffix = "dark")

    @Test
    fun renderTerminalTabletHwKeyboardLight() = renderTabletHwKeyboard(dark = false, suffix = "light")

    // 3. Foldable Tabletop (700x840dp, horizontal hinge y=408..432dp): upper terminal + lower TerminalTabletopDeck
    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w700dp-h840dp-notnight-xxhdpi")
    fun renderTerminalTabletopDeckDark() = renderTabletopDeck(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w700dp-h840dp-notnight-xxhdpi")
    fun renderTerminalTabletopDeckLight() = renderTabletopDeck(dark = false, suffix = "light")

    // 4. Tablet Landscape (1180x820dp): centered <=560dp Appearance modal
    @Test
    fun renderTerminalAppearanceTabletDark() = renderAppearanceTablet(dark = true, suffix = "dark")

    @Test
    fun renderTerminalAppearanceTabletLight() = renderAppearanceTablet(dark = false, suffix = "light")

    private fun renderTabletLandscape(dark: Boolean, suffix: String) {
        val tabletCenteredConfig = KeyBarConfig(
            actions = listOf(
                TerminalAccessoryAction.ESCAPE,
                TerminalAccessoryAction.TAB,
                TerminalAccessoryAction.PASTE,
                TerminalAccessoryAction.ATTACH,
                TerminalAccessoryAction.ARROW_UP,
                TerminalAccessoryAction.ARROW_DOWN,
                TerminalAccessoryAction.ARROW_LEFT,
                TerminalAccessoryAction.ARROW_RIGHT,
                TerminalAccessoryAction.CTRL_C,
                TerminalAccessoryAction.PAGE_UP,
                TerminalAccessoryAction.PAGE_DOWN,
                TerminalAccessoryAction.TMUX,
            ),
            pinnedActions = TerminalAccessoryAction.defaultPinnedActions,
        )
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialKeyBarConfig = tabletCenteredConfig,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )
        controller.setSessionSubtitle("Production · fieldnotes")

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
                onDisconnect = {},
                onCloseSession = {},
            ) {
                Wave9BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }

        val scrollBounds = compose.onNodeWithTag("terminal-keybar-scroll").assertIsDisplayed().getUnclippedBoundsInRoot()
        val firstKeyBounds = compose.onNodeWithTag("terminal-key-escape").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue(
            "Expected wide centered KeyBar to center keys cleanly (firstKey=${firstKeyBounds.left}, scroll=${scrollBounds.left})",
            firstKeyBounds.left > scrollBounds.left + 40.dp,
        )
        capture("terminal-tablet-landscape-$suffix.png")
    }

    private fun renderTabletHwKeyboard(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )
        controller.setSessionSubtitle("Production · fieldnotes")
        controller.tapModifier(LockableModifier.CONTROL, atMs = 100L)

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = dark,
                hasHardwareKeyboard = true,
                hasNeedsYouBadge = true,
                onNavigateHome = {},
                onRenameSession = {},
                onOpenFiles = {},
                onOpenGit = {},
                onOpenHostMonitor = {},
                onOpenRemoteScreen = {},
                onDisconnect = {},
                onCloseSession = {},
            ) {
                Wave9BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }

        compose.onNodeWithTag("terminal-keybar-hw-slim-rail").assertIsDisplayed()
        compose.onNodeWithTag("terminal-keybar-hw-expand").assertIsDisplayed()
        compose.onNodeWithTag("terminal-key-escape").assertDoesNotExist()
        capture("terminal-tablet-hw-keyboard-$suffix.png")
    }

    private fun renderTabletopDeck(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )
        controller.setSessionSubtitle("Production · fieldnotes")
        controller.lockModifier(LockableModifier.CONTROL)

        compose.setContent {
            ShinTheme(dark = dark) {
                val palette = ShinTheme.palette
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color(palette.background))
                        .testTag("wave9b-tabletop-root"),
                ) {
                    // Upper pane strictly 0..408dp: live terminal viewport + top bar, zero KeyBar inside upper pane.
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(408.dp)
                            .testTag("wave9b-tabletop-upper"),
                    ) {
                        TerminalWorkspaceOverlay(
                            controller = controller,
                            darkChrome = dark,
                            onNavigateHome = {},
                            onOpenFiles = {},
                            onOpenGit = {},
                            onOpenHostMonitor = {},
                            onOpenRemoteScreen = {},
                            keyBarHostSlot = {},
                        ) {
                            Wave9BSampleTerminalCanvas(
                                appearance = controller.state.value.appearance,
                                darkChrome = dark,
                            )
                        }
                    }

                    // Horizontal hinge clearance band strictly y=408..432dp (24dp dead zone).
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(24.dp)
                            .background(Color(palette.sidebar))
                            .testTag("wave9b-tabletop-hinge"),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopCenter)
                                .fillMaxWidth()
                                .height(0.5.dp)
                                .background(Color(palette.hairline)),
                        )
                        Box(
                            modifier = Modifier
                                .width(44.dp)
                                .height(3.dp)
                                .background(
                                    color = Color(palette.tertiary).copy(alpha = 0.45f),
                                    shape = RoundedCornerShape(2.dp),
                                ),
                        )
                        Box(
                            modifier = Modifier
                                .align(Alignment.BottomCenter)
                                .fillMaxWidth()
                                .height(0.5.dp)
                                .background(Color(palette.hairline)),
                        )
                    }

                    // Lower pane strictly y=432..840dp: TerminalTabletopDeck.
                    TerminalTabletopDeck(
                        sessionTitle = "tidy error messages",
                        hostSubtitle = "Production · fieldnotes",
                        inputMode = InputMode.COMPOSING,
                        config = controller.state.value.keyBarConfig,
                        modifierHolds = mapOf(LockableModifier.CONTROL to ModifierHold.LOCKED),
                        onItemTap = {},
                        onModifierLongPress = {},
                        onPinnedActionTap = {},
                        onOpenFiles = {},
                        onOpenGit = {},
                        onOpenHostMonitor = {},
                        onOpenRemoteScreen = {},
                        onSwitcher = {},
                        onVoice = {},
                        onTrackpadCursorSteps = {},
                        onTrackpadScroll = {},
                        onTrackpadTap = {},
                        hasNeedsYouBadge = true,
                        modifier = Modifier
                            .fillMaxWidth()
                            .weight(1f),
                    )
                }
            }
        }

        val upperBounds = compose.onNodeWithTag("wave9b-tabletop-upper").assertIsDisplayed().getUnclippedBoundsInRoot()
        val hingeBounds = compose.onNodeWithTag("wave9b-tabletop-hinge").assertIsDisplayed().getUnclippedBoundsInRoot()
        val deckBounds = compose.onNodeWithTag("terminal-tabletop-deck").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue("Upper pane bottom (${upperBounds.bottom}) must stay <= hinge top (${hingeBounds.top})", upperBounds.bottom <= hingeBounds.top + 1.dp)
        assertTrue("Lower deck top (${deckBounds.top}) must stay >= hinge bottom (${hingeBounds.bottom})", deckBounds.top >= hingeBounds.bottom - 1.dp)
        compose.onNodeWithTag("tabletop-status-strip").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-quick-controls").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-expanded-keybar").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-trackpad-pad").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-scroll-strip").assertIsDisplayed()
        capture("terminal-tabletop-deck-$suffix.png")
    }

    private fun renderAppearanceTablet(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.NORD),
        )
        controller.setSessionSubtitle("Production · fieldnotes")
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
                Wave9BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }

        val modalBounds = compose.onNodeWithTag("terminal-appearance-sheet").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue("Tablet Appearance modal width (${modalBounds.width}) must be <= 560dp", modalBounds.width <= 560.dp + 1.dp)
        assertTrue("Tablet Appearance modal must be horizontally centered (left=${modalBounds.left})", modalBounds.left >= 280.dp)
        capture("terminal-appearance-tablet-$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.m9.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        assertTrue("Expected non-empty Roborazzi PNG at ${output.absolutePath}", output.isFile && output.length() > 0)
    }
}

@Composable
private fun Wave9BSampleTerminalCanvas(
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
        Text("dev@production:~/fieldnotes$ git status -sb", color = Color(term.ansi[2]), style = mono)
        Text("## feat/android-m9-adaptive-terminal...origin/feat/android-m9-adaptive-terminal", color = fg, style = mono)
        Text(" M feature/terminal/src/main/kotlin/.../TerminalKeyBar.kt", color = fg, style = mono)
        Text(" A feature/terminal/src/main/kotlin/.../TerminalShortcutRouter.kt", color = fg, style = mono)
        Text(" A feature/terminal/src/main/kotlin/.../TerminalTabletopDeck.kt", color = fg, style = mono)
        Text("", color = fg, style = mono)
        Text("dev@production:~/fieldnotes$ ./gradlew :feature:terminal:testDebugUnitTest", color = Color(term.ansi[2]), style = mono)
        Text("> Task :feature:terminal:testDebugUnitTest", color = Color(term.ansi[6]), style = mono)
        Text("  TerminalShortcutRouterTest .................. PASSED (17/17 chords)", color = Color(term.ansi[2]), style = mono)
        Text("  TerminalKeyBarHardwareModeTest .............. PASSED", color = Color(term.ansi[2]), style = mono)
        Text("  TerminalTabletopDeckTest .................... PASSED", color = Color(term.ansi[2]), style = mono)
        Text("BUILD SUCCESSFUL in 8s", color = Color(term.ansi[6]), style = mono)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("dev@production:~/fieldnotes$ ", color = Color(term.ansi[2]), style = mono)
            Box(Modifier.size(width = 8.dp, height = 16.dp).background(cursor))
        }
    }
}
