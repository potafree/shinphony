package net.potafree.shinphony.feature.home

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import com.github.takahirom.roborazzi.captureRoboImage
import net.potafree.shinphony.core.models.NewSessionDraft
import net.potafree.shinphony.core.models.NewSessionPreset
import net.potafree.shinphony.core.models.server.ServerProfile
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
class NewSessionSheetRenderTest {
    @get:Rule val compose = createComposeRule()

    @Test fun phoneLight() = render(false, "new-session-sheet-light.png")
    @Test fun phoneDark() = render(true, "new-session-sheet-dark.png")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun tabletLight() = render(false, "new-session-tablet-light.png", tablet = true)

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun tabletDark() = render(true, "new-session-tablet-dark.png", tablet = true)

    private fun render(dark: Boolean, filename: String, tablet: Boolean = false) {
        compose.setContent {
            ShinTheme(dark = dark) {
                Box(Modifier.fillMaxSize().background(Color(ShinTheme.palette.background))) {
                    NewSessionSheet(
                        servers = listOf(
                            ServerProfile("studio", "Studio", "studio.example", username = "developer"),
                            ServerProfile("build", "Build server", "build.example", username = "builder"),
                        ),
                        initialDraft = NewSessionDraft("studio", "/srv/fieldnotes", NewSessionPreset.CLAUDE, title = "Review changes"),
                        recentDirectories = listOf("/srv/fieldnotes", "/srv/gateway"),
                        onStart = {},
                        onDismiss = {},
                    )
                }
            }
        }
        compose.onNodeWithTag("new-session-start").assertIsDisplayed()
        val bounds = compose.onNodeWithTag("new-session-sheet").fetchSemanticsNode().boundsInRoot
        if (tablet) {
            assertTrue(bounds.width <= 1120f)
            assertTrue(kotlin.math.abs(bounds.center.x - 1180f) <= 2f)
        }
        val output = File(requireNotNull(System.getProperty("shinphony.wave11.review.dir")), filename)
        requireNotNull(output.parentFile).mkdirs()
        compose.onRoot().captureRoboImage(output.absolutePath)
        assertTrue(output.isFile && output.length() > 0)
    }
}
