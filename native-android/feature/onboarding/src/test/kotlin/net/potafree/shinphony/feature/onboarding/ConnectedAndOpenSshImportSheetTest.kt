package net.potafree.shinphony.feature.onboarding

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import net.potafree.shinphony.core.models.server.OpenSshConfigParser
import net.potafree.shinphony.core.models.server.OpenSshParsedHost
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp")
class ConnectedAndOpenSshImportSheetTest {
    @get:Rule val compose = createComposeRule()

    @Test fun connectedActionsAndPushState() {
        val enabled = mutableStateOf(false)
        var terminal = false
        var done = false
        compose.setContent {
            ShinTheme {
                ConnectedSummarySheet(
                    server = ServerProfile(id = "one", name = "Studio", host = "dev.example", username = "tester"),
                    pushEnabled = enabled.value,
                    onEnablePush = { enabled.value = true },
                    onOpenTerminal = { terminal = true },
                    onDone = { done = true },
                )
            }
        }
        compose.onNodeWithText("Enable notifications").performClick()
        compose.onNodeWithText("Notifications enabled").assertIsDisplayed()
        compose.onNodeWithText("Open terminal").performClick()
        compose.onNodeWithText("Done").performClick()
        compose.runOnIdle { assertTrue(terminal && done) }
    }

    @Test fun importSelectionAndLiveParsing() {
        var selected = emptyList<OpenSshParsedHost>()
        var picked = false
        compose.setContent {
            ShinTheme {
                OpenSshImportSheet(
                    initialText = config,
                    onPickFile = { picked = true },
                    onImport = { selected = it },
                    onDismiss = {},
                )
            }
        }
        compose.onNodeWithText("Choose config file").performClick()
        compose.onNodeWithTag("openssh-host-beta").performClick()
        compose.onNodeWithTag("openssh-import-action").performClick()
        compose.runOnIdle {
            assertTrue(picked)
            assertEquals(listOf("alpha"), selected.map { it.name })
        }
        compose.onNodeWithTag("openssh-select-all").performClick()
        compose.onNodeWithTag("openssh-import-action").performClick()
        compose.runOnIdle { assertEquals(listOf("alpha", "beta"), selected.map { it.name }) }
        compose.onNodeWithTag("openssh-select-all").performClick()
        compose.onNodeWithTag("openssh-import-action").assertIsNotEnabled()
        compose.onNodeWithTag("openssh-config").performTextClearance()
        compose.onNodeWithTag("openssh-import-action").assertIsNotEnabled()
        compose.onNodeWithText("No valid hosts found.").assertIsDisplayed()
    }

    @Test fun optionalQrImportEntryOpensHandoff() {
        var opened = false
        compose.setContent {
            ShinTheme {
                QrScannerScreen(
                    onQrCodeScanned = {},
                    onManualSetupClick = {},
                    onClose = {},
                    overridePermissionGranted = false,
                    onImportOpenSsh = { opened = true },
                )
            }
        }
        compose.onNodeWithTag("qr-import-openssh-button").performClick()
        compose.runOnIdle { assertTrue(opened) }
    }

    @Test fun profileDraftsPreserveJumpAndAuth() {
        val drafts = OpenSshConfigParser.parse(config).toServerProfileDrafts()
        assertEquals(2, drafts.size)
        assertEquals(SshAuthMethod.PRIVATE_KEY, drafts.first().authMethod)
        assertEquals("gateway.example", drafts.first().jumpChain.single().host)
        assertNull(drafts.first().identityKeyId)
        assertEquals(2222, drafts.last().port)
    }

    companion object {
        const val config = "Host alpha\n  HostName alpha.example\n  User tester\n  IdentityFile ~/.ssh/demo\n  ProxyJump gateway.example\nHost beta\n  User tester\n  Port 2222"
    }
}
