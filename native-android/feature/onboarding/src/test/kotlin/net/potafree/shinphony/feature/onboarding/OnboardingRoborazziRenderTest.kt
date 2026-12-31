package net.potafree.shinphony.feature.onboarding

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import com.github.takahirom.roborazzi.captureRoboImage
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.server.SshJumpHost
import net.potafree.shinphony.core.pairing.PairingHostSummary
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class OnboardingRoborazziRenderTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun manualFormLight() = renderManualForm(dark = false, suffix = "light")

    @Test
    fun manualFormDark() = renderManualForm(dark = true, suffix = "dark")

    @Test
    fun onboardingPairingInstallLight() = renderPairingInstall(dark = false, suffix = "light")

    @Test
    fun onboardingPairingInstallDark() = renderPairingInstall(dark = true, suffix = "dark")

    @Test
    fun sasVerifyLight() = renderSasVerify(dark = false, suffix = "light")

    @Test
    fun sasVerifyDark() = renderSasVerify(dark = true, suffix = "dark")

    @Test
    fun serverConnectionFailureLight() = renderConnectionFailure(dark = false, suffix = "light")

    @Test
    fun serverConnectionFailureDark() = renderConnectionFailure(dark = true, suffix = "dark")

    @Test
    fun serverDeleteLight() = renderServerDelete(dark = false, suffix = "light")

    @Test
    fun serverDeleteDark() = renderServerDelete(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun serverEditorTabletLight() = renderManualForm(false, "light", tablet = true)

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun serverEditorTabletDark() = renderManualForm(true, "dark", tablet = true)

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun onboardingFailureTabletLight() = renderConnectionFailure(false, "light", tablet = true)

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun onboardingFailureTabletDark() = renderConnectionFailure(true, "dark", tablet = true)

    private fun renderManualForm(dark: Boolean, suffix: String, tablet: Boolean = false) {
        val jump = SshJumpHost(id = "jump-1", name = "Bastion Edge", host = "bastion.example", port = 2222)
        val profile = ServerProfile(
            id = "srv-1",
            name = "Studio Mac mini",
            host = "studio.example",
            port = 22,
            username = "builder",
            authMethod = SshAuthMethod.PRIVATE_KEY,
            jumpChain = listOf(jump),
        )
        val formState = ServerFormState.fromServerProfile(
            profile = profile,
            availableJumpHosts = listOf(jump),
        ).copy(
            host = "studio-east.example",
            portText = "2222",
            privateKeyPem = "-----BEGIN OPENSSH PRIVATE KEY-----\n...",
        )

        compose.setContent {
            ShinTheme(dark = dark) {
                ServerFormScreen(
                    state = formState,
                    onStateChange = {},
                    onSave = {},
                    onDelete = {},
                    onCancel = {},
                )
            }
        }
        compose.onNodeWithTag("onboarding-manual-form").assertIsDisplayed()
        compose.onNodeWithText("Edit computer").assertIsDisplayed()
        compose.onNodeWithTag("server-form-endpoint-notice").assertIsDisplayed()

        if (tablet) {
            val bounds = compose.onNodeWithTag("server-form-computer-section").fetchSemanticsNode().boundsInRoot
            assertTrue(bounds.width <= 1280f)
            assertTrue(kotlin.math.abs(bounds.center.x - 1180f) <= 2f)
        }
        capture(if (tablet) "server-editor-tablet-landscape-$suffix.png" else "server-editor-$suffix.png")
    }

    private fun renderPairingInstall(dark: Boolean, suffix: String) {
        compose.setContent {
            ShinTheme(dark = dark) {
                QrScannerScreen(
                    onQrCodeScanned = {},
                    onManualSetupClick = {},
                    onClose = {},
                    overridePermissionGranted = false,
                )
            }
        }
        compose.onNodeWithTag("onboarding-qr-scanner").assertIsDisplayed()
        capture("onboarding-pairing-$suffix.png")
    }

    private fun renderSasVerify(dark: Boolean, suffix: String) {
        val stage = PairingStage.VerifySas(
            code6Digits = "482913",
            hostSummary = PairingHostSummary(
                name = "Studio Mac mini",
                address = "studio.example",
                port = 2222,
                username = "builder",
                primaryFingerprint = "SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s",
                helperHashPrefix = "0123456789ab",
            ),
            deviceKeyFingerprint = "SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU",
        )

        compose.setContent {
            ShinTheme(dark = dark) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color(ShinTheme.palette.background)),
                ) {
                    PairingVerificationSheet(
                        stage = stage,
                        onConfirm = {},
                        onRetry = {},
                        onCancel = {},
                    )
                }
            }
        }
        compose.onNodeWithTag("pairing-sas-sheet").assertIsDisplayed()
        compose.onNodeWithText("482 913").assertIsDisplayed()
        compose.onNodeWithText("Studio Mac mini").assertIsDisplayed()

        capture("onboarding-sas-verify-$suffix.png")
    }

    private fun renderConnectionFailure(dark: Boolean, suffix: String, tablet: Boolean = false) {
        val diagnosis = ConnectionFailureClassifier.classify(
            rawMessage = "Host key fingerprint mismatch detected",
            serverName = "Studio Mac mini",
        )
        compose.setContent {
            ShinTheme(dark = dark) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color(ShinTheme.palette.background)),
                ) {
                    ConnectionFailureOverlay(
                        diagnosis = diagnosis,
                        onRetry = {},
                        onEditServer = {},
                        onDismiss = {},
                    )
                }
            }
        }
        compose.onNodeWithTag("connection-failure-overlay").assertIsDisplayed()
        capture(if (tablet) "onboarding-failure-tablet-$suffix.png" else "server-connection-failure-$suffix.png")
    }

    private fun renderServerDelete(dark: Boolean, suffix: String) {
        compose.setContent {
            ShinTheme(dark = dark) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color(ShinTheme.palette.background)),
                ) {
                    DeleteComputerOverlay(
                        serverName = "Studio Mac mini",
                        onConfirmDelete = {},
                        onCancel = {},
                    )
                }
            }
        }
        compose.onNodeWithTag("delete-computer-overlay").assertIsDisplayed()
        capture("server-delete-$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) {
            "Expected non-empty Roborazzi output at ${output.absolutePath}"
        }
    }
}
