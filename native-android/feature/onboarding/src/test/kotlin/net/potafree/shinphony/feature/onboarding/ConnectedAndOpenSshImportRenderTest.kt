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
import androidx.compose.ui.unit.dp
import com.github.takahirom.roborazzi.captureRoboImage
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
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
class ConnectedAndOpenSshImportRenderTest {
    @get:Rule val compose = createComposeRule()

    @Test fun connectedLight() = connected(false, "light")
    @Test fun connectedDark() = connected(true, "dark")
    @Test fun importLight() = import(false, "light")
    @Test fun importDark() = import(true, "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xhdpi")
    fun bookLight() = import(false, "light", book = true)

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xhdpi")
    fun bookDark() = import(true, "dark", book = true)

    private fun connected(dark: Boolean, suffix: String) {
        compose.setContent {
            ShinTheme(dark = dark) {
                Box(Modifier.fillMaxSize().background(Color(ShinTheme.palette.background))) {
                    ConnectedSummarySheet(
                        server = ServerProfile("studio", "Studio Mac mini", "studio.example", username = "builder", authMethod = SshAuthMethod.DEVICE_KEY),
                        pushEnabled = false,
                        onEnablePush = {},
                        onOpenTerminal = {},
                        onDone = {},
                    )
                }
            }
        }
        compose.onNodeWithText("Open terminal").assertIsDisplayed()
        capture("connected-summary-sheet-$suffix.png")
    }

    private fun import(dark: Boolean, suffix: String, book: Boolean = false) {
        compose.setContent {
            ShinTheme(dark = dark) {
                Box(Modifier.fillMaxSize().background(Color(ShinTheme.palette.background))) {
                    OpenSshImportSheet(
                        initialText = ConnectedAndOpenSshImportSheetTest.config,
                        onImport = {},
                        onDismiss = {},
                        onPickFile = {},
                        bookHingeLeftDp = if (book) 408.dp else 0.dp,
                        bookHingeWidthDp = if (book) 24.dp else 0.dp,
                    )
                }
            }
        }
        compose.onNodeWithTag("openssh-import-action").assertIsDisplayed()
        val bounds = compose.onNodeWithTag("openssh-import-sheet").fetchSemanticsNode().boundsInRoot
        if (book) {
            assertTrue(bounds.right <= 816f || bounds.left >= 864f)
            assertTrue(bounds.width <= 1120f)
        }
        capture("openssh-import-${if (book) "book" else "sheet"}-$suffix.png")
    }

    private fun capture(filename: String) {
        val output = File(requireNotNull(System.getProperty("shinphony.wave11.review.dir")), filename)
        requireNotNull(output.parentFile).mkdirs()
        compose.onRoot().captureRoboImage(output.absolutePath)
        assertTrue(output.isFile && output.length() > 0)
    }
}
