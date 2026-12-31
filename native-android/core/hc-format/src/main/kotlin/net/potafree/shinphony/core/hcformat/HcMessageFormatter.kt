package net.potafree.shinphony.core.hcformat

object KotlinHcMessageBackend : HcMessageBackend {
    private const val MAX_OUTPUT_BYTES = 64 * 1024
    private const val MAX_DOCUMENT_BYTES = 256 * 1024
    private const val MAX_DOCUMENT_SEGMENTS = 512
    private const val MAX_DOCUMENT_ATTRIBUTES = 4096

    private val CLOSE_TAG_BYTES = "</hc>".toByteArray(Charsets.UTF_8)
    private val ENTITY_NAMES = listOf(
        "&lt;".toByteArray(Charsets.UTF_8) to '<'.code,
        "&gt;".toByteArray(Charsets.UTF_8) to '>'.code,
        "&amp;".toByteArray(Charsets.UTF_8) to '&'.code,
        "&quot;".toByteArray(Charsets.UTF_8) to '"'.code,
        "&apos;".toByteArray(Charsets.UTF_8) to '\''.code,
    )

    private class Slice(val off: Int = 0, val len: Int = 0)
    private class Attr(val key: Slice, val value: Slice)

    private class Segment {
        var kind: Int = HcFormatConstants.SEG_PLAIN
        var flags: Int = 0
        var raw: Slice = Slice()
        var openTag: Slice = Slice()
        var body: Slice = Slice()
        var closeTag: Slice = Slice()
        var attrFrom: Slice = Slice()
        var attrTo: Slice = Slice()
        var attrReach: Slice = Slice()
        var attrKind: Slice = Slice()
        var senderMachine: Slice = Slice()
        var senderAddr: Slice = Slice()
        var senderName: Slice = Slice()
        var attrOff: Int = 0
        var attrCount: Int = 0

        fun reset() {
            kind = HcFormatConstants.SEG_PLAIN
            flags = 0
            raw = Slice()
            openTag = Slice()
            body = Slice()
            closeTag = Slice()
            attrFrom = Slice()
            attrTo = Slice()
            attrReach = Slice()
            attrKind = Slice()
            senderMachine = Slice()
            senderAddr = Slice()
            senderName = Slice()
            attrOff = 0
            attrCount = 0
        }
    }

    private class Tag {
        val attrs = arrayOfNulls<Attr>(HcFormatConstants.MAX_ATTRS)
        var count: Int = 0
        var end: Int = 0
        var work: Int = 0
        var selfClosing: Boolean = false
    }

    private class Scanner(
        val bytes: ByteArray,
        val len: Int,
        val opts: Int,
    ) {
        var pos: Int = 0
        var codeRun: Int = 0
        var work: Int = 0
        var leading: Boolean = true
        var ambiguousLeading: Boolean = false
        var status: HcStatus = HcStatus.OK
    }

    private class Writer(val maxBytes: Int) {
        private val out = if (maxBytes > 0) ByteArray(maxBytes) else EMPTY_BYTES
        var required: Int = 0
        var written: Int = 0

        fun writeBytes(bytes: ByteArray, count: Int) {
            if (written == required && maxBytes > 0 && count <= maxBytes - written) {
                System.arraycopy(bytes, 0, out, written, count)
                written += count
            }
            required += count
        }

        fun toUtf8String(): String =
            if (written == 0) "" else String(out, 0, written, Charsets.UTF_8)
    }

    private class ParseStats {
        var status: HcStatus = HcStatus.OK
        var storedSegmentCount: Int = 0
        var requiredSegmentCount: Int = 0
        var storedAttrCount: Int = 0
        var requiredAttrCount: Int = 0
        var hcMessageCount: Int = 0
        var scannedBytes: Int = 0
        var workUnits: Int = 0
    }

    private val EMPTY_BYTES = ByteArray(0)

    override fun summarize(
        text: String,
        options: HcFormatOptions,
        maxSenderBytes: Int,
        maxBodyBytes: Int,
        maxReachBytes: Int,
    ): HcMessageSummary {
        val result = formatSummary(
            utf8 = text.toByteArray(Charsets.UTF_8),
            options = options,
            maxSenderBytes = maxSenderBytes.coerceIn(0, MAX_OUTPUT_BYTES),
            maxBodyBytes = maxBodyBytes.coerceIn(0, MAX_OUTPUT_BYTES),
            maxReachBytes = maxReachBytes.coerceIn(0, MAX_OUTPUT_BYTES),
        )
        val truncFlags = HcFormatConstants.FLAG_TRUNCATED_BODY or HcFormatConstants.FLAG_TRUNCATED_TAG
        return HcMessageSummary(
            isHc = result.isHc,
            sender = result.sender,
            body = result.body,
            reach = result.reach,
            isTruncated = (result.flags and truncFlags) != 0 ||
                result.status == HcStatus.ERR_CAP_EXCEEDED ||
                result.status == HcStatus.ERR_INPUT_TOO_LARGE,
        )
    }

    override fun formatSummary(
        utf8: ByteArray,
        options: HcFormatOptions,
        maxSenderBytes: Int,
        maxBodyBytes: Int,
        maxReachBytes: Int,
    ): HcSummaryResult {
        val len = utf8.size
        if (len > HcFormatConstants.MAX_INPUT_BYTES) {
            return HcSummaryResult(
                status = HcStatus.ERR_INPUT_TOO_LARGE,
                isHc = false,
                flags = 0,
                sender = "",
                requiredSenderLen = 0,
                writtenSenderLen = 0,
                body = "",
                requiredBodyLen = 0,
                writtenBodyLen = 0,
                reach = "",
                requiredReachLen = 0,
                writtenReachLen = 0,
            )
        }
        val senderWriter = Writer(maxSenderBytes.coerceAtLeast(0))
        val bodyWriter = Writer(maxBodyBytes.coerceAtLeast(0))
        val reachWriter = Writer(maxReachBytes.coerceAtLeast(0))
        val scanner = Scanner(utf8, len, options.rawValue)
        val seg = Segment()
        val tag = Tag()
        val found = nextMessage(scanner, seg, tag)
        var status = HcStatus.OK
        var isHc = false
        var flags = 0
        if ((options.rawValue and HcFormatConstants.OPT_ALLOW_TRUNCATED) != 0 && scanner.ambiguousLeading) {
            status = scanner.status
        } else if (found) {
            isHc = true
            flags = seg.flags
            clean(senderWriter, utf8, seg.senderName)
            val hasName = senderWriter.required != 0
            if (seg.senderAddr.len > 0) {
                if (hasName) {
                    writeScalar(senderWriter, ' '.code)
                    writeScalar(senderWriter, '('.code)
                }
                clean(senderWriter, utf8, seg.senderAddr)
                if (hasName) {
                    writeScalar(senderWriter, ')'.code)
                }
            }
            clean(bodyWriter, utf8, seg.body)
            clean(reachWriter, utf8, seg.attrReach)
        } else {
            status = if (scanner.status == HcStatus.OK) HcStatus.NO_MATCH else scanner.status
            clean(bodyWriter, utf8, Slice(0, len))
        }
        if (senderWriter.written != senderWriter.required ||
            bodyWriter.written != bodyWriter.required ||
            reachWriter.written != reachWriter.required
        ) {
            status = HcStatus.ERR_CAP_EXCEEDED
        }
        return HcSummaryResult(
            status = status,
            isHc = isHc,
            flags = flags,
            sender = senderWriter.toUtf8String(),
            requiredSenderLen = senderWriter.required,
            writtenSenderLen = senderWriter.written,
            body = bodyWriter.toUtf8String(),
            requiredBodyLen = bodyWriter.required,
            writtenBodyLen = bodyWriter.written,
            reach = reachWriter.toUtf8String(),
            requiredReachLen = reachWriter.required,
            writtenReachLen = reachWriter.written,
        )
    }

    override fun cleanText(
        utf8: ByteArray,
        maxBytes: Int,
    ): HcCleanResult {
        if (utf8.size > HcFormatConstants.MAX_INPUT_BYTES) {
            return HcCleanResult(HcStatus.ERR_INPUT_TOO_LARGE, "", 0, 0)
        }
        val writer = Writer(maxBytes.coerceAtLeast(0))
        clean(writer, utf8, Slice(0, utf8.size))
        val status = if (writer.written != writer.required) HcStatus.ERR_CAP_EXCEEDED else HcStatus.OK
        return HcCleanResult(status, writer.toUtf8String(), writer.required, writer.written)
    }

    override fun parseDocument(
        text: String,
        options: HcFormatOptions,
        maxSegments: Int,
        maxBytes: Int,
    ): List<HcDocumentSegment> {
        val byteLimit = maxBytes.coerceIn(0, MAX_DOCUMENT_BYTES)
        val segmentLimit = maxSegments.coerceIn(0, MAX_DOCUMENT_SEGMENTS)
        val bytes = text.toByteArray(Charsets.UTF_8)
        if (bytes.size > byteLimit || segmentLimit <= 0) {
            return listOf(HcDocumentSegment.Plain(text))
        }
        val segCap = minOf(segmentLimit, bytes.size / 2 + 1)
        val attrCap = minOf(MAX_DOCUMENT_ATTRIBUTES, bytes.size / 4)
        val segments = Array(segCap) { Segment() }
        val attrs = arrayOfNulls<Attr>(attrCap)
        val readerOptions = options - HcFormatOptions.ALLOW_TRUNCATED
        val stats = parseDocumentRaw(bytes, readerOptions.rawValue, segments, segCap, attrs, attrCap)
        if (stats.status != HcStatus.OK ||
            stats.storedSegmentCount != stats.requiredSegmentCount ||
            stats.storedSegmentCount > segCap
        ) {
            return listOf(HcDocumentSegment.Plain(text))
        }
        val output = ArrayList<HcDocumentSegment>(stats.storedSegmentCount)
        var end = 0
        for (idx in 0 until stats.storedSegmentCount) {
            val seg = segments[idx]
            val start = seg.raw.off
            val count = seg.raw.len
            if (start != end || start > bytes.size || count > bytes.size - start) {
                return listOf(HcDocumentSegment.Plain(text))
            }
            end = start + count
            val raw = String(bytes, start, count, Charsets.UTF_8)
            when (seg.kind) {
                HcFormatConstants.SEG_PLAIN -> output.add(HcDocumentSegment.Plain(raw))
                HcFormatConstants.SEG_HC_MESSAGE -> {
                    val summary = summarize(
                        text = raw,
                        options = readerOptions,
                        maxSenderBytes = seg.openTag.len + 3,
                        maxBodyBytes = seg.body.len,
                        maxReachBytes = seg.attrReach.len,
                    )
                    if (!summary.isHc || summary.isTruncated) {
                        return listOf(HcDocumentSegment.Plain(text))
                    }
                    output.add(HcDocumentSegment.HcMessage(HcParsedMessage(raw, summary)))
                }
                else -> return listOf(HcDocumentSegment.Plain(text))
            }
        }
        return if (end == bytes.size) output else listOf(HcDocumentSegment.Plain(text))
    }

    /** Counts the same scanner work as CHcParseStats without retaining segments. */
    fun scanStats(source: ByteArray, options: HcFormatOptions = HcFormatOptions.STANDARD): IntArray {
        val stats = parseDocumentRaw(source, options.rawValue, emptyArray(), 0, emptyArray(), 0)
        return intArrayOf(stats.status.ordinal, stats.storedSegmentCount, stats.requiredSegmentCount,
            stats.storedAttrCount, stats.requiredAttrCount, stats.hcMessageCount, stats.scannedBytes, stats.workUnits)
    }

    private fun parseDocumentRaw(
        utf8: ByteArray,
        opts: Int,
        segs: Array<Segment>,
        segCap: Int,
        attrs: Array<Attr?>,
        attrCap: Int,
    ): ParseStats {
        val result = ParseStats()
        if (utf8.size > HcFormatConstants.MAX_INPUT_BYTES) {
            result.status = HcStatus.ERR_INPUT_TOO_LARGE
            return result
        }
        val scanner = Scanner(utf8, utf8.size, opts)
        val seg = Segment()
        val tag = Tag()
        var end = 0
        while (nextMessage(scanner, seg, tag)) {
            emitPlain(result, segs, segCap, attrs, attrCap, end, seg.raw.off)
            emit(result, segs, segCap, attrs, attrCap, seg, tag)
            end = seg.raw.off + seg.raw.len
            result.hcMessageCount++
        }
        emitPlain(result, segs, segCap, attrs, attrCap, end, utf8.size)
        result.scannedBytes = scanner.pos
        result.workUnits = scanner.work
        if (result.status != HcStatus.ERR_CAP_EXCEEDED) {
            result.status = if (scanner.status != HcStatus.OK) {
                scanner.status
            } else if (result.hcMessageCount > 0) {
                HcStatus.OK
            } else {
                HcStatus.NO_MATCH
            }
        }
        return result
    }

    private fun copySegment(src: Segment, dst: Segment) {
        dst.kind = src.kind
        dst.flags = src.flags
        dst.raw = src.raw
        dst.openTag = src.openTag
        dst.body = src.body
        dst.closeTag = src.closeTag
        dst.attrFrom = src.attrFrom
        dst.attrTo = src.attrTo
        dst.attrReach = src.attrReach
        dst.attrKind = src.attrKind
        dst.senderMachine = src.senderMachine
        dst.senderAddr = src.senderAddr
        dst.senderName = src.senderName
        dst.attrOff = src.attrOff
        dst.attrCount = src.attrCount
    }

    private fun emit(
        stats: ParseStats,
        segs: Array<Segment>,
        segCap: Int,
        attrs: Array<Attr?>,
        attrCap: Int,
        seg: Segment,
        tag: Tag?,
    ) {
        stats.requiredSegmentCount++
        stats.requiredAttrCount += seg.attrCount
        if (stats.status == HcStatus.ERR_CAP_EXCEEDED ||
            stats.storedSegmentCount == segCap ||
            seg.attrCount > attrCap - stats.storedAttrCount
        ) {
            stats.status = HcStatus.ERR_CAP_EXCEEDED
            return
        }
        seg.attrOff = stats.storedAttrCount
        if (tag != null) {
            for (i in 0 until seg.attrCount) {
                attrs[stats.storedAttrCount++] = tag.attrs[i]
            }
        }
        copySegment(seg, segs[stats.storedSegmentCount++])
    }

    private fun emitPlain(
        stats: ParseStats,
        segs: Array<Segment>,
        segCap: Int,
        attrs: Array<Attr?>,
        attrCap: Int,
        start: Int,
        end: Int,
    ) {
        if (start == end) return
        val plain = Segment()
        plain.raw = Slice(start, end - start)
        emit(stats, segs, segCap, attrs, attrCap, plain, null)
    }

    private fun ubyte(b: Byte): Int = b.toInt() and 0xFF
    private fun isSpace(c: Int): Boolean = c == ' '.code || c == '\t'.code || c == '\r'.code || c == '\n'.code
    private fun isAlpha(c: Int): Boolean = c in 'a'.code..'z'.code || c in 'A'.code..'Z'.code
    private fun isDigit(c: Int): Boolean = c in '0'.code..'9'.code
    private fun isKeyStart(c: Int): Boolean = isAlpha(c) || c == '_'.code
    private fun isKeyNext(c: Int): Boolean = isKeyStart(c) || isDigit(c) || c == '-'.code

    private fun slice(start: Int, end: Int): Slice = Slice(start, end - start)

    private fun equalBytes(a: ByteArray, aOff: Int, b: ByteArray, bOff: Int, n: Int): Boolean {
        for (i in 0 until n) {
            if (a[aOff + i] != b[bOff + i]) return false
        }
        return true
    }

    private fun keyIs(s: ByteArray, key: Slice, name: String): Boolean {
        if (key.len != name.length) return false
        for (i in name.indices) {
            if (ubyte(s[key.off + i]) != name[i].code) return false
        }
        return true
    }

    private fun skipEscape(s: ByteArray, startIdx: Int, n: Int): Int {
        var i = startIdx + 1
        if (i == n) return i
        val next = ubyte(s[i])
        if (next == ']'.code) {
            i++
            while (i < n) {
                val c = ubyte(s[i])
                if (c == 7) return i + 1
                if (c == 27 && i + 1 < n && ubyte(s[i + 1]) == '\\'.code) return i + 2
                i++
            }
            return n
        }
        if (next == '['.code) {
            i++
            while (i < n && ubyte(s[i]) in 0x30..0x3F) i++
            while (i < n && ubyte(s[i]) in 0x20..0x2F) i++
            if (i < n && ubyte(s[i]) in 0x40..0x7E) i++
            return i
        }
        return if (next in 0x20..0x7E) i + 1 else i
    }

    private fun readTag(s: ByteArray, n: Int, start: Int, tag: Tag): HcStatus {
        var i = start + 3
        val limit = if (n - start > HcFormatConstants.MAX_TAG_BYTES) start + HcFormatConstants.MAX_TAG_BYTES else n
        tag.count = 0
        tag.work = 0
        tag.selfClosing = false
        var needsSpace = false
        while (i < limit) {
            val separated = isSpace(ubyte(s[i]))
            while (i < limit && isSpace(ubyte(s[i]))) i++
            if (i == limit) break
            if (ubyte(s[i]) == '>'.code) {
                tag.end = i + 1
                return HcStatus.OK
            }
            if (ubyte(s[i]) == '/'.code) {
                if (i + 1 == limit) {
                    i++
                    break
                }
                if (ubyte(s[i + 1]) == '>'.code) {
                    tag.selfClosing = true
                    tag.end = i + 2
                    return HcStatus.OK
                }
            }
            if ((needsSpace && !separated) || !isKeyStart(ubyte(s[i])) || tag.count == HcFormatConstants.MAX_ATTRS) {
                tag.end = i
                return HcStatus.ERR_MALFORMED
            }
            val keyStartPos = i++
            while (i < limit && isKeyNext(ubyte(s[i]))) i++
            val key = slice(keyStartPos, i)
            if (i == limit) break
            if (ubyte(s[i++]) != '='.code) {
                tag.end = i - 1
                return HcStatus.ERR_MALFORMED
            }
            var duplicate = false
            for (j in 0 until tag.count) {
                val previous = tag.attrs[j]!!.key
                if (key.len == previous.len) {
                    tag.work += key.len
                    if (equalBytes(s, key.off, s, previous.off, key.len)) {
                        duplicate = true
                        break
                    }
                }
            }
            if (i == limit) {
                if (duplicate) {
                    tag.end = n
                    return HcStatus.ERR_MALFORMED
                }
                break
            }
            val quote = ubyte(s[i])
            if (quote != '"'.code && quote != '\''.code) {
                tag.end = i
                return HcStatus.ERR_MALFORMED
            }
            val valueStart = ++i
            var invalid = false
            while (i < limit && ubyte(s[i]) != quote) {
                if (ubyte(s[i]) == 27) invalid = true
                i++
            }
            if (i == limit) {
                if (limit < n || invalid || duplicate) {
                    tag.end = n
                    return HcStatus.ERR_MALFORMED
                }
                break
            }
            val value = slice(valueStart, i++)
            if (invalid || duplicate) {
                tag.end = if (invalid) n else i
                return HcStatus.ERR_MALFORMED
            }
            tag.attrs[tag.count++] = Attr(key, value)
            needsSpace = true
        }
        tag.end = n
        return if (limit == n) HcStatus.ERR_INCOMPLETE else HcStatus.ERR_MALFORMED
    }

    private fun isOpen(s: ByteArray, i: Int, n: Int): Boolean {
        return n - i >= 3 &&
            ubyte(s[i]) == '<'.code &&
            ubyte(s[i + 1]) == 'h'.code &&
            ubyte(s[i + 2]) == 'c'.code &&
            (n - i == 3 ||
                ubyte(s[i + 3]) == '>'.code ||
                ubyte(s[i + 3]) == '/'.code ||
                isSpace(ubyte(s[i + 3])))
    }

    private fun isClose(s: ByteArray, i: Int, n: Int): Boolean =
        n - i >= 5 && equalBytes(s, i, CLOSE_TAG_BYTES, 0, 5)

    private fun skipLiteral(scanner: Scanner): Boolean {
        val s = scanner.bytes
        val i = scanner.pos
        val n = scanner.len
        val c = ubyte(s[i])
        if ((scanner.opts and HcFormatConstants.OPT_IGNORE_ANSI) != 0 && c == 27) {
            scanner.pos = skipEscape(s, i, n)
            return true
        }
        if (scanner.codeRun == 0 && c == '\\'.code && i + 1 < n) {
            val next = ubyte(s[i + 1])
            if (next == '\\'.code || next == '<'.code || next == '`'.code) {
                scanner.pos += 2
                scanner.leading = false
                return true
            }
        }
        if ((scanner.opts and HcFormatConstants.OPT_RESPECT_CODE_SPANS) != 0 && c == '`'.code) {
            var end = i + 1
            while (end < n && ubyte(s[end]) == '`'.code) end++
            val run = end - i
            if (scanner.codeRun == 0) {
                scanner.codeRun = run
            } else if (run == scanner.codeRun || (scanner.codeRun >= 3 && run >= scanner.codeRun)) {
                scanner.codeRun = 0
            }
            scanner.pos = end
            scanner.leading = false
            return true
        }
        if (scanner.codeRun != 0) {
            scanner.pos++
            return true
        }
        return false
    }

    private fun splitSender(s: ByteArray, seg: Segment) {
        var begin = seg.attrFrom.off
        var end = begin + seg.attrFrom.len
        while (begin < end && isSpace(ubyte(s[begin]))) begin++
        while (end > begin && isSpace(ubyte(s[end - 1]))) end--
        var token = begin
        while (token < end && !isSpace(ubyte(s[token]))) token++
        var address = begin
        var slash = begin
        while (slash < token && ubyte(s[slash]) != '/'.code) slash++
        if (slash < token) {
            var valid = slash > begin && slash - begin <= 64 &&
                (isAlpha(ubyte(s[begin])) || isDigit(ubyte(s[begin])))
            var idx = begin
            while (valid && idx < slash) {
                val c = ubyte(s[idx])
                valid = isAlpha(c) || isDigit(c) || c == '.'.code || c == '_'.code || c == '-'.code
                idx++
            }
            if (valid) address = slash + 1
        }
        var valid = token - address >= 2 && ubyte(s[address]) == 't'.code
        var idx = address + 1
        while (valid && idx < token) {
            val c = ubyte(s[idx])
            valid = isDigit(c) || c in 'a'.code..'z'.code
            idx++
        }
        if (valid) {
            if (address != begin) seg.senderMachine = slice(begin, slash)
            seg.senderAddr = slice(begin, token)
            while (token < end && isSpace(ubyte(s[token]))) token++
            if (token < end) seg.senderName = slice(token, end)
        } else if (begin < end) {
            seg.senderName = slice(begin, end)
        }
    }

    private fun assignAttrs(s: ByteArray, tag: Tag, seg: Segment) {
        for (i in 0 until tag.count) {
            val attr = tag.attrs[i]!!
            when {
                keyIs(s, attr.key, "from") -> seg.attrFrom = attr.value
                keyIs(s, attr.key, "to") -> seg.attrTo = attr.value
                keyIs(s, attr.key, "reach") -> seg.attrReach = attr.value
                keyIs(s, attr.key, "kind") -> seg.attrKind = attr.value
            }
        }
        splitSender(s, seg)
        seg.attrCount = tag.count
    }

    private fun noteFailure(scanner: Scanner, status: HcStatus, leading: Boolean) {
        if (scanner.status != HcStatus.ERR_MALFORMED) scanner.status = status
        if (leading) scanner.ambiguousLeading = true
    }

    private fun nextMessage(scanner: Scanner, seg: Segment, outer: Tag): Boolean {
        val s = scanner.bytes
        val n = scanner.len
        while (scanner.pos < n) {
            val start = scanner.pos
            scanner.work++
            if (skipLiteral(scanner)) {
                scanner.work += scanner.pos - start
                continue
            }
            val leading = scanner.leading
            if (!isSpace(ubyte(s[start]))) scanner.leading = false
            if (!isOpen(s, start, n)) {
                scanner.pos++
                continue
            }
            val allowTruncated = leading && (scanner.opts and HcFormatConstants.OPT_ALLOW_TRUNCATED) != 0
            var status = readTag(s, n, start, outer)
            scanner.pos = outer.end
            scanner.work += outer.end - start + outer.work
            if (status != HcStatus.OK && !(status == HcStatus.ERR_INCOMPLETE && allowTruncated)) {
                noteFailure(scanner, status, leading)
                continue
            }
            seg.reset()
            seg.kind = HcFormatConstants.SEG_HC_MESSAGE
            seg.openTag = slice(start, scanner.pos)
            assignAttrs(s, outer, seg)
            if (status == HcStatus.ERR_INCOMPLETE) {
                seg.flags = HcFormatConstants.FLAG_TRUNCATED_TAG
            } else if (outer.selfClosing) {
                seg.flags = HcFormatConstants.FLAG_COMPLETE or HcFormatConstants.FLAG_SELF_CLOSING
            } else {
                val bodyStart = scanner.pos
                var bodyEnd = n
                var depth = 1
                while (scanner.pos < n) {
                    val pos = scanner.pos
                    scanner.work++
                    if (skipLiteral(scanner)) {
                        scanner.work += scanner.pos - pos
                        continue
                    }
                    if (isClose(s, pos, n)) {
                        scanner.pos += 5
                        scanner.work += 5
                        if (--depth == 0) {
                            seg.body = slice(bodyStart, pos)
                            seg.closeTag = slice(pos, scanner.pos)
                            seg.flags = seg.flags or HcFormatConstants.FLAG_COMPLETE
                            break
                        }
                    } else if (allowTruncated && depth == 1 && (n - pos) in 3..4 &&
                        equalBytes(s, pos, CLOSE_TAG_BYTES, 0, n - pos)
                    ) {
                        bodyEnd = pos
                        scanner.pos = n
                        break
                    } else if (isOpen(s, pos, n)) {
                        val inner = Tag()
                        status = readTag(s, n, pos, inner)
                        scanner.work += inner.end - pos + inner.work
                        if (status != HcStatus.OK || depth == HcFormatConstants.MAX_DEPTH) {
                            noteFailure(
                                scanner,
                                if (status == HcStatus.OK) HcStatus.ERR_MALFORMED else status,
                                leading,
                            )
                            scanner.pos = n
                            return false
                        }
                        scanner.pos = inner.end
                        if (!inner.selfClosing) depth++
                        seg.flags = seg.flags or HcFormatConstants.FLAG_NESTED_HC
                    } else {
                        scanner.pos++
                    }
                }
                if (depth != 0) {
                    if (!allowTruncated || depth != 1) {
                        noteFailure(scanner, HcStatus.ERR_INCOMPLETE, leading)
                        return false
                    }
                    seg.body = slice(bodyStart, bodyEnd)
                    seg.flags = seg.flags or HcFormatConstants.FLAG_TRUNCATED_BODY
                }
            }
            seg.raw = slice(start, scanner.pos)
            return true
        }
        return false
    }

    private fun isScalarValid(cp: Int): Boolean =
        cp in 0..0x10FFFF && cp !in 0xD800..0xDFFF

    private fun decodeScalar(s: ByteArray, offset: Int, avail: Int, outWidth: IntArray): Int {
        val c = ubyte(s[offset])
        outWidth[0] = 1
        if (c < 128) return c
        val count: Int
        var cp: Int
        val minimum: Int
        when (c) {
            in 0xC2..0xDF -> { count = 2; cp = c and 31; minimum = 0x80 }
            in 0xE0..0xEF -> { count = 3; cp = c and 15; minimum = 0x800 }
            in 0xF0..0xF4 -> { count = 4; cp = c and 7; minimum = 0x10000 }
            else -> return 0xFFFD
        }
        if (count > avail) return 0xFFFD
        for (i in 1 until count) {
            val b = ubyte(s[offset + i])
            if ((b and 0xC0) != 0x80) return 0xFFFD
            cp = (cp shl 6) or (b and 63)
        }
        if (cp < minimum || !isScalarValid(cp)) return 0xFFFD
        outWidth[0] = count
        return cp
    }

    private fun decodeEntity(s: ByteArray, offset: Int, avail: Int, outWidth: IntArray, outCp: IntArray): Boolean {
        if (avail < 4) return false
        if (ubyte(s[offset + 1]) == '#'.code) {
            var i = 2
            var base = 10
            var value = 0
            if (i < avail) {
                val marker = ubyte(s[offset + i])
                if (marker == 'x'.code || marker == 'X'.code) {
                    i++
                    base = 16
                }
            }
            val first = i
            var overflowed = false
            while (i < avail && ubyte(s[offset + i]) != ';'.code) {
                val c = ubyte(s[offset + i])
                val d = when {
                    isDigit(c) -> c - '0'.code
                    c in 'a'.code..'f'.code -> c - 'a'.code + 10
                    c in 'A'.code..'F'.code -> c - 'A'.code + 10
                    else -> return false
                }
                if (d >= base) return false
                if (value > (0x10FFFF - d) / base) overflowed = true
                if (!overflowed) value = value * base + d
                i++
            }
            if (i == avail || i == first || overflowed || !isScalarValid(value)) return false
            outWidth[0] = i + 1
            outCp[0] = value
            return true
        }
        for ((bytes, cp) in ENTITY_NAMES) {
            if (avail >= bytes.size && equalBytes(s, offset, bytes, 0, bytes.size)) {
                outWidth[0] = bytes.size
                outCp[0] = cp
                return true
            }
        }
        return false
    }

    private fun writeScalar(writer: Writer, codePoint: Int) {
        var cp = codePoint
        if (cp < 0x20 || cp in 0x7F..0x9F || cp in 0x202A..0x202E || cp in 0x2066..0x2069) return
        val bytes = ByteArray(4)
        val count: Int
        if (cp < 0x80) {
            count = 1
            bytes[0] = cp.toByte()
        } else {
            count = when {
                cp < 0x800 -> 2
                cp < 0x10000 -> 3
                else -> 4
            }
            for (i in count - 1 downTo 1) {
                bytes[i] = (0x80 or (cp and 63)).toByte()
                cp = cp ushr 6
            }
            val lead = when (count) {
                2 -> 0xC0
                3 -> 0xE0
                else -> 0xF0
            }
            bytes[0] = (lead or cp).toByte()
        }
        writer.writeBytes(bytes, count)
    }

    private fun clean(writer: Writer, s: ByteArray, span: Slice) {
        val end = span.off + span.len
        val width = IntArray(1)
        val cpArr = IntArray(1)
        var i = span.off
        while (i < end) {
            if (ubyte(s[i]) == 27) {
                i = skipEscape(s, i, end)
                continue
            }
            val cp = if (ubyte(s[i]) == '&'.code && decodeEntity(s, i, end - i, width, cpArr)) {
                cpArr[0]
            } else {
                decodeScalar(s, i, end - i, width)
            }
            writeScalar(writer, cp)
            i += width[0]
        }
    }
}
