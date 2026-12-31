package net.potafree.shinphony.feature.settings

import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
class M6SettingsUiInteractionTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun notificationPreviewPickerSelectsAllThreeTiers() {
        var selected = NotificationPreviewMode.FULL
        compose.setContent {
            ShinTheme(dark = false) {
                NotificationPreviewPickerSheet(
                    selectedMode = selected,
                    onSelectMode = { selected = it },
                    onBack = {},
                )
            }
        }
        compose.onNodeWithTag("settings-push-preview-sheet").assertIsDisplayed()
        compose.onNodeWithTag("push-preview-option-full").assertHeightIsAtLeast(44.dp).assertIsDisplayed()
        compose.onNodeWithTag("push-preview-option-generic").assertHeightIsAtLeast(44.dp).performClick()
        assertEquals(NotificationPreviewMode.GENERIC, selected)
        compose.onNodeWithTag("push-preview-option-private").assertHeightIsAtLeast(44.dp).performClick()
        assertEquals(NotificationPreviewMode.PRIVATE, selected)
    }

    @Test
    fun knownHostsSheetCopiesFingerprintAndConfirmsInlineRemoval() {
        var copiedFp: String? = null
        var removedKey: String? = null
        val entry = KnownHostEntryUi(
            canonicalKey = "studio.example.test:22",
            host = "studio.example.test",
            port = 22,
            keyType = "ssh-ed25519",
            fingerprintSha256 = "SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s",
            truncatedFingerprint = "SHA256:uNiVzt…tD2s",
        )
        compose.setContent {
            ShinTheme(dark = false) {
                KnownHostsSheet(
                    entries = listOf(entry),
                    onCopyFingerprint = { copiedFp = it },
                    onRemoveHost = { removedKey = it },
                    onBack = {},
                )
            }
        }
        compose.onNodeWithTag("settings-known-hosts-sheet").assertIsDisplayed()
        compose.onNodeWithTag("known-host-copy-studio.example.test:22").assertHeightIsAtLeast(44.dp).performClick()
        assertEquals(entry.fingerprintSha256, copiedFp)

        compose.onNodeWithTag("known-host-remove-studio.example.test:22").assertHeightIsAtLeast(44.dp).performClick()
        compose.onNodeWithTag("known-host-remove-confirm-overlay").assertIsDisplayed()
        compose.onNodeWithTag("known-host-remove-confirm-button").assertHeightIsAtLeast(44.dp).performClick()
        assertEquals(entry.canonicalKey, removedKey)
    }

    @Test
    fun deviceKeyDetailSheetSupportsRenameAndInlineDeleteConfirmation() {
        var renamed: String? = null
        var deleted: String? = null
        val key = DeviceSshKeyUi(
            alias = "se-p256:studio",
            algorithm = "ecdsa-sha2-nistp256",
            openSshPublicKey = "ecdsa-sha2-nistp256 AAAA shinphony",
            fingerprintSha256 = "SHA256:AbCdEf1234567890",
            hardwareBackingLabel = "StrongBox",
            serverNames = listOf("Studio Mac"),
            canDelete = true,
        )
        compose.setContent {
            ShinTheme(dark = false) {
                DeviceKeyDetailSheet(
                    keyItem = key,
                    onCopyPublicKey = {},
                    onRename = { _, newLabel -> renamed = newLabel },
                    onDelete = { deleted = it },
                    onBack = {},
                )
            }
        }
        compose.onNodeWithTag("settings-key-detail-sheet").assertIsDisplayed()
        compose.onNodeWithTag("key-detail-rename-input").performScrollTo().performTextInput("Primary Mac")
        compose.onNodeWithTag("key-detail-rename-button").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        assertEquals("Primary Mac", renamed)

        compose.onNodeWithTag("key-detail-delete-button").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        compose.onNodeWithTag("key-detail-delete-confirm-overlay").assertIsDisplayed()
        compose.onNodeWithTag("key-detail-delete-confirm-button").assertHeightIsAtLeast(44.dp).performClick()
        assertEquals("se-p256:studio", deleted)
    }

    @Test
    fun keyImportSheetTriggersSafPickAndShowsInlineErrorForInvalidPem() {
        var pickClicks = 0
        compose.setContent {
            ShinTheme(dark = false) {
                KeyImportSheet(
                    onPickDocument = { pickClicks++ },
                    onImport = { _, _, _ -> },
                    onBack = {},
                )
            }
        }
        compose.onNodeWithTag("settings-key-import-sheet").assertIsDisplayed()
        compose.onNodeWithTag("key-import-pick-file").assertHeightIsAtLeast(44.dp).performClick()
        assertEquals(1, pickClicks)

        compose.onNodeWithTag("key-import-pem-input").performTextInput("invalid-key")
        compose.onNodeWithTag("key-import-submit").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        compose.onNodeWithTag("key-import-error").assertIsDisplayed()
    }

    @Test
    fun voiceSettingsSheetTogglesProviderShowsSavedBadgeAndClearsKey() {
        var mode = VoiceProviderMode.CLOUD_WHISPER
        var cleared = false
        compose.setContent {
            ShinTheme(dark = false) {
                VoiceSettingsSheet(
                    providerMode = mode,
                    cloudConfig = VoiceCloudConfig(
                        endpointUrl = "https://api.openai.com/v1/audio/transcriptions",
                        model = "whisper-1",
                    ),
                    hasApiKey = true,
                    onSelectProviderMode = { mode = it },
                    onSaveCloudConfig = { _, _, _ -> true },
                    onSaveApiKey = { true },
                    onClearApiKey = { cleared = true },
                    onBack = {},
                )
            }
        }
        compose.onNodeWithTag("settings-voice-sheet").assertIsDisplayed()
        compose.onNodeWithTag("voice-api-key-saved-badge").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("voice-api-key-clear").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        assertTrue(cleared)

        compose.onNodeWithTag("voice-provider-on_device").performScrollTo().assertHeightIsAtLeast(44.dp).performClick()
        assertEquals(VoiceProviderMode.ON_DEVICE, mode)
    }

    @Test
    fun diagnosticsSheetDisplaysMonospaceReportAndCopies() {
        var copied: String? = null
        val report = "shinphony-support-v1\nplatform=android\nsdk=35"
        compose.setContent {
            ShinTheme(dark = false) {
                SupportDiagnosticsSheet(
                    reportText = report,
                    onCopyReport = { copied = it },
                    onBack = {},
                )
            }
        }
        compose.onNodeWithTag("settings-diagnostics-sheet").assertIsDisplayed()
        compose.onNodeWithTag("settings-privacy-policy").assertIsDisplayed()
        compose.onNodeWithTag("settings-source-code").assertIsDisplayed()
        compose.onNodeWithText(report).assertIsDisplayed()
        compose.onNodeWithTag("diagnostics-copy-button").assertHeightIsAtLeast(44.dp).performClick()
        assertEquals(report, copied)
        compose.onNodeWithTag("diagnostics-copied-notice").assertIsDisplayed()
    }
}
