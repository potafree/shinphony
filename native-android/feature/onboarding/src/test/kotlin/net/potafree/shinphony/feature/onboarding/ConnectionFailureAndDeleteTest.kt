package net.potafree.shinphony.feature.onboarding

import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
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
class ConnectionFailureAndDeleteTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun classifierMapsErrorMessagesToExpectedFailureCauses() {
        assertEquals(
            ConnectionFailureCause.AUTH_FAILED,
            ConnectionFailureClassifier.classify("Permission denied (publickey).").cause,
        )
        assertEquals(
            ConnectionFailureCause.HOST_KEY_MISMATCH,
            ConnectionFailureClassifier.classify("Host key fingerprint mismatch detected").cause,
        )
        assertEquals(
            ConnectionFailureCause.TIMEOUT,
            ConnectionFailureClassifier.classify("Connection timed out after 15s").cause,
        )
        assertEquals(
            ConnectionFailureCause.HOST_UNREACHABLE,
            ConnectionFailureClassifier.classify("Network is unreachable: no route to host").cause,
        )
        assertEquals(
            ConnectionFailureCause.UNKNOWN,
            ConnectionFailureClassifier.classify("Unexpected protocol termination").cause,
        )

        // Ensure raw sensitive details never leak into diagnosis toString/detailCode
        val secretMsg = "Auth failed for user=admin password=supersecretpw"
        val diag = ConnectionFailureClassifier.classify(secretMsg, serverName = "Studio Mac")
        assertFalse(diag.detailCode.contains("supersecretpw"))
        assertFalse(diag.toString().contains("supersecretpw"))
    }

    @Test
    fun connectionFailureOverlayTriggersRetryEditAndClose() {
        var retried = false
        var edited = false
        var closed = false
        val diagnosis = ConnectionFailureClassifier.classify(
            rawMessage = "Host key verification failed",
            serverName = "Studio Mac",
        )

        compose.setContent {
            ShinTheme(dark = false) {
                ConnectionFailureOverlay(
                    diagnosis = diagnosis,
                    onRetry = { retried = true },
                    onEditServer = { edited = true },
                    onDismiss = { closed = true },
                )
            }
        }

        compose.onNodeWithTag("connection-failure-overlay").assertIsDisplayed()
        compose.onNodeWithTag("connection-failure-retry").assertHeightIsAtLeast(44.dp).performClick()
        assertTrue(retried)
        compose.onNodeWithTag("connection-failure-edit").assertHeightIsAtLeast(44.dp).performClick()
        assertTrue(edited)
        compose.onNodeWithTag("connection-failure-dismiss").assertHeightIsAtLeast(44.dp).performClick()
        assertTrue(closed)
    }

    @Test
    fun deleteComputerOverlayDisplaysServerNameAndHandlesConfirmCancel() {
        var confirmed = false
        var cancelled = false

        compose.setContent {
            ShinTheme(dark = false) {
                DeleteComputerOverlay(
                    serverName = "Studio Mac mini",
                    onConfirmDelete = { confirmed = true },
                    onCancel = { cancelled = true },
                )
            }
        }

        compose.onNodeWithTag("delete-computer-overlay").assertIsDisplayed()
        compose.onNodeWithText("Delete computer?").assertIsDisplayed()
        compose.onNodeWithTag("delete-computer-confirm").assertHeightIsAtLeast(44.dp).performClick()
        assertTrue(confirmed)
        compose.onNodeWithTag("delete-computer-cancel").assertHeightIsAtLeast(44.dp).performClick()
        assertTrue(cancelled)
    }
}
