package net.potafree.shinphony.feature.screen.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.screenproto.HookAppState
import net.potafree.shinphony.core.screenproto.HookAppStatus
import net.potafree.shinphony.core.screenproto.HookScreenStatus
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.core.screenproto.ScreenInputMode
import net.potafree.shinphony.core.screenproto.ScreenQualityPreset
import net.potafree.shinphony.feature.screen.FakeScreenHostRemoteBridge
import net.potafree.shinphony.feature.screen.FakeScreenRenderBridge
import net.potafree.shinphony.feature.screen.ScreenActiveSheet
import net.potafree.shinphony.feature.screen.ScreenConnectionPhase
import net.potafree.shinphony.feature.screen.ScreenSessionController
import net.potafree.shinphony.feature.screen.ScreenTransportKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
class ScreenParityUiTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun floatingToolbarMatchesIosCollapsedCapsuleAndExpandedTwoRowDock() {
        val controller = ScreenSessionController(
            hostName = "Studio Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTED,
                transportKind = ScreenTransportKind.UDP_ACTIVE,
                inputMode = ScreenInputMode.TRACKPAD,
                qualityPreset = ScreenQualityPreset.AUTO,
                frameWidth = 1440,
                frameHeight = 900,
                zoom = 1.0f,
                activeSheet = ScreenActiveSheet.NONE,
                isToolbarCollapsed = false,
            )
        }

        compose.setContent {
            ScreenViewerOverlay(controller = controller, darkChrome = true) {
                Box(modifier = Modifier.fillMaxSize())
            }
        }

        // Top HUD capsule shows host + WxH + quality non-intrusively.
        compose.onNodeWithTag("screen-hud-capsule").assertIsDisplayed()
        compose.onNodeWithText("Studio Mac", substring = true).assertIsDisplayed()
        compose.onNodeWithText("1440\u00D7900", substring = true).assertIsDisplayed()

        // Expanded exact 2-row dock: Row 1 [Mode | Quality | Collapse], Row 2 [6 icon-only buttons].
        compose.onNodeWithTag("screen-toolbar-row-1").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-row-2").assertIsDisplayed()

        compose.onNodeWithTag("screen-toolbar-input-mode").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("screen-toolbar-quality").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("screen-toolbar-collapse").assertIsDisplayed().assertHeightIsAtLeast(48.dp)

        compose.onNodeWithTag("screen-toolbar-keyboard").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("screen-toolbar-clipboard").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("screen-toolbar-voice").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("screen-toolbar-zoom-reset").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("screen-toolbar-status").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("screen-toolbar-disconnect").assertIsDisplayed().assertHeightIsAtLeast(48.dp)

        // Tap Mode toggles Trackpad <-> Direct Touch directly.
        compose.onNodeWithTag("screen-toolbar-input-mode").performClick()
        compose.waitForIdle()
        assertEquals(ScreenInputMode.DIRECT_TOUCH, controller.state.value.inputMode)

        // Tap Quality cycles Auto -> Sharp -> Balanced -> Data Saver -> Auto directly (without opening sheet).
        compose.onNodeWithTag("screen-toolbar-quality").performClick()
        compose.waitForIdle()
        assertEquals(ScreenQualityPreset.SHARP, controller.state.value.qualityPreset)
        assertEquals(ScreenActiveSheet.NONE, controller.state.value.activeSheet)

        compose.onNodeWithTag("screen-toolbar-quality").performClick()
        compose.waitForIdle()
        assertEquals(ScreenQualityPreset.BALANCED, controller.state.value.qualityPreset)

        compose.onNodeWithTag("screen-toolbar-quality").performClick()
        compose.waitForIdle()
        assertEquals(ScreenQualityPreset.DATA_SAVER, controller.state.value.qualityPreset)

        compose.onNodeWithTag("screen-toolbar-quality").performClick()
        compose.waitForIdle()
        assertEquals(ScreenQualityPreset.AUTO, controller.state.value.qualityPreset)

        // Long-press Quality opens quality sheet.
        compose.onNodeWithTag("screen-toolbar-quality").performTouchInput { longClick() }
        compose.waitForIdle()
        assertEquals(ScreenActiveSheet.QUALITY, controller.state.value.activeSheet)
        controller.dismissSheet()
        compose.waitForIdle()

        // Collapse transitions to single compact floating capsule; tap expand restores 2-row dock.
        compose.onNodeWithTag("screen-toolbar-collapse").performClick()
        compose.waitForIdle()
        assertTrue(controller.state.value.isToolbarCollapsed)
        compose.onNodeWithTag("screen-toolbar-collapsed").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-expand").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("screen-toolbar-row-1").assertDoesNotExist()
        compose.onNodeWithTag("screen-toolbar-row-2").assertDoesNotExist()

        compose.onNodeWithTag("screen-toolbar-expand").performClick()
        compose.waitForIdle()
        assertFalse(controller.state.value.isToolbarCollapsed)
        compose.onNodeWithTag("screen-toolbar-row-1").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-row-2").assertIsDisplayed()
    }

    @Test
    fun keyStripRendersTwoRowsAndSupportsModifierOnceAndLongPressLock() {
        val controller = ScreenSessionController(
            hostName = "Studio Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTED,
                transportKind = ScreenTransportKind.UDP_ACTIVE,
                frameWidth = 1440,
                frameHeight = 900,
                activeSheet = ScreenActiveSheet.NONE,
                isToolbarCollapsed = false,
                isKeyboardVisible = true,
            )
        }

        compose.setContent {
            ScreenViewerOverlay(controller = controller, darkChrome = true) {
                Box(modifier = Modifier.fillMaxSize())
            }
        }

        // Exact 2-row key strip: Row 1 [Esc Tab Ctrl Alt Cmd], Row 2 [← ↑ ↓ →].
        compose.onNodeWithTag("screen-key-strip").assertIsDisplayed()
        compose.onNodeWithTag("screen-keystrip-row-1").assertIsDisplayed()
        compose.onNodeWithTag("screen-keystrip-row-2").assertIsDisplayed()

        listOf(
            "screen-key-escape",
            "screen-key-tab",
            "screen-key-control",
            "screen-key-alt",
            "screen-key-command",
            "screen-key-left",
            "screen-key-up",
            "screen-key-down",
            "screen-key-right",
        ).forEach { tag ->
            compose.onNodeWithTag(tag).assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        }

        // Tap Ctrl -> once (selected, no lock dot); tap Esc -> consumes once modifier.
        compose.onNodeWithTag("screen-key-control").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("screen-key-control").assertIsSelected()
        compose.onNodeWithTag("screen-key-lock-dot-control").assertDoesNotExist()

        compose.onNodeWithTag("screen-key-escape").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("screen-key-control").assertIsNotSelected()

        // Long-press Cmd -> locked (accent fill + 4dp dot); survives non-modifier tap until tapped again.
        compose.onNodeWithTag("screen-key-command").performTouchInput { longClick() }
        compose.waitForIdle()
        compose.onNodeWithTag("screen-key-command").assertIsSelected()
        compose.onNodeWithTag("screen-key-lock-dot-command", useUnmergedTree = true).assertIsDisplayed()

        compose.onNodeWithTag("screen-key-left").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("screen-key-command").assertIsSelected()
        compose.onNodeWithTag("screen-key-lock-dot-command", useUnmergedTree = true).assertIsDisplayed()

        compose.onNodeWithTag("screen-key-command").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("screen-key-command").assertIsNotSelected()
        compose.onNodeWithTag("screen-key-lock-dot-command", useUnmergedTree = true).assertDoesNotExist()

        // Verify sticky modifier chord builder order: press mods -> key down/up -> release mods reversed.
        val chord = ScreenKeyChordBuilder.chord(
            modifiers = listOf(ScreenKeysym.CONTROL, ScreenKeysym.COMMAND),
            keysym = ScreenKeysym.LEFT,
        )
        assertEquals(
            listOf(
                ScreenKeyEvent(ScreenKeysym.CONTROL, true),
                ScreenKeyEvent(ScreenKeysym.COMMAND, true),
                ScreenKeyEvent(ScreenKeysym.LEFT, true),
                ScreenKeyEvent(ScreenKeysym.LEFT, false),
                ScreenKeyEvent(ScreenKeysym.COMMAND, false),
                ScreenKeyEvent(ScreenKeysym.CONTROL, false),
            ),
            chord,
        )
    }

    @Test
    fun setupStatusSheetUsesSheetHeaderGroupedStatusAndConnectCtaWhenReady() {
        var retried = false
        val state = ScreenSessionController(
            hostName = "kubuntu",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.LINUX),
            renderBridge = FakeScreenRenderBridge(),
        ).state.value.copy(
            platform = ScreenHostPlatform.LINUX,
            phase = ScreenConnectionPhase.IDLE,
            hookStatus = HookAppStatus(
                state = HookAppState.READY,
                version = "1.1.0+12",
                screenStatus = HookScreenStatus(
                    installed = true,
                    running = true,
                    enabled = true,
                    screenPermission = true,
                    inputPermission = true,
                    desktop = "wayland",
                    ports = listOf(47310),
                ),
            ),
            activeSheet = ScreenActiveSheet.SETUP_STATUS,
        )

        compose.setContent {
            net.potafree.shinphony.design.compose.ShinTheme(dark = true) {
                ScreenHostStatusSheet(
                    state = state,
                    offeredAction = null,
                    onSetupAction = {},
                    onRefresh = {},
                    onRetry = { retried = true },
                    onDisconnect = {},
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("screen-setup-header").assertIsDisplayed()
        compose.onNodeWithTag("screen-setup-status-section").assertIsDisplayed()
        compose.onNodeWithTag("screen-setup-status-dot").assertIsDisplayed()
        compose.onNodeWithTag("screen-setup-connect-action").assertHeightIsAtLeast(48.dp).performClick()
        assertTrue(retried)
    }

    @Test
    fun qualitySheetUsesSheetHeaderGroupedPresetsAndSegmentedTransport() {
        var selectedPreset = ScreenQualityPreset.AUTO
        var udpEnabled = true
        val state = ScreenSessionController(
            hostName = "Studio-Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        ).state.value.copy(
            phase = ScreenConnectionPhase.CONNECTED,
            transportKind = ScreenTransportKind.UDP_ACTIVE,
            qualityPreset = selectedPreset,
            udpEnabled = udpEnabled,
            frameWidth = 2560,
            frameHeight = 1440,
            activeSheet = ScreenActiveSheet.QUALITY,
        )

        compose.setContent {
            net.potafree.shinphony.design.compose.ShinTheme(dark = false) {
                ScreenQualitySheet(
                    state = state,
                    onSelectPreset = { selectedPreset = it },
                    onToggleUdp = { udpEnabled = it },
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("screen-quality-header").assertIsDisplayed()
        compose.onNodeWithTag("screen-quality-presets-section").assertIsDisplayed()
        compose.onNodeWithTag("screen-quality-transport-segmented").assertIsDisplayed()
        compose.onNodeWithTag("screen-quality-option-sharp").assertHeightIsAtLeast(48.dp).performClick()
        assertEquals(ScreenQualityPreset.SHARP, selectedPreset)
        compose.onNodeWithTag("screen-quality-udp-switch").assertHeightIsAtLeast(48.dp).performClick()
        assertFalse(udpEnabled)
    }
}
