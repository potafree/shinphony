import ShinKit

/// The result of asking the gate before an imported key is used.
public enum KeyUnlock: Sendable, Hashable {
    /// The gate is off or this device has no biometry.
    case notNeeded
    /// An open window or an earlier confirmation in this run covered it.
    case reused
    /// The user confirmed now.
    case confirmed
    /// A prompt was needed but not allowed (silent or background use). Nothing was shown.
    case refused
    case cancelled
    case interrupted
    case unavailable

    public var allowed: Bool {
        switch self {
        case .notNeeded, .reused, .confirmed: true
        case .refused, .cancelled, .interrupted, .unavailable: false
        }
    }

    public var unlockOutcome: UnlockOutcome {
        switch self {
        case .notNeeded, .reused, .confirmed: .unlocked
        case .refused, .unavailable: .unavailable
        case .cancelled: .cancelled
        case .interrupted: .interrupted
        }
    }
}

/// Settings › Security: Face ID before an SSH key is used (C-04). One confirmation is kept open by policy: never
/// (Every connection), until the device locks or the app has been away for the timeout (Once per unlock), or for N
/// hours (Keep unlocked). A closed window never prompts inside `UnlockScope.windowOnly` (M28). When U5 cannot be read,
/// the gate uses the strictest level and offers `BiometricNotice.resetToStrictest` once.
public actor BiometricGate {
    private let store: any BiometricSettingsStore
    private let authenticator: any DeviceAuthenticator
    private let deviceKeys: (any DeviceKeyStore)?
    private let clock: any AppClock
    private let trace: (any TraceSink)?
    private let available: Bool
    private let promptText: @Sendable (UnlockPurpose) -> String

    /// The strictest level until the first load ends (AU-1): a caller never sees the off-by-default values.
    private var settings = BiometricSettings.strictest()
    private var loaded = false
    /// The one load every caller waits for, so concurrent first callers share it.
    private var loading: Task<Void, Never>?
    private var notice: BiometricNotice?
    private var unlockedAt: Duration?
    private var awaySince: Duration?
    private var confirmedAt: Duration?
    private var closedBy: UnlockWhy?
    private var inForeground = true
    private var backgroundAt: Duration?
    private var deviceIsLocked = false
    private var epoch = 0
    private var relaxToken: RelaxToken?

    /// How long a `confirmRelaxing` yes covers the next relaxing change of its kind.
    public static let relaxGrace: Duration = .seconds(30)

    public init(settings: any BiometricSettingsStore, authenticator: any DeviceAuthenticator,
                deviceKeys: (any DeviceKeyStore)? = nil, clock: any AppClock, trace: (any TraceSink)? = nil,
                available: Bool = true, promptText: @escaping @Sendable (UnlockPurpose) -> String) {
        store = settings
        self.authenticator = authenticator
        self.deviceKeys = deviceKeys
        self.clock = clock
        self.trace = trace
        self.available = available
        self.promptText = promptText
    }

    public func currentSettings() async -> BiometricSettings {
        await load()
        return settings
    }

    /// The one-time notice, if any. Returns it once, then nil.
    public func takeNotice() async -> BiometricNotice? {
        await load()
        defer { notice = nil }
        return notice
    }

    /// Turning it on needs a confirmation first. Turning it off asks nothing (#723: Face ID is optional and the risk
    /// is stated under the switch) and closes the window.
    public func setEnabled(_ value: Bool) async -> Bool {
        await load()
        if value, await authenticator.authenticate(reason: promptText(.turnOn)) != .unlocked { return false }
        var next = settings
        next.enabled = value
        guard await save(next) else { return false }
        if !value { closeWindow(.closedSettings) }
        await syncDeviceKeys()
        return true
    }

    /// A system confirmation outside key use (Settings actions). Covers nothing else.
    public func confirm(_ purpose: UnlockPurpose) async -> UnlockOutcome {
        await authenticator.authenticate(reason: promptText(purpose))
    }

    /// A confirmation for one relaxing change a page is about to make. Only a yes mints a token; it covers the next
    /// relaxing change of the same kind within `relaxGrace`, once, so the page does not ask twice. Any later
    /// relaxing check, a device lock or leaving the foreground drops it.
    public func confirmRelaxing(_ change: RelaxingChange) async -> UnlockOutcome {
        relaxToken = nil
        let outcome = await authenticator.authenticate(reason: promptText(change.purpose))
        if outcome == .unlocked { relaxToken = RelaxToken(change: change, at: clock.uptime) }
        return outcome
    }

    /// A weaker policy (Every connection → Once per unlock → Keep unlocked) needs a confirmation (AU-1); any change
    /// closes the window, so a stricter level takes effect now.
    public func setPolicy(_ value: BiometricKeyPolicy) async -> Bool {
        await load()
        if Self.rank(value) > Self.rank(settings.policy),
           !(await authorizeRelaxing(.policy(value))) {
            return false
        }
        var next = settings
        next.policy = value
        guard await save(next) else { return false }
        closeWindow(.closedSettings)
        await syncDeviceKeys()
        return true
    }

    /// A longer timeout needs a confirmation (AU-1); a shorter one does not.
    public func setWindowMinutes(_ minutes: Int) async -> Bool {
        await load()
        var next = settings
        next.windowMinutes = BiometricChoices.windowMinutes(stored: minutes)
        if next.windowMinutes > settings.windowMinutes, !(await authorizeRelaxing(.longerTimeout)) { return false }
        guard await save(next) else { return false }
        await syncDeviceKeys()
        return true
    }

    /// A longer Keep unlocked needs a confirmation (AU-1); a shorter one does not.
    public func setKeepOpenHours(_ hours: Int) async -> Bool {
        await load()
        var next = settings
        next.keepOpenHours = BiometricChoices.keepOpenHours(stored: hours)
        if next.keepOpenHours > settings.keepOpenHours, !(await authorizeRelaxing(.longerKeepUnlocked)) { return false }
        guard await save(next) else { return false }
        await syncDeviceKeys()
        return true
    }

    public func alwaysAsks(_ credentialID: String) async -> Bool {
        await load()
        return settings.alwaysAsk.contains(credentialID)
    }

    /// Turning a key's Always ask off needs a confirmation (AU-1); turning it on does not.
    public func setAlwaysAsk(_ credentialID: String, _ value: Bool) async -> Bool {
        await load()
        if !value, settings.alwaysAsk.contains(credentialID), !(await authorizeRelaxing(.alwaysAskOff)) {
            return false
        }
        var next = settings
        if value { next.alwaysAsk.insert(credentialID) } else { next.alwaysAsk.remove(credentialID) }
        guard await save(next) else { return false }
        await syncDeviceKeys()
        return true
    }

    /// True when a tap would not need to ask. Always false for Every connection.
    public func hasOpenWindow() -> Bool {
        guard available, settings.policy != .everyConnection, let at = unlockedAt else { return false }
        let now = clock.uptime
        if settings.policy == .keepWhileOpen {
            let age = now - at
            return age >= .zero && age < .seconds(settings.keepOpenHours * 3600)
        }
        guard let away = awaySince else { return true }
        return now - away < .seconds(settings.windowMinutes * 60)
    }

    /// Whether using `credentialID` now would prompt. Never prompts.
    public func wouldPrompt(_ credentialID: String?) async -> Bool {
        await load()
        guard available, settings.enabled else { return false }
        if UnlockScope.run?.isConfirmed == true { return false }
        let alwaysAsk = credentialID.map(settings.alwaysAsk.contains) ?? false
        return alwaysAsk || !hasOpenWindow()
    }

    /// Asks before an imported key is used. With `interactive: false`, or inside `UnlockScope.windowOnly`, an open
    /// window is used and a closed one is refused without a prompt.
    public func unlockForKey(_ credentialID: String?, interactive: Bool = true) async -> KeyUnlock {
        await load()
        guard available, settings.enabled else { return .notNeeded }
        let canPrompt = interactive && !UnlockScope.isWindowOnly
        let run = UnlockScope.run
        let alwaysAsk = credentialID.map(settings.alwaysAsk.contains) ?? false
        let policy = alwaysAsk ? "always_ask" : settings.policy.traceCode
        if run?.isConfirmed == true || (!alwaysAsk && hasOpenWindow()) {
            record(.reused, run: run, credential: "key", policy: policy, background: !canPrompt)
            return .reused
        }
        let why = why(alwaysAsk: alwaysAsk)
        let age = confirmedAge
        guard canPrompt else {
            record(.refused, run: run, credential: "key", policy: policy, background: true, why: why, age: age)
            return .refused
        }
        let started = epoch
        let outcome = await authenticator.authenticate(reason: promptText(.unlockKey))
        guard outcome == .unlocked else {
            record(.cancelled, run: run, credential: "key", policy: policy, background: false, why: why, age: age)
            return KeyUnlock(outcome)
        }
        guard started == epoch else {
            record(.cancelled, run: run, credential: "key", policy: policy, background: false, why: why, age: age,
                   failure: "epoch_changed")
            return .interrupted
        }
        unlockedAt = clock.uptime
        confirmedAt = unlockedAt
        closedBy = nil
        awaySince = nil
        run?.markConfirmed()
        record(.prompted, run: run, credential: "key", policy: policy, background: false, why: why, age: age)
        return .confirmed
    }

    /// A protected password read prompts every time; the caller reports each one here.
    public func recordPasswordPrompt(confirmed: Bool) async {
        await load()
        let age = confirmedAge
        if confirmed { confirmedAt = clock.uptime }
        record(confirmed ? .prompted : .cancelled, run: UnlockScope.run, credential: "password", policy: "per_read",
               background: false, why: .perReadPassword, age: age)
    }

    /// Records a device-key use from what the Secure Enclave signer reported (`facts`, nil when it said nothing).
    public func recordDeviceKeyUse(prompted: Bool, confirmed: Bool, facts: UnlockFacts?, failure: String? = nil) async {
        await load()
        if facts?.biometry == false { return }
        let background = UnlockScope.isWindowOnly
        let run = UnlockScope.run
        let reused = facts?.reused ?? !prompted
        let age = facts?.ageSeconds.map { Duration.milliseconds(Int(($0 * 1000).rounded())) }
        let reason: UnlockTraceReason = !confirmed ? (background ? .refused : .cancelled) : reused ? .reused : .prompted
        let signerWhy = facts?.why.flatMap(UnlockWhy.init(rawValue:))
        let explained = signerWhy == .alwaysAskKey || signerWhy == .policyEvery
        let why: UnlockWhy? = if reason == .reused {
            nil
        } else if signerWhy != nil, hasOpenWindow(), !explained {
            .nativeCacheEmpty
        } else {
            signerWhy ?? .deviceKey
        }
        var reuse: [String: TraceValue] = [:]
        if reason == .reused {
            if let age { reuse["age_s"] = .int(TraceSeconds.bucket(age)) }
            if let ms = facts?.signMilliseconds { reuse["ms"] = .int(max(0, ms)) }
            if let wait = facts?.waitMilliseconds { reuse["wait_ms"] = .int(max(0, wait)) }
            if let facts { reuse["inactive"] = .bool(facts.wentInactive) }
        }
        record(reason, run: run, credential: "device_key", policy: settings.policy.traceCode, background: background,
               why: why, age: age, native: why == .nativeCacheEmpty ? signerWhy : nil,
               failure: confirmed ? nil : failure.map(UnlockFailCode.code), extra: reuse)
        guard reason == .reused, let facts else { return }
        let slow = (facts.signMilliseconds ?? 0) > 1000
        guard slow || facts.wentInactive else { return }
        var data: [String: TraceValue] = [
            "flow": .string(run?.flow.rawValue ?? "other"), "credential": .string("device_key"),
            "policy": .string(settings.policy.traceCode), "inactive": .bool(facts.wentInactive), "slow": .bool(slow),
        ]
        if background { data["background"] = .bool(true) }
        if let age { data["cached_age_s"] = .int(TraceSeconds.bucket(age)) }
        trace?.record(.passed(reason: UnlockTraceReason.systemPrompted, data: data))
    }

    /// Ends the window now ("Lock now").
    public func lock() {
        closeWindow(.closedLock)
    }

    /// Leaving the foreground starts the away clock; it is checked on return.
    public func leftForeground() {
        relaxToken = nil
        if awaySince == nil { awaySince = clock.uptime }
        epoch += 1
        guard inForeground else { return }
        inForeground = false
        backgroundAt = clock.uptime
        recordLifecycle(.appBackground)
    }

    /// A trip as long as the timeout or longer ends the window; a shorter one keeps it.
    public func returnedToForeground() {
        if !inForeground {
            inForeground = true
            var data: [String: TraceValue] = [:]
            if let since = backgroundAt { data["away_s"] = .int(TraceSeconds.bucket(clock.uptime - since)) }
            backgroundAt = nil
            recordLifecycle(.appForeground, data: data)
        }
        let away = awaySince
        awaySince = nil
        guard settings.policy != .keepWhileOpen, let away else { return }
        if clock.uptime - away >= .seconds(settings.windowMinutes * 60) { closeWindow(.closedAway) }
    }

    public func deviceLocked() async {
        relaxToken = nil
        await load()
        if !deviceIsLocked {
            deviceIsLocked = true
            recordLifecycle(.deviceLocked)
        }
        epoch += 1
        guard settings.policy != .keepWhileOpen else { return }
        closeWindow(.closedLock)
        if available { await deviceKeys?.lockNow() }
    }

    public func deviceUnlocked() {
        guard deviceIsLocked else { return }
        deviceIsLocked = false
        recordLifecycle(.deviceUnlocked)
    }

    /// Follows the app's lifecycle: `background` leaves, `active` returns; `inactive` changes nothing.
    public func apply(_ phase: LifecyclePhase) {
        switch phase {
        case .background: leftForeground()
        case .active: returnedToForeground()
        case .inactive: break
        }
    }

    /// Reads U5 again after Settings wrote it (AU-1). A change of the switch or the policy closes the window, so a
    /// stricter level takes effect now; the signer gets the new window.
    public func reloadSettings() async {
        await load()
        let stored = await store.load()
        let previous = settings
        settings = Self.settings(from: stored)
        if case .unreadable = stored { notice = .resetToStrictest }
        if settings.policy != previous.policy || settings.enabled != previous.enabled {
            closeWindow(.closedSettings)
        }
        if available { await deviceKeys?.configure(settings.deviceKeyWindow) }
    }

    /// Pushes the window and the per-key overrides to the Secure Enclave signer.
    public func syncDeviceKeys() async {
        await load()
        guard available else { return }
        await deviceKeys?.configure(settings.deviceKeyWindow)
    }

    /// Uses a fresh token for this kind of change once, or asks now. Any token is dropped either way.
    private func authorizeRelaxing(_ change: RelaxingChange) async -> Bool {
        if let token = relaxToken {
            relaxToken = nil
            let age = clock.uptime - token.at
            if token.change == change, age >= .zero, age < Self.relaxGrace { return true }
        }
        return await authenticator.authenticate(reason: promptText(change.purpose)) == .unlocked
    }

    private static func rank(_ policy: BiometricKeyPolicy) -> Int {
        BiometricKeyPolicy.allCases.firstIndex(of: policy) ?? 0
    }

    private func load() async {
        if loaded { return }
        if let loading {
            await loading.value
            return
        }
        let task = Task { await self.readStore() }
        loading = task
        await task.value
    }

    private func readStore() async {
        let stored = await store.load()
        settings = Self.settings(from: stored)
        if case .unreadable = stored { notice = .resetToStrictest }
        loaded = true
        loading = nil
        if available { await deviceKeys?.configure(settings.deviceKeyWindow) }
    }

    private static func settings(from stored: StoredBiometricSettings) -> BiometricSettings {
        switch stored {
        case .absent: BiometricSettings()
        case let .ok(values): BiometricSettings(stored: values)
        case let .unreadable(alwaysAsk): .strictest(alwaysAsk: Set(alwaysAsk))
        }
    }

    private func save(_ next: BiometricSettings) async -> Bool {
        guard await store.save(StoredBiometricValues(next)) else { return false }
        settings = next
        notice = nil
        return true
    }

    private func why(alwaysAsk: Bool) -> UnlockWhy {
        if alwaysAsk { return .alwaysAskKey }
        if settings.policy == .everyConnection { return .policyEvery }
        if let closedBy { return closedBy }
        if unlockedAt == nil { return .coldStart }
        return settings.policy == .keepWhileOpen ? .expired : .closedAway
    }

    private var confirmedAge: Duration? {
        confirmedAt.map { clock.uptime - $0 }
    }

    private func closeWindow(_ why: UnlockWhy) {
        if unlockedAt != nil { closedBy = why }
        unlockedAt = nil
        awaySince = nil
    }

    private func record(_ reason: UnlockTraceReason, run: UnlockRun?, credential: String, policy: String,
                        background: Bool, why: UnlockWhy? = nil, age: Duration? = nil, native: UnlockWhy? = nil,
                        failure: String? = nil, extra: [String: TraceValue] = [:]) {
        guard let trace else { return }
        var data: [String: TraceValue] = [
            "flow": .string(run?.flow.rawValue ?? "other"), "credential": .string(credential), "policy": .string(policy),
        ]
        if background { data["background"] = .bool(true) }
        if let why { data["why"] = .string(why.rawValue) }
        if let native { data["native"] = .string(native.rawValue) }
        if why != nil, let age { data["age_s"] = .int(TraceSeconds.bucket(age)) }
        if let failure { data["fail"] = .string(failure) }
        data.merge(extra) { _, new in new }
        switch reason {
        case .refused: trace.record(.stopped(.skip, reason: reason, data: data))
        case .cancelled: trace.record(.stopped(.fail, reason: reason, data: data))
        case .prompted, .reused, .systemPrompted: trace.record(.passed(reason: reason, data: data))
        }
    }

    private func recordLifecycle(_ reason: LifecycleTraceReason, data: [String: TraceValue] = [:]) {
        guard available else { return }
        trace?.record(.passed(reason: reason, data: data))
    }
}

/// A settings change that keeps keys unlocked for longer; each needs its own confirmation (AU-1).
public enum RelaxingChange: Sendable, Hashable {
    case turnOff
    case policy(BiometricKeyPolicy)
    case longerTimeout
    case longerKeepUnlocked
    case alwaysAskOff

    var purpose: UnlockPurpose {
        self == .policy(.keepWhileOpen) ? .keepUnlocked : .relaxSettings
    }
}

private struct RelaxToken {
    let change: RelaxingChange
    let at: Duration
}

extension KeyUnlock {
    init(_ outcome: UnlockOutcome) {
        switch outcome {
        case .unlocked: self = .confirmed
        case .cancelled: self = .cancelled
        case .interrupted: self = .interrupted
        case .unavailable: self = .unavailable
        }
    }
}
