package net.potafree.shinphony.core.hcformat

interface HcMessageBackend {
    fun summarize(
        text: String, options: HcFormatOptions = HcFormatOptions.STANDARD,
        maxSenderBytes: Int = 256, maxBodyBytes: Int = 4096, maxReachBytes: Int = 512,
    ): HcMessageSummary
    fun formatSummary(
        utf8: ByteArray, options: HcFormatOptions = HcFormatOptions.STANDARD,
        maxSenderBytes: Int = 256, maxBodyBytes: Int = 4096, maxReachBytes: Int = 512,
    ): HcSummaryResult
    fun cleanText(utf8: ByteArray, maxBytes: Int = HcFormatConstants.MAX_INPUT_BYTES): HcCleanResult
    fun cleanForCopy(text: String, maxBytes: Int = HcFormatConstants.MAX_INPUT_BYTES): HcCleanResult =
        cleanText(text.toByteArray(Charsets.UTF_8), maxBytes)
    fun parseDocument(
        text: String, options: HcFormatOptions = HcFormatOptions.STANDARD,
        maxSegments: Int = 512, maxBytes: Int = 256 * 1024,
    ): List<HcDocumentSegment>
}

object HcMessageFormatter : HcMessageBackend {
    @Volatile var nativeBackend: HcMessageBackend? = null
    private val backend get() = nativeBackend ?: KotlinHcMessageBackend

    override fun summarize(text: String, options: HcFormatOptions, maxSenderBytes: Int, maxBodyBytes: Int, maxReachBytes: Int) =
        backend.summarize(text, options, maxSenderBytes, maxBodyBytes, maxReachBytes)

    override fun formatSummary(utf8: ByteArray, options: HcFormatOptions, maxSenderBytes: Int, maxBodyBytes: Int, maxReachBytes: Int) =
        backend.formatSummary(utf8, options, maxSenderBytes, maxBodyBytes, maxReachBytes)

    override fun cleanText(utf8: ByteArray, maxBytes: Int) = backend.cleanText(utf8, maxBytes)

    override fun parseDocument(text: String, options: HcFormatOptions, maxSegments: Int, maxBytes: Int) =
        backend.parseDocument(text, options, maxSegments, maxBytes)
}
