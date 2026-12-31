import ShinStore

/// U5 in the Flutter app's UserDefaults keys (`security.biometricKeys.*`), through `ShinStore`. Any unreadable U5
/// value reads as `unreadable`; a save never replaces an unreadable value.
public actor DefaultsBiometricSettings: BiometricSettingsStore {
    private let store: DefaultsStore
    private var receipt: MigrationReceipt?

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func load() async -> StoredBiometricSettings {
        let enabled = await store.read(DefaultsKeys.biometricKeys)
        let policy = await store.read(DefaultsKeys.biometricPolicy)
        let window = await store.read(DefaultsKeys.biometricWindowMinutes)
        let keepOpen = await store.read(DefaultsKeys.biometricKeepOpenHours)
        let alwaysAsk = await store.read(DefaultsKeys.biometricAlwaysAsk)
        let noteSeen = await store.read(DefaultsKeys.biometricChangedNoteSeen)
        let statuses = [enabled.status, policy.status, window.status, keepOpen.status, alwaysAsk.status]
        if (statuses + [noteSeen.status]).contains(.unreadable) {
            return .unreadable(alwaysAsk: alwaysAsk.value ?? [])
        }
        if statuses.allSatisfy({ $0 == .absent }) { return .absent }
        return .ok(StoredBiometricValues(
            enabled: enabled.value, policy: policy.value.flatMap(BiometricKeyPolicy.init(rawValue:)),
            windowMinutes: window.value.map { Int(clamping: $0) }, keepOpenHours: keepOpen.value.map { Int(clamping: $0) },
            alwaysAsk: alwaysAsk.value ?? []))
    }

    public func save(_ values: StoredBiometricValues) async -> Bool {
        let receipt = await currentReceipt()
        do {
            if let enabled = values.enabled {
                try await store.write(enabled, to: DefaultsKeys.biometricKeys, receipt: receipt)
            }
            if let policy = values.policy {
                try await store.write(policy.rawValue, to: DefaultsKeys.biometricPolicy, receipt: receipt)
            }
            if let minutes = values.windowMinutes {
                try await store.write(Int64(minutes), to: DefaultsKeys.biometricWindowMinutes, receipt: receipt)
            }
            if let hours = values.keepOpenHours {
                try await store.write(Int64(hours), to: DefaultsKeys.biometricKeepOpenHours, receipt: receipt)
            }
            try await store.write(values.alwaysAsk, to: DefaultsKeys.biometricAlwaysAsk, receipt: receipt)
            return true
        } catch {
            return false
        }
    }

    private func currentReceipt() async -> MigrationReceipt {
        if let receipt { return receipt }
        let issued = await store.migrationRead().receipt
        receipt = issued
        return issued
    }
}
