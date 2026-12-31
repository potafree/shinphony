import Dispatch
import Foundation
@preconcurrency import ShinAuthShared
import ShinKit

/// `ProtectedPasswordStore` over the request owner the Flutter app ships (`ProtectedPasswordAccess`): one request at a
/// time, a fresh `LAContext` per request, the blocking Keychain call on one serial queue and the result handed over
/// only while the app is active in the same epoch (M99). A cancelled calling task ends the request at once and is
/// reported as `cancelled`; a later delete is queued behind the Keychain call that may still be unwinding (M44).
public final class KeychainProtectedPasswordStore<Context: ProtectedPasswordContext & SendableMetatype>:
    ProtectedPasswordStore, @unchecked Sendable {
    public typealias DeleteItem = @Sendable (_ id: String, _ binding: String) throws -> Void

    private let access: MainBound<ProtectedPasswordAccess<Context>>
    private let phase: PhaseBox
    private let deleteItem: DeleteItem
    private let requiresFaceID: @Sendable () async -> Bool
    private let saveChoice: SaveChoice
    private let plainGate: PlainPasswordGate
    private var listener: Task<Void, Never>?

    private init(access: ProtectedPasswordAccess<Context>, phase: PhaseBox, deleteItem: @escaping DeleteItem,
                 requiresFaceID: @escaping @Sendable () async -> Bool, saveChoice: SaveChoice,
                 plainGate: PlainPasswordGate) {
        self.access = MainBound(access)
        self.phase = phase
        self.deleteItem = deleteItem
        self.requiresFaceID = requiresFaceID
        self.saveChoice = saveChoice
        self.plainGate = plainGate
    }

    deinit {
        listener?.cancel()
        access.post { $0.close() }
    }

    public static func make(lifecycle: any LifecyclePhaseSource, clock: any AppClock,
                            makeContext: @escaping @Sendable () -> Context,
                            deleteItem: @escaping DeleteItem) async -> KeychainProtectedPasswordStore<Context> {
        await make(lifecycle: lifecycle, clock: clock, requiresFaceID: { true }, makeContext: { _ in makeContext() },
                   deleteItem: deleteItem)
    }

    /// `requiresFaceID` is read at each save (#723): off, the new item has no biometry flag. `makeContext` gets the
    /// choice of the save in progress (true for reads, which find either kind). `plainGate` asks before a password
    /// saved without Face ID is read (round 2: through the app gate, so only while Face ID is on).
    public static func make(lifecycle: any LifecyclePhaseSource, clock: any AppClock,
                            requiresFaceID: @escaping @Sendable () async -> Bool,
                            makeContext: @escaping @Sendable (_ biometry: Bool) -> Context,
                            deleteItem: @escaping DeleteItem,
                            plainGate: PlainPasswordGate = .none) async -> KeychainProtectedPasswordStore<Context> {
        let phase = PhaseBox(stateValue(await lifecycle.currentPhase()))
        let choice = SaveChoice()
        let access = ProtectedPasswordAccess<Context>(
            state: { phase.current.shared },
            clock: { seconds(clock.uptime) },
            makeContext: { makeContext(choice.take()) })
        let store = KeychainProtectedPasswordStore(access: access, phase: phase, deleteItem: deleteItem,
                                                   requiresFaceID: requiresFaceID, saveChoice: choice,
                                                   plainGate: plainGate)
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
        await access.run { access, reply in
            switch next {
            case .active: access.didBecomeActive()
            case .inactive: break
            case .background: access.invalidate()
            }
            reply(())
        }
    }

    /// The device locked: ends a running request.
    public func deviceLocked() {
        phase.setLocked(true)
        access.post { $0.invalidate() }
    }

    public func deviceUnlocked() {
        phase.setLocked(false)
    }

    public func save(_ password: String, for key: ProtectedPasswordKey) async -> AuthOutcome<Bool> {
        guard !password.isEmpty, password.utf8.count <= 65536 else {
            return .failed(AuthFailure(.invalidInput, reason: "password_size"))
        }
        let biometry = await requiresFaceID()
        let outcome = await request(key, saving: Data(password.utf8), biometry: biometry)
        return outcome.map { _ in true }
    }

    public func read(_ key: ProtectedPasswordKey) async -> AuthOutcome<String> {
        if let stop = await askBeforePlainRead(key) { return stop }
        switch await request(key, saving: nil) {
        case let .success(data):
            guard let data, let value = String(data: data, encoding: .utf8) else {
                return .failed(AuthFailure(.unavailable, reason: "item_encoding"))
            }
            return .success(value)
        case let .cancelled(reason, unlock): return .cancelled(reason: reason, unlock: unlock)
        case let .interrupted(reason, unlock): return .interrupted(reason: reason, unlock: unlock)
        case let .failed(failure): return .failed(failure)
        }
    }

    /// A password saved without Face ID has no biometry flag of its own: while Face ID is on, the gate asks for it
    /// as for a key, within the Ask-again window. Nil: go on and read.
    private func askBeforePlainRead(_ key: ProtectedPasswordKey) async -> AuthOutcome<String>? {
        let exists = plainGate.exists
        let found = await Task.detached { exists(key) }.value
        guard found else { return nil }
        switch await plainGate.unlock(key) {
        case .notNeeded, .reused, .confirmed: return nil
        case .refused: return .interrupted(reason: "needs_unlock")
        case .cancelled: return .cancelled(reason: "user_cancelled")
        case .interrupted: return .interrupted(reason: "interrupted")
        case .unavailable: return .failed(AuthFailure(.unavailable, reason: "biometry_unavailable"))
        }
    }

    public func delete(_ key: ProtectedPasswordKey) async -> AuthOutcome<Bool> {
        let deleteItem = deleteItem
        return await access.run { access, reply in
            access.cleanup({ try deleteItem(key.id, key.binding) }) { result in
                switch result {
                case .success: reply(.success(true))
                case let .failure(failure): reply(Self.outcome(failure, callerCancelled: false))
                }
            }
        }
    }

    private func request(_ key: ProtectedPasswordKey, saving: Data?, biometry: Bool = true) async -> AuthOutcome<Data?> {
        let cancel = CancelFlag()
        let access = access
        let choice = saveChoice
        return await withTaskCancellationHandler {
            await access.run { access, reply in
                guard !cancel.isSet else { reply(.cancelled(reason: "caller_cancelled")); return }
                // The context is made inside `request`, on the main thread, right after this.
                choice.set(saving == nil ? true : biometry)
                access.request(id: key.id, binding: key.binding, saving: saving) { result in
                    switch result {
                    case let .success(data): reply(.success(data))
                    case let .failure(failure): reply(Self.outcome(failure, callerCancelled: cancel.isSet))
                    }
                }
            }
        } onCancel: {
            cancel.set()
            access.post { $0.invalidate() }
        }
    }

    static func outcome<T>(_ failure: ProtectedPasswordFailure, callerCancelled: Bool) -> AuthOutcome<T> {
        var cause = failure
        var stage: ProtectedPasswordStage?
        var status: Int?
        if case let .diagnosed(inner, place, osStatus, laError) = failure {
            cause = inner
            stage = place
            status = osStatus ?? laError
        }
        let reason = stage?.rawValue ?? "request"
        switch cause {
        case .cancelled: return .cancelled(reason: "user_cancelled")
        case .interrupted:
            return callerCancelled ? .cancelled(reason: "caller_cancelled") : .interrupted(reason: "interrupted")
        case .busy: return .failed(AuthFailure(.busy, reason: "concurrent_request"))
        case .missing: return .failed(AuthFailure(.missing, reason: reason, systemCode: status))
        case .unavailable: return .failed(AuthFailure(.unavailable, reason: reason, systemCode: status))
        case .storage, .diagnosed: return .failed(AuthFailure(.storage, reason: reason, systemCode: status))
        }
    }
}

extension KeychainProtectedPasswordStore where Context == KeychainProtectedPasswordContext {
    /// The shipping store: behind `biometryCurrentSet` while `requiresFaceID` answers true, a plain this-device-only
    /// item otherwise (#723).
    /// `unlockPlain` is the app gate's ask for a password saved without Face ID (it answers `notNeeded` while off).
    public static func system(lifecycle: any LifecyclePhaseSource, clock: any AppClock,
                              requiresFaceID: @escaping @Sendable () async -> Bool,
                              unlockPlain: @escaping @Sendable (ProtectedPasswordKey) async -> KeyUnlock) async
        -> KeychainProtectedPasswordStore<KeychainProtectedPasswordContext> {
        await make(lifecycle: lifecycle, clock: clock, requiresFaceID: requiresFaceID,
                   makeContext: { KeychainProtectedPasswordContext(biometry: $0) },
                   deleteItem: { try KeychainProtectedPasswordContext.delete(id: $0, binding: $1) },
                   plainGate: PlainPasswordGate(
                       exists: { KeychainProtectedPasswordContext.hasPlainItem(id: $0.id, binding: $0.binding) },
                       unlock: unlockPlain))
    }
}

extension KeychainProtectedPasswordContext: SendableMetatype {}

/// Round 2 of #723: how a read finds a password saved without Face ID (no prompt) and asks the app gate for it.
public struct PlainPasswordGate: Sendable {
    public let exists: @Sendable (ProtectedPasswordKey) -> Bool
    public let unlock: @Sendable (ProtectedPasswordKey) async -> KeyUnlock

    public init(exists: @escaping @Sendable (ProtectedPasswordKey) -> Bool,
                unlock: @escaping @Sendable (ProtectedPasswordKey) async -> KeyUnlock) {
        self.exists = exists
        self.unlock = unlock
    }

    /// No plain items are looked for.
    public static let none = PlainPasswordGate(exists: { _ in false }, unlock: { _ in .notNeeded })
}

/// The biometry choice of the request being started, handed to its context.
final class SaveChoice: @unchecked Sendable {
    private let lock = NSLock()
    private var value = true

    func set(_ biometry: Bool) { lock.withLock { value = biometry } }

    func take() -> Bool {
        lock.withLock {
            defer { value = true }
            return value
        }
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() { lock.withLock { value = true } }
}
