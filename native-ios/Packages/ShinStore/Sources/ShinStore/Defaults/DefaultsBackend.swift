import Foundation

/// Raw access to the stored values, by full stored key (with the `flutter.` prefix).
/// Every mutation needs a `MigrationReceipt`.
public protocol DefaultsBackend: Sendable {
    func value(forKey key: String) async -> DefaultsValue?
    func storedKeys() async -> [String]
    func set(_ value: DefaultsValue, forKey key: String, receipt: MigrationReceipt) async
    func removeValue(forKey key: String, receipt: MigrationReceipt) async
}

/// `UserDefaults` as the Flutter app's `shared_preferences` plugin uses it.
public actor UserDefaultsBackend: DefaultsBackend {
    private let defaults: UserDefaults

    public init(suiteName: String? = nil) {
        defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    public func value(forKey key: String) async -> DefaultsValue? {
        defaults.object(forKey: key).map(DefaultsValue.init(propertyList:))
    }

    public func storedKeys() async -> [String] {
        Array(defaults.dictionaryRepresentation().keys)
    }

    public func set(_ value: DefaultsValue, forKey key: String, receipt: MigrationReceipt) async {
        guard let object = value.propertyList else { return }
        defaults.set(object, forKey: key)
    }

    public func removeValue(forKey key: String, receipt: MigrationReceipt) async {
        defaults.removeObject(forKey: key)
    }
}

/// An in-memory backend that counts mutations, for tests and previews.
public actor InMemoryDefaultsBackend: DefaultsBackend {
    private var values: [String: DefaultsValue]
    public private(set) var mutationCount = 0

    public init(values: [String: DefaultsValue] = [:]) {
        self.values = values
    }

    public func value(forKey key: String) -> DefaultsValue? {
        values[key]
    }

    public func storedKeys() -> [String] {
        Array(values.keys)
    }

    public func snapshot() -> [String: DefaultsValue] {
        values
    }

    public func set(_ value: DefaultsValue, forKey key: String, receipt: MigrationReceipt) {
        mutationCount += 1
        values[key] = value
    }

    public func removeValue(forKey key: String, receipt: MigrationReceipt) {
        mutationCount += 1
        values.removeValue(forKey: key)
    }
}
