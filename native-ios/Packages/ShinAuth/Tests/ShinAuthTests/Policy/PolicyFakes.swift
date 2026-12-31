import Foundation
import Security
import ShinAuth
import ShinKit
import ShinKitTesting

actor MemoryBiometricSettings: BiometricSettingsStore {
    private(set) var stored: StoredBiometricSettings
    private(set) var saves = 0
    var failSave = false

    init(_ stored: StoredBiometricSettings = .absent) {
        self.stored = stored
    }

    func load() -> StoredBiometricSettings { stored }

    func save(_ values: StoredBiometricValues) -> Bool {
        saves += 1
        if failSave { return false }
        stored = .ok(values)
        return true
    }

    func setFailSave(_ value: Bool) { failSave = value }
}

actor ScriptedAuthenticator: DeviceAuthenticator {
    private var answers: [UnlockOutcome]
    private let fallback: UnlockOutcome
    private(set) var prompts = 0
    private(set) var reasons: [String] = []
    private var duringPrompt: (@Sendable () -> Void)?

    init(answers: [UnlockOutcome] = [], fallback: UnlockOutcome = .unlocked) {
        self.answers = answers
        self.fallback = fallback
    }

    func biometryKind() -> BiometryKind { .faceID }

    func authenticate(reason: String) -> UnlockOutcome {
        prompts += 1
        reasons.append(reason)
        duringPrompt?()
        return answers.isEmpty ? fallback : answers.removeFirst()
    }

    func script(_ next: [UnlockOutcome]) { answers = next }
    func resetCount() { prompts = 0 }
    func onPrompt(_ hook: (@Sendable () -> Void)?) { duringPrompt = hook }
}

actor RecordingDeviceKeys: SilentDeviceKeySigning {
    private(set) var windows: [UnlockWindow] = []
    private(set) var prompts = 0
    private(set) var lockNowCount = 0
    private(set) var calls: [String] = []
    var windowOpen = true
    var signFacts = UnlockFacts(biometry: true, reused: true, why: nil, ageSeconds: 28800.5, signMilliseconds: 40,
                                waitMilliseconds: nil, wentInactive: false)
    var signResult: AuthOutcome<Bool> = .success(true)
    private var afterWindowCheck: (@Sendable () async -> Void)?
    private var asSignatureReturns: (@Sendable () async -> Void)?

    func setWindowOpen(_ value: Bool) { windowOpen = value }
    func setSignFacts(_ facts: UnlockFacts) { signFacts = facts }
    func opensWithoutBiometry(_ id: DeviceKeyID) -> Bool { !signFacts.biometry }
    func setSignResult(_ result: AuthOutcome<Bool>) { signResult = result }
    func onAfterWindowCheck(_ hook: (@Sendable () async -> Void)?) { afterWindowCheck = hook }
    func onSignatureReturns(_ hook: (@Sendable () async -> Void)?) { asSignatureReturns = hook }
    func clearCalls() { calls = [] }

    func publicKey(_ id: DeviceKeyID) -> AuthOutcome<String> { .success("ecdsa-sha2-nistp256 AAAA") }
    func create(_ id: DeviceKeyID, biometry: Bool) -> AuthOutcome<String> { .success("ecdsa-sha2-nistp256 AAAA") }

    func sign(_ id: DeviceKeyID, data: Data) -> AuthOutcome<DeviceKeySignature> {
        calls.append("sign")
        return .failed(AuthFailure(.unavailable, reason: "not_scripted"))
    }

    func signingKey(_ id: DeviceKeyID) async -> AuthOutcome<DeviceSigningKey> {
        calls.append("signingKey")
        let prompted = !windowOpen
        if prompted { prompts += 1 }
        let hook = asSignatureReturns
        asSignatureReturns = nil
        await hook?()
        switch signResult {
        case .success:
            let facts = prompted && signFacts.reused
                ? UnlockFacts(biometry: true, reused: false, why: "closed_lock", ageSeconds: nil, signMilliseconds: 40,
                              waitMilliseconds: nil, wentInactive: false)
                : signFacts
            return .success(DeviceSigningKey(secKey: Self.softwareKey, unlock: facts))
        case let .cancelled(reason, unlock): return .cancelled(reason: reason, unlock: unlock)
        case let .interrupted(reason, unlock): return .interrupted(reason: reason, unlock: unlock)
        case let .failed(failure): return .failed(failure)
        }
    }

    func signingKeyWithoutPrompt(_ id: DeviceKeyID) async -> AuthOutcome<DeviceSigningKey> {
        calls.append("signingKeyWithoutPrompt")
        let afterCheck = afterWindowCheck
        afterWindowCheck = nil
        await afterCheck?()
        guard windowOpen else { return DeviceKeyWindow.closed }
        let hook = asSignatureReturns
        asSignatureReturns = nil
        await hook?()
        switch signResult {
        case .success: return .success(DeviceSigningKey(secKey: Self.softwareKey, unlock: signFacts))
        case let .cancelled(reason, unlock): return .cancelled(reason: reason, unlock: unlock)
        case let .interrupted(reason, unlock): return .interrupted(reason: reason, unlock: unlock)
        case let .failed(failure): return .failed(failure)
        }
    }

    func delete(_ id: DeviceKeyID) -> AuthOutcome<Bool> { .success(true) }

    func hasOpenWindow() async -> Bool {
        calls.append("hasOpenWindow")
        let open = windowOpen
        let hook = afterWindowCheck
        afterWindowCheck = nil
        await hook?()
        return open
    }

    func configure(_ window: UnlockWindow) {
        calls.append("configure")
        windows.append(window)
    }

    func lockNow() {
        calls.append("lockNow")
        lockNowCount += 1
    }

    private static var softwareKey: SecKey {
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                         kSecAttrKeySizeInBits as String: 256]
        return SecKeyCreateRandomKey(attributes as CFDictionary, nil)!
    }
}

struct GateRig {
    let settings: MemoryBiometricSettings
    let auth: ScriptedAuthenticator
    let keys: RecordingDeviceKeys
    let clock: ManualClock
    let trace: RecordingTraceSink
    let gate: BiometricGate

    init(stored: StoredBiometricSettings = .absent, answers: [UnlockOutcome] = [], fallback: UnlockOutcome = .unlocked,
         available: Bool = true, clock: ManualClock = ManualClock(), keys: RecordingDeviceKeys = RecordingDeviceKeys()) {
        settings = MemoryBiometricSettings(stored)
        auth = ScriptedAuthenticator(answers: answers, fallback: fallback)
        self.keys = keys
        self.clock = clock
        trace = RecordingTraceSink()
        gate = BiometricGate(settings: settings, authenticator: auth, deviceKeys: keys, clock: clock, trace: trace,
                             available: available, promptText: { "prompt.\($0)" })
    }

    func restarted() -> BiometricGate {
        BiometricGate(settings: settings, authenticator: auth, deviceKeys: keys, clock: clock, trace: trace,
                      available: true, promptText: { "prompt.\($0)" })
    }

    func prompts() async -> Int { await auth.prompts }

    var unlocks: [TraceEntry] { trace.entries.filter { $0.step.rawValue == "unlock" } }

    func lastData() -> [String: TraceValue] { unlocks.last?.data ?? [:] }

    func enabled() async -> GateRig {
        let ok = await gate.setEnabled(true)
        precondition(ok)
        return self
    }

    func advance(minutes: Int) { clock.advance(by: .seconds(minutes * 60)) }
}
