import ShinKit

/// Settings › Security › Ask again. Ordered from strictest to most relaxed.
public enum BiometricKeyPolicy: String, Sendable, Hashable, CaseIterable {
    /// A confirmation before every connection that uses a key.
    case everyConnection
    /// One confirmation covers key use until the device locks or the app has been away longer than the timeout.
    case oncePerUnlock
    /// One confirmation covers key use for the chosen number of hours, across locks and trips away.
    case keepWhileOpen

    /// The trace code (`data.policy`).
    public var traceCode: String {
        switch self {
        case .everyConnection: "every_connection"
        case .oncePerUnlock: "once_per_unlock"
        case .keepWhileOpen: "keep_while_open"
        }
    }

    /// The strictest level, used when the stored choice cannot be read.
    public static let strictest = BiometricKeyPolicy.everyConnection
}

/// The values Settings offers, and how a stored value that is not offered reads.
public enum BiometricChoices {
    public static let windowMinutes = [1, 5, 15, 60]
    public static let defaultWindowMinutes = 15
    public static let keepOpenHours = [1, 4, 8]
    public static let defaultKeepOpenHours = 4

    /// A missing or non-positive value reads as the default.
    public static func windowMinutes(stored: Int?) -> Int {
        guard let stored, stored > 0 else { return defaultWindowMinutes }
        return stored
    }

    /// A value longer than the longest choice reads as the longest; any other value not offered reads as the default.
    public static func keepOpenHours(stored: Int?) -> Int {
        guard let stored else { return defaultKeepOpenHours }
        let longest = keepOpenHours[keepOpenHours.count - 1]
        if stored > longest { return longest }
        return keepOpenHours.contains(stored) ? stored : defaultKeepOpenHours
    }
}

/// The Face ID settings the gate works with (U5), already normalised.
public struct BiometricSettings: Sendable, Hashable {
    public var enabled: Bool
    public var policy: BiometricKeyPolicy
    public var windowMinutes: Int
    public var keepOpenHours: Int
    /// Credential ids that ask every time, even inside an open window.
    public var alwaysAsk: Set<String>

    public init(enabled: Bool = false, policy: BiometricKeyPolicy = .oncePerUnlock,
                windowMinutes: Int = BiometricChoices.defaultWindowMinutes,
                keepOpenHours: Int = BiometricChoices.defaultKeepOpenHours, alwaysAsk: Set<String> = []) {
        self.enabled = enabled
        self.policy = policy
        self.windowMinutes = windowMinutes
        self.keepOpenHours = keepOpenHours
        self.alwaysAsk = alwaysAsk
    }

    public init(stored: StoredBiometricValues) {
        self.init(enabled: stored.enabled ?? false, policy: stored.policy ?? .oncePerUnlock,
                  windowMinutes: BiometricChoices.windowMinutes(stored: stored.windowMinutes),
                  keepOpenHours: BiometricChoices.keepOpenHours(stored: stored.keepOpenHours),
                  alwaysAsk: Set(stored.alwaysAsk))
    }

    /// Face ID on, every connection asks. What an unreadable U5 falls to.
    public static func strictest(alwaysAsk: Set<String> = []) -> BiometricSettings {
        BiometricSettings(enabled: true, policy: .strictest, alwaysAsk: alwaysAsk)
    }

    /// What the Secure Enclave signer is configured with for these settings.
    public var deviceKeyWindow: UnlockWindow {
        let keepSeconds = Double(keepOpenHours * 3600)
        let seconds: Double = switch policy {
        case .everyConnection: 0
        case .oncePerUnlock: Double(windowMinutes * 60)
        case .keepWhileOpen: keepSeconds
        }
        return UnlockWindow(seconds: seconds, maxAgeSeconds: policy == .keepWhileOpen ? keepSeconds : 0,
                            keepOpen: policy == .keepWhileOpen,
                            alwaysAsk: Set(alwaysAsk.compactMap(DeviceKeyID.init)))
    }
}

/// The U5 values as stored, before normalising. `nil` means the key is absent.
public struct StoredBiometricValues: Sendable, Hashable {
    public var enabled: Bool?
    public var policy: BiometricKeyPolicy?
    public var windowMinutes: Int?
    public var keepOpenHours: Int?
    public var alwaysAsk: [String]

    public init(enabled: Bool? = nil, policy: BiometricKeyPolicy? = nil, windowMinutes: Int? = nil,
                keepOpenHours: Int? = nil, alwaysAsk: [String] = []) {
        self.enabled = enabled
        self.policy = policy
        self.windowMinutes = windowMinutes
        self.keepOpenHours = keepOpenHours
        self.alwaysAsk = alwaysAsk
    }

    public init(_ settings: BiometricSettings) {
        self.init(enabled: settings.enabled, policy: settings.policy, windowMinutes: settings.windowMinutes,
                  keepOpenHours: settings.keepOpenHours, alwaysAsk: settings.alwaysAsk.sorted())
    }
}

/// The result of reading U5. `unreadable` never takes a relaxed branch: the gate falls to the strictest level.
public enum StoredBiometricSettings: Sendable, Hashable {
    case absent
    case ok(StoredBiometricValues)
    /// At least one U5 value could not be read. `alwaysAsk` carries the ids that could still be read.
    case unreadable(alwaysAsk: [String])
}

/// Where U5 lives: `DefaultsBiometricSettings` in the app, memory in tests.
public protocol BiometricSettingsStore: Sendable {
    func load() async -> StoredBiometricSettings
    /// False when the value was not written.
    func save(_ values: StoredBiometricValues) async -> Bool
}

/// Something Settings shows once.
public enum BiometricNotice: Sendable, Hashable {
    /// U5 could not be read; the gate uses Every connection until the user chooses again.
    case resetToStrictest
}

/// Why the gate asks the system for a confirmation. The UI turns it into the prompt text.
public enum UnlockPurpose: Sendable, Hashable, CaseIterable {
    case turnOn
    case keepUnlocked
    case unlockKey
    /// Any other change that keeps keys unlocked for longer (turning off, longer timeouts, a key's Always ask off).
    case relaxSettings
}
