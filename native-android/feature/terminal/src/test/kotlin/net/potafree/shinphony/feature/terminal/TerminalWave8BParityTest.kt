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
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.width
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierHold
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
import org.junit.Assert.assertNull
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
class TerminalWave8BParityTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun moreButtonOpensAnchoredCompactDropdownMenuInsteadOfBlockingSheet() {
        val bridge = FakeTerminalHostBridge()
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "tidy error messages",
            initialDarkChrome = true,
        )
        controller.setSessionSubtitle("Production · fieldnotes")

        var filesOpened = 0
        var gitOpened = 0
        var monitorOpened = 0
        var screenOpened = 0
        var renamed = 0
        var disconnected = 0
        var closed = 0

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = true,
                clipboardProvider = { "echo pasted" },
                onNavigateHome = {},
                onRenameSession = { renamed++ },
                onOpenFiles = { filesOpened++ },
                onOpenGit = { gitOpened++ },
                onOpenHostMonitor = { monitorOpened++ },
                onOpenRemoteScreen = { screenOpened++ },
                onDisconnect = { disconnected++ },
                onCloseSession = { closed++ },
            ) {
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = true,
                )
            }
        }

        // Tap More (...) -> MUST open a compact anchored dropdown menu, NOT a blocking full-width bottom sheet.
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.waitForIdle()

        compose.onNodeWithTag("terminal-more-dropdown").assertIsDisplayed()
        compose.onNodeWithTag("terminal-more-menu-sheet").assertDoesNotExist()

        val menuBounds = compose.onNodeWithTag("terminal-more-dropdown").getUnclippedBoundsInRoot()
        assertTrue(
            "Anchored More dropdown must be compact (< 280dp wide), was ${menuBounds.width}",
            menuBounds.width < 280.dp,
        )
        assertTrue(
            "Anchored More dropdown must be anchored near top under top bar (< 120dp top), was ${menuBounds.top}",
            menuBounds.top < 120.dp,
        )

        // Exact iOS TerminalTopBar.swift grouped section order separated by 0.5dp hairlines.
        val filesBounds = compose.onNodeWithTag("more-menu-files").assertIsDisplayed().getUnclippedBoundsInRoot()
        val gitBounds = compose.onNodeWithTag("more-menu-git").assertIsDisplayed().getUnclippedBoundsInRoot()
        val monitorBounds = compose.onNodeWithTag("more-menu-monitor").assertIsDisplayed().getUnclippedBoundsInRoot()
        val screenBounds = compose.onNodeWithTag("more-menu-screen").assertIsDisplayed().getUnclippedBoundsInRoot()
        val pasteBounds = compose.onNodeWithTag("more-menu-paste").assertIsDisplayed().getUnclippedBoundsInRoot()
        val keyBarBounds = compose.onNodeWithTag("more-menu-keybar-reorder").assertIsDisplayed().getUnclippedBoundsInRoot()
        val renameBounds = compose.onNodeWithTag("more-menu-rename").assertIsDisplayed().getUnclippedBoundsInRoot()
        val appearanceBounds = compose.onNodeWithTag("more-menu-appearance").assertIsDisplayed().getUnclippedBoundsInRoot()
        val readMsgBounds = compose.onNodeWithTag("more-menu-read-message").assertIsDisplayed().getUnclippedBoundsInRoot()
        val cleanCopyBounds = compose.onNodeWithTag("more-menu-clean-copy").assertIsDisplayed().getUnclippedBoundsInRoot()
        val inputModeBounds = compose.onNodeWithTag("more-menu-input-mode").assertIsDisplayed().getUnclippedBoundsInRoot()
        val disconnectBounds = compose.onNodeWithTag("more-menu-disconnect").assertIsDisplayed().getUnclippedBoundsInRoot()
        val closeBounds = compose.onNodeWithTag("more-menu-close").assertIsDisplayed().getUnclippedBoundsInRoot()

        assertTrue("Host/Tools before Input", screenBounds.bottom <= pasteBounds.top + 2.dp)
        assertTrue("Input before Session", keyBarBounds.bottom <= renameBounds.top + 2.dp)
        assertTrue("Session before Lifecycle", inputModeBounds.bottom <= disconnectBounds.top + 2.dp)
        assertTrue("Disconnect before destructive Close", disconnectBounds.bottom <= closeBounds.top + 2.dp)
        assertTrue("Files -> Git -> Monitor -> Screen order", filesBounds.top < gitBounds.top && gitBounds.top < monitorBounds.top && monitorBounds.top < screenBounds.top)
        assertTrue("Appearance -> ReadMessage -> CleanCopy order", appearanceBounds.top < readMsgBounds.top && readMsgBounds.top < cleanCopyBounds.top)

        // Tapping Paste pastes clipboard and dismisses menu.
        compose.onNodeWithTag("more-menu-paste").performClick()
        compose.waitForIdle()
        assertEquals("echo pasted", bridge.sentUtf8())
        assertEquals(TerminalOverlaySheet.NONE, controller.state.value.activeSheet)

        // Tapping Files invokes callback cleanly.
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("more-menu-files").performClick()
        assertEquals(1, filesOpened)

        // Tapping Disconnect and Close invoke lifecycle callbacks cleanly.
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("more-menu-disconnect").performClick()
        assertEquals(1, disconnected)

        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("more-menu-close").performClick()
        assertEquals(1, closed)
        assertEquals(0, gitOpened + monitorOpened + screenOpened + renamed)
    }

    @Test
    fun keyBarHasFixedLeftKeyboardToggleFixedRightThreePinnedAndLongPressModifierLock() {
        val bridge = FakeTerminalHostBridge()
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "tidy error messages",
            initialDarkChrome = true,
        )
        controller.showNeedsYouAlert(
            NeedsYouAlert(
                sessionId = "sess-2",
                title = "deploy-agent",
                summary = "Approve rollout?",
            ),
        )
        var keyboardToggles = 0

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = true,
                onNavigateHome = {},
                onToggleKeyboard = { keyboardToggles++ },
            ) {
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = true,
                )
            }
        }

        // Fixed far-left keyboard toggle button must exist, invoke callback, and stay fixed when key row scrolls.
        val keyboardNode = compose.onNodeWithTag("terminal-key-keyboard").assertIsDisplayed()
        keyboardNode.assertWidthIsAtLeast(40.dp).assertHeightIsAtLeast(44.dp)
        val escNode = compose.onNodeWithTag("terminal-key-escape").assertIsDisplayed()
        val keyboardBoundsBefore = keyboardNode.getUnclippedBoundsInRoot()
        val escBounds = escNode.getUnclippedBoundsInRoot()
        assertTrue(
            "Keyboard toggle (${keyboardBoundsBefore.right}) must sit to the left of Esc (${escBounds.left})",
            keyboardBoundsBefore.right <= escBounds.left + 2.dp,
        )
        keyboardNode.performClick()
        assertEquals(1, keyboardToggles)

        // Scroll middle row left; keyboard toggle remains pinned on far-left.
        compose.onNodeWithTag("terminal-keybar-scroll").performTouchInput {
            swipeLeft()
        }
        compose.waitForIdle()
        val keyboardBoundsAfter = compose.onNodeWithTag("terminal-key-keyboard").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertEquals(keyboardBoundsBefore.left.value, keyboardBoundsAfter.left.value, 1.5f)

        // Fixed far-right 3 pinned items: [Switcher (with amber needsYou dot) | Mic | Return].
        val switcherBounds = compose.onNodeWithTag("terminal-key-switcher").assertIsDisplayed().getUnclippedBoundsInRoot()
        val voiceBounds = compose.onNodeWithTag("terminal-key-voice").assertIsDisplayed().getUnclippedBoundsInRoot()
        val enterBounds = compose.onNodeWithTag("terminal-key-enter").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue("Switcher must be left of Voice", switcherBounds.right <= voiceBounds.left + 2.dp)
        assertTrue("Voice must be left of Enter", voiceBounds.right <= enterBounds.left + 2.dp)
        compose.onNodeWithTag("terminal-key-switcher-needs-you-dot", useUnmergedTree = true).assertIsDisplayed()

        // Single tap on Ctrl -> ONCE; Long-press on Ctrl -> LOCKED with 4dp dot below label.
        compose.onNodeWithTag("terminal-key-control").performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(ModifierHold.ONCE, controller.state.value.modifierHolds[LockableModifier.CONTROL])

        compose.onNodeWithTag("terminal-key-control").performScrollTo().performTouchInput {
            longClick(center)
        }
        compose.waitForIdle()
        assertEquals(ModifierHold.LOCKED, controller.state.value.modifierHolds[LockableModifier.CONTROL])
        compose.onNodeWithTag("terminal-key-control-lock-dot", useUnmergedTree = true).assertIsDisplayed()

        // Long-press on Alt -> LOCKED with 4dp dot below label.
        compose.onNodeWithTag("terminal-key-alt").performScrollTo().performTouchInput {
            longClick(center)
        }
        compose.waitForIdle()
        assertEquals(ModifierHold.LOCKED, controller.state.value.modifierHolds[LockableModifier.ALT])
        compose.onNodeWithTag("terminal-key-alt-lock-dot", useUnmergedTree = true).assertIsDisplayed()
    }

    @Test
    fun needsYouCapsuleSupportsWholeCapsuleTapAndSwipeUpDismissWithoutBulkyButtons() {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = true,
        )
        val alert = NeedsYouAlert(
            sessionId = "sess-deploy-1",
            title = "deploy-agent",
            summary = "Keep the old error codes as aliases?",
        )
        controller.showNeedsYouAlert(alert)

        val jumped = mutableListOf<String>()
        var dismissed = 0

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = true,
                onJumpToSession = { jumped += it },
                onDismissNeedsYou = {
                    dismissed++
                    controller.dismissNeedsYouAlert()
                },
            ) {
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = true,
                )
            }
        }

        // Compact floating capsule with circular agent mark + amber 6dp dot + trailing chevron; NO bulky Jump/Dismiss buttons.
        compose.onNodeWithTag("terminal-needs-you-capsule").assertIsDisplayed()
        compose.onNodeWithTag("needs-you-agent-mark", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("needs-you-status-dot", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("needs-you-chevron", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("needs-you-jump").assertDoesNotExist()
        compose.onNodeWithTag("needs-you-dismiss").assertDoesNotExist()

        // Whole-capsule tap jumps to the needs-you session.
        compose.onNodeWithTag("terminal-needs-you-capsule").performClick()
        compose.waitForIdle()
        assertEquals(listOf("sess-deploy-1"), jumped)
        assertNull(controller.state.value.needsYouAlert)

        // Re-show and swipe up (dy < -24dp) to dismiss cleanly.
        controller.showNeedsYouAlert(alert)
        compose.waitForIdle()
        compose.onNodeWithTag("terminal-needs-you-capsule").assertIsDisplayed()

        val swipeDistancePx = with(compose.density) { 48.dp.toPx() }
        compose.onNodeWithTag("terminal-needs-you-capsule").performTouchInput {
            swipeUp(
                startY = center.y,
                endY = center.y - swipeDistancePx,
                durationMillis = 120L,
            )
        }
        compose.waitForIdle()
        assertEquals(1, dismissed)
        assertNull(controller.state.value.needsYouAlert)
    }

    @Test
    fun topBarTitleTapOpensSwitcherAndLongPressSwitchesPreviousSession() {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = true,
        )
        controller.setSessionSubtitle("Production · fieldnotes")
        var switcherOpened = 0
        var previousSessionSwitched = 0

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = true,
                onSwitcher = { switcherOpened++ },
                onPreviousSession = { previousSessionSwitched++ },
                onNavigateHome = {},
            ) {
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = true,
                )
            }
        }

        compose.onNodeWithTag("top-bar-title").assertIsDisplayed().performClick()
        compose.waitForIdle()
        assertEquals(1, switcherOpened)
        assertEquals(0, previousSessionSwitched)

        compose.onNodeWithTag("top-bar-title").performTouchInput {
            longClick(center)
        }
        compose.waitForIdle()
        assertEquals(1, previousSessionSwitched)
    }

    // --- Wave 8B Roborazzi 393x852dp Light + Dark Renders (16 PNGs) ---

    @Test
    fun renderTerminalActiveLight() = renderActive(dark = false, suffix = "light")

    @Test
    fun renderTerminalActiveDark() = renderActive(dark = true, suffix = "dark")

    @Test
    fun renderTerminalMoreMenuLight() = renderMoreMenu(dark = false, suffix = "light")

    @Test
    fun renderTerminalMoreMenuDark() = renderMoreMenu(dark = true, suffix = "dark")

    @Test
    fun renderTerminalCapsuleLight() = renderCapsule(dark = false, suffix = "light")

    @Test
    fun renderTerminalCapsuleDark() = renderCapsule(dark = true, suffix = "dark")

    @Test
    fun renderTerminalAppearanceSheetLight() = renderAppearanceSheet(dark = false, suffix = "light")

    @Test
    fun renderTerminalAppearanceSheetDark() = renderAppearanceSheet(dark = true, suffix = "dark")

    @Test
    fun renderTerminalKeyBarSettingsSheetLight() = renderKeyBarSettingsSheet(dark = false, suffix = "light")

    @Test
    fun renderTerminalKeyBarSettingsSheetDark() = renderKeyBarSettingsSheet(dark = true, suffix = "dark")

    @Test
    fun renderTerminalCleanUpCopySheetLight() = renderCleanUpCopySheet(dark = false, suffix = "light")

    @Test
    fun renderTerminalCleanUpCopySheetDark() = renderCleanUpCopySheet(dark = true, suffix = "dark")

    @Test
    fun renderTerminalReadMessageSheetLight() = renderReadMessageSheet(dark = false, suffix = "light")

    @Test
    fun renderTerminalReadMessageSheetDark() = renderReadMessageSheet(dark = true, suffix = "dark")

    @Test
    fun renderTerminalLinkOverlayLight() = renderLinkOverlay(dark = false, suffix = "light")

    @Test
    fun renderTerminalLinkOverlayDark() = renderLinkOverlay(dark = true, suffix = "dark")

    private fun renderActive(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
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
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("top-bar-workspace").assertIsDisplayed()
        compose.onNodeWithTag("top-bar-title").assertIsDisplayed()
        compose.onNodeWithTag("top-bar-tools").assertIsDisplayed()
        compose.onNodeWithTag("top-bar-more").assertIsDisplayed()
        compose.onNodeWithTag("terminal-key-keyboard").assertIsDisplayed()
        compose.onNodeWithTag("terminal-keybar").assertIsDisplayed()
        capture("terminal-active-$suffix.png")
    }

    private fun renderMoreMenu(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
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
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("top-bar-more").performClick()
        compose.onNodeWithTag("terminal-more-dropdown").assertIsDisplayed()
        capture("terminal-more-menu-$suffix.png")
    }

    private fun renderCapsule(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )
        controller.setSessionSubtitle("Production · fieldnotes")
        controller.showNeedsYouAlert(
            NeedsYouAlert(
                sessionId = "sess-1",
                title = "Claude",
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
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-needs-you-capsule").assertIsDisplayed()
        compose.onNodeWithTag("terminal-key-switcher-needs-you-dot", useUnmergedTree = true).assertIsDisplayed()
        capture("terminal-capsule-$suffix.png")
    }

    private fun renderAppearanceSheet(dark: Boolean, suffix: String) {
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
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-appearance-sheet").assertIsDisplayed()
        capture("terminal-appearance-sheet-$suffix.png")
    }

    private fun renderKeyBarSettingsSheet(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
        )
        controller.setSessionSubtitle("Production · fieldnotes")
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
                Wave8BSampleTerminalCanvas(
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
        controller.setSessionSubtitle("Production · fieldnotes")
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
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-cleanup-copy-sheet").assertIsDisplayed()
        capture("terminal-cleanup-copy-sheet-$suffix.png")
    }

    private fun renderReadMessageSheet(dark: Boolean, suffix: String) {
        val sampleHc = """<hc from="devbox/t7 reviewer" reach="hc send t7">UI Atlas parity checks passed. All 8 locales verified with zero idle wakeups.</hc>"""
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(selectedTextProvider = { sampleHc }),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
        )
        controller.setSessionSubtitle("Production · fieldnotes")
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
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-read-message-sheet").assertIsDisplayed()
        capture("terminal-read-message-sheet-$suffix.png")
    }

    private fun renderLinkOverlay(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )
        controller.setSessionSubtitle("Production · fieldnotes")
        controller.showLinkActions(
            TerminalLink(
                text = "https://github.com/potafree/shinphony/pull/1162",
                kind = TerminalLinkKind.URL,
                url = "https://github.com/potafree/shinphony/pull/1162",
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
                Wave8BSampleTerminalCanvas(
                    appearance = controller.state.value.appearance,
                    darkChrome = dark,
                )
            }
        }
        compose.onNodeWithTag("terminal-link-action-overlay").assertIsDisplayed()
        capture("terminal-link-overlay-$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.m8.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        assertTrue("Expected non-empty Roborazzi PNG at ${output.absolutePath}", output.isFile && output.length() > 0)
    }
}

@Composable
private fun Wave8BSampleTerminalCanvas(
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
        Text("dev@production:~/fieldnotes$ git pull --rebase", color = Color(term.ansi[2]), style = mono)
        Text("From github.com:fieldnotes/fieldnotes", color = fg, style = mono)
        Text("  b2c1f0a..9ad4e12  main -> origin/main", color = fg, style = mono)
        Text("Successfully rebased and updated refs/heads/main.", color = fg, style = mono)
        Text("", color = fg, style = mono)
        Text("dev@production:~/fieldnotes$ npm test", color = Color(term.ansi[2]), style = mono)
        Text("> fieldnotes@0.4.0 test", color = fg, style = mono)
        Text("> vitest run", color = fg, style = mono)
        Text("  src/routes/notes.test.ts (12 tests)", color = Color(term.ansi[2]), style = mono)
        Text("  src/components/Card.test.ts (9 tests)", color = Color(term.ansi[2]), style = mono)
        Text("  src/lib/search.test.ts (4 tests)", color = Color(term.ansi[2]), style = mono)
        Text("Test Files  3 passed (3)", color = Color(term.ansi[6]), style = mono)
        Text("     Tests  25 passed (25)", color = Color(term.ansi[6]), style = mono)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("dev@production:~/fieldnotes$ ", color = Color(term.ansi[2]), style = mono)
            Box(Modifier.size(width = 8.dp, height = 16.dp).background(cursor))
        }
    }
}
