import Foundation

enum JSONAny {
    static func string(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let ns = value as? NSString { return ns as String }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, !isBool(number) else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double == double.rounded(),
              double >= Double(Int.min), double <= Double(Int.max)
        else { return nil }
        return number.intValue
    }

    static func bool(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber, isBool(number) {
            return number.boolValue
        }
        return nil
    }

    static func dict(_ value: Any?) -> [String: Any]? {
        if let dict = value as? [String: Any] { return dict }
        if let dict = value as? NSDictionary {
            var out: [String: Any] = [:]
            for (key, element) in dict {
                if let key = key as? String { out[key] = element }
            }
            return out
        }
        return nil
    }

    static func array(_ value: Any?) -> [Any]? {
        if let array = value as? [Any] { return array }
        return nil
    }

    private static func isBool(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}

func matchesPattern(_ value: String, _ pattern: String) -> Bool {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
    let range = NSRange(value.startIndex..., in: value)
    return regex.firstMatch(in: value, range: range)?.range == range
}
