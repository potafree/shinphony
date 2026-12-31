import Foundation
import ShinModels

/// The data groups of data_migration.md §2 (U1–U33).
public enum DefaultsGroup: String, Equatable, Sendable, CaseIterable {
    case u01 = "U01", u02 = "U02", u03 = "U03", u04 = "U04", u05 = "U05", u06 = "U06", u07 = "U07", u08 = "U08"
    case u09 = "U09", u10 = "U10", u11 = "U11", u12 = "U12", u13 = "U13", u14 = "U14", u15 = "U15", u16 = "U16"
    case u17 = "U17", u18 = "U18", u19 = "U19", u20 = "U20", u21 = "U21", u22 = "U22", u23 = "U23", u24 = "U24"
    case u25 = "U25", u26 = "U26", u27 = "U27", u28 = "U28", u29 = "U29", u30 = "U30", u31 = "U31", u32 = "U32"
    case u33 = "U33"
}

/// Turns one stored value into a typed value and back, in the shape the Flutter app writes.
public struct DefaultsCodec<Value: Sendable>: Sendable {
    public let kind: DefaultsKind
    let decode: @Sendable (DefaultsValue) throws -> Value
    let encode: @Sendable (Value) throws -> DefaultsValue

    public init(
        kind: DefaultsKind,
        decode: @escaping @Sendable (DefaultsValue) throws -> Value,
        encode: @escaping @Sendable (Value) throws -> DefaultsValue
    ) {
        self.kind = kind
        self.decode = decode
        self.encode = encode
    }

    public func mapping<Other: Sendable>(
        decode outward: @escaping @Sendable (Value) throws -> Other,
        encode inward: @escaping @Sendable (Other) throws -> Value
    ) -> DefaultsCodec<Other> {
        let decode = self.decode
        let encode = self.encode
        return DefaultsCodec<Other>(
            kind: kind,
            decode: { try outward(decode($0)) },
            encode: { try encode(inward($0)) }
        )
    }
}

public enum JSONShape: Sendable {
    case object
    case array
}

extension MigrationProblem: Error {}

extension DefaultsCodec where Value == String {
    public static var string: DefaultsCodec<String> {
        DefaultsCodec(kind: .string, decode: { stored in
            guard case let .string(value) = stored else { throw MigrationProblem.wrongType(expected: .string) }
            return value
        }, encode: { .string($0) })
    }

    public static var nonEmptyString: DefaultsCodec<String> {
        string.mapping(decode: { value in
            guard !value.isEmpty else { throw MigrationProblem.empty }
            return value
        }, encode: { $0 })
    }

    public static func oneOf(_ names: Set<String>) -> DefaultsCodec<String> {
        nonEmptyString.mapping(decode: { value in
            guard names.contains(value) else { throw MigrationProblem.malformed }
            return value
        }, encode: { $0 })
    }
}

extension DefaultsCodec where Value == Bool {
    public static var bool: DefaultsCodec<Bool> {
        DefaultsCodec(kind: .bool, decode: { stored in
            guard case let .bool(value) = stored else { throw MigrationProblem.wrongType(expected: .bool) }
            return value
        }, encode: { .bool($0) })
    }
}

extension DefaultsCodec where Value == Int64 {
    public static var int: DefaultsCodec<Int64> {
        DefaultsCodec(kind: .int, decode: { stored in
            guard case let .int(value) = stored else { throw MigrationProblem.wrongType(expected: .int) }
            return value
        }, encode: { .int($0) })
    }
}

extension DefaultsCodec where Value == [String] {
    public static var stringList: DefaultsCodec<[String]> {
        DefaultsCodec(kind: .stringList, decode: { stored in
            guard case let .stringList(value) = stored else { throw MigrationProblem.wrongType(expected: .stringList) }
            return value
        }, encode: { .stringList($0) })
    }
}

extension DefaultsCodec where Value: Codable {
    public static func json(_ shape: JSONShape) -> DefaultsCodec<Value> {
        DefaultsCodec<String>.string.mapping(decode: { text in
            let data = try JSONText.validated(text, shape: shape)
            do {
                return try JSONDecoder().decode(Value.self, from: data)
            } catch {
                throw MigrationProblem.malformed
            }
        }, encode: { value in
            try JSONText.encode(value)
        })
    }
}

enum JSONText {
    static func validated(_ text: String, shape: JSONShape) throws -> Data {
        guard !text.isEmpty else { throw MigrationProblem.empty }
        let data = Data(text.utf8)
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw MigrationProblem.malformed
        }
        switch shape {
        case .object where object is [String: Any]: return data
        case .array where object is [Any]: return data
        default: throw MigrationProblem.malformed
        }
    }

    static func encode<Model: Encodable>(_ value: Model) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else {
            throw DefaultsStoreError.encodingFailed(String(describing: Model.self))
        }
        return text
    }
}

/// One concrete key, named without the `flutter.` prefix the Flutter plugin adds.
/// The stored-key namespace of the Flutter app's `shared_preferences` data (data_migration.md §2).
public enum DefaultsNamespace {
    /// `shared_preferences` keeps every key under this prefix on iOS; U30, U33 and U22 keys are read and written
    /// under it by every store that does not go through this package.
    public static let prefix = "flutter."
}

public struct DefaultsKey<Value: Sendable>: Sendable {
    public static var storagePrefix: String { DefaultsNamespace.prefix }

    public let name: String
    public let group: DefaultsGroup
    public let codec: DefaultsCodec<Value>

    public init(_ name: String, _ group: DefaultsGroup, _ codec: DefaultsCodec<Value>) {
        self.name = name
        self.group = group
        self.codec = codec
    }

    public var storedName: String { Self.storagePrefix + name }
}

/// Keys that share a prefix and differ by an id (`ssh.hardwareMigration.v1.<id>` and the like).
public struct DefaultsFamily<Value: Sendable>: Sendable {
    public let prefix: String
    public let group: DefaultsGroup
    public let codec: DefaultsCodec<Value>

    public init(_ prefix: String, _ group: DefaultsGroup, _ codec: DefaultsCodec<Value>) {
        self.prefix = prefix
        self.group = group
        self.codec = codec
    }

    public func key(_ suffix: String) -> DefaultsKey<Value> {
        DefaultsKey(prefix + suffix, group, codec)
    }

    public func suffix(ofStoredName storedName: String) -> String? {
        let full = DefaultsKey<Value>.storagePrefix + prefix
        guard storedName.hasPrefix(full), storedName.count > full.count else { return nil }
        return String(storedName.dropFirst(full.count))
    }
}
