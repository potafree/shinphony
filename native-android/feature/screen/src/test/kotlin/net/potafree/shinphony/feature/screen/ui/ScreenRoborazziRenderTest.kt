package net.potafree.shinphony.feature.screen.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.core.screenproto.HookAppState
import net.potafree.shinphony.core.screenproto.HookAppStatus
import net.potafree.shinphony.core.screenproto.HookScreenStatus
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenHostDesktopState
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.core.screenproto.ScreenInputMode
import net.potafree.shinphony.core.screenproto.ScreenQualityPreset
import net.potafree.shinphony.feature.screen.FakeScreenHostRemoteBridge
import net.potafree.shinphony.feature.screen.FakeScreenRenderBridge
import net.potafree.shinphony.feature.screen.ScreenActiveSheet
import net.potafree.shinphony.feature.screen.ScreenConnectionPhase
import net.potafree.shinphony.feature.screen.ScreenSessionController
import net.potafree.shinphony.feature.screen.ScreenSetupErrorKind
import net.potafree.shinphony.feature.screen.ScreenTransportKind
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ScreenRoborazziRenderTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun screenSetupReadyLight() = renderSetupReady(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun screenSetupReadyDark() = renderSetupReady(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun screenSetupWindowsLight() = renderSetupWindows(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun screenSetupWindowsDark() = renderSetupWindows(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun screenViewerToolbarLight() = renderViewerToolbar(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun screenViewerToolbarDark() = renderViewerToolbar(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun screenViewerKeyStripLight() = renderViewerKeyStrip(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun screenViewerKeyStripDark() = renderViewerKeyStrip(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun screenQualitySheetLight() = renderQualitySheet(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun screenQualitySheetDark() = renderQualitySheet(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun screenTabletLandscapeLight() = renderTabletLandscape(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-night-xhdpi")
    fun screenTabletLandscapeDark() = renderTabletLandscape(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun screenBookHingeLight() = renderBookHinge(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-night-xxhdpi")
    fun screenBookHingeDark() = renderBookHinge(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w700dp-h840dp-notnight-xxhdpi")
    fun screenTabletopLight() = renderTabletop(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w700dp-h840dp-night-xxhdpi")
    fun screenTabletopDark() = renderTabletop(dark = true, suffix = "dark")

    private fun renderSetupReady(dark: Boolean, suffix: String) {
        val controller = ScreenSessionController(
            hostName = "kubuntu",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.LINUX),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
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
                setupErrorKind = ScreenSetupErrorKind.NONE,
                activeSheet = ScreenActiveSheet.SETUP_STATUS,
            )
        }

        compose.setContent {
            ScreenViewerOverlay(controller = controller, darkChrome = dark) {
                SampleRemoteDesktopCanvas(dark = dark)
            }
        }
        compose.onNodeWithTag("screen-setup-sheet").assertIsDisplayed()
        compose.onNodeWithTag("screen-setup-header").assertIsDisplayed()
        compose.onNodeWithTag("screen-setup-status-section").assertIsDisplayed()
        compose.onNodeWithTag("screen-setup-status-dot").assertIsDisplayed()
        compose.onNodeWithTag("screen-setup-connect-action").assertIsDisplayed()
        compose.onNodeWithText("kubuntu").assertIsDisplayed()

        capture("screen-setup-ready-$suffix.png")
    }

    private fun renderSetupWindows(dark: Boolean, suffix: String) {
        val controller = ScreenSessionController(
            hostName = "Build-Win11",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.WINDOWS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                platform = ScreenHostPlatform.WINDOWS,
                phase = ScreenConnectionPhase.ERROR,
                hookStatus = HookAppStatus(
                    state = HookAppState.NOT_INSTALLED,
                    screenStatus = HookScreenStatus(
                        installed = false,
                        running = false,
                        enabled = false,
                        screenPermission = true,
                        inputPermission = true,
                        desktop = "win",
                        ports = listOf(47310),
                    ),
                ),
                setupErrorKind = ScreenSetupErrorKind.TCP_FORWARDING_BLOCKED,
                activeSheet = ScreenActiveSheet.SETUP_STATUS,
            )
        }

        compose.setContent {
            ScreenViewerOverlay(controller = controller, darkChrome = dark) {
                SampleRemoteDesktopCanvas(dark = dark)
            }
        }
        compose.onNodeWithTag("screen-setup-sheet").assertIsDisplayed()
        compose.onNodeWithTag("screen-setup-header").assertIsDisplayed()
        compose.onNodeWithTag("screen-setup-status-section").assertIsDisplayed()
        compose.onNodeWithText("Build-Win11").assertIsDisplayed()
        compose.onNodeWithText("Install Hook App").assertIsDisplayed()
        compose.onNodeWithText("On Windows, the Hook App runs in the signed-in desktop session, from the tray.")
            .assertIsDisplayed()

        capture("screen-setup-windows-$suffix.png")
    }

    private fun renderViewerToolbar(dark: Boolean, suffix: String) {
        val controller = ScreenSessionController(
            hostName = "Studio Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTED,
                transportKind = ScreenTransportKind.UDP_ACTIVE,
                desktopState = ScreenHostDesktopState.ACTIVE,
                inputMode = ScreenInputMode.TRACKPAD,
                qualityPreset = ScreenQualityPreset.AUTO,
                frameWidth = 1440,
                frameHeight = 900,
                codec = ScreenHostCodec.H264,
                zoom = 1.0f,
                activeSheet = ScreenActiveSheet.NONE,
                isToolbarCollapsed = false,
                isKeyboardVisible = false,
            )
        }

        compose.setContent {
            ScreenViewerOverlay(controller = controller, darkChrome = dark) {
                SampleRemoteDesktopCanvas(dark = dark)
            }
        }
        compose.onNodeWithTag("screen-hud-capsule").assertIsDisplayed()
        compose.onNodeWithTag("screen-viewer-toolbar").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-row-1").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-row-2").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-input-mode").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-quality").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-collapse").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-keyboard").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-clipboard").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-voice").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-zoom-reset").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-status").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-disconnect").assertIsDisplayed()

        capture("screen-viewer-toolbar-$suffix.png")

        compose.onNodeWithTag("screen-toolbar-quality").performTouchInput { longClick() }
        compose.waitForIdle()
        assertEquals(ScreenActiveSheet.QUALITY, controller.state.value.activeSheet)
        compose.onNodeWithTag("screen-quality-sheet").assertIsDisplayed()
    }

    private fun renderViewerKeyStrip(dark: Boolean, suffix: String) {
        val controller = ScreenSessionController(
            hostName = "Studio Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTED,
                transportKind = ScreenTransportKind.UDP_ACTIVE,
                desktopState = ScreenHostDesktopState.ACTIVE,
                inputMode = ScreenInputMode.TRACKPAD,
                qualityPreset = ScreenQualityPreset.AUTO,
                frameWidth = 1440,
                frameHeight = 900,
                codec = ScreenHostCodec.H264,
                zoom = 1.0f,
                activeSheet = ScreenActiveSheet.NONE,
                isToolbarCollapsed = false,
                isKeyboardVisible = true,
                stickyModifiers = mapOf(ScreenSpecialKey.COMMAND to ScreenModifierState.LOCKED),
            )
        }

        compose.setContent {
            ScreenViewerOverlay(controller = controller, darkChrome = dark) {
                SampleRemoteDesktopCanvas(dark = dark)
            }
        }
        compose.onNodeWithTag("screen-hud-capsule").assertIsDisplayed()
        compose.onNodeWithTag("screen-key-strip").assertIsDisplayed()
        compose.onNodeWithTag("screen-keystrip-row-1").assertIsDisplayed()
        compose.onNodeWithTag("screen-keystrip-row-2").assertIsDisplayed()
        compose.onNodeWithTag("screen-key-lock-dot-command", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("screen-viewer-toolbar").assertIsDisplayed()

        capture("screen-viewer-keystrip-$suffix.png")
    }

    private fun renderQualitySheet(dark: Boolean, suffix: String) {
        val controller = ScreenSessionController(
            hostName = "Studio-Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTED,
                transportKind = ScreenTransportKind.UDP_ACTIVE,
                qualityPreset = ScreenQualityPreset.SHARP,
                udpEnabled = true,
                frameWidth = 2560,
                frameHeight = 1440,
                codec = ScreenHostCodec.H264,
                activeSheet = ScreenActiveSheet.QUALITY,
            )
        }

        compose.setContent {
            ScreenViewerOverlay(controller = controller, darkChrome = dark) {
                SampleRemoteDesktopCanvas(dark = dark)
            }
        }
        compose.onNodeWithTag("screen-quality-sheet").assertIsDisplayed()
        compose.onNodeWithTag("screen-quality-header").assertIsDisplayed()
        compose.onNodeWithTag("screen-quality-presets-section").assertIsDisplayed()
        compose.onNodeWithTag("screen-quality-transport-segmented").assertIsDisplayed()
        compose.onNodeWithText("Video quality").assertIsDisplayed()
        compose.onNodeWithText("Auto").assertIsDisplayed()
        compose.onNodeWithText("Sharp").assertIsDisplayed()
        compose.onNodeWithText("Balanced").assertIsDisplayed()
        compose.onNodeWithText("Data saver").assertIsDisplayed()
        compose.onNodeWithText("UDP acceleration").assertIsDisplayed()

        capture("screen-quality-sheet-$suffix.png")
    }

    private fun renderTabletLandscape(dark: Boolean, suffix: String) {
        val controller = ScreenSessionController(
            hostName = "Studio Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTED,
                transportKind = ScreenTransportKind.UDP_ACTIVE,
                desktopState = ScreenHostDesktopState.ACTIVE,
                inputMode = ScreenInputMode.TRACKPAD,
                qualityPreset = ScreenQualityPreset.SHARP,
                frameWidth = 2560,
                frameHeight = 1440,
                codec = ScreenHostCodec.H264,
                zoom = 1.0f,
                activeSheet = ScreenActiveSheet.NONE,
                isToolbarCollapsed = false,
                isKeyboardVisible = false,
            )
        }

        compose.setContent {
            ScreenViewerOverlay(controller = controller, darkChrome = dark) {
                SampleRemoteDesktopCanvas(dark = dark)
            }
        }
        compose.onNodeWithTag("screen-hud-capsule").assertIsDisplayed()
        compose.onNodeWithTag("screen-viewer-toolbar").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-row-1").assertIsDisplayed()
        compose.onNodeWithTag("screen-toolbar-row-2").assertIsDisplayed()

        capture("screen-tablet-landscape-$suffix.png")
    }

    private fun renderBookHinge(dark: Boolean, suffix: String) {
        val controller = ScreenSessionController(
            hostName = "Studio Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTED,
                transportKind = ScreenTransportKind.UDP_ACTIVE,
                desktopState = ScreenHostDesktopState.ACTIVE,
                inputMode = ScreenInputMode.TRACKPAD,
                qualityPreset = ScreenQualityPreset.AUTO,
                frameWidth = 1920,
                frameHeight = 1080,
                codec = ScreenHostCodec.H264,
                zoom = 1.0f,
                activeSheet = ScreenActiveSheet.NONE,
                isToolbarCollapsed = false,
                isKeyboardVisible = true,
                stickyModifiers = mapOf(ScreenSpecialKey.CONTROL to ScreenModifierState.ONCE),
            )
        }

        compose.setContent {
            ScreenViewerOverlay(
                controller = controller,
                darkChrome = dark,
                bookHingeLeftDp = 408.dp,
                bookHingeWidthDp = 24.dp,
            ) {
                SampleRemoteDesktopCanvas(dark = dark)
            }
        }
        compose.onNodeWithTag("screen-book-hinge-gap").assertIsDisplayed()
        compose.onNodeWithTag("screen-book-controls-slot").assertIsDisplayed()
        compose.onNodeWithTag("screen-hud-capsule").assertIsDisplayed()
        compose.onNodeWithTag("screen-key-strip").assertIsDisplayed()
        compose.onNodeWithTag("screen-viewer-toolbar").assertIsDisplayed()

        capture("screen-book-hinge-$suffix.png")
    }

    private fun renderTabletop(dark: Boolean, suffix: String) {
        val controller = ScreenSessionController(
            hostName = "Studio Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTED,
                transportKind = ScreenTransportKind.UDP_ACTIVE,
                desktopState = ScreenHostDesktopState.ACTIVE,
                inputMode = ScreenInputMode.TRACKPAD,
                qualityPreset = ScreenQualityPreset.AUTO,
                frameWidth = 1920,
                frameHeight = 1080,
                codec = ScreenHostCodec.H264,
                zoom = 1.0f,
                activeSheet = ScreenActiveSheet.NONE,
                isToolbarCollapsed = false,
                isKeyboardVisible = true,
                stickyModifiers = mapOf(ScreenSpecialKey.COMMAND to ScreenModifierState.LOCKED),
            )
        }

        compose.setContent {
            ScreenViewerOverlay(
                controller = controller,
                darkChrome = dark,
                tabletopHingeTopDp = 408.dp,
                tabletopHingeHeightDp = 24.dp,
            ) {
                SampleRemoteDesktopCanvas(dark = dark)
            }
        }
        compose.onNodeWithTag("screen-tabletop-layout").assertIsDisplayed()
        compose.onNodeWithTag("screen-tabletop-upper").assertIsDisplayed()
        compose.onNodeWithTag("screen-tabletop-hinge").assertIsDisplayed()
        compose.onNodeWithTag("screen-tabletop-lower").assertIsDisplayed()
        compose.onNodeWithTag("screen-tabletop-trackpad").assertIsDisplayed()
        compose.onNodeWithTag("screen-key-strip").assertIsDisplayed()
        compose.onNodeWithTag("screen-viewer-toolbar").assertIsDisplayed()

        capture("screen-tabletop-$suffix.png")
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
private fun SampleRemoteDesktopCanvas(dark: Boolean) {
    val wall = if (dark) Color(0xFF14171D) else Color(0xFFE7ECF2)
    val win = if (dark) Color(0xFF1F242D) else Color(0xFFFFFFFF)
    val bar = if (dark) Color(0xFF2B313C) else Color(0xFFF1F3F6)
    val ink = if (dark) Color(0xFFD6DCE5) else Color(0xFF23272F)
    val sub = if (dark) Color(0xFF8B95A5) else Color(0xFF6B7280)

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(wall)
            .padding(20.dp),
    ) {
        Column(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .padding(top = 64.dp)
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .background(win),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(28.dp)
                    .background(bar)
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text("workspace — remote desktop", color = sub, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
            }
            Column(
                modifier = Modifier.padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text("1920x1080 H.264 stream preview", color = ink, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                Text("Engine C loopback ready", color = sub, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
            }
        }
    }
}
