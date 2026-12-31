import CryptoKit
import Foundation
import ShinModels

/// Base64url without padding, as the pairing protocol writes every binary field.
public enum PairEncoding {
    public static func base64<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Decodes canonical base64url of at most `limit` characters; anything else is `nil`.
    static func decode(_ value: String, limit: Int) -> [UInt8]? {
        guard value.count <= limit, !value.isEmpty,
              value.unicodeScalars.allSatisfy({ urlAlphabet.contains($0) })
        else { return nil }
        var standard = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.count % 4) % 4)
        guard let data = Data(base64Encoded: standard) else { return nil }
        let bytes = [UInt8](data)
        return base64(bytes) == value ? bytes : nil
    }

    /// `base64url(SHA-256(utf8(value)))`.
    public static func hash(_ value: String) -> String {
        base64(SHA256.hash(data: Data(value.utf8)))
    }

    static func hmac(key: [UInt8], _ message: String) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key)))
    }

    static func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for index in a.indices { difference |= a[index] ^ b[index] }
        return difference == 0
    }

    private static let urlAlphabet = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
}

/// JSON text written byte for byte as Dart's `jsonEncode` writes it, because the pairing MAC covers the text.
enum PairJSON {
    static func encode(_ value: JSONValue) -> String {
        switch value {
        case .null: return "null"
        case let .bool(flag): return flag ? "true" : "false"
        case let .int(number): return String(number)
        case let .double(number): return number == number.rounded() && abs(number) < 1e21 ? String(format: "%.1f", number) : String(number)
        case let .string(text): return quote(text)
        case let .array(values): return "[" + values.map(encode).joined(separator: ",") + "]"
        case let .object(fields): return "{" + fields.keys.sorted().map { quote($0) + ":" + encode(fields[$0]!) }.joined(separator: ",") + "}"
        }
    }

    static func quote(_ text: String) -> String {
        var out = "\""
        for unit in text.unicodeScalars {
            switch unit {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{8}": out += "\\b"
            case "\u{c}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case let scalar where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(unit)
            }
        }
        return out + "\""
    }

    static func parse(_ text: String) -> JSONValue? {
        try? JSONValue(parsingJSON: text)
    }
}
