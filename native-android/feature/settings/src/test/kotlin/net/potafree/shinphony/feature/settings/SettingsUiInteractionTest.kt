package net.potafree.shinphony.feature.settings

import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
class SettingsUiInteractionTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun settingsMainScreenDisplaysAllSectionsDisclosureAndMeetsTouchTargetMinimum() {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(
                languageTag = null,
                biometricPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
                pushPrivateMode = false,
                preferMosh = true,
                voiceDictationEnabled = true,
                keyBarHapticsEnabled = true,
                terminalFrameRateMode = TerminalFrameRateMode.AUTO,
            ),
            activeSubSheet = SettingsSubSheet.NONE,
            appVersion = "1.4.0 (270)",
            isLoaded = true,
        )

        compose.setContent {
            ShinTheme(dark = false) {
                SettingsScreen(
                    state = state,
                    onBack = {},
                    onOpenLanguagePicker = {},
                    onSelectLanguage = {},
                    onSelectBiometricPolicy = {},
                    onTogglePushPrivateMode = {},
                    onTogglePreferMosh = {},
                    onToggleVoiceDictation = {},
                    onToggleKeyBarHaptics = {},
                    onSelectFrameRateMode = {},
                    onOpenLicenses = {},
                    onCloseSubSheet = {},
                )
            }
        }

        compose.onNodeWithTag("settings-screen").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-language").assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("settings-row-terminal").assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("settings-row-voice-settings").assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("settings-row-notifications").assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("settings-row-security").assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("settings-row-ssh-keys").assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("settings-row-diagnostics").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        compose.onNodeWithTag("settings-row-licenses").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(44.dp)
        compose.onNodeWithText("1.4.0 (270)", substring = true).performScrollTo().assertIsDisplayed()
    }

    @Test
    fun controllerBackedSettingsScreenNavigatesLanguagePickerAndLicensesInline() = runTest {
        val store = AppSettingsStore(InMemoryKeyValueStore())
        val controller = SettingsController(store, appVersion = "1.4.0 (270)")
        controller.load()

        compose.setContent {
            ShinTheme(dark = false) {
                SettingsScreen(controller = controller, onBack = {})
            }
        }

        // Language picker flow (inline sub-sheet, zero Dialog/Popup)
        compose.onNodeWithTag("settings-row-language").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-language-picker").assertIsDisplayed()
        compose.onNodeWithTag("settings-lang-option-ja").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-screen").assertIsDisplayed()
        assertEquals("ja", controller.state.value.settings.languageTag)

        // Biometric policy selection inside Security subpage
        compose.onNodeWithTag("settings-row-security").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-security-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-biometric-keep_unlocked_1h").performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(BiometricUnlockPolicy.KEEP_UNLOCKED_1H, controller.state.value.settings.biometricPolicy)
        compose.onNodeWithTag("settings-subpage-back").performClick()
        compose.waitForIdle()

        // Private mode toggle inside Notifications subpage
        compose.onNodeWithTag("settings-row-notifications").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-notifications-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-switch-push-private").performScrollTo().performClick()
        compose.waitForIdle()
        assertTrue(controller.state.value.settings.pushPrivateMode)
        compose.onNodeWithTag("settings-subpage-back").performClick()
        compose.waitForIdle()

        // Frame rate, KeyBar haptics, Prefer Mosh & Voice dictation inside Terminal subpage
        compose.onNodeWithTag("settings-row-terminal").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-terminal-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-switch-prefer-mosh").performScrollTo().performClick()
        compose.waitForIdle()
        assertFalse(controller.state.value.settings.preferMosh)

        compose.onNodeWithTag("settings-frame-rate-hz120").performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(TerminalFrameRateMode.HZ_120, controller.state.value.settings.terminalFrameRateMode)
        compose.onNodeWithTag("settings-subpage-back").performClick()
        compose.waitForIdle()

        // Licenses sheet inline
        compose.onNodeWithTag("settings-row-licenses").performScrollTo().performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-licenses-sheet").assertIsDisplayed()
        compose.onNodeWithText("Ghostty VT (MIT)").assertIsDisplayed()
        compose.onNodeWithText("libssh2 (BSD-3-Clause)").assertIsDisplayed()
        compose.onNodeWithText("OpenSSL (Apache-2.0)").assertIsDisplayed()
        compose.onNodeWithText("Google Tink (Apache-2.0)").assertIsDisplayed()
        compose.onNodeWithText("ZXing (Apache-2.0)").assertIsDisplayed()

        compose.onNodeWithTag("settings-subsheet-back").assertHeightIsAtLeast(44.dp).performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-screen").assertIsDisplayed()
    }

    @Test
    fun sshKeysSheetDisplaysKeysCopiesOpenSshPublicKeyAndShowsInlineConfirmation() = runTest {
        val store = AppSettingsStore(InMemoryKeyValueStore())
        val controller = SettingsController(store, appVersion = "1.4.0 (270)")
        controller.load()
        val expectedPubKey = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTY= shinphony-device"
        controller.updateDeviceSshKeys(
            listOf(
                DeviceSshKeyUi(
                    alias = "se-p256:workstation",
                    algorithm = "ecdsa-sha2-nistp256",
                    openSshPublicKey = expectedPubKey,
                    fingerprintSha256 = "SHA256:u4w8X2k9LmN0pQrStUvWxYz",
                    hardwareBackingLabel = "StrongBox",
                    serverNames = listOf("Mac mini", "Build Box"),
                ),
            ),
        )
        var copiedKey: String? = null

        compose.setContent {
            ShinTheme(dark = false) {
                SettingsScreen(
                    controller = controller,
                    onBack = {},
                    onCopyPublicKey = { copiedKey = it },
                )
            }
        }

        compose.onNodeWithTag("settings-row-ssh-keys").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        compose.waitForIdle()

        compose.onNodeWithTag("settings-ssh-keys-sheet").assertIsDisplayed()
        compose.onNodeWithTag("ssh-key-badge-se-p256:workstation").assertIsDisplayed()
        compose.onNodeWithText("StrongBox").assertIsDisplayed()
        compose.onNodeWithText("SHA256:u4w8X2k9LmN0pQrStUvWxYz").assertIsDisplayed()
        compose.onNodeWithTag("ssh-key-copy-se-p256:workstation").assertHeightIsAtLeast(44.dp).performClick()
        compose.waitForIdle()

        assertEquals(expectedPubKey, copiedKey)
        compose.onNodeWithTag("ssh-key-copied-se-p256:workstation").assertIsDisplayed()

        compose.onNodeWithTag("settings-subsheet-back").assertHeightIsAtLeast(44.dp).performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-screen").assertIsDisplayed()
    }

    @Test
    fun pushSetupSheetDisplaysHonestFcmStatusRegisterViaSshAndSendTestNotification() = runTest {
        val store = AppSettingsStore(InMemoryKeyValueStore())
        val controller = SettingsController(store, appVersion = "1.4.0 (270)")
        controller.load()
        controller.updatePushSetup {
            PushSetupUiState(
                fcmConfigured = false,
                fcmTokenPreview = null,
                servers = listOf(
                    PushServerStatusUi(
                        serverId = "srv-mac",
                        serverName = "Mac mini",
                        isRegistered = false,
                        statusDetail = null,
                    ),
                ),
                lastActionMessage = null,
                isBusy = false,
            )
        }
        var registeredServerId: String? = null
        var testNotificationClicks = 0

        compose.setContent {
            ShinTheme(dark = false) {
                SettingsScreen(
                    controller = controller,
                    onBack = {},
                    onRegisterPushServer = { registeredServerId = it },
                    onSendTestNotification = { testNotificationClicks++ },
                )
            }
        }

        compose.onNodeWithTag("settings-row-notifications").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-row-push-setup").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        compose.waitForIdle()

        compose.onNodeWithTag("settings-push-setup-sheet").assertIsDisplayed()
        compose.onNodeWithTag("push-fcm-status-badge").assertIsDisplayed()
        compose.onNodeWithText("Not configured in this build").assertIsDisplayed()

        compose.onNodeWithTag("push-send-test-notification").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        compose.waitForIdle()
        assertEquals(1, testNotificationClicks)

        compose.onNodeWithTag("push-register-server-srv-mac").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        compose.waitForIdle()
        assertEquals("srv-mac", registeredServerId)
    }
}
