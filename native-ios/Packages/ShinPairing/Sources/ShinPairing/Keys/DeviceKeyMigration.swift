import Foundation
import ShinAuth
import ShinModels
import ShinStore

/// A device key's identifier and its OpenSSH public key line. `description` shows the identifier only.
public struct PublicDeviceKey: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let id: DeviceKeyID
    public let publicKey: String

    public init(id: DeviceKeyID, publicKey: String) {
        self.id = id
        self.publicKey = publicKey
    }

    public var description: String { "PublicDeviceKey(\(id.rawValue))" }
    public var debugDescription: String { description }
}

/// The per-route migration record (`ssh.hardwareMigration.v1.<routeID>`), in the Flutter build's shape. Holds
/// opaque ids, the target triple and the public key only: never a password or private key.
public protocol DeviceKeyMigrationJournal: Sendable {
    func read(_ routeID: String) async throws -> [String: JSONValue]?
    func write(_ routeID: String, _ record: [String: JSONValue]) async throws
}

/// The journal in UserDefaults through `ShinStore`, in the original key family.
public actor DefaultsDeviceKeyMigrationJournal: DeviceKeyMigrationJournal {
    private let store: DefaultsStore
    private let receipt: MigrationReceipt

    public init(store: DefaultsStore, receipt: MigrationReceipt) {
        self.store = store
        self.receipt = receipt
    }

    public func read(_ routeID: String) async throws -> [String: JSONValue]? {
        switch await store.read(DefaultsKeys.hardwareMigration.key(routeID)) {
        case .absent: return nil
        case .unreadable: throw DeviceKeySetupError.journalUnreadable
        case let .ok(value):
            guard let object = value.objectValue, object["schema"] == .int(1) else { throw DeviceKeySetupError.journalUnreadable }
            return object
        }
    }

    public func write(_ routeID: String, _ record: [String: JSONValue]) async throws {
        try await store.write(.object(record), to: DefaultsKeys.hardwareMigration.key(routeID), receipt: receipt)
    }
}

public enum DeviceKeyMigrationPhase: String, Sendable, CaseIterable {
    case authorizing
    case installing
    case verifying
    case saving
    case removingPassword
    case complete
}

/// What a migration record says about revocation (NR-59 writes these phases).
enum DeviceKeyRecord {
    static func needsLocalCleanup(_ record: [String: JSONValue]?) -> Bool {
        guard let record, case let .string(keyID)? = record["keyId"], DeviceKeyID(keyID) != nil else { return false }
        return record["revocationPhase"] == .string("remoteRevoked") || record["revocationPhase"] == .string("localKeyRemoved")
            || (record["phase"] == .string("revoked") && record["revocationPhase"] == nil)
    }

    static func removalInProgress(_ record: [String: JSONValue]?) -> Bool {
        needsLocalCleanup(record) || record?["revocationPhase"] == .string("remotePending")
    }
}

/// A recoverable password → device key migration (M22). Every phase is journaled before it runs; a retry reuses the
/// same key id. The saved password is deleted only after `verify` observed the new key sign the target's login and
/// `commit` saved the new profile and read it back.
public struct DeviceKeyMigration: Sendable {
    let journal: any DeviceKeyMigrationJournal

    public init(journal: any DeviceKeyMigrationJournal) {
        self.journal = journal
    }

    public static func validate(_ record: [String: JSONValue]?, target: String) throws {
        guard let record else { return }
        let phase = record["phase"]
        if phase == .string("revoking") || (phase == .string("revoked") && record["revocationPhase"] == nil)
            || [JSONValue.string("remotePending"), .string("remoteRevoked"), .string("localKeyRemoved")]
                .contains(record["revocationPhase"] ?? .null) {
            throw DeviceKeySetupError.removalPending
        }
        guard phase != .string("revoked") else { return }
        guard record["target"] == .string(target), case let .string(keyID)? = record["keyId"], DeviceKeyID(keyID) != nil
        else { throw DeviceKeySetupError.serverChangedDuringSetup }
    }

    public func run(
        routeID: String,
        target: String,
        route: String? = nil,
        verifiedHelperHash: String? = nil,
        isolation: isolated (any Actor)? = #isolation,
        create: (DeviceKeyID) async throws -> PublicDeviceKey,
        install: (PublicDeviceKey) async throws -> Void,
        verify: (PublicDeviceKey) async throws -> Void,
        commit: (PublicDeviceKey) async throws -> Void,
        deleteSavedPassword: () async throws -> Void,
        progress: (@Sendable (DeviceKeyMigrationPhase) -> Void)? = nil
    ) async throws -> PublicDeviceKey {
        var record = try await journal.read(routeID)
        try Self.validate(record, target: target)
        if record?["phase"] == .string("revoked") { record = nil }
        var saved = record ?? ["schema": .int(1), "target": .string(target),
                               "keyId": .string(DeviceKeyID.generate().rawValue)]
        if let route { saved["route"] = .string(route) }
        if let verifiedHelperHash {
            guard verifiedHelperHash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else {
                throw DeviceKeySetupError.invalidHelperHash
            }
            saved["verifiedHelperHash"] = .string(verifiedHelperHash)
        }
        guard case let .string(keyText)? = saved["keyId"], let keyID = DeviceKeyID(keyText) else {
            throw DeviceKeySetupError.serverChangedDuringSetup
        }
        func enter(_ phase: DeviceKeyMigrationPhase, record: [String: JSONValue]) async throws -> [String: JSONValue] {
            var next = record
            next["phase"] = .string(phase.rawValue)
            try await journal.write(routeID, next)
            progress?(phase)
            return next
        }
        saved = try await enter(.authorizing, record: saved)
        let key = try await create(keyID)
        if key.id != keyID { throw DeviceKeySetupError.keyChanged }
        if case let .string(previous)? = saved["publicKey"], previous != key.publicKey { throw DeviceKeySetupError.keyChanged }
        saved["publicKey"] = .string(key.publicKey)
        saved = try await enter(.installing, record: saved)
        try await install(key)
        saved = try await enter(.verifying, record: saved)
        try await verify(key)
        saved = try await enter(.saving, record: saved)
        try await commit(key)
        saved = try await enter(.removingPassword, record: saved)
        try await deleteSavedPassword()
        _ = try await enter(.complete, record: saved)
        return key
    }
}
