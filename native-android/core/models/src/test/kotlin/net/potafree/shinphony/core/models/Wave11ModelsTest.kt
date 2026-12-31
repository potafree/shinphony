package net.potafree.shinphony.core.models

import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class Wave11ModelsTest {
    @Test
    fun newSessionDraftDefaultsAndPresets() {
        val draft = NewSessionDraft(serverId = "server")
        assertEquals(NewSessionPreset.SHELL, draft.preset)
        assertEquals("", draft.directory)
        assertEquals("", draft.customCommand)
        assertEquals("", draft.title)
        assertEquals(listOf("SHELL", "CLAUDE", "CODEX", "CUSTOM"), NewSessionPreset.entries.map { it.name })
        assertEquals("my-tool", draft.copy(preset = NewSessionPreset.CUSTOM, customCommand = "my-tool").customCommand)
    }

    @Test
    fun voicePreviewKeepsRawAndRewrittenTextIndependently() {
        val state = VoicePreviewState(rawTranscript = "raw")
        assertFalse(state.useRewritten)
        assertFalse(state.isRewriting)
        assertNull(state.errorMessage)
        val rewritten = state.copy(rewrittenTranscript = "edited", useRewritten = true)
        assertEquals("raw", rewritten.rawTranscript)
        assertEquals("edited", rewritten.rewrittenTranscript)
        assertTrue(rewritten.useRewritten)
    }

    @Test
    fun qualityPresetsAreOrderedAndWithinJpegRange() {
        assertEquals(Int.MAX_VALUE, AttachmentQualityPreset.ORIGINAL.maxDimensionPx)
        assertEquals(100, AttachmentQualityPreset.ORIGINAL.jpegQuality)
        assertTrue(AttachmentQualityPreset.BALANCED.maxDimensionPx > AttachmentQualityPreset.COMPACT.maxDimensionPx)
        assertTrue(AttachmentQualityPreset.BALANCED.jpegQuality > AttachmentQualityPreset.COMPACT.jpegQuality)
        assertTrue(AttachmentQualityPreset.entries.all { it.jpegQuality in 0..100 })
    }

    @Test
    fun normalizedImageGeometryRejectsOutOfRangeAndNonFiniteCoordinates() {
        val arrow = ImageAnnotationStroke(ImageAnnotationStroke.Kind.ARROW, 0f, 1f, 0.5f, 0.25f)
        assertEquals(0.5f, arrow.endX)
        assertThrows(IllegalArgumentException::class.java) { arrow.copy(startX = -0.1f) }
        assertThrows(IllegalArgumentException::class.java) { arrow.copy(endY = Float.NaN) }
        val crop = ImageCropRect(0f, 0.1f, 1f, 0.9f)
        assertEquals(0.9f, crop.bottom)
        assertThrows(IllegalArgumentException::class.java) { crop.copy(right = 1.1f) }
        assertThrows(IllegalArgumentException::class.java) { crop.copy(top = 1f) }
    }

    @Test
    fun helperNodePreservesLineageAndHistoryKeepsBothTextForms() {
        val node = HerdrHelperNode("child", "Worker", "t1", "root", SessionState.WORKING, "worker", "hello", "preview", 123L)
        assertEquals("root", node.parentId)
        assertEquals(SessionState.WORKING, node.status)
        assertEquals(123L, node.updatedAtMs)
        val history = HcHistoryEntry("message", "t1", "t2", "message", 124L, "<hc>hello</hc>", "hello")
        assertFalse(history.isExpanded)
        assertEquals("hello", history.copy(isExpanded = true).cleanedText)
        assertEquals("<hc>hello</hc>", history.rawText)
    }

    @Test
    fun existingTerminalCustomActionSupportsTextAndReturn() {
        val action = TerminalCustomAction("action", "Send", text = "hello", appendEnter = true)
        assertEquals("hello\r", action.inputText)
        assertTrue(action.isRunnable)
    }
}
