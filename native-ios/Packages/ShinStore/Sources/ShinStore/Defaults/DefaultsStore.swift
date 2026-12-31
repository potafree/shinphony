import Foundation
import ShinModels

/// Reads and writes the Flutter app's UserDefaults data in its original keys and shapes (data_migration.md §5).
/// Reads never write. Writes and deletes need the receipt of a completed `migrationRead()` and never replace
/// a value that currently reads as `unreadable`.
public actor DefaultsStore {
    private let backend: any DefaultsBackend
    private let storeID = UUID()
    private var platformMutation: Task<Void, Never>?
    private var customTitleMutation: Task<Void, Never>?

    func updateServerPlatforms(receipt: MigrationReceipt, change: @escaping @Sendable (inout [String: JSONValue]) -> Void) async {
        let previous = platformMutation
        let task = Task {
            await previous?.value
            let current = await read(DefaultsKeys.serverPlatforms)
            let map: [String: JSONValue]
            switch current {
            case .absent: map = [:]
            case let .ok(.object(value)): map = value
            default: return
            }
            var next = map
            change(&next)
            guard next != map else { return }
            try? await write(.object(next), to: DefaultsKeys.serverPlatforms, receipt: receipt)
        }
        platformMutation = task
        await task.value
    }

    func updateSessionCustomTitles(receipt: MigrationReceipt, change: @escaping @Sendable (inout [String: JSONValue]) -> Void) async {
        let previous = customTitleMutation
        let task = Task {
            await previous?.value
            let current = await read(DefaultsKeys.sessionCustomTitles)
            let map: [String: JSONValue]
            switch current {
            case .absent: map = [:]
            case let .ok(.object(value)): map = value
            default: return
            }
            var next = map
            change(&next)
            guard next != map else { return }
            try? await write(.object(next), to: DefaultsKeys.sessionCustomTitles, receipt: receipt)
        }
        customTitleMutation = task
        await task.value
    }

    public init(backend: any DefaultsBackend) {
        self.backend = backend
    }

    public func read<Value>(_ key: DefaultsKey<Value>) async -> MigrationRead<Value> {
        DefaultsDecoding.decode(await backend.value(forKey: key.storedName), with: key.codec)
    }

    public func read<Value>(_ family: DefaultsFamily<Value>) async -> [String: MigrationRead<Value>] {
        var results: [String: MigrationRead<Value>] = [:]
        for storedName in await backend.storedKeys() {
            guard let suffix = family.suffix(ofStoredName: storedName) else { continue }
            results[suffix] = DefaultsDecoding.decode(await backend.value(forKey: storedName), with: family.codec)
        }
        return results
    }

    /// Reads every catalogued key once and issues the receipt that writes and deletes require.
    public func migrationRead() async -> MigrationReport {
        var readable: [DefaultsGroup: Int] = [:]
        var unreadable: [DefaultsGroup: Int] = [:]
        var unreadableKeys: Set<String> = []
        for storedName in await backend.storedKeys().sorted() {
            guard let entry = DefaultsCatalog.entry(forStoredName: storedName) else { continue }
            switch entry.migrationRead(await backend.value(forKey: storedName)) {
            case .ok:
                readable[entry.group, default: 0] += 1
            case .unreadable:
                unreadable[entry.group, default: 0] += 1
                unreadableKeys.insert(storedName)
            case .absent:
                continue
            }
        }
        let groups = DefaultsGroup.allCases.map {
            MigrationGroupResult(group: $0, readable: readable[$0, default: 0], unreadable: unreadable[$0, default: 0])
        }
        return MigrationReport(receipt: .issue(storeID: storeID, unreadableKeys: unreadableKeys), groups: groups)
    }

    public func write<Value>(_ value: Value, to key: DefaultsKey<Value>, receipt: MigrationReceipt) async throws {
        try await guardMutation(of: key, receipt: receipt)
        let encoded: DefaultsValue
        do {
            encoded = try key.codec.encode(value)
        } catch {
            throw DefaultsStoreError.encodingFailed(key.name)
        }
        await backend.set(encoded, forKey: key.storedName, receipt: receipt)
    }

    public func remove<Value>(_ key: DefaultsKey<Value>, receipt: MigrationReceipt) async throws {
        try await guardMutation(of: key, receipt: receipt)
        await backend.removeValue(forKey: key.storedName, receipt: receipt)
    }

    /// The Face ID policy (U5). Any unreadable U5 value falls to the strictest policy, `everyConnection`.
    public func readBiometricPolicy() async -> BiometricPolicySettings {
        let enabled = await read(DefaultsKeys.biometricKeys)
        let policy = await read(DefaultsKeys.biometricPolicy)
        let window = await read(DefaultsKeys.biometricWindowMinutes)
        let alwaysAsk = await read(DefaultsKeys.biometricAlwaysAsk)
        let keepOpen = await read(DefaultsKeys.biometricKeepOpenHours)
        let noteSeen = await read(DefaultsKeys.biometricChangedNoteSeen)
        let statuses = [enabled.status, policy.status, window.status, alwaysAsk.status, keepOpen.status, noteSeen.status]
        if statuses.contains(.unreadable) {
            return BiometricPolicySettings(
                enabled: true,
                policy: .everyConnection,
                windowMinutes: nil,
                alwaysAsk: alwaysAsk.value ?? [],
                keepOpenHours: nil,
                changedNoteSeen: noteSeen.value ?? false,
                resetToStrictest: true
            )
        }
        return BiometricPolicySettings(
            enabled: enabled.value ?? false,
            policy: policy.value.flatMap(StoredBiometricPolicy.init(rawValue:)) ?? .oncePerUnlock,
            windowMinutes: window.value,
            alwaysAsk: alwaysAsk.value ?? [],
            keepOpenHours: keepOpen.value,
            changedNoteSeen: noteSeen.value ?? false,
            resetToStrictest: false
        )
    }

    private func guardMutation<Value>(of key: DefaultsKey<Value>, receipt: MigrationReceipt) async throws {
        guard receipt.storeID == storeID else { throw DefaultsStoreError.foreignReceipt }
        let current = DefaultsDecoding.decode(await backend.value(forKey: key.storedName), with: key.codec)
        if receipt.isUnreadable(key.storedName) || current.status == .unreadable {
            throw DefaultsStoreError.unreadableValueIsProtected(key.name)
        }
    }
}

/// The stored Face ID settings (U5). `resetToStrictest` is true when a stored value could not be read and the policy
/// fell to `everyConnection`; Settings shows its one-time note then.
public struct BiometricPolicySettings: Equatable, Sendable {
    public let enabled: Bool
    public let policy: StoredBiometricPolicy
    public let windowMinutes: Int64?
    public let alwaysAsk: [String]
    public let keepOpenHours: Int64?
    public let changedNoteSeen: Bool
    public let resetToStrictest: Bool
}
