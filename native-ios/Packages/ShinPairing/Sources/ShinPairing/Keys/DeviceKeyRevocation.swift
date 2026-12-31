import Foundation
import ShinAuth
import ShinModels

/// The durable checkpoints of a device key removal, in the order they are written (`revocationPhase`).
public enum DeviceKeyRevocationPhase: String, Sendable, CaseIterable {
    /// About to ask the computer's Hook to remove the public key.
    case remotePending
    /// The computer confirmed; from here on no SSH connection or password is needed again.
    case remoteRevoked
    /// The phone's Secure Enclave key is gone; only the key list entry remains.
    case localKeyRemoved
    case complete
}

/// The Hook a removal may run: verified on this phone before, or prepared now against the signed catalog. ShinPairing
/// asks for it through `VerifiedHookPreparer`; the Hook package (NR-60) implements it.
public struct VerifiedHook: Sendable {
    public let runner: any HookCommandRunner
    /// The 64-hex SHA-256 of the helper that was verified; kept in the journal as the receipt for offline retries.
    public let helperHash: String

    public init(runner: any HookCommandRunner, helperHash: String) {
        self.runner = runner
        self.helperHash = helperHash
    }
}

public protocol VerifiedHookPreparer: Sendable {
    /// Whether this phone verified `hash` against the pinned publisher before (a legacy `helperHash` counts only then).
    func knowsVerifiedHelperHash(_ hash: String) async -> Bool
    /// Makes the Hook on `connection` safe to run. With a receipt a verified, unchanged helper runs without the CDN;
    /// anything else (no receipt, an unsafe helper) needs the signed catalog and fails when it cannot be reached.
    func prepare(_ connection: any DeviceKeyRouteConnection, previouslyVerifiedHash: String?) async throws -> VerifiedHook
}

/// Removing a device key: remote confirm → local delete → complete. Each stage is journaled before it runs and every
/// stage can be retried after a crash or a failure; once the computer confirmed, a retry never connects again (M30).
/// This is the only writer of the final `phase: revoked` (R14).
public struct DeviceKeyRevocation: Sendable {
    let journal: any DeviceKeyMigrationJournal

    public init(journal: any DeviceKeyMigrationJournal) {
        self.journal = journal
    }

    /// The computer already removed the key; only local work is left.
    public static func needsLocalCleanup(_ record: [String: JSONValue]?) -> Bool {
        DeviceKeyRecord.needsLocalCleanup(record)
    }

    /// A removal started and has not finished.
    public static func inProgress(_ record: [String: JSONValue]?) -> Bool {
        DeviceKeyRecord.removalInProgress(record)
    }

    public func run(
        routeID: String,
        target: String,
        keyID: DeviceKeyID,
        verifiedHelperHash: String? = nil,
        isolation: isolated (any Actor)? = #isolation,
        revokeRemote: () async throws -> Void,
        savePasswordProfiles: () async throws -> Void,
        stillReferenced: () async throws -> Bool,
        deleteLocalKey: () async throws -> Void,
        removeMetadata: () async throws -> Void
    ) async throws {
        let record = try await journal.read(routeID)
        if let record, record["keyId"] != .string(keyID.rawValue) || record["target"] != .string(target) {
            throw DeviceKeySetupError.changedDuringRemoval
        }
        if record?["revocationPhase"] == .string(DeviceKeyRevocationPhase.complete.rawValue) { return }
        var saved = record ?? ["schema": .int(1), "target": .string(target), "keyId": .string(keyID.rawValue)]
        let remoteDone = Self.needsLocalCleanup(saved)
        var keyRemoved = saved["revocationPhase"] == .string(DeviceKeyRevocationPhase.localKeyRemoved.rawValue)
        if let verifiedHelperHash {
            guard verifiedHelperHash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else {
                throw DeviceKeySetupError.invalidHelperHash
            }
            saved["verifiedHelperHash"] = .string(verifiedHelperHash)
        }
        func checkpoint(_ phase: DeviceKeyRevocationPhase, record: [String: JSONValue]) async throws -> [String: JSONValue] {
            var next = record
            next["phase"] = .string(phase == .complete ? "revoked" : "revoking")
            next["revocationPhase"] = .string(phase.rawValue)
            try await journal.write(routeID, next)
            return next
        }

        if !remoteDone {
            saved = try await checkpoint(.remotePending, record: saved)
            try await revokeRemote()
        }
        saved = try await checkpoint(keyRemoved ? .localKeyRemoved : .remoteRevoked, record: saved)
        try await savePasswordProfiles()
        if try await stillReferenced() {
            saved["localKeyRetained"] = .bool(true)
        } else {
            if !keyRemoved {
                try await deleteLocalKey()
                keyRemoved = true
                saved = try await checkpoint(.localKeyRemoved, record: saved)
            }
            try await removeMetadata()
            saved["localKeyRetained"] = .bool(false)
        }
        _ = try await checkpoint(.complete, record: saved)
    }
}

/// What `DeviceKeySetup.resumePendingRevocations()` did at app start, by journal route id.
public struct RevocationResumeReport: Equatable, Sendable {
    /// Local cleanup finished.
    public var completed: [String]
    /// The computer has not confirmed yet: the person must retry with the password (no SSH at start).
    public var needsPassword: [String]
    /// Local cleanup failed again; it stays pending for the next start or a retry from the page.
    public var failed: [String]

    public init(completed: [String] = [], needsPassword: [String] = [], failed: [String] = []) {
        self.completed = completed
        self.needsPassword = needsPassword
        self.failed = failed
    }
}
