package net.potafree.shinphony

import android.content.res.Configuration
import android.view.KeyEvent
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.app.AppDestination
import net.potafree.shinphony.app.AppUiState
import net.potafree.shinphony.core.routing.OpenSessionRegistry
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.input.ShortcutKeyStroke
import net.potafree.shinphony.feature.terminal.input.TerminalShortcutAction
import net.potafree.shinphony.feature.terminal.ui.TerminalOverlaySheet
import net.potafree.shinphony.m4a.ActiveM4aSheet
import net.potafree.shinphony.m4b.FoldablePosture
import net.potafree.shinphony.m4b.FoldablePostureState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w840dp-h840dp-mdpi")
class M9AppAdaptiveWiringTest {
    @get:Rule val compose = createComposeRule()

    @Test
    fun postureChangesRetainTerminalCompositionAndSessionSheetState() {
        val flat = FoldablePostureState(windowWidthPx = 840, windowHeightPx = 840)
        val book = flat.copy(posture = FoldablePosture.BOOK, hingeLeftPx = 408, hingeWidthPx = 24)
        val tabletop = flat.copy(
            posture = FoldablePosture.TABLETOP,
            hingeTopPx = 408,
            hingeBottomPx = 432,
            hingeHeightPx = 24,
        )
        val posture = mutableStateOf(flat)
        val first = OpenSessionRegistry.openOrFocus(
            state = AppUiState().openRegistry, sessionId = "one", serverId = "host",
        )
        val registry = OpenSessionRegistry.openOrFocus(first, "two", "host")
        val app = AppUiState(
            destination = AppDestination.TERMINAL,
            activeTabId = "two",
            openRegistry = registry,
            activeM4aSheet = ActiveM4aSheet.FILES,
        )
        data class SessionPresentation(val app: AppUiState, val sheet: TerminalOverlaySheet)
        var latest: SessionPresentation? = null
        compose.setContent {
            AdaptiveTerminalLayout(
                posture = posture.value,
                darkChrome = false,
                terminalContent = {
                    latest = remember { SessionPresentation(app, TerminalOverlaySheet.APPEARANCE) }
                    Box {}
                },
                tabletopControls = { Box {} },
            )
        }
        compose.waitForIdle()
        val original = requireNotNull(latest)
        for (next in listOf(book, tabletop, flat)) {
            compose.runOnIdle { posture.value = next }
            compose.waitForIdle()
            assertSame(original, latest)
            assertEquals("two", latest?.app?.activeTabId)
            assertEquals("one", latest?.app?.openRegistry?.previousId)
            assertEquals(2, latest?.app?.openRegistry?.sessions?.size)
            assertEquals(ActiveM4aSheet.FILES, latest?.app?.activeM4aSheet)
            assertEquals(TerminalOverlaySheet.APPEARANCE, latest?.sheet)
        }
    }

    @Test
    fun keyboardDetectionRequiresVisiblePhysicalQwerty() {
        val config = Configuration().apply {
            keyboard = Configuration.KEYBOARD_QWERTY
            hardKeyboardHidden = Configuration.HARDKEYBOARDHIDDEN_NO
        }
        assertTrue(hasAttachedHardwareKeyboard(config))
        config.hardKeyboardHidden = Configuration.HARDKEYBOARDHIDDEN_YES
        assertFalse(hasAttachedHardwareKeyboard(config))
        config.hardKeyboardHidden = Configuration.HARDKEYBOARDHIDDEN_NO
        config.keyboard = Configuration.KEYBOARD_NOKEYS
        assertFalse(hasAttachedHardwareKeyboard(config))
        config.keyboard = Configuration.KEYBOARD_12KEY
        assertFalse(hasAttachedHardwareKeyboard(config))
    }

    @Test
    fun routingPreservesShellAndScreenInputAndLocalTextShortcuts() {
        fun route(destination: AppDestination, key: Int, shift: Boolean = false, selection: Boolean = false,
                  overlay: Boolean = false, ctrl: Boolean = true) =
            routeAppShortcut(ShortcutKeyStroke(key, ctrl = ctrl, shift = shift), destination, selection, overlay)

        assertEquals(TerminalShortcutAction.QuickSwitcher, route(AppDestination.HOME, KeyEvent.KEYCODE_K))
        assertEquals(TerminalShortcutAction.OpenSettings, route(AppDestination.HOME, KeyEvent.KEYCODE_COMMA))
        assertNull(route(AppDestination.TERMINAL, KeyEvent.KEYCODE_K))
        assertEquals(TerminalShortcutAction.QuickSwitcher, route(AppDestination.TERMINAL, KeyEvent.KEYCODE_K, shift = true))
        assertNull(route(AppDestination.TERMINAL, KeyEvent.KEYCODE_C))
        assertEquals(TerminalShortcutAction.Copy, route(AppDestination.TERMINAL, KeyEvent.KEYCODE_C, selection = true))
        assertNull(route(AppDestination.TERMINAL, KeyEvent.KEYCODE_V))
        assertEquals(TerminalShortcutAction.Paste, route(AppDestination.TERMINAL, KeyEvent.KEYCODE_V, shift = true))
        assertNull(route(AppDestination.SETTINGS, KeyEvent.KEYCODE_V))
        assertNull(route(AppDestination.SCREEN, KeyEvent.KEYCODE_C, selection = true))
        assertNull(route(AppDestination.SCREEN, KeyEvent.KEYCODE_K))
        assertNull(route(AppDestination.TERMINAL, KeyEvent.KEYCODE_ESCAPE, ctrl = false))
        for (destination in listOf(AppDestination.HOME, AppDestination.TERMINAL, AppDestination.SETTINGS, AppDestination.SCREEN)) {
            assertEquals(TerminalShortcutAction.DismissOverlay, route(destination, KeyEvent.KEYCODE_ESCAPE, overlay = true, ctrl = false))
        }
        for (index in 1..9) {
            assertEquals(TerminalShortcutAction.SwitchSession(index),
                route(AppDestination.TERMINAL, KeyEvent.KEYCODE_0 + index, shift = true))
        }
    }

    @Test
    fun viewportFindAcceptsInputAndFiltersCaseInsensitively() {
        compose.setContent {
            ShinTheme(dark = false) {
                TerminalViewportFind(
                    rows = listOf("Build successful", "Unrelated line", "BUILD COMPLETE"),
                    bookHingeLeftDp = 408.dp,
                    bookHingeWidthDp = 24.dp,
                    onDismiss = {},
                )
            }
        }
        compose.onNodeWithTag("terminal-viewport-find-input").performTextInput("build")
        compose.onNodeWithText("Build successful").assertIsDisplayed()
        compose.onNodeWithText("BUILD COMPLETE").assertIsDisplayed()
        compose.onNodeWithText("Unrelated line").assertDoesNotExist()
    }

    @Test
    fun hingeGeometryConvertsByDensityAndClearsInactiveAxis() {
        val density = Density(2f)
        val book = FoldablePostureState(
            posture = FoldablePosture.BOOK, hingeLeftPx = 816, hingeWidthPx = 48,
            hingeTopPx = 700, hingeHeightPx = 60,
        )
        val tabletop = book.copy(posture = FoldablePosture.TABLETOP)
        val geometry = adaptiveHingeDp(book, density)
        assertEquals(408.dp, geometry.bookHingeLeftDp)
        assertEquals(24.dp, geometry.bookHingeWidthDp)
        assertEquals(0.dp, geometry.tabletopHingeTopDp)
        assertEquals(0.dp, geometry.tabletopHingeHeightDp)
        val horizontal = adaptiveHingeDp(tabletop, density)
        assertEquals(0.dp, horizontal.bookHingeLeftDp)
        assertEquals(0.dp, horizontal.bookHingeWidthDp)
        assertEquals(350.dp, horizontal.tabletopHingeTopDp)
        assertEquals(30.dp, horizontal.tabletopHingeHeightDp)
        assertEquals(AdaptiveHingeDp(), adaptiveHingeDp(book.copy(posture = FoldablePosture.FLAT), density))
    }
}
