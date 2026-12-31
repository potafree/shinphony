import Foundation

public enum JSONValue: Sendable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let value): return value
        case .double(let value): return Int(value)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }

    public static func parse(_ data: Data) throws -> JSONValue {
        let raw = try JSONSerialization.jsonObject(with: data)
        return convert(raw)
    }

    static func convert(_ raw: Any) -> JSONValue {
        switch raw {
        case let value as String:
            return .string(value)
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() { return .bool(value.boolValue) }
            let double = value.doubleValue
            if double == Double(value.intValue) && abs(double) < 9_007_199_254_740_992 {
                return .int(value.intValue)
            }
            return .double(double)
        case let value as Bool:
            return .bool(value)
        case let value as [String: Any]:
            return .object(value.mapValues(convert))
        case let value as [Any]:
            return .array(value.map(convert))
        case is NSNull:
            return .null
        default:
            return .null
        }
    }

    public var foundationValue: Any {
        switch self {
        case .string(let value): return value
        case .int(let value): return value
        case .double(let value): return value
        case .bool(let value): return value
        case .null: return NSNull()
        case .array(let value): return value.map { $0.foundationValue }
        case .object(let value): return value.mapValues { $0.foundationValue }
        }
    }

    public func encodedData(sortedKeys: Bool = true, pretty: Bool = false) throws -> Data {
        var options: JSONSerialization.WritingOptions = []
        if sortedKeys { options.insert(.sortedKeys) }
        if pretty { options.insert(.prettyPrinted) }
        return try JSONSerialization.data(withJSONObject: foundationValue, options: options)
    }
}
