package net.potafree.shinphony.feature.terminal.input

enum class InputMode {
    COMPOSING,
    DIRECT,
}

data class PendingPasteConfirmation(
    val text: String,
    val lineCount: Int,
    val previewSnippet: String,
) {
    companion object {
        private const val MAX_PREVIEW_CHARS: Int = 140

        fun from(text: String): PendingPasteConfirmation {
            val normalized = text.replace("\r\n", "\n").replace('\r', '\n')
            val lines = normalized.split('\n')
            val snippet = lines.take(3).joinToString("\n").take(MAX_PREVIEW_CHARS)
            return PendingPasteConfirmation(
                text = text,
                lineCount = lines.size,
                previewSnippet = snippet,
            )
        }
    }
}
