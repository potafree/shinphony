package net.potafree.shinphony.core.hcformat

enum class HcStatus {
    OK,
    ERR_INVALID_ARG,
    ERR_INPUT_TOO_LARGE,
    ERR_CAP_EXCEEDED,
    NO_MATCH,
    ERR_MALFORMED,
    ERR_INCOMPLETE,
}

object HcFormatConstants {
    const val ABI_VERSION: Int = 1
    const val MAX_INPUT_BYTES: Int = 4 * 1024 * 1024
    const val MAX_TAG_BYTES: Int = 1024
    const val MAX_ATTRS: Int = 16
    const val MAX_DEPTH: Int = 8

    const val SEG_PLAIN: Int = 0
    const val SEG_HC_MESSAGE: Int = 1

    const val FLAG_COMPLETE: Int = 1 shl 0
    const val FLAG_TRUNCATED_BODY: Int = 1 shl 1
    const val FLAG_TRUNCATED_TAG: Int = 1 shl 2
    const val FLAG_SELF_CLOSING: Int = 1 shl 3
    const val FLAG_NESTED_HC: Int = 1 shl 7

    const val OPT_NONE: Int = 0
    const val OPT_IGNORE_ANSI: Int = 1 shl 0
    const val OPT_RESPECT_CODE_SPANS: Int = 1 shl 1
    const val OPT_ALLOW_TRUNCATED: Int = 1 shl 2
    const val OPT_STANDARD: Int = OPT_IGNORE_ANSI or OPT_RESPECT_CODE_SPANS
}

@JvmInline
value class HcFormatOptions(val rawValue: Int) {
    operator fun plus(other: HcFormatOptions): HcFormatOptions = HcFormatOptions(rawValue or other.rawValue)
    operator fun minus(other: HcFormatOptions): HcFormatOptions = HcFormatOptions(rawValue and other.rawValue.inv())
    operator fun contains(other: HcFormatOptions): Boolean = (rawValue and other.rawValue) == other.rawValue

    companion object {
        val NONE = HcFormatOptions(HcFormatConstants.OPT_NONE)
        val IGNORE_ANSI = HcFormatOptions(HcFormatConstants.OPT_IGNORE_ANSI)
        val RESPECT_CODE_SPANS = HcFormatOptions(HcFormatConstants.OPT_RESPECT_CODE_SPANS)
        val ALLOW_TRUNCATED = HcFormatOptions(HcFormatConstants.OPT_ALLOW_TRUNCATED)
        val STANDARD = HcFormatOptions(HcFormatConstants.OPT_STANDARD)
    }
}

data class HcMessageSummary(
    val isHc: Boolean,
    val sender: String,
    val body: String,
    val reach: String,
    val isTruncated: Boolean,
)

data class HcParsedMessage(
    val raw: String,
    val summary: HcMessageSummary,
) {
    val sender: String get() = summary.sender
    val body: String get() = summary.body
    val reach: String get() = summary.reach
}

sealed interface HcDocumentSegment {
    data class Plain(val text: String) : HcDocumentSegment
    data class HcMessage(val message: HcParsedMessage) : HcDocumentSegment
}

data class HcCleanResult(
    val status: HcStatus,
    val text: String,
    val requiredLen: Int,
    val writtenLen: Int,
)

data class HcSummaryResult(
    val status: HcStatus,
    val isHc: Boolean,
    val flags: Int,
    val sender: String,
    val requiredSenderLen: Int,
    val writtenSenderLen: Int,
    val body: String,
    val requiredBodyLen: Int,
    val writtenBodyLen: Int,
    val reach: String,
    val requiredReachLen: Int,
    val writtenReachLen: Int,
)
