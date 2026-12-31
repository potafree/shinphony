import Foundation
import ShinModels

/// Why a protected password operation stopped. Carries no password, host or user.
public enum PasswordTransactionError: Error, Sendable, Hashable {
    /// Keep or remove the saved password must be chosen; there is no default.
    case choiceRequired
    /// An earlier cleanup failed; operations wait until `recover` succeeds.
    case recoveryPending
    /// Memory and the saved routes disagree after an unconfirmed save; reload the saved routes, then recover.
    case recoveryNeedsReload
    case invalidRecord
    case recordMissing
    /// A protected or removed password changes only through SSH login, never through ordinary storage.
    case protectedOnlyThroughLogin
    case saveNotConfirmed
    /// The app left the foreground or the connection changed while the operation ran.
    case operationEnded
    case routeMissing
    case passwordRequired
    case hostKeyNotVerified
    case deviceKeyNotSetUp
    case keyRequired
    case busy
    /// The protected write or read did not finish; a local category, never a remote refusal (M52).
    case protection(UnlockCause)
    case cleanupFailed
}

/// A protected password slot as the journal stores it.
public struct StoredPasswordSlot: Sendable, Hashable, Codable {
    public let id: String
    public let binding: String

    public init(_ key: ProtectedPasswordKey) {
        id = key.id
        binding = key.binding
    }

    public var key: ProtectedPasswordKey? { ProtectedPasswordKey(id: id, binding: binding) }
}

/// One write-ahead record. Holds opaque references and owner ids only, never a password.
public struct PasswordJournalRecord: Sendable, Hashable, Codable {
    public enum Phase: String, Sendable, Hashable, Codable {
        case preparing
        case committed
    }

    public var schema: Int
    public var phase: Phase
    public var route: String
    public var added: StoredPasswordSlot?
    public var removed: StoredPasswordSlot?
    public var legacyOwner: String?

    public init(schema: Int = 1, phase: Phase, route: String, added: StoredPasswordSlot?, removed: StoredPasswordSlot?,
                legacyOwner: String?) {
        self.schema = schema
        self.phase = phase
        self.route = route
        self.added = added
        self.removed = removed
        self.legacyOwner = legacyOwner
    }
}

/// Where the journal lives (`ssh.protectedPasswordTransactions.v1`). A read or write that fails throws.
public protocol PasswordJournalStore: Sendable {
    func load() async throws -> [String: PasswordJournalRecord]
    func save(_ id: String, _ record: PasswordJournalRecord?) async throws
}

/// Write-ahead ownership for each operation that touches both the route store and the protected Keychain items.
/// Recovery never reads a protected password and never prompts.
public struct ProtectedPasswordTransactions: Sendable {
    private let journal: any PasswordJournalStore
    private let passwords: any ProtectedPasswordStore

    public init(journal: any PasswordJournalStore, passwords: any ProtectedPasswordStore) {
        self.journal = journal
        self.passwords = passwords
    }

    public func begin(added: ProtectedPasswordKey? = nil, removed: ProtectedPasswordKey? = nil,
                      legacyOwner: String? = nil, route: String) async throws -> String {
        let id = UUID().uuidString.lowercased()
        try await journal.save(id, PasswordJournalRecord(phase: .preparing, route: route,
                                                         added: added.map(StoredPasswordSlot.init),
                                                         removed: removed.map(StoredPasswordSlot.init),
                                                         legacyOwner: legacyOwner))
        return id
    }

    public func committed(_ id: String) async throws {
        guard var record = try await journal.load()[id] else { throw PasswordTransactionError.recordMissing }
        record.phase = .committed
        try await journal.save(id, record)
    }

    /// Finishes or rolls back every journaled operation against `routes`. With `durable` (the saved routes), an
    /// operation whose saved state and memory disagree is kept for the next reload and the call throws
    /// `recoveryNeedsReload`.
    public func recover(_ routes: [ServerProfile], durable: [ServerProfile]? = nil,
                        cleanupLegacy: @Sendable (String) async throws -> Void) async throws {
        let used = Set(routes.flatMap(\.protectedSlots))
        let saved = durable.map { Set($0.flatMap(\.protectedSlots)) } ?? used
        var deferred = false
        for (id, record) in try await journal.load() {
            guard record.schema == 1 else { throw PasswordTransactionError.invalidRecord }
            let added = try record.added.map(Self.key)
            let removed = try record.removed.map(Self.key)
            let disagree = [added, removed].compactMap { $0 }.contains { used.contains($0) != saved.contains($0) }
            if disagree || !canFinalize(record.legacyOwner, routes: routes, durable: durable) {
                deferred = true
                continue
            }
            let addedIsUsed = added.map(used.contains) ?? false
            if let added, !addedIsUsed { try await delete(added) }
            if let removed, !used.contains(removed) { try await delete(removed) }
            if record.phase == .committed || addedIsUsed, let owner = record.legacyOwner {
                try await cleanupLegacy(owner)
            }
            try await journal.save(id, nil)
        }
        if deferred { throw PasswordTransactionError.recoveryNeedsReload }
    }

    private func canFinalize(_ owner: String?, routes: [ServerProfile], durable: [ServerProfile]?) -> Bool {
        guard let owner, let durable else { return true }
        return ServerProfile.needsOrdinaryCredential(routes, owner: owner)
            == ServerProfile.needsOrdinaryCredential(durable, owner: owner)
    }

    private func delete(_ key: ProtectedPasswordKey) async throws {
        guard case .success = await passwords.delete(key) else { throw PasswordTransactionError.cleanupFailed }
    }

    private static func key(_ slot: StoredPasswordSlot) throws -> ProtectedPasswordKey {
        guard let key = slot.key else { throw PasswordTransactionError.invalidRecord }
        return key
    }
}
