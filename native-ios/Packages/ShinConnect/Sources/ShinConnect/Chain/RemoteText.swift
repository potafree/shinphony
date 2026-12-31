import Foundation

/// Text that came from a remote host (ssh's stderr, a server message), cleaned for display: escape sequences,
/// control and invisible characters removed, whitespace collapsed, bounded.
public enum RemoteText: Sendable, Hashable {
    case readable(String)
    /// More than a quarter of the input was control bytes or replacement characters.
    case unreadable

    public init(_ text: String, max: Int = 160) {
        let stripped = Self.stripEscapes(text)
        var unreadable = 0
        var total = 0
        var out = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in stripped.unicodeScalars {
            total += 1
            let value = scalar.value
            if value == 0x20 || value == 0x09 || value == 0x0a || value == 0x0d {
                pendingSpace = !out.isEmpty
                continue
            }
            let control = value < 0x20 || (value >= 0x7f && value < 0xa0)
            let replacement = value == 0xfffd || (value >= 0xe000 && value <= 0xf8ff)
            if control || replacement {
                unreadable += 1
                continue
            }
            let invisible = (0x200b...0x200f).contains(value) || (0x202a...0x202e).contains(value)
                || (0x2066...0x2069).contains(value) || value == 0xfeff
            if invisible { continue }
            if pendingSpace { out.append(" ") }
            pendingSpace = false
            out.append(scalar)
        }
        if total > 0 && (out.isEmpty || unreadable * 4 > total) {
            self = .unreadable
            return
        }
        guard out.count > max else {
            self = .readable(String(out))
            return
        }
        self = .readable(String(String.UnicodeScalarView(out.prefix(max - 1))) + "…")
    }

    private static func stripEscapes(_ text: String) -> String {
        var result = text
        for pattern in [#"\x1b\[[0-9;?]*[ -/]*[@-~]"#, #"\x1b\][^\x07\x1b]*(\x07|\x1b\\)?"#] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            result = regex.stringByReplacingMatches(
                in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "")
        }
        return result
    }
}
