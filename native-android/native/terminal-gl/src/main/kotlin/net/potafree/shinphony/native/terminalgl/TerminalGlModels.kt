package net.potafree.shinphony.native.terminalgl

enum class TerminalCursorStyle(val nativeValue: Int) {
    BAR(0),
    BLOCK(1),
    UNDERLINE(2),
}

enum class TerminalGlFrameRateMode(val nativeValue: Int) {
    AUTO(0),
    HZ_60(1),
    HZ_120(2),
}

object TerminalFrameRatePolicy {
    const val HZ_60_MIN_FRAME_INTERVAL_NS: Long = 16_000_000L

    fun surfaceFrameRateHz(
        mode: TerminalGlFrameRateMode,
        animationHintActive: Boolean,
        powerSaveMode: Boolean,
    ): Float = when {
        powerSaveMode -> 60f
        mode == TerminalGlFrameRateMode.HZ_60 -> 60f
        mode == TerminalGlFrameRateMode.HZ_120 -> 120f
        else -> if (animationHintActive) 120f else 0f
    }

    fun minFrameIntervalNs(
        mode: TerminalGlFrameRateMode,
        powerSaveMode: Boolean,
    ): Long = when {
        powerSaveMode || mode == TerminalGlFrameRateMode.HZ_60 -> HZ_60_MIN_FRAME_INTERVAL_NS
        else -> 0L
    }
}

data class TerminalGlPalette(
    val fgArgb: Int,
    val bgArgb: Int,
    val cursorArgb: Int,
    val selectionArgb: Int,
    val ansi16Argb: IntArray,
    val fontAssetName: String = DEFAULT_FONT_ASSET,
    val fontSizeSp: Float = 13f,
    val cursorStyle: TerminalCursorStyle = TerminalCursorStyle.BLOCK,
    val cursorBlinkEnabled: Boolean = true,
    val powerSaveMode: Boolean = false,
    val preferredFrameRateHz: Float = 120f,
    val frameRateMode: TerminalGlFrameRateMode = TerminalGlFrameRateMode.AUTO,
) {
    init {
        require(ansi16Argb.size == 16) { "ansi16Argb must have 16 colors, got ${ansi16Argb.size}" }
        require(fontSizeSp > 0f) { "fontSizeSp must be > 0, got $fontSizeSp" }
        require(preferredFrameRateHz > 0f) { "preferredFrameRateHz must be > 0, got $preferredFrameRateHz" }
    }

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is TerminalGlPalette) return false
        return fgArgb == other.fgArgb &&
            bgArgb == other.bgArgb &&
            cursorArgb == other.cursorArgb &&
            selectionArgb == other.selectionArgb &&
            ansi16Argb.contentEquals(other.ansi16Argb) &&
            fontAssetName == other.fontAssetName &&
            fontSizeSp == other.fontSizeSp &&
            cursorStyle == other.cursorStyle &&
            cursorBlinkEnabled == other.cursorBlinkEnabled &&
            powerSaveMode == other.powerSaveMode &&
            preferredFrameRateHz == other.preferredFrameRateHz &&
            frameRateMode == other.frameRateMode
    }

    override fun hashCode(): Int {
        var result = fgArgb
        result = 31 * result + bgArgb
        result = 31 * result + cursorArgb
        result = 31 * result + selectionArgb
        result = 31 * result + ansi16Argb.contentHashCode()
        result = 31 * result + fontAssetName.hashCode()
        result = 31 * result + fontSizeSp.hashCode()
        result = 31 * result + cursorStyle.hashCode()
        result = 31 * result + cursorBlinkEnabled.hashCode()
        result = 31 * result + powerSaveMode.hashCode()
        result = 31 * result + preferredFrameRateHz.hashCode()
        result = 31 * result + frameRateMode.hashCode()
        return result
    }

    companion object {
        const val DEFAULT_FONT_ASSET: String = "JetBrainsMonoNerdFont-Regular.ttf"

        fun defaultDark(): TerminalGlPalette = TerminalGlPalette(
            fgArgb = 0xFFE6E8EC.toInt(),
            bgArgb = 0xFF1A1B1E.toInt(),
            cursorArgb = 0xFFE6E8EC.toInt(),
            selectionArgb = 0x554A90E2,
            ansi16Argb = intArrayOf(
                0xFF1E1F22.toInt(),
                0xFFE06C75.toInt(),
                0xFF98C379.toInt(),
                0xFFE5C07B.toInt(),
                0xFF61AFEF.toInt(),
                0xFFC678DD.toInt(),
                0xFF56B6C2.toInt(),
                0xFFABB2BF.toInt(),
                0xFF5C6370.toInt(),
                0xFFE88388.toInt(),
                0xFFA8CC8C.toInt(),
                0xFFDBAB79.toInt(),
                0xFF71BEF2.toInt(),
                0xFFD290E4.toInt(),
                0xFF66C2CD.toInt(),
                0xFFFFFFFF.toInt(),
            ),
        )
    }
}

data class TerminalGlSelection(
    val startRow: Int,
    val startCol: Int,
    val endRow: Int,
    val endCol: Int,
    val isRectangular: Boolean = false,
)

data class CellMetrics(
    val cellWidthPx: Int,
    val cellHeightPx: Int,
    val cols: Int,
    val rows: Int,
    val baselineOffsetPx: Int = 0,
)

data class TerminalGlStats(
    val framesRendered: Long,
    val glErrorCount: Long,
    val atlasHits: Long,
    val atlasMisses: Long,
    val idleFrameCallbacksSkipped: Long,
)
