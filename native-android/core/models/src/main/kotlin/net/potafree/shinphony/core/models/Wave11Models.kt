package net.potafree.shinphony.core.models

enum class NewSessionPreset { SHELL, CLAUDE, CODEX, CUSTOM }

data class NewSessionDraft(
    val serverId: String,
    val directory: String = "",
    val preset: NewSessionPreset = NewSessionPreset.SHELL,
    val customCommand: String = "",
    val title: String = "",
)

data class VoicePreviewState(
    val rawTranscript: String = "",
    val rewrittenTranscript: String? = null,
    val useRewritten: Boolean = false,
    val isRewriting: Boolean = false,
    val errorMessage: String? = null,
)

enum class AttachmentQualityPreset(val maxDimensionPx: Int, val jpegQuality: Int) {
    /** Original bypasses resizing and JPEG re-encoding. */
    ORIGINAL(Int.MAX_VALUE, 100),
    BALANCED(2048, 85),
    COMPACT(1280, 65),
}

/** Coordinates are in the original image's normalized coordinate space. */
data class ImageAnnotationStroke(
    val kind: Kind,
    val startX: Float,
    val startY: Float,
    val endX: Float,
    val endY: Float,
) {
    enum class Kind { BOX, ARROW }

    init {
        require(startX in 0f..1f && startY in 0f..1f && endX in 0f..1f && endY in 0f..1f)
    }
}

data class ImageCropRect(
    val left: Float = 0f,
    val top: Float = 0f,
    val right: Float = 1f,
    val bottom: Float = 1f,
) {
    init {
        require(left in 0f..1f && top in 0f..1f && right in left..1f && bottom in top..1f)
    }
}

enum class SessionState { WORKING, NEEDS_YOU, IDLE, DONE, ERROR, UNKNOWN }

data class HerdrHelperNode(
    val id: String,
    val name: String,
    val address: String,
    val parentId: String? = null,
    val status: SessionState = SessionState.UNKNOWN,
    val role: String? = null,
    val lastMessage: String? = null,
    val transcriptPreview: String? = null,
    val updatedAtMs: Long = 0L,
)

data class HcHistoryEntry(
    val id: String,
    val sender: String,
    val recipient: String,
    val kind: String,
    val timestampMs: Long,
    val rawText: String,
    val cleanedText: String,
    val isExpanded: Boolean = false,
)
