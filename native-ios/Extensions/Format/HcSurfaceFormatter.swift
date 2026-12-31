import CHcMessage
import Foundation

/// Fixed scratch for short system surfaces. Keep the C parser in the extension executable;
/// no document segments, reach display, or dynamic framework is needed.
public struct HcSurfaceText {
  public let body: String
  public let sender: String?
  public let isMessage: Bool

  public static func format(_ text: String) -> Self {
    // Plain previews keep their spelling, including literal entities.
    guard hasTag(text, prefix: "<hc") || hasTag(text, prefix: "</hc") else {
      return Self(body: text, sender: nil, isMessage: false)
    }

    var source = text
    return source.withUTF8 { bytes in
      let input = UnsafeRawBufferPointer(bytes).bindMemory(to: CChar.self)
      return withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(CHC_MAX_TAG_BYTES) + 1) { sender in
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: 8193) { body in
          let result = chc_format_summary(
            input.baseAddress, input.count, UInt32(CHC_OPT_ALLOW_TRUNCATED | CHC_OPT_IGNORE_ANSI),
            sender.baseAddress, sender.count, body.baseAddress, body.count, nil, 0
          )
          guard result.is_hc != 0, result.status == CHC_OK || result.status == CHC_ERR_CAP_EXCEEDED else {
            // The surface knows this is an HC preview. A malformed envelope cannot
            // supply trusted display fields; the caller still delivers routing and status.
            return Self(body: "", sender: nil, isMessage: true)
          }
          let attribution = copy(sender, count: result.written_sender_len)
            .trimmingCharacters(in: .whitespacesAndNewlines)
          return Self(body: copy(body, count: result.written_body_len),
                      sender: result.written_sender_len == result.required_sender_len && !attribution.isEmpty
                        ? attribution : nil, isMessage: true)
        }
      }
    }
  }

  private static func copy(_ buffer: UnsafeMutableBufferPointer<CChar>, count: Int) -> String {
    guard count > 0, count < buffer.count else { return "" }
    let bytes = UnsafeRawBufferPointer(start: buffer.baseAddress, count: count)
    return String(decoding: bytes.bindMemory(to: UInt8.self), as: UTF8.self)
  }

  /// Match the HC tag delimiter, including a preview truncated immediately after "hc".
  private static func hasTag(_ text: String, prefix: String) -> Bool {
    var start = text.startIndex
    while let range = text.range(of: prefix, options: .literal, range: start..<text.endIndex) {
      let end = range.upperBound
      if end == text.endIndex || text[end].isWhitespace || text[end] == ">" || text[end] == "/" {
        return true
      }
      start = end
    }
    return false
  }
}
