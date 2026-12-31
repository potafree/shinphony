/// The U5 store Settings › Security writes through (AU-1): every successful save makes the running `BiometricGate`
/// read the settings again, so a change takes effect without a relaunch.
public struct BiometricGateSettingsStore: BiometricSettingsStore {
    private let base: any BiometricSettingsStore
    private let gate: BiometricGate

    public init(base: any BiometricSettingsStore, gate: BiometricGate) {
        self.base = base
        self.gate = gate
    }

    public func load() async -> StoredBiometricSettings {
        await base.load()
    }

    public func save(_ values: StoredBiometricValues) async -> Bool {
        guard await base.save(values) else { return false }
        await gate.reloadSettings()
        return true
    }
}
