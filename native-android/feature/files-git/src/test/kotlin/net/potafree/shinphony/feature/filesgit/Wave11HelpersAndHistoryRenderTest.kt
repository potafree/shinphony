package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.unit.dp
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-port-mdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class Wave11HelpersAndHistoryRenderTest {
    @get:Rule val compose = createComposeRule()

    @Test fun helpersPhoneDark() = renderHelpers(true, "herdr-helpers-sheet", false, false)
    @Test fun helpersPhoneLight() = renderHelpers(false, "herdr-helpers-sheet", false, false)

    @Config(qualifiers = "en-rUS-w1180dp-h820dp-land-mdpi")
    @Test fun helpersTabletDark() = renderHelpers(true, "herdr-helpers-2pane-tablet", true, false)
    @Config(qualifiers = "en-rUS-w1180dp-h820dp-land-mdpi")
    @Test fun helpersTabletLight() = renderHelpers(false, "herdr-helpers-2pane-tablet", true, false)

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun helpersBookDark() = renderHelpers(true, "herdr-helpers-book", true, true)
    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun helpersBookLight() = renderHelpers(false, "herdr-helpers-book", true, true)

    @Test fun historyPhoneDark() = renderHistory(true)
    @Test fun historyPhoneLight() = renderHistory(false)

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun uploadBookDark() = renderUpload(true)
    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun uploadBookLight() = renderUpload(false)

    private fun renderHelpers(dark: Boolean, name: String, split: Boolean, book: Boolean) {
        compose.setContent {
            ShinTheme(dark = dark) {
                HerdrHelpersSheet(sampleHelpers, initialSelectionId = if (split) "render" else null,
                    bookHingeLeftDp = if (book) 408.dp else 0.dp,
                    bookHingeWidthDp = if (book) 24.dp else 0.dp)
            }
        }
        compose.onNodeWithTag("herdr-helper-tree").assertIsDisplayed()
        if (split) compose.onNodeWithTag("herdr-transcript-pane").assertIsDisplayed()
        capture(name, dark)
    }

    private fun renderHistory(dark: Boolean) {
        compose.setContent {
            ShinTheme(dark = dark) {
                HcHistorySheet(parseHcHistoryChunk(sampleHistoryChunk), hasMore = true)
            }
        }
        compose.onNodeWithTag("hc-history-sheet").assertIsDisplayed()
        capture("hc-history-sheet", dark)
    }

    private fun renderUpload(dark: Boolean) {
        compose.setContent {
            ShinTheme(dark = dark) {
                val palette = ShinTheme.palette
                Box(Modifier.fillMaxSize().background(Color(palette.groupedBackground))) {
                    Box(Modifier.offset(x = 408.dp).width(24.dp).fillMaxHeight().background(Color(palette.sidebar)))
                    UploadCapsuleView(sampleUpload, {}, {},
                        modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 24.dp),
                        bookHingeLeftDp = 408.dp, bookHingeWidthDp = 24.dp)
                }
            }
        }
        compose.onNodeWithTag("upload-capsule").assertIsDisplayed()
        capture("upload-capsule-book", dark)
    }

    private fun capture(name: String, dark: Boolean) {
        val dir = File(requireNotNull(System.getProperty("shinphony.m11.review.dir")))
        dir.mkdirs()
        val output = File(dir, "$name-${if (dark) "dark" else "light"}.png")
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0)
    }
}
