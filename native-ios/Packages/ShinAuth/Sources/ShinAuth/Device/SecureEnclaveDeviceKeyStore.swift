import Dispatch
import Foundation
import os
@preconcurrency import LocalAuthentication
import Security
@preconcurrency import ShinAuthShared
import ShinKit

/// Where device keys are stored. The shipping backend is the Secure Enclave Keychain (`KeychainDeviceKeyBackend`);
/// host tests use a software P-256 backend on the same path. Every call blocks and runs on the store's queue.
public protocol DeviceKeyBackend: Sendable {
    func cachedPublicKey(id: String) throws -> String?
    func opensWithoutBiometry(id: String) -> Bool
    func create(id: String, context: LAContext, biometry: Bool) throws -> String
    func key(id: String, context: LAContext?) throws -> SecKey
    func delete(id: String) -> Bool
    /// False where no key can be made (no Secure Enclave, e.g. the iOS Simulator): create fails before Face ID.
    var canCreateKeys: Bool { get }
}

extension DeviceKeyBackend {
    public var canCreateKeys: Bool { true }
}

/// A biometric context that also hands the authorised `LAContext` to the Keychain query.
public protocol DeviceKeyBiometricContext: HardwareSshBiometricContext, SendableMetatype {
    var authorization: LAContext { get }
}

extension DeviceHardwareSshBiometricContext: DeviceKeyBiometricContext {
    public var authorization: LAContext { context }
}

/// The Secure Enclave Keychain, as the Flutter app stores it (`HardwareSshKeychain`).
public struct KeychainDeviceKeyBackend: DeviceKeyBackend {
    public init() {}

    public func cachedPublicKey(id: String) throws -> String? { try HardwareSshKeychain().cachedPublicKey(id: id) }
    public func opensWithoutBiometry(id: String) -> Bool { HardwareSshKeychain().opensWithoutBiometry(id: id) }
    public func create(id: String, context: LAContext, biometry: Bool) throws -> String {
        try HardwareSshKeychain().create(id: id, context: context, biometry: biometry)
    }
    public func key(id: String, context: LAContext?) throws -> SecKey { try HardwareSshKeychain().key(id: id, context: context) }
    public func delete(id: String) -> Bool { HardwareSshKeychain().delete(id: id) }
    /// The Flutter plugin's check before `create` (`secure_enclave_unavailable`).
    public var canCreateKeys: Bool { HardwareSshKeychain.isSecureEnclaveAvailable }
}

/// `DeviceKeyStore` over the coordinator the Flutter app ships (`HardwareSshAuthentication`): one Face ID confirmation
/// covers key use for the configured window, the app must be active at the start and at the end of each operation
/// (M99), and a public key read never builds a biometric context (M23).
public final class SecureEnclaveDeviceKeyStore<Context: DeviceKeyBiometricContext>: SilentDeviceKeySigning,
    @unchecked Sendable {
    private let coordinator: MainBound<HardwareSshAuthentication<Context>>
    private let backend: any DeviceKeyBackend
    private let queue = DispatchQueue(label: "net.potafree.shinphony.device-key")
    private let phase: PhaseBox
    private let lock = NSLock()
    private var alwaysAsk: Set<DeviceKeyID> = []
    private var listener: Task<Void, Never>?

    private init(coordinator: HardwareSshAuthentication<Context>, backend: any DeviceKeyBackend, phase: PhaseBox) {
        self.coordinator = MainBound(coordinator)
        self.backend = backend
        self.phase = phase
    }

    deinit {
        listener?.cancel()
        coordinator.post { $0.close() }
    }

    /// Reads the current phase, then follows `lifecycle` for the rest of the store's life.
    public static func make(backend: any DeviceKeyBackend, lifecycle: any LifecyclePhaseSource, clock: any AppClock,
                            makeContext: @escaping @Sendable () -> Context) async -> SecureEnclaveDeviceKeyStore<Context> {
        let phase = PhaseBox(stateValue(await lifecycle.currentPhase()))
        let coordinator = HardwareSshAuthentication<Context>(
            state: { phase.current.shared },
            clock: { seconds(clock.uptime) },
            makeContext: makeContext)
        let store = SecureEnclaveDeviceKeyStore(coordinator: coordinator, backend: backend, phase: phase)
        store.listener = Task { [weak store] in
            var first = true
            for await next in lifecycle.phases() {
                if first { first = false; continue }
                await store?.apply(next)
            }
        }
        return store
    }

    func apply(_ next: LifecyclePhase) async {
        phase.set(stateValue(next))
        await coordinator.run { coordinator, reply in
            switch next {
            case .active: coordinator.didBecomeActive()
            case .inactive: coordinator.didResignActive()
            case .background: coordinator.didEnterBackground()
            }
            reply(())
        }
    }

    /// The device locked (`protectedDataWillBecomeUnavailable`): ends the window unless it is kept open.
    public func deviceLocked() {
        phase.setLocked(true)
        coordinator.post { $0.deviceLocked() }
    }

    /// Protected data is available again.
    public func deviceUnlocked() {
        phase.setLocked(false)
    }

    public func publicKey(_ id: DeviceKeyID) async -> AuthOutcome<String> {
        let backend = backend
        return await onQueue {
            do {
                guard let value = try backend.cachedPublicKey(id: id.rawValue) else {
                    return .failed(AuthFailure(.missing, reason: "public_record_missing"))
                }
                return .success(value)
            } catch {
                return .failed(AuthFailure(.unavailable, reason: "public_record_unreadable"))
            }
        }
    }

    public func create(_ id: DeviceKeyID, biometry: Bool) async -> AuthOutcome<String> {
        let backend = backend
        guard backend.canCreateKeys else {
            Self.log.debug("device key create refused: secure_enclave_unavailable")
            return .failed(AuthFailure(.unavailable, reason: "secure_enclave_unavailable"))
        }
        guard biometry else { return await createWithoutBiometry(id) }
        let failure = FailureBox()
        let outcome: AuthOutcome<SignedValue<String>> = await authorised(id) { context in
            do {
                return try backend.create(id: id.rawValue, context: context.authorization, biometry: biometry)
            } catch let created as HardwareSshKeyCreateFailure {
                failure.set(created)
                throw created
            }
        }
        if case .failed = outcome, let created = failure.value {
            // The step and Security status only: never a key, a public key line or an identifier.
            Self.log.debug("device key create failed: \(created.description, privacy: .public)")
            return .failed(AuthFailure(.unavailable, reason: "key_create_failed", systemCode: created.status))
        }
        return outcome.map(\.value)
    }

    /// A key without biometry (#723): nothing to confirm, so no prompt. The app must still be active at the start and
    /// the end of the Keychain call (M99), as for a sign of such a key.
    private func createWithoutBiometry(_ id: DeviceKeyID) async -> AuthOutcome<String> {
        let backend = backend
        let coordinator = coordinator
        let queue = queue
        return await coordinator.run { auth, reply in
            let epoch = auth.generation
            queue.async {
                let result = Result { try backend.create(id: id.rawValue, context: LAContext(), biometry: false) }
                coordinator.post { auth in
                    auth.whenOperationEnds(epoch: epoch) { failure in
                        if let failure { reply(Self.outcome(failure, nil)); return }
                        switch result {
                        case let .success(value): reply(.success(value))
                        case let .failure(created as HardwareSshKeyCreateFailure):
                            Self.log.debug("device key create failed: \(created.description, privacy: .public)")
                            reply(.failed(AuthFailure(.unavailable, reason: "key_create_failed",
                                                      systemCode: created.status)))
                        case .failure:
                            reply(.failed(AuthFailure(.unavailable, reason: "key_create_failed")))
                        }
                    }
                }
            }
        }
    }

    private static var log: Logger { Logger(subsystem: "net.potafree.shinphony", category: "device-key") }

    private final class FailureBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: HardwareSshKeyCreateFailure?
        var value: HardwareSshKeyCreateFailure? { lock.withLock { stored } }
        func set(_ failure: HardwareSshKeyCreateFailure) { lock.withLock { stored = failure } }
    }

    public func sign(_ id: DeviceKeyID, data: Data) async -> AuthOutcome<DeviceKeySignature> {
        guard data.count <= 65536 else { return .failed(AuthFailure(.invalidInput, reason: "data_too_large")) }
        let backend = backend
        let outcome: AuthOutcome<SignedValue<Data>> = await keyOperation(id) { context in
            try HardwareSshKeychain.rawSignature(key: backend.key(id: id.rawValue, context: context), data: data)
        }
        return outcome.map { DeviceKeySignature(raw: $0.value, unlock: $0.unlock) }
    }

    public func signingKey(_ id: DeviceKeyID) async -> AuthOutcome<DeviceSigningKey> {
        let backend = backend
        let outcome: AuthOutcome<SignedValue<DeviceSigningKey>> = await keyOperation(id) { context in
            DeviceSigningKey(secKey: try backend.key(id: id.rawValue, context: context), unlock: .withoutBiometry)
        }
        return outcome.map { DeviceSigningKey(secKey: $0.value.secKey, unlock: $0.unlock) }
    }

    public func signingKeyWithoutPrompt(_ id: DeviceKeyID) async -> AuthOutcome<DeviceSigningKey> {
        let backend = backend
        let outcome: AuthOutcome<SignedValue<DeviceSigningKey>> = await keyOperation(id, silent: true) { context in
            DeviceSigningKey(secKey: try backend.key(id: id.rawValue, context: context), unlock: .withoutBiometry)
        }
        return outcome.map { DeviceSigningKey(secKey: $0.value.secKey, unlock: $0.unlock) }
    }

    public func delete(_ id: DeviceKeyID) async -> AuthOutcome<Bool> {
        let backend = backend
        return await onQueue {
            backend.delete(id: id.rawValue)
                ? .success(true) : .failed(AuthFailure(.storage, reason: "key_delete_failed"))
        }
    }

    public func opensWithoutBiometry(_ id: DeviceKeyID) async -> Bool {
        let backend = backend
        return await onQueue { backend.opensWithoutBiometry(id: id.rawValue) }
    }

    public func hasOpenWindow() async -> Bool {
        await coordinator.run { coordinator, reply in coordinator.openWindowWhenActive { reply($0) } }
    }

    public func configure(_ window: UnlockWindow) async {
        lock.withLock { alwaysAsk = window.alwaysAsk }
        await coordinator.run { coordinator, reply in
            coordinator.configure(cacheWindow: window.seconds, maxAge: window.maxAgeSeconds, keepOpen: window.keepOpen)
            reply(())
        }
    }

    public func lockNow() async {
        await coordinator.run { coordinator, reply in
            coordinator.invalidate(reason: "lock_now")
            reply(())
        }
    }

    private struct SignedValue<Value: Sendable>: Sendable {
        let value: Value
        let unlock: UnlockFacts
    }

    /// A sign of a key created without biometry skips the confirmation; everything else goes through `authorised`.
    private func keyOperation<Value: Sendable>(
        _ id: DeviceKeyID, silent: Bool = false, _ operation: @escaping @Sendable (LAContext?) throws -> Value
    ) async -> AuthOutcome<SignedValue<Value>> {
        let backend = backend
        let open = await onQueue { backend.opensWithoutBiometry(id: id.rawValue) }
        guard open else { return await authorised(id, silent: silent) { try operation($0.authorization) } }
        let coordinator = coordinator
        let queue = queue
        return await coordinator.run { auth, reply in
            let epoch = auth.generation
            queue.async {
                let result = Result { try operation(nil) }
                coordinator.post { auth in
                    auth.whenOperationEnds(epoch: epoch) { failure in
                        if let failure { reply(Self.outcome(failure, nil)); return }
                        switch result {
                        case let .success(value): reply(.success(SignedValue(value: value, unlock: .withoutBiometry)))
                        case let .failure(error): reply(.failed(Self.unusable(error, prompted: false)))
                        }
                    }
                }
            }
        }
    }

    /// Waits for the app to be active, confirms with Face ID unless the window covers it, runs `operation` off the
    /// main thread and hands the result over only once the app is active again in the same epoch. `silent` never
    /// confirms: the open window is checked and reused in one main-thread step, anything else answers
    /// `DeviceKeyWindow.closed`.
    private func authorised<Value: Sendable>(
        _ id: DeviceKeyID, silent: Bool = false, _ operation: @escaping @Sendable (Context) throws -> Value
    ) async -> AuthOutcome<SignedValue<Value>> {
        let force = lock.withLock { alwaysAsk.contains(id) }
        let coordinator = coordinator
        let queue = queue
        let boxed = UncheckedBox<Context>.self
        return await coordinator.run { auth, reply in
            let closed = {
                reply(.failed(AuthFailure(.unavailable, reason: DeviceKeyWindow.closedReason, prompted: false)))
            }
            let confirm: (@escaping (Result<Context, HardwareSshAuthFailure>, HardwareSshUnlockDecision) -> Void)
                -> Void = { body in
                guard silent else { auth.authenticateExplained(force: force, body); return }
                auth.whenActive { failure in
                    if let failure { body(.failure(failure), .none); return }
                    guard !force, auth.hasOpenWindow else { closed(); return }
                    auth.authenticateExplained(force: false, body)
                }
            }
            confirm { result, decision in
                let context: Context
                switch result {
                case let .failure(failure) where silent && failure.code == "biometry_busy": closed(); return
                case let .failure(failure): reply(Self.outcome(failure, decision)); return
                case let .success(confirmed): context = confirmed
                }
                let epoch = auth.generation
                let mark = auth.beginOperation()
                let held = boxed.init(context)
                queue.async {
                    let result = Result { try operation(held.value) }
                    coordinator.post { auth in
                        let signed = auth.endSigning(mark)
                        auth.whenOperationEnds(epoch: epoch) { failure in
                            if let failure { reply(Self.outcome(failure, decision)); return }
                            switch result {
                            case let .success(value):
                                reply(.success(SignedValue(value: value,
                                                           unlock: Self.facts(decision, auth.operationFacts(signed)))))
                            case let .failure(error):
                                reply(.failed(Self.unusable(error, prompted: !decision.reused)))
                            }
                        }
                    }
                }
            }
        }
    }

    private func onQueue<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body()) }
        }
    }

    static func facts(_ decision: HardwareSshUnlockDecision, _ operation: [String: Any]) -> UnlockFacts {
        UnlockFacts(biometry: true, reused: decision.reused, why: decision.why, ageSeconds: decision.ageSeconds,
                    signMilliseconds: operation["ms"] as? Int, waitMilliseconds: operation["wait_ms"] as? Int,
                    wentInactive: operation["inactive"] as? Bool ?? false)
    }

    static func outcome<T>(_ failure: HardwareSshAuthFailure, _ decision: HardwareSshUnlockDecision?) -> AuthOutcome<T> {
        let unlock = decision.flatMap { decision in
            decision.why == nil && !decision.reused ? nil
                : UnlockFacts(biometry: true, reused: decision.reused, why: decision.why, ageSeconds: decision.ageSeconds,
                              signMilliseconds: nil, waitMilliseconds: nil, wentInactive: false)
        }
        switch failure.code {
        case "biometry_cancelled": return .cancelled(reason: failure.reason, unlock: unlock)
        case "foreground_required", "biometry_interrupted": return .interrupted(reason: failure.reason, unlock: unlock)
        case "biometry_busy": return .failed(AuthFailure(.busy, reason: failure.reason))
        default:
            return .failed(AuthFailure(.unavailable, reason: failure.reason, systemCode: failure.systemCode,
                                       prompted: prompted(failure, decision)))
        }
    }

    /// Whether Face ID was shown before `failure`: an evaluation failure after a prompt decision; a foreground
    /// failure before any decision; unknown where the system may refuse before or after showing it (#735).
    static func prompted(_ failure: HardwareSshAuthFailure, _ decision: HardwareSshUnlockDecision?) -> Bool? {
        guard let decision, !decision.reused, decision.why != nil else { return false }
        switch failure.code {
        case "biometry_failed": return true
        case "biometry_unavailable", "biometry_locked_out": return nil
        default: return false
        }
    }

    /// The Keychain did not hand out the key (#735): `key_unusable` with the Security status of the lookup, or
    /// `key_not_enclave` when the item found is not a Secure Enclave key.
    static func unusable(_ error: any Error, prompted: Bool) -> AuthFailure {
        if let lookup = error as? HardwareSshKeyLookupFailure {
            return lookup.stage == "token"
                ? AuthFailure(.unavailable, reason: "key_not_enclave", prompted: prompted)
                : AuthFailure(.unavailable, reason: "key_unusable", systemCode: lookup.status, prompted: prompted)
        }
        let status = error is HardwareSshKeyError ? nil : (error as NSError).code
        return AuthFailure(.unavailable, reason: "key_unusable", systemCode: status, prompted: prompted)
    }
}

extension SecureEnclaveDeviceKeyStore where Context == DeviceHardwareSshBiometricContext {
    /// The shipping store: Secure Enclave Keychain and the real Face ID context.
    public static func system(lifecycle: any LifecyclePhaseSource, clock: any AppClock) async
        -> SecureEnclaveDeviceKeyStore<DeviceHardwareSshBiometricContext> {
        await make(backend: KeychainDeviceKeyBackend(), lifecycle: lifecycle, clock: clock,
                   makeContext: { DeviceHardwareSshBiometricContext() })
    }
}

extension AuthOutcome {
    func map<T: Sendable>(_ transform: (Value) -> T) -> AuthOutcome<T> {
        switch self {
        case let .success(value): .success(transform(value))
        case let .cancelled(reason, unlock): .cancelled(reason: reason, unlock: unlock)
        case let .interrupted(reason, unlock): .interrupted(reason: reason, unlock: unlock)
        case let .failed(failure): .failed(failure)
        }
    }
}

final class UncheckedBox<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

func seconds(_ duration: Duration) -> TimeInterval {
    let parts = duration.components
    return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
}

func stateValue(_ phase: LifecyclePhase) -> HardwareSshApplicationStateValue {
    switch phase {
    case .active: .active
    case .inactive: .inactive
    case .background: .background
    }
}

extension HardwareSshApplicationStateValue {
    var shared: HardwareSshApplicationState {
        switch self {
        case .active: .active
        case .inactive: .inactive
        case .background: .background
        case .locked: .locked
        }
    }
}
