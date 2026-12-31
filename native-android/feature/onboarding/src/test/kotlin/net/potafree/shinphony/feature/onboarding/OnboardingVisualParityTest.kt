package net.potafree.shinphony.feature.onboarding

import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.server.SshJumpHost
import net.potafree.shinphony.core.pairing.PairingHostSummary
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
class OnboardingVisualParityTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun serverEditorUsesSheetHeaderGroupedSectionsAndShinSegmentedControl() {
        var currentState = ServerFormState(
            editingServerId = "srv-1",
            name = "Production",
            host = "prod.example.internal",
            portText = "22",
            username = "deploy",
            authMethod = SshAuthMethod.PASSWORD,
            availableJumpHosts = listOf(
                SshJumpHost(id = "jump-1", name = "Bastion", host = "bastion.example.internal", port = 22),
            ),
        )
        var deviceKeySelected = false

        compose.setContent {
            ShinTheme(dark = true) {
                ServerFormScreen(
                    state = currentState,
                    onStateChange = { transform -> currentState = transform(currentState) },
                    onSave = {},
                    onDelete = {},
                    onCancel = {},
                    onSelectDeviceKey = { deviceKeySelected = true },
                )
            }
        }

        compose.onNodeWithTag("server-form-header").assertIsDisplayed()
        compose.onNodeWithTag("server-form-save-button")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("server-form-computer-section").assertIsDisplayed()
        compose.onNodeWithTag("server-form-auth-section").assertIsDisplayed()
        compose.onNodeWithTag("server-form-auth-selector").assertIsDisplayed()

        // ShinSegmentedControl uses Role.Tab on each segment pill.
        compose.onNodeWithText("Private key")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
            .assertIsDisplayed()
        compose.onNodeWithText("Device key")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
            .performClick()

        assertEquals(SshAuthMethod.DEVICE_KEY, currentState.authMethod)
        assertTrue(deviceKeySelected)

        compose.onNodeWithTag("server-form-jump-section").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("server-form-jump-picker").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("server-form-delete-button")
            .performScrollTo()
            .assertIsDisplayed()
            .assertHeightIsAtLeast(48.dp)
    }

    @Test
    fun qrScannerUsesTopBarStepBadgeAndCopyableCommandCard() {
        var closed = false

        compose.setContent {
            ShinTheme(dark = true) {
                QrScannerScreen(
                    onQrCodeScanned = {},
                    onManualSetupClick = {},
                    onClose = { closed = true },
                    overridePermissionGranted = false,
                )
            }
        }

        compose.onNodeWithTag("qr-scanner-topbar").assertIsDisplayed()
        compose.onNodeWithTag("onboarding-step-badge").assertIsDisplayed()
        compose.onNodeWithTag("onboarding-command-card").assertIsDisplayed()
        compose.onNodeWithTag("onboarding-copy-command")
            .assertIsDisplayed()
            .assertHasClickAction()
            .assertHeightIsAtLeast(48.dp)
        compose.onNodeWithContentDescription("Close")
            .assertIsDisplayed()
            .assertHeightIsAtLeast(48.dp)
            .performClick()

        assertTrue(closed)
    }

    @Test
    fun pairingVerificationSheetUsesSheetHeaderGroupedHostSectionAndCopyableFingerprint() {
        val stage = PairingStage.VerifySas(
            code6Digits = "233861",
            hostSummary = PairingHostSummary(
                name = "Mac mini",
                address = "example-mac.local",
                port = 22,
                username = "dev",
                primaryFingerprint = "SHA256:q3Zk7mX0aT1nWc8pRvLd2eUo5HyJb9sNfGtAi4KxVQE",
                helperHashPrefix = "0123456789ab",
            ),
            deviceKeyFingerprint = "SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU",
        )

        compose.setContent {
            ShinTheme(dark = true) {
                PairingVerificationSheet(
                    stage = stage,
                    onConfirm = {},
                    onRetry = {},
                    onCancel = {},
                )
            }
        }

        compose.onNodeWithTag("sas-sheet-header").assertIsDisplayed()
        compose.onNodeWithTag("sas-host-section").assertIsDisplayed()
        compose.onNodeWithTag("sas-fingerprint-copy")
            .assertIsDisplayed()
            .assertHasClickAction()
            .assertHeightIsAtLeast(48.dp)
    }

    @Test
    fun connectionFailureAndDeleteOverlaysRenderIconBadgesAndGroupedHierarchy() {
        val diagnosis = ConnectionFailureClassifier.classify(
            rawMessage = "Connection timed out after 15 seconds",
            serverName = "Production",
        )

        compose.setContent {
            ShinTheme(dark = true) {
                ConnectionFailureOverlay(
                    diagnosis = diagnosis,
                    onRetry = {},
                    onEditServer = {},
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("connection-failure-icon").assertIsDisplayed()
        compose.onNodeWithTag("connection-failure-info-card").assertIsDisplayed()
        compose.onNodeWithTag("connection-failure-retry").assertHeightIsAtLeast(48.dp)
    }

    @Test
    fun deleteComputerOverlayRendersTrashIconBadgeAndStacked48dpButtons() {
        compose.setContent {
            ShinTheme(dark = true) {
                DeleteComputerOverlay(
                    serverName = "Production",
                    onConfirmDelete = {},
                    onCancel = {},
                )
            }
        }

        compose.onNodeWithTag("delete-computer-icon").assertIsDisplayed()
        compose.onNodeWithTag("delete-computer-confirm").assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("delete-computer-cancel").assertHeightIsAtLeast(48.dp)
    }
}
