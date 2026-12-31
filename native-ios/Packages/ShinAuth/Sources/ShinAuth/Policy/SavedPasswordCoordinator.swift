import Foundation
import ShinKit
import ShinModels

/// What happens to a connection's saved password when it moves to a device key. There is no default.
public enum SavedPasswordChoice: String, Sendable, Hashable, CaseIterable {
    case keepProtected
    case remove
}

/// The saved routes. A save may persist and still fail its read-back; the coordinator treats that as unconfirmed.
public protocol CredentialRouteStore: Sendable {
    func load() async throws -> [ServerProfile]
    func save(_ routes: [ServerProfile]) async throws
}

/// Ordinary stored secrets (passwords and imported-key passphrases), keyed by owner id.
public protocol OrdinaryPasswordStore: Sendable {
    func password(owner: String) async throws -> String
    func save(_ password: String, owner: String) async throws
    func delete(owner: String) async throws
}

/// The network side of a login change. Implemented over `ShinConnect`; checks `operation` before using a credential.
public protocol LoginProof: Sendable {
    /// The pinned host keys of the target, for the binding. Empty when none was verified.
    func trustedHostKeys(for route: ServerProfile) async throws -> [String]
    func verifyPassword(_ password: String, for route: ServerProfile, operation: PasswordOperation) async throws
    func verifyKey(_ keyID: String, for route: ServerProfile) async throws
}

/// The device-key steps of a login change. Implemented by the pairing package.
public protocol DeviceKeyLogin: Sendable {
    func install(_ keyID: String, on route: ServerProfile) async throws
    /// Throws unless the target proved it accepted a signature from this key.
    func proveUse(_ keyID: String, on route: ServerProfile) async throws
    /// Marks the setup of `keyID` for `routeID` complete. Called only after the password cleanup succeeded.
    func complete(_ keyID: String, routeID: String) async
    func isComplete(_ keyID: String, routeID: String) async -> Bool
}

/// A short foreground operation. It ends when the app goes to the background, when the connection it started from
/// changes, and, at the moment a credential is used, when the app is inactive.
public final class PasswordOperation: @unchecked Sendable {
    private let lifecycle: any LifecyclePhaseSource
    private let current: @Sendable () async -> Bool
    private let lock = NSLock()
    private var ended = false

    public init(lifecycle: any LifecyclePhaseSource, current: @escaping @Sendable () async -> Bool) {
        self.lifecycle = lifecycle
        self.current = current
    }

    public func check(usingCredential: Bool = false) async throws {
        let phase = await lifecycle.currentPhase()
        let stillCurrent = await current()
        let stop = lock.withLock { ended } || !stillCurrent || phase == .background
            || (usingCredential && phase == .inactive)
        guard stop else { return }
        end()
        throw PasswordTransactionError.operationEnded
    }

    public func run<T>(_ body: () async throws -> T) async throws -> T {
        defer { end() }
        try await check()
        let value = try await body()
        try await check()
        return value
    }

    func end() {
        lock.withLock { ended = true }
    }
}

/// The protected password transaction (C-05). Every operation that touches the routes and the protected Keychain
/// items is journaled first, saved, read back, then committed and cleaned up. A protected or removed password is
/// never served from ordinary storage or a cached prompt. A protected write that was cancelled may still land after
/// the cancel (M44): the journal owns the slot and recovery removes it.
public actor ProtectedPasswordCoordinator {
    private let routes: any CredentialRouteStore
    private let ordinary: any OrdinaryPasswordStore
    private let protected: any ProtectedPasswordStore
    private let proof: any LoginProof
    private let lifecycle: any LifecyclePhaseSource
    private let transactions: ProtectedPasswordTransactions

    public private(set) var current: [ServerProfile] = []
    private var recoveryFailed = false
    private var busy = false
    private var expected: ServerProfile?

    public init(routes: any CredentialRouteStore, ordinary: any OrdinaryPasswordStore,
                protected: any ProtectedPasswordStore, journal: any PasswordJournalStore, proof: any LoginProof,
                lifecycle: any LifecyclePhaseSource) {
        self.routes = routes
        self.ordinary = ordinary
        self.protected = protected
        self.proof = proof
        self.lifecycle = lifecycle
        transactions = ProtectedPasswordTransactions(journal: journal, passwords: protected)
    }

    public func load() async throws {
        current = try await routes.load()
    }

    public func replaceCurrent(_ next: [ServerProfile]) {
        current = next
    }

    /// Finishes journaled operations against memory and the saved routes.
    public func recover() async throws {
        try claim()
        defer { release() }
        try await recoverAll()
    }

    /// The ordinary saved password; empty for a protected or removed one.
    public func savedPassword(_ routeID: String) async throws -> String {
        guard !recoveryFailed else { throw PasswordTransactionError.recoveryPending }
        guard let route = route(routeID) else { return try await ordinary.password(owner: routeID) }
        return route.hasProtectedPassword || route.passwordRemoved ? "" : try await ordinary.password(owner: route.id)
    }

    /// The secret a connection may use without asking: never one for a protected or removed password, whatever a
    /// shared owner or an earlier prompt holds.
    public func profileSecret(_ route: ServerProfile, prompted: String?) async throws -> String {
        guard !recoveryFailed else { throw PasswordTransactionError.recoveryPending }
        if route.hasProtectedPassword || route.passwordRemoved { return "" }
        if let prompted { return prompted }
        return try await savedPassword(route.id)
    }

    public func saveOrdinaryPassword(_ routeID: String, _ password: String) async throws {
        if let route = route(routeID), route.hasProtectedPassword || route.passwordRemoved {
            throw PasswordTransactionError.protectedOnlyThroughLogin
        }
        try await ordinary.save(password, owner: routeID)
    }

    public func hasSavedLoginPassword(_ routeID: String) async throws -> Bool {
        guard let route = route(routeID) else { throw PasswordTransactionError.routeMissing }
        if route.passwordRemoved { return false }
        if route.hasProtectedPassword { return true }
        if route.authMethod == .sshKey && !route.usesDeviceKey { return false }
        return !(try await ordinary.password(owner: route.id)).isEmpty
    }

    /// The password part of moving a route to a device key: keep the saved password protected, or remove it.
    public func adoptDeviceKey(_ routeID: String, keyID: String, choice: SavedPasswordChoice?,
                               login: any DeviceKeyLogin) async throws {
        try claim()
        defer { release() }
        guard let original = route(routeID) else { throw PasswordTransactionError.routeMissing }
        let operation = operation(for: original)
        var failure: (any Error)?
        do {
            try await adopt(original, keyID: keyID, choice: choice, login: login, operation: operation)
        } catch {
            failure = error
        }
        operation.end()
        try await recoverAll()
        if let failure { throw failure }
    }

    /// SSH login: remove the saved password, switch method, or verify and protect a password.
    public func changeLogin(_ routeID: String, method: AuthMethod? = nil, keyID: String? = nil,
                            password: String? = nil, saveProtected: Bool = false, removeSaved: Bool = false,
                            login: (any DeviceKeyLogin)? = nil) async throws {
        guard !recoveryFailed else { throw PasswordTransactionError.recoveryPending }
        try claim()
        defer { release() }
        guard let original = route(routeID) else { throw PasswordTransactionError.routeMissing }
        let operation = operation(for: original)
        defer { operation.end() }
        try await operation.check()
        try await recoverAll()
        var updated = original
        var slot = original.protectedPassword
        var transaction: String?
        if removeSaved {
            transaction = try await transactions.begin(removed: slot, legacyOwner: routeID, route: routeID)
            updated.protectedPassword = nil
            updated.passwordRemoved = true
        } else if (saveProtected ? .password : method ?? original.authMethod) == .password {
            let value: String = if let password {
                password
            } else if let slot {
                try await read(slot)
            } else {
                original.passwordRemoved ? "" : try await ordinary.password(owner: routeID)
            }
            guard !value.isEmpty else { throw PasswordTransactionError.passwordRequired }
            try await operation.check()
            var target = original
            target.authMethod = .password
            try await proof.verifyPassword(value, for: target, operation: operation)
            try await operation.check()
            if saveProtected {
                let previous = slot
                let next = try await newSlot(original)
                slot = next
                transaction = try await transactions.begin(added: next, removed: previous, legacyOwner: routeID,
                                                           route: routeID)
                try await protect(next, value)
                try await operation.check()
                updated.protectedPassword = next
                updated.passwordRemoved = false
            }
            if password != nil, !saveProtected, slot == nil, original.authMethod == .sshKey, !original.usesDeviceKey {
                updated.protectedPassword = nil
                updated.passwordRemoved = true
            }
            updated.authMethod = saveProtected && method == nil ? original.authMethod : .password
        } else {
            let selected = keyID ?? original.identityKeyId
            if let selected, DeviceKeyID(selected) != nil {
                guard let login, await login.isComplete(selected, routeID: routeID) else {
                    throw PasswordTransactionError.deviceKeyNotSetUp
                }
                try await login.proveUse(selected, on: original)
            } else {
                guard let selected else { throw PasswordTransactionError.keyRequired }
                try await proof.verifyKey(selected, for: original)
            }
            updated.authMethod = .sshKey
            updated.identityKeyId = selected
        }
        try await operation.check()
        let persisted = try await saveConfirmed(replacing: updated)
        try await operation.check()
        if let transaction { try await transactions.committed(transaction) }
        try await recoverPasswords(persisted, durable: nil)
    }

    /// A profile edit. A protected or removed password, and the login method of such a route, change only through
    /// `changeLogin`; a changed target drops its protected password after the save is confirmed.
    public func saveRoute(_ route: ServerProfile, password: String = "") async throws {
        try claim()
        defer { release() }
        var normalized = route
        var transaction: String?
        if let previous = self.route(route.id), previous.hasProtectedPassword || previous.passwordRemoved {
            if !password.isEmpty || previous.authMethod != route.authMethod || previous.identityKeyId != route.identityKeyId
                || previous.identityFile != route.identityFile {
                throw PasswordTransactionError.protectedOnlyThroughLogin
            }
            let targetChanged = previous.host != route.host || previous.port != route.port
                || previous.username != route.username
            if targetChanged, let slot = previous.protectedPassword {
                transaction = try await transactions.begin(removed: slot, legacyOwner: previous.id, route: previous.id)
            }
            normalized.protectedPassword = targetChanged ? nil : previous.protectedPassword
            normalized.passwordRemoved = targetChanged || previous.passwordRemoved
        }
        if let index = current.firstIndex(where: { $0.id == route.id }) {
            current[index] = normalized
        } else {
            current.append(normalized)
        }
        if !normalized.hasProtectedPassword && !normalized.passwordRemoved {
            try await ordinary.save(password, owner: normalized.id)
        }
        try await routes.save(current)
        guard let transaction else { return }
        let durable = try await routes.load()
        guard durable == current else { throw PasswordTransactionError.recoveryNeedsReload }
        try await transactions.committed(transaction)
        try await recoverPasswords(durable, durable: nil)
    }

    private func adopt(_ original: ServerProfile, keyID: String, choice: SavedPasswordChoice?,
                       login: any DeviceKeyLogin, operation: PasswordOperation) async throws {
        let owner = original.id
        let old = !original.hasProtectedPassword && !original.passwordRemoved
            ? try await ordinary.password(owner: owner) : ""
        let hasSaved = original.hasProtectedPassword || !old.isEmpty
        guard let resolved = choice ?? (hasSaved ? nil : .remove) else {
            throw PasswordTransactionError.choiceRequired
        }
        try await operation.check()
        let previous = original.protectedPassword
        var retained: ProtectedPasswordKey?
        if resolved == .keepProtected {
            if let previous {
                _ = try await read(previous)
                try await operation.check()
                retained = previous
            } else {
                retained = try await newSlot(original)
            }
        }
        let transaction = try await transactions.begin(added: previous == nil ? retained : nil,
                                                       removed: resolved == .remove ? previous : nil,
                                                       legacyOwner: owner, route: owner)
        if let retained, previous == nil {
            try await protect(retained, old)
            try await operation.check()
        }
        try await login.install(keyID, on: original)
        try await operation.check()
        try await login.proveUse(keyID, on: original)
        try await operation.check()
        var updated = original
        updated.authMethod = .sshKey
        updated.identityKeyId = keyID
        updated.identityFile = nil
        updated.protectedPassword = retained
        updated.passwordRemoved = retained == nil
        _ = try await saveConfirmed(replacing: updated)
        try await operation.check()
        let durable = try await routes.load()
        guard durable == current else { throw PasswordTransactionError.recoveryNeedsReload }
        try await transactions.committed(transaction)
        try await recoverPasswords(durable, durable: nil)
        await login.complete(keyID, routeID: owner)
    }

    private func saveConfirmed(replacing updated: ServerProfile) async throws -> [ServerProfile] {
        let next = current.map { $0.id == updated.id ? updated : $0 }
        try await routes.save(next)
        let persisted = try await routes.load()
        guard persisted == next else { throw PasswordTransactionError.saveNotConfirmed }
        current = next
        expected = updated
        return persisted
    }

    private func recoverAll() async throws {
        do {
            let durable = try await routes.load()
            try await recoverPasswords(current + durable, durable: durable)
            recoveryFailed = false
        } catch {
            recoveryFailed = true
            throw error
        }
    }

    private func recoverPasswords(_ routes: [ServerProfile], durable: [ServerProfile]?) async throws {
        let ordinary = ordinary
        try await transactions.recover(routes, durable: durable) { owner in
            if !ServerProfile.needsOrdinaryCredential(routes, owner: owner) {
                try await ordinary.delete(owner: owner)
            }
        }
    }

    private func newSlot(_ target: ServerProfile) async throws -> ProtectedPasswordKey {
        let id = "pw-bio:" + UUID().uuidString.lowercased()
        let binding = try ProtectedPasswordBinding.make(target, owner: id,
                                                        pins: try await proof.trustedHostKeys(for: target))
        guard let key = ProtectedPasswordKey(id: id, binding: binding) else {
            throw PasswordTransactionError.invalidRecord
        }
        return key
    }

    private func protect(_ slot: ProtectedPasswordKey, _ password: String) async throws {
        let outcome = await protected.save(password, for: slot)
        if case .success = outcome { return }
        throw PasswordTransactionError.protection(Self.cause(outcome.unlockOutcome))
    }

    private func read(_ slot: ProtectedPasswordKey) async throws -> String {
        let outcome = await protected.read(slot)
        if let value = outcome.value { return value }
        throw PasswordTransactionError.protection(Self.cause(outcome.unlockOutcome))
    }

    private static func cause(_ outcome: UnlockOutcome) -> UnlockCause {
        switch outcome {
        case .cancelled: .faceIDCancelled
        case .interrupted: .unlockInterrupted
        case .unlocked, .unavailable: .unlockUnavailable
        }
    }

    private func route(_ id: String) -> ServerProfile? {
        current.first { $0.id == id }
    }

    private func routeUnchanged(_ id: String) -> Bool {
        expected != nil && route(id) == expected
    }

    private func operation(for original: ServerProfile) -> PasswordOperation {
        expected = original
        let id = original.id
        return PasswordOperation(lifecycle: lifecycle) { [weak self] in
            await self?.routeUnchanged(id) ?? false
        }
    }

    private func claim() throws {
        guard !busy else { throw PasswordTransactionError.busy }
        busy = true
    }

    private func release() {
        busy = false
        expected = nil
    }
}
