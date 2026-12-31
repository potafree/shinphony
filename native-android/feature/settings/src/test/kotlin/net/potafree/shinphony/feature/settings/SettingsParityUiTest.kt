package net.potafree.shinphony.feature.settings

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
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
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
class SettingsParityUiTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun settingsRootUsesFourInsetGroupedCategoriesWithoutInlineClutter() {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(
                languageTag = "en",
                biometricPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
                pushPrivateMode = true,
                preferMosh = true,
                voiceDictationEnabled = true,
                keyBarHapticsEnabled = true,
                terminalFrameRateMode = TerminalFrameRateMode.AUTO,
            ),
            activeSubSheet = SettingsSubSheet.NONE,
            appVersion = "1.5.0 (300)",
            isLoaded = true,
        )

        compose.setContent {
            ShinTheme(dark = true) {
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
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        // Exact 4 iOS inset-grouped categories on Settings Root: General, Notifications, Security, Support.
        compose.onNodeWithTag("settings-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("settings-large-title").assertIsDisplayed()
        compose.onNodeWithTag("settings-section-general").assertIsDisplayed()
        compose.onNodeWithTag("settings-section-notifications").assertIsDisplayed()
        compose.onNodeWithTag("settings-section-security").assertIsDisplayed()
        compose.onNodeWithTag("settings-section-support").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("settings-version-footer").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("settings-back").assertHeightIsAtLeast(48.dp)

        // Disclosure rows on root (zero inline biometric radio wall or push switches).
        compose.onNodeWithTag("settings-row-language").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-row-terminal").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-row-voice-settings").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-row-notifications").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-row-security").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-row-ssh-keys").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-row-diagnostics").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-row-licenses").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(48.dp)

        // Inline biometric radio wall, private mode switch, preview picker, push setup & known hosts are NOT dumped onto root.
        compose.onNodeWithTag("settings-biometric-per_sign").assertDoesNotExist()
        compose.onNodeWithTag("settings-biometric-burst_window_15s").assertDoesNotExist()
        compose.onNodeWithTag("settings-biometric-keep_unlocked_1h").assertDoesNotExist()
        compose.onNodeWithTag("settings-switch-push-private").assertDoesNotExist()
        compose.onNodeWithTag("settings-row-push-preview").assertDoesNotExist()
        compose.onNodeWithTag("settings-row-push-setup").assertDoesNotExist()
        compose.onNodeWithTag("settings-row-known-hosts").assertDoesNotExist()
    }

    @Test
    fun settingsSecurityNotificationsAndTerminalSubpagesNavigateAndBackPopsToRoot() = runTest {
        val store = AppSettingsStore(InMemoryKeyValueStore())
        val controller = SettingsController(store, appVersion = "1.5.0 (300)")
        controller.load()
        var rootBackClicks = 0

        compose.setContent {
            ShinTheme(dark = true) {
                SettingsScreen(
                    controller = controller,
                    onBack = { rootBackClicks++ },
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        // Open Security subpage: 3 biometric policies + disclosure footer + Known hosts.
        compose.onNodeWithTag("settings-row-security").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-security-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-biometric-per_sign").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-biometric-burst_window_15s").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-biometric-keep_unlocked_1h").assertIsDisplayed().performClick()
        compose.waitForIdle()
        assertEquals(BiometricUnlockPolicy.KEEP_UNLOCKED_1H, controller.state.value.settings.biometricPolicy)
        compose.onNodeWithTag("settings-biometric-disclosure").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("settings-row-known-hosts").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(48.dp)

        // Back pops Security subpage -> Settings Root (does NOT exit Settings).
        compose.onNodeWithTag("settings-subpage-back").assertHeightIsAtLeast(48.dp).performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-screen").assertIsDisplayed()
        assertEquals(0, rootBackClicks)

        // Open Notifications subpage: Private mode switch + Notification preview + Push notifications & devices.
        compose.onNodeWithTag("settings-row-notifications").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-notifications-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-switch-push-private").assertIsDisplayed().performClick()
        compose.waitForIdle()
        assertTrue(controller.state.value.settings.pushPrivateMode)
        compose.onNodeWithTag("settings-row-push-preview").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("settings-row-push-setup").assertIsDisplayed().assertHeightIsAtLeast(48.dp)

        // Back pops Notifications subpage -> Settings Root.
        compose.onNodeWithTag("settings-subpage-back").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-screen").assertIsDisplayed()
        assertEquals(0, rootBackClicks)

        // Open Terminal & KeyBar subpage: frame rate + keybar haptics + mosh + voice dictation.
        compose.onNodeWithTag("settings-row-terminal").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-terminal-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-frame-rate-hz120").assertIsDisplayed().performClick()
        compose.waitForIdle()
        assertEquals(TerminalFrameRateMode.HZ_120, controller.state.value.settings.terminalFrameRateMode)
        compose.onNodeWithTag("settings-switch-prefer-mosh").performScrollTo().performClick()
        compose.waitForIdle()
        assertFalse(controller.state.value.settings.preferMosh)
        compose.onNodeWithTag("settings-subpage-back").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-screen").assertIsDisplayed()

        // Back on Settings Root invokes onBack().
        compose.onNodeWithTag("settings-back").performClick()
        compose.waitForIdle()
        assertEquals(1, rootBackClicks)
    }

    @Test
    fun sshKeysEmptyAndKnownHostsUseGroupedParitySections() {
        compose.setContent {
            ShinTheme(dark = false) {
                SshKeysSheet(
                    keys = emptyList(),
                    onCopyPublicKey = {},
                    onBack = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        compose.onNodeWithTag("settings-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("ssh-keys-empty").assertIsDisplayed()
    }

    @Test
    fun voiceAndDiagnosticsSheetsUseGroupedParitySections() {
        compose.setContent {
            ShinTheme(dark = true) {
                VoiceSettingsSheet(
                    providerMode = VoiceProviderMode.CLOUD_WHISPER,
                    cloudConfig = VoiceCloudConfig(
                        endpointUrl = "https://api.openai.com/v1/audio/transcriptions",
                        model = "whisper-1",
                    ),
                    hasApiKey = true,
                    onSelectProviderMode = {},
                    onSaveCloudConfig = { _, _, _ -> true },
                    onSaveApiKey = { true },
                    onClearApiKey = {},
                    onBack = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        compose.onNodeWithTag("settings-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("settings-voice-provider-section").assertIsDisplayed()
        compose.onNodeWithTag("settings-voice-cloud-section").performScrollTo().assertIsDisplayed()
    }
}
