import Foundation

public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public var objectValue: [String: JSONValue]? {
        if case let .object(value) = self { return value }
        return nil
    }
}

extension JSONValue: Codable {
    // NOTE (FU-391): a Decoder container cannot tell the JSON tokens `86400` and `86400.0`
    // apart — both decode as Int and as Double on this toolchain, and Decimal normalizes
    // both the same way. So this conformance is best-effort: fractional numbers become
    // `.double`, integral ones `.int`, and an integral `.double` encodes back as integer
    // text. Code that must preserve the number kind (Shinterm-era dates, see
    // `init(parsingJSON:)`) has to go through the lexical text API below instead.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .int(value):
            try container.encode(value)
        case let .double(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        }
    }
}

extension JSONValue {
    /// Parses JSON text keeping the number kind written in the text, like Dart's `jsonDecode`:
    /// `86400` → `.int`, `86400.0` / `1.5` / `1e3` → `.double`. `JSONSerialization` preserves
    /// that distinction (`CFNumberIsFloatType`); `JSONDecoder` containers do not (see above).
    /// This is the path for Shinterm-era data, whose `createdAt` is a fractional
    /// reference-date number that must not collapse into an epoch-millis int.
    public init(parsingJSON text: String) throws {
        let raw = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.allowFragments])
        self = try JSONValue(serialized: raw)
    }

    private init(serialized raw: Any) throws {
        switch raw {
        case is NSNull:
            self = .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if CFNumberIsFloatType(number) {
                self = .double(number.doubleValue)
            } else if String(cString: number.objCType) == "Q" {
                // Unsigned 64-bit integer: keep it exact while it fits in Int.
                self = number.uint64Value <= UInt64(Int.max) ? .int(Int(number.uint64Value)) : .double(number.doubleValue)
            } else {
                self = .int(Int(number.int64Value))
            }
        case let string as String:
            self = .string(string)
        case let array as [Any]:
            self = .array(try array.map { try JSONValue(serialized: $0) })
        case let object as [String: Any]:
            self = .object(try object.mapValues { try JSONValue(serialized: $0) })
        default:
            throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: [], debugDescription: "unsupported JSON value"))
        }
    }

    /// Serializes to JSON text preserving the number kind: an integral `.double` is written
    /// with a fraction (`86400.0`), so parsing the result back yields the same `JSONValue`
    /// (unlike `JSONEncoder`, which writes integral doubles as integer text).
    public func jsonString() throws -> String {
        switch self {
        case .null:
            return "null"
        case let .bool(value):
            return value ? "true" : "false"
        case let .int(value):
            return String(value)
        case let .double(value):
            guard value.isFinite else {
                throw EncodingError.invalidValue(value, EncodingError.Context(codingPath: [], debugDescription: "non-finite JSON number"))
            }
            // Swift's shortest round-trip description is valid JSON and keeps `.0`
            // on integral values ("86400.0", "1e+20", "-0.0").
            return String(describing: value)
        case let .string(value):
            return try JSONValue.escaped(value)
        case let .array(values):
            return "[" + (try values.map { try $0.jsonString() }).joined(separator: ",") + "]"
        case let .object(fields):
            let entries = try fields.keys.sorted().map { key in
                try JSONValue.escaped(key) + ":" + fields[key]!.jsonString()
            }
            return "{" + entries.joined(separator: ",") + "}"
        }
    }

    private static func escaped(_ string: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: [string])
        let text = String(decoding: data, as: UTF8.self)
        return String(text.dropFirst().dropLast())
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    func stringValue(_ key: String) -> String? {
        if case let .string(value) = self[key] { return value }
        return nil
    }

    func intValue(_ key: String, fallback: Int) -> Int {
        switch self[key] {
        case let .int(value):
            return value
        case let .double(value):
            return Int(value)
        case let .string(value):
            return Int(value) ?? fallback
        default:
            return fallback
        }
    }

    func boolIsTrue(_ key: String) -> Bool {
        if case let .bool(true) = self[key] { return true }
        return false
    }

    func boolValue(_ key: String, default fallback: Bool) -> Bool {
        if case let .bool(value) = self[key] { return value }
        return fallback
    }

    func dateValue(_ key: String) -> Date? {
        switch self[key] {
        case let .string(value):
            return parseISODate(value)
        case let .int(value):
            return Date(timeIntervalSince1970: TimeInterval(value) / 1000)
        case let .double(value):
            if abs(value) < 10_000_000_000 {
                return Date(timeIntervalSinceReferenceDate: TimeInterval(value))
            }
            return Date(timeIntervalSince1970: TimeInterval(Int(value)) / 1000)
        default:
            return nil
        }
    }

    func objectField(_ key: String) -> [String: JSONValue]? {
        if case let .object(value) = self[key] { return value }
        return nil
    }

    func arrayField(_ key: String) -> [JSONValue] {
        if case let .array(value) = self[key] { return value }
        return []
    }

    func unknownFields(knownKeys: Set<String>) -> [String: JSONValue] {
        filter { !knownKeys.contains($0.key) }
    }
}

func parseISODate(_ value: String) -> Date? {
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: value) { return date }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    if let date = plain.date(from: value) { return date }
    let local = DateFormatter()
    local.locale = Locale(identifier: "en_US_POSIX")
    local.timeZone = TimeZone.current
    for pattern in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss"] {
        local.dateFormat = pattern
        if let date = local.date(from: value) { return date }
    }
    return nil
}

func isoString(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    return formatter.string(from: date)
}

func formatSshAddressHost(_ host: String) -> String {
    let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") { return trimmed }
    return trimmed.contains(":") ? "[\(trimmed)]" : trimmed
}

func blankToNull(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
    return trimmed
}

func trimmedRequired(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
}

func newUUIDString() -> String {
    UUID().uuidString.lowercased()
}

func matchesRegex(_ pattern: String, _ value: String) -> Bool {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
    let range = NSRange(value.startIndex..., in: value)
    return regex.firstMatch(in: value, range: range) != nil
}
