import Foundation

/// One value as `shared_preferences` stores it in `UserDefaults`: String, NSNumber (bool, int, double) or a string list.
/// `data` is the legacy Shinterm shape; `unsupported` names any other stored type so it can be reported, never rewritten.
public enum DefaultsValue: Equatable, Sendable {
    case string(String)
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case stringList([String])
    case data(Data)
    case unsupported(String)

    public var kind: DefaultsKind? {
        switch self {
        case .string: return .string
        case .bool: return .bool
        case .int: return .int
        case .double: return .double
        case .stringList: return .stringList
        case .data, .unsupported: return nil
        }
    }

    public init(propertyList object: Any) {
        switch object {
        case let string as String:
            self = .string(string)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if CFNumberIsFloatType(number) {
                self = .double(number.doubleValue)
            } else {
                self = .int(number.int64Value)
            }
        case let data as Data:
            self = .data(data)
        case let array as [Any]:
            let strings = array.compactMap { $0 as? String }
            self = strings.count == array.count ? .stringList(strings) : .unsupported("array")
        default:
            self = .unsupported(String(describing: type(of: object)))
        }
    }

    public var propertyList: Any? {
        switch self {
        case let .string(value): return value
        case let .bool(value): return NSNumber(value: value)
        case let .int(value): return NSNumber(value: value)
        case let .double(value): return NSNumber(value: value)
        case let .stringList(value): return value
        case let .data(value): return value
        case .unsupported: return nil
        }
    }
}

/// The stored type a key is written with, matching the `shared_preferences` setter the Flutter app uses.
public enum DefaultsKind: String, Equatable, Sendable, CaseIterable {
    case string
    case bool
    case int
    case double
    case stringList
}
