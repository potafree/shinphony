package net.potafree.shinphony.feature.terminal

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.width
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.core.models.AttachmentQualityPreset
import net.potafree.shinphony.core.models.ImageAnnotationStroke
import net.potafree.shinphony.core.models.ImageCropRect
import net.potafree.shinphony.core.models.VoicePreviewState
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.ui.CustomActionEditorSheet
import net.potafree.shinphony.feature.terminal.ui.ImageAnnotatorAndQualitySheet
import net.potafree.shinphony.feature.terminal.ui.NeedsYouAlert
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceOverlay
import net.potafree.shinphony.feature.terminal.ui.VoicePreviewSheet
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class Wave11TerminalProductivityRoborazziTest {

    @get:Rule
    val compose = createComposeRule()

    // 1. VoicePreviewSheet (393x852dp)
    @Test
    fun renderVoicePreviewSheetDark() = renderVoicePreview(dark = true, suffix = "dark")

    @Test
    fun renderVoicePreviewSheetLight() = renderVoicePreview(dark = false, suffix = "light")

    // 2. CustomActionEditorSheet (393x852dp)
    @Test
    fun renderCustomActionEditorDark() = renderCustomActionEditor(dark = true, suffix = "dark")

    @Test
    fun renderCustomActionEditorLight() = renderCustomActionEditor(dark = false, suffix = "light")

    // 3. ImageAnnotatorAndQualitySheet phone (393x852dp)
    @Test
    fun renderImageAnnotatorQualityDark() = renderImageAnnotatorPhone(dark = true, suffix = "dark")

    @Test
    fun renderImageAnnotatorQualityLight() = renderImageAnnotatorPhone(dark = false, suffix = "light")

    // 4. ImageAnnotatorAndQualitySheet tablet (1180x820dp centered <=560dp)
    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun renderImageAnnotatorTabletDark() = renderImageAnnotatorTablet(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-notnight-xhdpi")
    fun renderImageAnnotatorTabletLight() = renderImageAnnotatorTablet(dark = false, suffix = "light")

    // 5. NeedsYouCapsule Book hinge (840x700dp, vertical hinge x=408..432dp, 0 overlap)
    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun renderNeedsYouCapsuleBookDark() = renderNeedsYouCapsuleBook(dark = true, suffix = "dark")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun renderNeedsYouCapsuleBookLight() = renderNeedsYouCapsuleBook(dark = false, suffix = "light")

    private fun renderVoicePreview(dark: Boolean, suffix: String) {
        compose.setContent {
            ShinTheme(dark = dark) {
                Box(Modifier.fillMaxSize()) {
                    Wave11SampleTerminalBackdrop(darkChrome = dark)
                    VoicePreviewSheet(
                        state = VoicePreviewState(
                            rawTranscript = "run the gradle test suite for feature terminal and check power lint",
                            rewrittenTranscript = "./native-android/gradlew :feature:terminal:testDebugUnitTest && bash native-android/tool/check.sh",
                            useRewritten = true,
                            isRewriting = false,
                        ),
                        targetLabel = "Production · fieldnotes",
                        onToggleRewritten = {},
                        onSend = {},
                        onRerecord = {},
                        onDismiss = {},
                    )
                }
            }
        }

        compose.onNodeWithTag("voice-preview-sheet").assertIsDisplayed()
        compose.onNodeWithTag("voice-preview-mode-toggle").assertIsDisplayed()
        capture("voice-preview-sheet-$suffix.png")
    }

    private fun renderCustomActionEditor(dark: Boolean, suffix: String) {
        compose.setContent {
            ShinTheme(dark = dark) {
                Box(Modifier.fillMaxSize()) {
                    Wave11SampleTerminalBackdrop(darkChrome = dark)
                    CustomActionEditorSheet(
                        existing = TerminalCustomAction(
                            id = "custom-git-st",
                            label = "Git St",
                            text = "git status -sb",
                            appendEnter = true,
                        ),
                        onSave = {},
                        onDelete = {},
                        onDismiss = {},
                    )
                }
            }
        }

        compose.onNodeWithTag("custom-action-editor-sheet").assertIsDisplayed()
        compose.onNodeWithTag("custom-action-preview-chip").assertIsDisplayed()
        capture("custom-action-editor-$suffix.png")
    }

    private fun sampleAnnotationBitmap(): android.graphics.Bitmap {
        val bitmap = android.graphics.Bitmap.createBitmap(800, 500, android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bitmap)
        canvas.drawColor(0xFF181C1A.toInt())
        val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFF98A9A0.toInt()
            textSize = 29f
            typeface = android.graphics.Typeface.MONOSPACE
        }
        listOf("Session ready", "$ git status", "On branch main", "working tree clean", "$ _").forEachIndexed { index, line ->
            canvas.drawText(line, 40f, 70f + index * 70f, paint)
        }
        return bitmap
    }

    private fun renderImageAnnotatorPhone(dark: Boolean, suffix: String) {
        val strokes = listOf(
            ImageAnnotationStroke(ImageAnnotationStroke.Kind.BOX, 0.08f, 0.24f, 0.64f, 0.50f),
            ImageAnnotationStroke(ImageAnnotationStroke.Kind.ARROW, 0.80f, 0.72f, 0.65f, 0.51f),
        )
        val crop = ImageCropRect(left = 0.04f, top = 0.06f, right = 0.96f, bottom = 0.94f)

        val sample = sampleAnnotationBitmap()
        compose.setContent {
            ShinTheme(dark = dark) {
                Box(Modifier.fillMaxSize()) {
                    Wave11SampleTerminalBackdrop(darkChrome = dark)
                    ImageAnnotatorAndQualitySheet(
                        bitmap = sample,
                        initialStrokes = strokes,
                        initialCrop = crop,
                        initialQuality = AttachmentQualityPreset.BALANCED,
                        onSend = { _, _, _ -> },
                        onDismiss = {},
                    )
                }
            }
        }

        compose.onNodeWithTag("image-annotator-sheet").assertIsDisplayed()
        compose.onNodeWithTag("image-annotator-canvas").assertIsDisplayed()
        capture("image-annotator-quality-$suffix.png")
    }

    private fun renderImageAnnotatorTablet(dark: Boolean, suffix: String) {
        val strokes = listOf(
            ImageAnnotationStroke(ImageAnnotationStroke.Kind.BOX, 0.10f, 0.24f, 0.62f, 0.52f),
            ImageAnnotationStroke(ImageAnnotationStroke.Kind.ARROW, 0.78f, 0.70f, 0.63f, 0.52f),
        )

        val sample = sampleAnnotationBitmap()
        compose.setContent {
            ShinTheme(dark = dark) {
                Box(Modifier.fillMaxSize()) {
                    Wave11SampleTerminalBackdrop(darkChrome = dark)
                    ImageAnnotatorAndQualitySheet(
                        bitmap = sample,
                        initialStrokes = strokes,
                        initialQuality = AttachmentQualityPreset.BALANCED,
                        onSend = { _, _, _ -> },
                        onDismiss = {},
                    )
                }
            }
        }

        val bounds = compose.onNodeWithTag("image-annotator-sheet").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue("Tablet ImageAnnotator width (${bounds.width}) must be <= 560dp", bounds.width <= 560.dp + 1.dp)
        assertTrue("Tablet ImageAnnotator must be centered (left=${bounds.left})", bounds.left >= 280.dp)
        capture("image-annotator-tablet-$suffix.png")
    }

    private fun renderNeedsYouCapsuleBook(dark: Boolean, suffix: String) {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "tidy error messages",
            initialDarkChrome = dark,
            initialAppearance = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC),
        )
        controller.setSessionSubtitle("Production · fieldnotes")
        controller.showNeedsYouAlert(
            NeedsYouAlert(
                sessionId = "sess-build-2",
                title = "build-runner",
                summary = "Approve schema migration?",
            ),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
                val palette = ShinTheme.palette
                Box(Modifier.fillMaxSize()) {
                    TerminalWorkspaceOverlay(
                        controller = controller,
                        darkChrome = dark,
                        bookHingeLeftDp = 408.dp,
                        bookHingeWidthDp = 24.dp,
                        onNavigateHome = {},
                        onOpenFiles = {},
                        onOpenGit = {},
                        onOpenHostMonitor = {},
                        onOpenRemoteScreen = {},
                    ) {
                        Wave11SampleTerminalBackdrop(darkChrome = dark)
                    }

                    // Visual guide for the physical vertical Book hinge at x=408..432dp.
                    Box(
                        modifier = Modifier
                            .offset(x = 408.dp)
                            .width(24.dp)
                            .fillMaxHeight()
                            .background(Color(palette.sidebar).copy(alpha = 0.72f))
                            .testTag("wave11-book-hinge-band"),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            modifier = Modifier
                                .width(3.dp)
                                .height(48.dp)
                                .background(
                                    color = Color(palette.tertiary).copy(alpha = 0.45f),
                                    shape = RoundedCornerShape(2.dp),
                                ),
                        )
                    }
                }
            }
        }

        val capsuleBounds = compose.onNodeWithTag("terminal-needs-you-capsule").assertIsDisplayed().getUnclippedBoundsInRoot()
        val clearsHinge = capsuleBounds.right <= 408.dp + 1.dp || capsuleBounds.left >= 432.dp - 1.dp
        assertTrue(
            "NeedsYou capsule [${capsuleBounds.left}, ${capsuleBounds.right}] must not intersect Book hinge [408dp, 432dp]",
            clearsHinge,
        )
        capture("needs-you-capsule-book-$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.m11.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        assertTrue("Expected non-empty Roborazzi PNG at ${output.absolutePath}", output.isFile && output.length() > 0)
    }
}

@Composable
private fun Wave11SampleTerminalBackdrop(darkChrome: Boolean) {
    val term = TerminalAppearance(palette = TerminalPaletteChoice.AUTOMATIC).resolvePalette(darkChrome)
    val bg = Color(term.background)
    val fg = Color(term.foreground)
    val cursor = Color(term.cursor)
    val mono = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 19.sp)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(bg)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text("dev@production:~/fieldnotes$ git status -sb", color = Color(term.ansi[2]), style = mono)
        Text("## feat/android-m11-terminal", color = fg, style = mono)
        Text(" A feature/terminal/.../VoicePreviewSheet.kt", color = fg, style = mono)
        Text(" A feature/terminal/.../CustomActionEditorSheet.kt", color = fg, style = mono)
        Text(" A feature/terminal/.../ImageAnnotatorAndQualitySheet.kt", color = fg, style = mono)
        Text("", color = fg, style = mono)
        Text("dev@production:~/fieldnotes$ ./gradlew :feature:terminal:testDebugUnitTest", color = Color(term.ansi[2]), style = mono)
        Text("BUILD SUCCESSFUL in 6s", color = Color(term.ansi[6]), style = mono)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("dev@production:~/fieldnotes$ ", color = Color(term.ansi[2]), style = mono)
            Box(Modifier.size(width = 8.dp, height = 16.dp).background(cursor))
        }
    }
}
