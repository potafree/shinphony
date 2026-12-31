package net.potafree.shinphony.feature.terminal

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import net.potafree.shinphony.core.models.AttachmentQualityPreset
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.ui.ImageAnnotationRenderer
import net.potafree.shinphony.feature.terminal.ui.ImageAnnotatorAndQualitySheet
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ImageAnnotatorPrivacyAndTargetTest {
    @get:Rule val compose = createComposeRule()

    @Test fun failedDecodeDisablesSendingAndEditing() {
        compose.setContent {
            ShinTheme {
                ImageAnnotatorAndQualitySheet(bitmap = null, onSend = { _, _, _ -> error("Invalid bitmap sent") }, onDismiss = {})
            }
        }
        compose.onNodeWithTag("image-editor-send").assertIsNotEnabled()
        compose.onNodeWithTag("image-editor-undo").assertIsNotEnabled()
        compose.onNodeWithTag("image-editor-clear").assertIsNotEnabled()
    }

    @Test fun originalPresetReencodesWithoutMetadataAndRetainsDimensions() {
        val source = Bitmap.createBitmap(20, 240, Bitmap.Config.ARGB_8888)
        try {
            val encoded = ImageAnnotationRenderer.renderAndCompress(source, emptyList(), null, AttachmentQualityPreset.ORIGINAL)
            val decoded = BitmapFactory.decodeByteArray(encoded, 0, encoded.size)
            try {
                assertNotNull(decoded)
                assertEquals(20, decoded.width)
                assertEquals(240, decoded.height)
                assertFalse(encoded.toString(Charsets.ISO_8859_1).contains("eXIf"))
            } finally {
                decoded?.recycle()
            }
        } finally {
            source.recycle()
        }
    }
}
