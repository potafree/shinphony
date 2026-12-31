import CHcMessage

public struct HcMessageSummary: Equatable, Sendable {
    public let isHc: Bool
    public let sender: String
    public let body: String
    public let reach: String
    public let isTruncated: Bool
}

public struct HcParsedMessage: Equatable, Sendable {
    public let raw: String
    public let summary: HcMessageSummary

    public var sender: String { summary.sender }
    public var body: String { summary.body }
    public var reach: String { summary.reach }
}

public enum HcDocumentSegment: Equatable, Sendable {
    case plain(String)
    case hcMessage(HcParsedMessage)
}

public struct HcFormatOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let ignoreANSI = Self(rawValue: UInt32(CHC_OPT_IGNORE_ANSI))
    public static let respectCodeSpans = Self(rawValue: UInt32(CHC_OPT_RESPECT_CODE_SPANS))
    public static let allowTruncated = Self(rawValue: UInt32(CHC_OPT_ALLOW_TRUNCATED))
    public static let standard: Self = [.ignoreANSI, .respectCodeSpans]
}

public enum HcMessageFormatter {
    private static let maxOutputBytes = 64 * 1024
    private static let maxDocumentBytes = 256 * 1024
    private static let maxDocumentSegments = 512
    private static let maxDocumentAttributes = 4096

    /// Summary buffers are bounded independently of the source length.
    /// All three strings are untrusted display text.
    public static func summarize(
        _ text: String, options: HcFormatOptions = .standard,
        maxSenderBytes: Int = 256, maxBodyBytes: Int = 4096, maxReachBytes: Int = 512
    ) -> HcMessageSummary {
        let senderCapacity = max(0, min(maxSenderBytes, maxOutputBytes)) + 1
        let bodyCapacity = max(0, min(maxBodyBytes, maxOutputBytes)) + 1
        let reachCapacity = max(0, min(maxReachBytes, maxOutputBytes)) + 1
        var source = text
        return source.withUTF8 { utf8 in
            let input = UnsafeRawBufferPointer(utf8).bindMemory(to: CChar.self)
            return withUnsafeTemporaryAllocation(of: CChar.self, capacity: senderCapacity) { sender in
                withUnsafeTemporaryAllocation(of: CChar.self, capacity: bodyCapacity) { body in
                    withUnsafeTemporaryAllocation(of: CChar.self, capacity: reachCapacity) { reach in
                        let result = chc_format_summary(
                            input.baseAddress, input.count, options.rawValue,
                            sender.baseAddress, sender.count, body.baseAddress, body.count,
                            reach.baseAddress, reach.count
                        )
                        let flags = UInt32(CHC_FLAG_TRUNCATED_BODY | CHC_FLAG_TRUNCATED_TAG)
                        return HcMessageSummary(
                            isHc: result.is_hc != 0,
                            sender: copy(sender, count: result.written_sender_len),
                            body: copy(body, count: result.written_body_len),
                            reach: copy(reach, count: result.written_reach_len),
                            isTruncated: result.flags & flags != 0 || result.status == CHC_ERR_CAP_EXCEEDED
                                || result.status == CHC_ERR_INPUT_TOO_LARGE
                        )
                    }
                }
            }
        }
    }

    /// Reader mode needs a fully recognized document. On capacity or syntax
    /// ambiguity, preserve the original string as one selectable plain span.
    public static func parseDocument(
        _ text: String, options: HcFormatOptions = .standard,
        maxSegments: Int = 512, maxBytes: Int = 256 * 1024
    ) -> [HcDocumentSegment] {
        let byteLimit = max(0, min(maxBytes, maxDocumentBytes))
        let segmentLimit = max(0, min(maxSegments, maxDocumentSegments))
        guard text.utf8.count <= byteLimit, segmentLimit > 0 else { return [.plain(text)] }

        var source = text
        return source.withUTF8 { bytes in
            let input = UnsafeRawBufferPointer(bytes).bindMemory(to: CChar.self)
            // A minimum message is five bytes; adjacent plain spans can
            // double that count. Attribute storage remains independently capped.
            let segmentCapacity = min(segmentLimit, bytes.count / 2 + 1)
            let attributeCapacity = min(maxDocumentAttributes, bytes.count / 4)
            var segments = Array(repeating: CHcSegment(), count: segmentCapacity)
            var attrs = Array(repeating: CHcAttr(), count: attributeCapacity)
            let readerOptions = options.subtracting(.allowTruncated)
            let stats = chc_parse_document(
                input.baseAddress, input.count, readerOptions.rawValue,
                &segments, UInt32(segments.count), &attrs, UInt32(attrs.count)
            )
            guard stats.status == CHC_OK, stats.stored_segment_count == stats.required_segment_count,
                  stats.stored_segment_count <= segments.count else { return [.plain(text)] }
            var output: [HcDocumentSegment] = []
            output.reserveCapacity(Int(stats.stored_segment_count))
            var end = 0
            for segment in segments.prefix(Int(stats.stored_segment_count)) {
                let start = Int(segment.raw.off)
                let count = Int(segment.raw.len)
                guard start == end, start <= bytes.count, count <= bytes.count - start else {
                    return [.plain(text)]
                }
                end = start + count
                let raw = String(decoding: bytes[start..<end], as: UTF8.self)
                switch segment.kind {
                case UInt32(CHC_SEG_PLAIN):
                    output.append(.plain(raw))
                case UInt32(CHC_SEG_HC_MESSAGE):
                    let summary = summarize(raw, options: readerOptions,
                                            maxSenderBytes: Int(segment.open_tag.len) + 3,
                                            maxBodyBytes: Int(segment.body.len),
                                            maxReachBytes: Int(segment.attr_reach.len))
                    guard summary.isHc, !summary.isTruncated else { return [.plain(text)] }
                    output.append(.hcMessage(HcParsedMessage(raw: raw, summary: summary)))
                default:
                    return [.plain(text)]
                }
            }
            return end == bytes.count ? output : [.plain(text)]
        }
    }

    private static func copy(_ buffer: UnsafeMutableBufferPointer<CChar>, count: Int) -> String {
        guard count > 0, count < buffer.count else { return "" }
        let bytes = UnsafeRawBufferPointer(start: buffer.baseAddress, count: count)
        return String(decoding: bytes.bindMemory(to: UInt8.self), as: UTF8.self)
    }
}
