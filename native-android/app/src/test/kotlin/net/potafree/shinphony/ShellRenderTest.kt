package net.potafree.shinphony

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsOff
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ShellRenderTest {
    @get:Rule val compose = createComposeRule()

    @Test fun lightShell() = render(false, "light")
    @Test fun darkShell() = render(true, "dark")

    private fun render(dark: Boolean, name: String) {
        compose.setContent { ShinShell(initialDark = dark) }
        compose.onNodeWithText("Shinphony").assertIsDisplayed()
        compose.onNodeWithText("Dark appearance").assertIsDisplayed()
        compose.onNodeWithText("System appearance").assertIsDisplayed()
        val output = File(System.getProperty("shinphony.review.dir"), "shell-$name.png")
        requireNotNull(output.parentFile).mkdirs()
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0)
        val switch = compose.onNodeWithText("Dark appearance")
        if (dark) switch.assertIsOn() else switch.assertIsOff()
        switch.performClick()
        if (dark) switch.assertIsOff() else switch.assertIsOn()
        compose.onNodeWithText("System appearance").performClick()
        switch.assertIsOff()
    }
}
