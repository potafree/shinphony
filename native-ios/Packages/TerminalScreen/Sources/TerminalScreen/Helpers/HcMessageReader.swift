import Foundation
import ShinHcFormat

/// The raw selection remains the source of truth for copying.
struct HcMessageReader {
    let original: String
    let segments: [HcDocumentSegment]

    init(_ text: String) {
        original = text
        segments = HcMessageFormatter.parseDocument(text)
    }

    var messages: [HcParsedMessage] {
        segments.compactMap { if case let .hcMessage(message) = $0 { return message }; return nil }
    }

    var body: String {
        segments.map {
            switch $0 {
            case let .plain(text): return text
            case let .hcMessage(message): return message.body
            }
        }.joined()
    }

    var formatted: String {
        segments.map {
            switch $0 {
            case let .plain(text): return text
            case let .hcMessage(message):
                return message.sender.isEmpty ? message.body : message.sender + "\n" + message.body
            }
        }.joined()
    }
}
