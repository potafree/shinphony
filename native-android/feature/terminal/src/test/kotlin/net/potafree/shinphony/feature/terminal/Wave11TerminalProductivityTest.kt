package net.potafree.shinphony.feature.terminal

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color as AndroidColor
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.width
import net.potafree.shinphony.core.models.AttachmentQualityPreset
import net.potafree.shinphony.core.models.ImageAnnotationStroke
import net.potafree.shinphony.core.models.ImageCropRect
import net.potafree.shinphony.core.models.VoicePreviewState
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.ui.CustomActionEditorSheet
import net.potafree.shinphony.feature.terminal.ui.ImageAnnotationRenderer
import net.potafree.shinphony.feature.terminal.ui.ImageAnnotatorAndQualitySheet
import net.potafree.shinphony.feature.terminal.ui.KeyBarReorderSheet
import net.potafree.shinphony.feature.terminal.ui.NeedsYouAlert
import net.potafree.shinphony.feature.terminal.ui.NeedsYouCapsuleOverlay
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceOverlay
import net.potafree.shinphony.feature.terminal.ui.VoicePreviewSheet
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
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
class Wave11TerminalProductivityTest {

    @get:Rule
    val compose = createComposeRule()

    // --- 1. VoicePreviewSheet ---

    @Test
    fun voicePreviewSheetTogglesRawRewrittenEditsAndSends() {
        var state by mutableStateOf(
            VoicePreviewState(
                rawTranscript = "git status please",
                rewrittenTranscript = "git status --short",
                useRewritten = false,
                isRewriting = false,
            ),
        )
        var sentText: String? = null
        var rerecordCount = 0
        var dismissCount = 0

        compose.setContent {
            ShinTheme(dark = true) {
                VoicePreviewSheet(
                    state = state,
                    onToggleRewritten = { use -> state = state.copy(useRewritten = use) },
                    onSend = { sentText = it },
                    onRerecord = { rerecordCount++ },
                    onDismiss = { dismissCount++ },
                )
            }
        }

        compose.onNodeWithTag("voice-preview-sheet").assertIsDisplayed()
        compose.onNodeWithTag("voice-preview-mode-toggle").assertIsDisplayed()
        compose.onNodeWithTag("voice-preview-editor").assertTextContains("git status please")

        // Switch to rewritten text.
        compose.onNodeWithText("Rewritten text").performClick()
        compose.waitForIdle()
        assertTrue(state.useRewritten)
        compose.onNodeWithTag("voice-preview-editor").assertTextContains("git status --short")

        // Edit the active transcript and send.
        compose.onNodeWithTag("voice-preview-editor").performTextClearance()
        compose.onNodeWithTag("voice-preview-editor").performTextInput("git status -sb")
        compose.onNodeWithTag("voice-preview-send").assertIsEnabled().performClick()
        assertEquals("git status -sb", sentText)

        // Secondary Re-record and Cancel callbacks fire cleanly.
        compose.onNodeWithTag("voice-preview-rerecord").performClick()
        assertEquals(1, rerecordCount)
        compose.onNodeWithText("Cancel").performClick()
        assertEquals(1, dismissCount)
    }

    @Test
    fun voicePreviewSheetShowsRewritingBannerAndDisablesSendWhileBusy() {
        compose.setContent {
            ShinTheme(dark = false) {
                VoicePreviewSheet(
                    state = VoicePreviewState(
                        rawTranscript = "deploy staging now",
                        rewrittenTranscript = null,
                        useRewritten = false,
                        isRewriting = true,
                    ),
                    onToggleRewritten = {},
                    onSend = {},
                    onRerecord = {},
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("voice-preview-mode-toggle").assertIsDisplayed()
        compose.onNodeWithTag("voice-preview-rewriting-banner").assertIsDisplayed()
        compose.onNodeWithTag("voice-preview-send").assertIsNotEnabled()
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun voicePreviewSheetClearsBookHingeAndCapsAt560dp() {
        compose.setContent {
            ShinTheme(dark = true) {
                VoicePreviewSheet(
                    state = VoicePreviewState(
                        rawTranscript = "run cargo test",
                        rewrittenTranscript = "cargo test --workspace",
                        useRewritten = true,
                    ),
                    onToggleRewritten = {},
                    onSend = {},
                    onRerecord = {},
                    onDismiss = {},
                    bookHingeLeftDp = 408.dp,
                    bookHingeWidthDp = 24.dp,
                )
            }
        }

        val bounds = compose.onNodeWithTag("voice-preview-sheet").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue("Expected modal width <= 560dp, got ${bounds.width}", bounds.width <= 560.dp + 1.dp)
        val clearsHinge = bounds.right <= 408.dp + 1.dp || bounds.left >= 432.dp - 1.dp
        assertTrue("VoicePreviewSheet [${bounds.left}, ${bounds.right}] overlapped hinge [408, 432]", clearsHinge)
    }

    // --- 2. CustomActionEditorSheet & KeyBarReorderSheet Integration ---

    @Test
    fun customActionEditorCreatesEditsPreviewAndDeletesAction() {
        var saved: TerminalCustomAction? = null
        var deletedId: String? = null
        var existing by mutableStateOf<TerminalCustomAction?>(null)

        compose.setContent {
            ShinTheme(dark = true) {
                CustomActionEditorSheet(
                    existing = existing,
                    onSave = { saved = it },
                    onDelete = { deletedId = it },
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("custom-action-editor-sheet").assertIsDisplayed()
        compose.onNodeWithTag("custom-action-save").assertIsNotEnabled()
        compose.onNodeWithTag("custom-action-delete").assertDoesNotExist()

        compose.onNodeWithTag("custom-action-label-input").performTextInput("Git St")
        compose.onNodeWithTag("custom-action-sequence-input").performTextInput("git status")
        compose.onNodeWithTag("custom-action-return-switch").performClick()

        // Live preview chip reflects label.
        compose.onNodeWithTag("custom-action-preview-chip").assertIsDisplayed()
        compose.onNodeWithTag("custom-action-save").assertIsEnabled().performClick()

        val created = saved
        assertNotNull(created)
        assertEquals("Git St", created!!.label)
        assertEquals("git status", created.text)
        assertTrue(created.appendEnter)
        assertEquals("git status\r", created.inputText)

        // Switch to editing existing action: Delete button appears and fires with id.
        existing = created
        compose.waitForIdle()
        compose.onNodeWithTag("custom-action-delete").assertIsDisplayed().performClick()
        assertEquals(created.id, deletedId)
    }

    @Test
    fun keyBarReorderSheetOpensInlineCustomActionEditorForAddAndEdit() {
        val existingAction = TerminalCustomAction(
            id = "custom-1",
            label = "Build",
            text = "./gradlew test",
            appendEnter = true,
        )
        var customs by mutableStateOf(listOf(existingAction))
        val savedActions = mutableListOf<TerminalCustomAction>()
        val deletedIds = mutableListOf<String>()

        compose.setContent {
            ShinTheme(dark = false) {
                KeyBarReorderSheet(
                    config = KeyBarConfig(customActions = customs),
                    onMoveAction = { _, _ -> },
                    onResetDefault = {},
                    onDismiss = {},
                    customActions = customs,
                    onSaveCustomAction = { action ->
                        savedActions.add(action)
                        customs = customs.filterNot { it.id == action.id } + action
                    },
                    onDeleteCustomAction = { id ->
                        deletedIds.add(id)
                        customs = customs.filterNot { it.id == id }
                    },
                )
            }
        }

        // Open inline editor for "+ Add action".
        compose.onNodeWithTag("keybar-add-custom-action").assertIsDisplayed().performClick()
        compose.onNodeWithTag("custom-action-editor-sheet").assertIsDisplayed()
        compose.onNodeWithTag("custom-action-label-input").performTextInput("Logs")
        compose.onNodeWithTag("custom-action-sequence-input").performTextInput("tail -f app.log")
        compose.onNodeWithTag("custom-action-save").performClick()

        assertEquals(1, savedActions.size)
        assertEquals("Logs", savedActions.first().label)
        compose.onNodeWithTag("custom-action-editor-sheet").assertDoesNotExist()
        compose.onNodeWithTag("keybar-custom-action-custom-1").assertIsDisplayed()

        // Tap existing custom action row to edit & delete inline.
        compose.onNodeWithTag("keybar-custom-action-custom-1").performClick()
        compose.onNodeWithTag("custom-action-editor-sheet").assertIsDisplayed()
        compose.onNodeWithTag("custom-action-delete").performClick()
        assertEquals(listOf("custom-1"), deletedIds)
        compose.onNodeWithTag("keybar-custom-action-custom-1").assertDoesNotExist()
    }

    // --- 3. ImageAnnotationRenderer & ImageAnnotatorAndQualitySheet ---

    @Test
    fun imageAnnotationRendererCropsDrawsRedBoxAndArrowAndDownscalesByQuality() {
        // 1. Crop + red BOX + red ARROW verification on a clean white bitmap.
        val source = Bitmap.createBitmap(200, 100, Bitmap.Config.ARGB_8888)
        source.eraseColor(AndroidColor.WHITE)

        val strokes = listOf(
            ImageAnnotationStroke(
                kind = ImageAnnotationStroke.Kind.BOX,
                startX = 0.30f,
                startY = 0.30f,
                endX = 0.70f,
                endY = 0.70f,
            ),
            ImageAnnotationStroke(
                kind = ImageAnnotationStroke.Kind.ARROW,
                startX = 0.35f,
                startY = 0.50f,
                endX = 0.65f,
                endY = 0.50f,
            ),
        )
        val crop = ImageCropRect(left = 0.25f, top = 0.20f, right = 0.75f, bottom = 0.80f)

        val pngBytes = ImageAnnotationRenderer.renderAndCompress(
            source = source,
            strokes = strokes,
            crop = crop,
            quality = AttachmentQualityPreset.ORIGINAL,
        )
        assertTrue("Expected non-empty PNG output", pngBytes.isNotEmpty())
        val decoded = BitmapFactory.decodeByteArray(pngBytes, 0, pngBytes.size)
        assertNotNull("Expected valid decoded bitmap", decoded)
        assertEquals(100, decoded.width)
        assertEquals(60, decoded.height)

        // Check that red #EF4444 pixels were drawn on the box top border and arrow shaft.
        var redPixelCount = 0
        for (y in 0 until decoded.height) {
            for (x in 0 until decoded.width) {
                val pixel = decoded.getPixel(x, y)
                val r = AndroidColor.red(pixel)
                val g = AndroidColor.green(pixel)
                val b = AndroidColor.blue(pixel)
                if (r >= 220 && g <= 90 && b <= 90) {
                    redPixelCount++
                }
            }
        }
        assertTrue("Expected red annotation pixels on decoded bitmap, got $redPixelCount", redPixelCount > 40)

        // 2. Downscaling with aspect ratio preserved across quality presets.
        val large = Bitmap.createBitmap(2600, 1300, Bitmap.Config.ARGB_8888)
        large.eraseColor(AndroidColor.rgb(32, 48, 64))

        val balancedBytes = ImageAnnotationRenderer.renderAndCompress(
            source = large,
            strokes = emptyList(),
            crop = null,
            quality = AttachmentQualityPreset.BALANCED,
        )
        val balancedBitmap = BitmapFactory.decodeByteArray(balancedBytes, 0, balancedBytes.size)
        assertEquals(2048, balancedBitmap.width)
        assertEquals(1024, balancedBitmap.height)

        val compactBytes = ImageAnnotationRenderer.renderAndCompress(
            source = large,
            strokes = emptyList(),
            crop = null,
            quality = AttachmentQualityPreset.COMPACT,
        )
        val compactBitmap = BitmapFactory.decodeByteArray(compactBytes, 0, compactBytes.size)
        assertEquals(1280, compactBitmap.width)
        assertEquals(640, compactBitmap.height)
        assertTrue(
            "Expected COMPACT (${compactBytes.size}) <= BALANCED (${balancedBytes.size})",
            compactBytes.size <= balancedBytes.size,
        )
    }

    @Test
    fun imageAnnotatorSheetSupportsToolsUndoClearQualityAndSend() {
        val initialStrokes = listOf(
            ImageAnnotationStroke(ImageAnnotationStroke.Kind.BOX, 0.15f, 0.2f, 0.55f, 0.6f),
            ImageAnnotationStroke(ImageAnnotationStroke.Kind.ARROW, 0.6f, 0.3f, 0.85f, 0.7f),
        )
        val initialCrop = ImageCropRect(0.05f, 0.05f, 0.95f, 0.95f)
        var sentStrokes: List<ImageAnnotationStroke>? = null
        var sentCrop: ImageCropRect? = null
        var sentQuality: AttachmentQualityPreset? = null

        compose.setContent {
            ShinTheme(dark = true) {
                ImageAnnotatorAndQualitySheet(
                    bitmap = android.graphics.Bitmap.createBitmap(320, 200, android.graphics.Bitmap.Config.ARGB_8888),
                    initialStrokes = initialStrokes,
                    initialCrop = initialCrop,
                    initialQuality = AttachmentQualityPreset.BALANCED,
                    onSend = { strokes, crop, quality ->
                        sentStrokes = strokes
                        sentCrop = crop
                        sentQuality = quality
                    },
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("image-annotator-sheet").assertIsDisplayed()
        compose.onNodeWithTag("image-annotator-canvas").assertIsDisplayed()
        compose.onNodeWithTag("image-quality-estimated-size").assertIsDisplayed()

        // Switch tools cleanly.
        compose.onNodeWithText("Arrow").performClick()
        compose.onNodeWithText("Crop").performClick()
        compose.onNodeWithText("Rectangle").performClick()

        // Undo removes last stroke (leaving 1 stroke).
        compose.onNodeWithTag("image-editor-undo").assertIsEnabled().performClick()
        // Switch quality to Compact.
        compose.onNodeWithText("Compact").performClick()
        compose.onNodeWithTag("image-editor-send").performClick()

        assertEquals(1, sentStrokes?.size)
        assertEquals(initialCrop, sentCrop)
        assertEquals(AttachmentQualityPreset.COMPACT, sentQuality)

        // Clear removes remaining strokes and crop.
        compose.onNodeWithTag("image-editor-clear").assertIsEnabled().performClick()
        compose.onNodeWithTag("image-editor-send").performClick()
        assertEquals(0, sentStrokes?.size)
        assertNull(sentCrop)
    }

    // --- 4. NeedsYouCapsule Book Hinge Clearance ---

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun needsYouCapsuleClearsBookHingeInsideTerminalWorkspaceAndStandalone() {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "deploy-prod",
            initialDarkChrome = true,
        )
        controller.showNeedsYouAlert(
            NeedsYouAlert(
                sessionId = "sess-2",
                title = "build-runner",
                summary = "Approve migration step?",
            ),
        )

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = true,
                bookHingeLeftDp = 408.dp,
                bookHingeWidthDp = 24.dp,
            ) {}
        }

        val capsuleBounds = compose
            .onNodeWithTag("terminal-needs-you-capsule")
            .assertIsDisplayed()
            .getUnclippedBoundsInRoot()
        val clearsSymHinge = capsuleBounds.right <= 408.dp + 1.dp || capsuleBounds.left >= 432.dp - 1.dp
        assertTrue(
            "NeedsYou capsule [${capsuleBounds.left}, ${capsuleBounds.right}] must not intersect Book hinge [408dp, 432dp]",
            clearsSymHinge,
        )
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun standaloneNeedsYouCapsuleAnchorsInWidestUnobstructedPane() {
        compose.setContent {
            ShinTheme(dark = false) {
                NeedsYouCapsuleOverlay(
                    alert = NeedsYouAlert(
                        sessionId = "sess-3",
                        title = "qa-agent",
                        summary = "Ready for review",
                    ),
                    onJumpToSession = {},
                    onDismiss = {},
                    bookHingeLeftDp = 500.dp,
                    bookHingeWidthDp = 24.dp,
                )
            }
        }

        val bounds = compose
            .onNodeWithTag("terminal-needs-you-capsule")
            .assertIsDisplayed()
            .getUnclippedBoundsInRoot()
        // Left pane is 500dp vs right pane 316dp -> must anchor strictly in left pane [0, 500dp].
        assertTrue(
            "Expected capsule right (${bounds.right}) <= 500dp (wider left pane)",
            bounds.right <= 500.dp + 1.dp,
        )
    }
}
