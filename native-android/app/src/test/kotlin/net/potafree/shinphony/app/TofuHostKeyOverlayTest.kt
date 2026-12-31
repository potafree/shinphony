package net.potafree.shinphony.app

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import net.potafree.shinphony.core.connect.SshHostKey
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
class TofuHostKeyOverlayTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun unknownHostOverlayDisplaysFingerprintAndDispatchesTrustAndReject() {
        var trusts = 0
        var rejects = 0
        val hostKey = SshHostKey(
            host = "203.0.113.99",
            port = 2222,
            keyType = "ssh-ed25519",
            fingerprintSha256 = "SHA256:unknown-test-fp",
            rawKeyBytes = byteArrayOf(1, 2, 3),
        )
        compose.setContent {
            ShinTheme(dark = false) {
                TofuHostKeyOverlay(
                    prompt = PendingTofuPrompt.UnknownHost(hostKey),
                    onTrust = { trusts++ },
                    onReject = { rejects++ },
                )
            }
        }

        compose.onNodeWithTag("tofu-unknown-title").assertIsDisplayed()
        compose.onNodeWithText("Trust host").performClick()
        compose.onNodeWithText("Disconnect").performClick()
        assertEquals(1, trusts)
        assertEquals(1, rejects)
    }

    @Test
    fun mismatchOverlayDisplaysWarningAndHasNoTrustAction() {
        var rejects = 0
        val hostKey = SshHostKey(
            host = "203.0.113.99",
            port = 22,
            keyType = "ssh-ed25519",
            fingerprintSha256 = "SHA256:new-unexpected-fp",
            rawKeyBytes = byteArrayOf(4, 5, 6),
        )
        val expected = KnownHostEntry(
            host = "203.0.113.99",
            port = 22,
            keyType = "ssh-ed25519",
            fingerprintSha256 = "SHA256:trusted-old-fp",
            trustedAtIso = "2026-12-28T00:00:00Z",
        )
        compose.setContent {
            ShinTheme(dark = true) {
                TofuHostKeyOverlay(
                    prompt = PendingTofuPrompt.HostKeyMismatch(hostKey, expected),
                    onTrust = {},
                    onReject = { rejects++ },
                )
            }
        }

        compose.onNodeWithTag("tofu-mismatch-title").assertIsDisplayed()
        compose.onNodeWithTag("tofu-trust-button").assertDoesNotExist()
        compose.onNodeWithTag("tofu-mismatch-dismiss").performClick()
        assertEquals(1, rejects)
    }
}
