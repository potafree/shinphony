package net.potafree.shinphony.feature.settings

import android.content.res.Configuration
import android.os.LocaleList
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.dp
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import java.util.Locale
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SettingsRoborazziRenderTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun settingsMainLight() = renderMain(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun settingsMainDark() = renderMain(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun settingsSecuritySubpageLight() = renderSecuritySubpage(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun settingsSecuritySubpageDark() = renderSecuritySubpage(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun settingsNotificationsSubpageLight() = renderNotificationsSubpage(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun settingsNotificationsSubpageDark() = renderNotificationsSubpage(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun settingsLanguagePickerLight() = renderLanguagePicker(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun settingsLanguagePickerDark() = renderLanguagePicker(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun settingsSshKeysLight() = renderSshKeys(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun settingsSshKeysDark() = renderSshKeys(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun settingsPushSetupLight() = renderPushSetup(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun settingsPushSetupDark() = renderPushSetup(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun settingsKnownHostsLight() = renderKnownHosts(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun settingsKnownHostsDark() = renderKnownHosts(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun settingsVoiceCloudLight() = renderVoiceCloud(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun settingsVoiceCloudDark() = renderVoiceCloud(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun settingsDiagnosticsLight() = renderDiagnostics(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun settingsDiagnosticsDark() = renderDiagnostics(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun settingsTwoPaneTabletLandscapeLight() = renderTwoPaneTabletLandscape(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-night-xhdpi")
    fun settingsTwoPaneTabletLandscapeDark() = renderTwoPaneTabletLandscape(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun settingsBookHingeLight() = renderBookHinge(dark = false, suffix = "light")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-night-xxhdpi")
    fun settingsBookHingeDark() = renderBookHinge(dark = true, suffix = "dark")

    private fun renderMain(dark: Boolean, suffix: String) {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(
                languageTag = "en",
                biometricPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
                pushPrivateMode = false,
                preferMosh = true,
                voiceDictationEnabled = true,
                keyBarHapticsEnabled = true,
                terminalFrameRateMode = TerminalFrameRateMode.AUTO,
                notificationPreviewMode = NotificationPreviewMode.FULL,
            ),
            activeSubSheet = SettingsSubSheet.NONE,
            appVersion = "1.5.0 (300)",
            isLoaded = true,
        )

        compose.setContent {
            ShinTheme(dark = dark) {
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

        compose.onNodeWithTag("settings-screen").assertIsDisplayed()
        compose.onNodeWithTag("settings-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("settings-section-general").assertIsDisplayed()
        compose.onNodeWithTag("settings-section-notifications").assertIsDisplayed()
        compose.onNodeWithTag("settings-section-security").assertIsDisplayed()
        compose.onNodeWithTag("settings-section-support").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("settings-version-footer").performScrollTo().assertIsDisplayed()
        capture("settings-main-$suffix.png")
    }

    private fun renderSecuritySubpage(dark: Boolean, suffix: String) {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(
                languageTag = "en",
                biometricPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
            ),
            activeSubSheet = SettingsSubSheet.NONE,
            appVersion = "1.5.0 (300)",
            isLoaded = true,
            knownHosts = listOf(
                KnownHostEntryUi(
                    canonicalKey = "prod.example.internal:22",
                    host = "prod.example.internal",
                    port = 22,
                    keyType = "ssh-ed25519",
                    fingerprintSha256 = "SHA256:9xKm3pQ8rV2wY5zB7nC4dF1gH6jL0mN3pQ8rS2tU5vW",
                    truncatedFingerprint = "SHA256:9xKm3p…tU5vW",
                    trustedAtLabel = "2026-12-18",
                ),
            ),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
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

        compose.onNodeWithTag("settings-row-security").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-security-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-biometric-per_sign").assertIsDisplayed()
        compose.onNodeWithTag("settings-biometric-disclosure").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-known-hosts").assertIsDisplayed()
        capture("settings-security-subpage-$suffix.png")
    }

    private fun renderNotificationsSubpage(dark: Boolean, suffix: String) {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(
                languageTag = "en",
                pushPrivateMode = false,
                notificationPreviewMode = NotificationPreviewMode.FULL,
            ),
            activeSubSheet = SettingsSubSheet.NONE,
            appVersion = "1.5.0 (300)",
            isLoaded = true,
            pushSetup = PushSetupUiState(
                fcmConfigured = true,
                servers = listOf(
                    PushServerStatusUi(
                        serverId = "srv-prod",
                        serverName = "Production",
                        isRegistered = true,
                    ),
                    PushServerStatusUi(
                        serverId = "srv-staging",
                        serverName = "Staging",
                        isRegistered = false,
                    ),
                ),
            ),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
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

        compose.onNodeWithTag("settings-row-notifications").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-notifications-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-push-preview").assertIsDisplayed()
        compose.onNodeWithTag("settings-switch-push-private").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-push-setup").assertIsDisplayed()
        capture("settings-notifications-subpage-$suffix.png")
    }

    private fun renderLanguagePicker(dark: Boolean, suffix: String) {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(languageTag = "ja"),
            activeSubSheet = SettingsSubSheet.LANGUAGE_PICKER,
            appVersion = "1.4.0 (270)",
            isLoaded = true,
        )

        compose.setContent {
            val baseContext = LocalContext.current
            val jaConfig = Configuration(baseContext.resources.configuration).apply {
                setLocales(LocaleList(Locale.JAPANESE))
            }
            val jaContext = baseContext.createConfigurationContext(jaConfig)
            CompositionLocalProvider(
                LocalContext provides jaContext,
                LocalConfiguration provides jaConfig,
            ) {
                ShinTheme(dark = dark) {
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
        }

        compose.onNodeWithTag("settings-language-picker").assertIsDisplayed()
        compose.onAllNodesWithText("言語")[0].assertIsDisplayed()
        compose.onNodeWithText("日本語").assertIsDisplayed()
        compose.onNodeWithText("简体中文").assertIsDisplayed()
        capture("settings-language-picker-$suffix.png")
    }

    private fun renderSshKeys(dark: Boolean, suffix: String) {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(languageTag = "en"),
            activeSubSheet = SettingsSubSheet.SSH_KEYS,
            appVersion = "1.4.0 (270)",
            isLoaded = true,
            deviceSshKeys = listOf(
                DeviceSshKeyUi(
                    alias = "se-p256:studio-mac",
                    algorithm = "ecdsa-sha2-nistp256",
                    openSshPublicKey = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBK8mZ3pQx9L2vR7nW4sT6uY1cF5hJ8kM0nP2qR4tV6wX8yZ0aB2cD4eF6gH8iJ0kL2mN4oP6qR8sT0uV= shinphony",
                    fingerprintSha256 = "SHA256:k9LmN0pQrStUvWxYz1234567890AbCdEf",
                    hardwareBackingLabel = "StrongBox",
                    serverNames = listOf("Studio Mac", "Build Runner"),
                ),
                DeviceSshKeyUi(
                    alias = "se-p256:linux-box",
                    algorithm = "ecdsa-sha2-nistp256",
                    openSshPublicKey = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBM4nQ8wR2tY6uI9oP1aS3dF5gH7jK9lZ1xC3vB5nM7qW9eR1tY3uI5oP7aS9dF1gH3jK5lZ7xC9vB= shinphony",
                    fingerprintSha256 = "SHA256:9x8C7v6B5n4M3q2W1e0RtYuIoPaSdFgHj",
                    hardwareBackingLabel = "TEE",
                    serverNames = listOf("Ubuntu Dev"),
                ),
            ),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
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

        compose.onNodeWithTag("settings-ssh-keys-sheet").assertIsDisplayed()
        compose.onNodeWithText("StrongBox").assertIsDisplayed()
        compose.onNodeWithText("TEE").assertIsDisplayed()
        capture("settings-ssh-keys-$suffix.png")
    }

    private fun renderPushSetup(dark: Boolean, suffix: String) {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(languageTag = "en"),
            activeSubSheet = SettingsSubSheet.PUSH_SETUP,
            appVersion = "1.4.0 (270)",
            isLoaded = true,
            pushSetup = PushSetupUiState(
                fcmConfigured = false,
                fcmTokenPreview = null,
                servers = listOf(
                    PushServerStatusUi(
                        serverId = "srv-studio",
                        serverName = "Studio Mac",
                        isRegistered = true,
                        statusDetail = "E2E key synced",
                    ),
                    PushServerStatusUi(
                        serverId = "srv-win",
                        serverName = "Windows Build Box",
                        isRegistered = false,
                        statusDetail = null,
                    ),
                ),
                lastActionMessage = "Test notification delivered locally",
                isBusy = false,
            ),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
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

        compose.onNodeWithTag("settings-push-setup-sheet").assertIsDisplayed()
        compose.onNodeWithTag("push-fcm-status-badge").assertIsDisplayed()
        compose.onNodeWithTag("push-send-test-notification").assertIsDisplayed()
        capture("settings-push-setup-$suffix.png")
    }

    private fun renderKnownHosts(dark: Boolean, suffix: String) {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(languageTag = "en"),
            activeSubSheet = SettingsSubSheet.KNOWN_HOSTS,
            appVersion = "1.5.0 (300)",
            isLoaded = true,
            knownHosts = listOf(
                KnownHostEntryUi(
                    canonicalKey = "studio.example.test:22",
                    host = "studio.example.test",
                    port = 22,
                    keyType = "ssh-ed25519",
                    fingerprintSha256 = "SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s",
                    truncatedFingerprint = truncateSha256Fingerprint("SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s"),
                    trustedAtLabel = "2026-12-29",
                ),
                KnownHostEntryUi(
                    canonicalKey = "build.example.test:2222",
                    host = "build.example.test",
                    port = 2222,
                    keyType = "ecdsa-sha2-nistp256",
                    fingerprintSha256 = "SHA256:k9LmN0pQrStUvWxYz1234567890AbCdEfGhIjKlMnOp",
                    truncatedFingerprint = truncateSha256Fingerprint("SHA256:k9LmN0pQrStUvWxYz1234567890AbCdEfGhIjKlMnOp"),
                    trustedAtLabel = "2026-12-28",
                ),
            ),
        )
        compose.setContent {
            ShinTheme(dark = dark) {
                KnownHostsSheet(
                    entries = state.knownHosts,
                    onCopyFingerprint = {},
                    onRemoveHost = {},
                    onBack = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        compose.onNodeWithTag("settings-known-hosts-sheet").assertIsDisplayed()
        compose.onNodeWithTag("settings-known-hosts-section").assertIsDisplayed()
        capture("settings-known-hosts-$suffix.png")
    }

    private fun renderVoiceCloud(dark: Boolean, suffix: String) {
        compose.setContent {
            ShinTheme(dark = dark) {
                VoiceSettingsSheet(
                    providerMode = VoiceProviderMode.CLOUD_WHISPER,
                    cloudConfig = VoiceCloudConfig(
                        endpointUrl = "https://api.openai.com/v1/audio/transcriptions",
                        model = "whisper-1",
                        languageHint = "en",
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
        compose.onNodeWithTag("settings-voice-sheet").assertIsDisplayed()
        compose.onNodeWithTag("settings-voice-provider-section").assertIsDisplayed()
        compose.onNodeWithTag("voice-api-key-saved-badge").assertIsDisplayed()
        capture("settings-voice-cloud-$suffix.png")
    }

    private fun renderDiagnostics(dark: Boolean, suffix: String) {
        val report = SupportDiagnosticsBuilder.build(
            SupportDiagnosticsInput(
                appVersion = "1.5.0 (300)",
                androidSdkInt = 35,
                abi = "arm64-v8a",
                pageSizeKb = 16,
                hardwareBacking = "StrongBox",
                fcmAvailable = false,
                networkTransport = "wifi",
                moduleCount = 34,
                previewMode = NotificationPreviewMode.GENERIC,
                preferMosh = true,
                voiceProviderMode = VoiceProviderMode.ON_DEVICE,
                biometricPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
            ),
        )
        compose.setContent {
            ShinTheme(dark = dark) {
                SupportDiagnosticsSheet(
                    reportText = report,
                    onCopyReport = {},
                    onBack = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        compose.onNodeWithTag("settings-diagnostics-sheet").assertIsDisplayed()
        compose.onNodeWithTag("settings-diagnostics-section").assertIsDisplayed()
        capture("settings-diagnostics-$suffix.png")
    }

    private fun renderTwoPaneTabletLandscape(dark: Boolean, suffix: String) {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(
                languageTag = "en",
                biometricPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
                pushPrivateMode = false,
                preferMosh = true,
                voiceDictationEnabled = true,
                keyBarHapticsEnabled = true,
                terminalFrameRateMode = TerminalFrameRateMode.HZ_120,
                notificationPreviewMode = NotificationPreviewMode.FULL,
            ),
            activeSubSheet = SettingsSubSheet.NONE,
            appVersion = "1.5.0 (300)",
            isLoaded = true,
            deviceSshKeys = listOf(
                DeviceSshKeyUi(
                    alias = "se-p256:studio-mac",
                    algorithm = "ecdsa-sha2-nistp256",
                    openSshPublicKey = "ecdsa-sha2-nistp256 AAAA shinphony",
                    fingerprintSha256 = "SHA256:k9LmN0pQrStUvWxYz",
                    hardwareBackingLabel = "StrongBox",
                    serverNames = listOf("Studio Mac"),
                ),
            ),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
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

        compose.onNodeWithTag("settings-2pane-layout").assertIsDisplayed()
        compose.onNodeWithTag("settings-sidebar-pane").assertIsDisplayed()
        compose.onNodeWithTag("settings-pane-divider").assertIsDisplayed()
        compose.onNodeWithTag("settings-detail-pane").assertIsDisplayed()
        compose.onNodeWithTag("settings-language-picker").assertIsDisplayed()
        capture("settings-2pane-tablet-landscape-$suffix.png")
    }

    private fun renderBookHinge(dark: Boolean, suffix: String) {
        val state = SettingsUiState(
            settings = AppSettingsSnapshot(
                languageTag = "en",
                biometricPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
                pushPrivateMode = false,
                preferMosh = true,
                voiceDictationEnabled = true,
                keyBarHapticsEnabled = true,
                terminalFrameRateMode = TerminalFrameRateMode.AUTO,
                notificationPreviewMode = NotificationPreviewMode.FULL,
            ),
            activeSubSheet = SettingsSubSheet.NONE,
            appVersion = "1.5.0 (300)",
            isLoaded = true,
            knownHosts = listOf(
                KnownHostEntryUi(
                    canonicalKey = "prod.example.internal:22",
                    host = "prod.example.internal",
                    port = 22,
                    keyType = "ssh-ed25519",
                    fingerprintSha256 = "SHA256:9xKm3pQ8rV2wY5zB7nC4dF1gH6jL0mN3pQ8rS2tU5vW",
                    truncatedFingerprint = "SHA256:9xKm3p…tU5vW",
                    trustedAtLabel = "2026-12-29",
                ),
            ),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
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
                    bookHingeLeftDp = 408.dp,
                    bookHingeWidthDp = 24.dp,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("settings-2pane-layout").assertIsDisplayed()
        compose.onNodeWithTag("settings-sidebar-pane").assertIsDisplayed()
        compose.onNodeWithTag("settings-book-hinge-gap").assertIsDisplayed()
        compose.onNodeWithTag("settings-detail-pane").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-security").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-security-subpage").assertIsDisplayed()
        capture("settings-book-hinge-$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) { "Expected non-empty Roborazzi output at ${output.absolutePath}" }
    }
}
