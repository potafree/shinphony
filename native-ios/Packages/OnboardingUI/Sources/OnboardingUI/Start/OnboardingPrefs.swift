import Foundation
import ShinStore

/// The onboarding moments live in per-install key/value storage (UserDefaults in the app): a
/// reinstall clears them, which is what "once per install" means (ON8, ON13). Keys and value types
/// match the Flutter app's SharedPreferences, so the meaning of every stored moment is unchanged.
public protocol OnboardingPrefs: AnyObject {
    func bool(_ key: String) -> Bool?
    func int(_ key: String) -> Int?
    func string(_ key: String) -> String?
    func set(_ value: Bool, for key: String)
    func set(_ value: Int, for key: String)
    func set(_ value: String, for key: String)
    func remove(_ key: String)
    /// Every key currently stored (tests read the getting-started ticks).
    var keys: [String] { get }
}

/// In-memory prefs: host tests, the onboarding lab and previews. `clear()` is a reinstall.
public final class MemoryOnboardingPrefs: OnboardingPrefs {
    public private(set) var values: [String: Any]

    public init(_ values: [String: Any] = [:]) { self.values = values }

    public func bool(_ key: String) -> Bool? { values[key] as? Bool }
    public func int(_ key: String) -> Int? { values[key] as? Int }
    public func string(_ key: String) -> String? { values[key] as? String }
    public func set(_ value: Bool, for key: String) { values[key] = value }
    public func set(_ value: Int, for key: String) { values[key] = value }
    public func set(_ value: String, for key: String) { values[key] = value }
    public func remove(_ key: String) { values[key] = nil }
    public var keys: [String] { Array(values.keys) }

    /// The app was deleted and installed again.
    public func clear() { values = [:] }
}

/// UserDefaults-backed prefs for the app (NR-99 wires it). Typed reads only return a value of
/// the stored type, as SharedPreferences did.
public final class UserDefaultsOnboardingPrefs: OnboardingPrefs {
    private let defaults: UserDefaults
    private let prefix: String

    public init(defaults: UserDefaults = .standard, prefix: String = DefaultsNamespace.prefix) {
        self.defaults = defaults
        self.prefix = prefix
    }

    public func bool(_ key: String) -> Bool? {
        guard let number = defaults.object(forKey: prefix + key) as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    public func int(_ key: String) -> Int? {
        guard let number = defaults.object(forKey: prefix + key) as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.intValue
    }

    public func string(_ key: String) -> String? { defaults.object(forKey: prefix + key) as? String }
    public func set(_ value: Bool, for key: String) { defaults.set(value, forKey: prefix + key) }
    public func set(_ value: Int, for key: String) { defaults.set(value, forKey: prefix + key) }
    public func set(_ value: String, for key: String) { defaults.set(value, forKey: prefix + key) }
    public func remove(_ key: String) { defaults.removeObject(forKey: prefix + key) }

    /// The logical keys (U30's names), never the stored `flutter.` names.
    public var keys: [String] {
        defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
    }
}

/// Dates are stored as milliseconds since the epoch (the Flutter format).
enum OnboardingMillis {
    static func from(_ date: Date) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded(.down)) }
    static func date(_ ms: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }
}
