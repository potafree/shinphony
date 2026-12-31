package net.potafree.shinphony.native.markdown

import net.potafree.shinphony.core.hcformat.*

object NativeHcMessageBackend : HcMessageBackend {
    override fun summarize(text: String, options: HcFormatOptions, maxSenderBytes: Int, maxBodyBytes: Int, maxReachBytes: Int): HcMessageSummary {
        val result = formatSummary(text.toByteArray(Charsets.UTF_8), options,
            maxSenderBytes.coerceIn(0, 65536), maxBodyBytes.coerceIn(0, 65536), maxReachBytes.coerceIn(0, 65536))
        val truncated = HcFormatConstants.FLAG_TRUNCATED_BODY or HcFormatConstants.FLAG_TRUNCATED_TAG
        return HcMessageSummary(result.isHc, result.sender, result.body, result.reach,
            result.flags and truncated != 0 || result.status == HcStatus.ERR_CAP_EXCEEDED ||
                result.status == HcStatus.ERR_INPUT_TOO_LARGE)
    }

    override fun formatSummary(utf8: ByteArray, options: HcFormatOptions, maxSenderBytes: Int, maxBodyBytes: Int, maxReachBytes: Int): HcSummaryResult {
        NativeMarkdownBridge.ensureLoaded()
        val reader = WireReader(NativeMarkdownBridge.summarizeHc(utf8, options.rawValue,
            maxSenderBytes, maxBodyBytes, maxReachBytes))
        val status = HcStatus.entries[reader.int()]
        val isHc = reader.int() != 0
        val flags = reader.int()
        val requiredSender = reader.int()
        val writtenSender = reader.int()
        val sender = reader.string(writtenSender)
        val requiredBody = reader.int()
        val writtenBody = reader.int()
        val body = reader.string(writtenBody)
        val requiredReach = reader.int()
        val writtenReach = reader.int()
        val reach = reader.string(writtenReach)
        return HcSummaryResult(status, isHc, flags, sender, requiredSender, writtenSender,
            body, requiredBody, writtenBody, reach, requiredReach, writtenReach)
    }

    override fun cleanText(utf8: ByteArray, maxBytes: Int): HcCleanResult {
        NativeMarkdownBridge.ensureLoaded()
        val reader = WireReader(NativeMarkdownBridge.cleanHc(utf8, maxBytes))
        val status = HcStatus.entries[reader.int()]
        val required = reader.int()
        val written = reader.int()
        return HcCleanResult(status, reader.string(written), required, written)
    }

    override fun parseDocument(text: String, options: HcFormatOptions, maxSegments: Int, maxBytes: Int): List<HcDocumentSegment> {
        val source = text.toByteArray(Charsets.UTF_8)
        val byteLimit = maxBytes.coerceIn(0, 256 * 1024)
        val segmentLimit = maxSegments.coerceIn(0, 512)
        if (source.size > byteLimit || segmentLimit == 0) return listOf(HcDocumentSegment.Plain(text))
        NativeMarkdownBridge.ensureLoaded()
        val readerOptions = options - HcFormatOptions.ALLOW_TRUNCATED
        val reader = WireReader(NativeMarkdownBridge.parseHc(source, readerOptions.rawValue,
            minOf(segmentLimit, source.size / 2 + 1), minOf(4096, source.size / 4)))
        val status = HcStatus.entries[reader.int()]
        val stored = reader.int()
        val required = reader.int()
        if (status != HcStatus.OK || stored != required) return listOf(HcDocumentSegment.Plain(text))
        reader.buffer.position(32) // remaining CHcParseStats
        val output = ArrayList<HcDocumentSegment>(stored)
        var end = 0
        repeat(stored) {
            val base = reader.buffer.position()
            val kind = reader.int()
            reader.int() // flags
            val offset = reader.int()
            val length = reader.int()
            val openLength = reader.buffer.getInt(base + 20)
            val bodyLength = reader.buffer.getInt(base + 28)
            val reachLength = reader.buffer.getInt(base + 60)
            reader.buffer.position(base + 104)
            if (offset != end || length > source.size - offset) return listOf(HcDocumentSegment.Plain(text))
            end = offset + length
            val raw = String(source, offset, length, Charsets.UTF_8)
            when (kind) {
                HcFormatConstants.SEG_PLAIN -> output.add(HcDocumentSegment.Plain(raw))
                HcFormatConstants.SEG_HC_MESSAGE -> {
                    val summary = summarize(raw, readerOptions, openLength + 3, bodyLength, reachLength)
                    if (!summary.isHc || summary.isTruncated) return listOf(HcDocumentSegment.Plain(text))
                    output.add(HcDocumentSegment.HcMessage(HcParsedMessage(raw, summary)))
                }
                else -> return listOf(HcDocumentSegment.Plain(text))
            }
        }
        return if (end == source.size) output else listOf(HcDocumentSegment.Plain(text))
    }

    /** Full shared scanner counters, including the bounded-work metric. */
    fun scanStats(source: ByteArray, options: HcFormatOptions = HcFormatOptions.STANDARD): IntArray {
        NativeMarkdownBridge.ensureLoaded()
        val reader = WireReader(NativeMarkdownBridge.parseHc(source, options.rawValue, 0, 0))
        return IntArray(8) { reader.int() }
    }
}
