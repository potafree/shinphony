import Foundation
import ShinAuth
import ShinModels
import ShinPairing
import ShinStore

/// NR-99b: the app-side stores behind `ShinPairing.DeviceKeySetup`, in the Flutter build's locations and shapes
/// (data_migration.md §2–3), so the data survives the M6 switch to the production bundle and a rollback:
///
/// | protocol | where | Flutter source |
/// |---|---|---|
/// | `CredentialRouteStore` | U1 `flutter.shinphony.serverProfiles.v1` | `stores.dart` `ServerProfileStore` |
/// | `OrdinaryPasswordStore` | K1/K3 `flutter_secure_storage_service` / `server.password.<owner>`, WhenUnlocked | `stores.dart` `CredentialStore` |
/// | `ProtectedPasswordStore` | K8 `net.potafree.shinphony.ssh-password.biometry.v1` (`KeychainProtectedPasswordStore`) | `ProtectedSshPassword.swift` |
/// | `PasswordJournalStore` | U9 `flutter.ssh.protectedPasswordTransactions.v1` | `protected_password_transaction.dart` |
/// | `RouteSlotStore` | U8 `flutter.ssh.hardwareRouteSecrets.v1.<parent>` (`DefaultsRouteSlotStore`) | `stores.dart` `HardwareRouteSecretStore` |
/// | `DeviceKeyMetadataStore` | U2 `flutter.shinphony.sshKeys.v1` | `stores.dart` `SshKeyMetadataStore` |
/// | `DeviceKeyMigrationJournal` | U7 `flutter.ssh.hardwareMigration.v1.<route>` (`DefaultsDeviceKeyMigrationJournal`) | `ssh_key_migration.dart` |
///
/// Keychain items are written without an access group, so they land in the build's first entitlement group (the
/// spike group in this build). No store logs a value.
public enum DeviceKeyStoreError: Error, Equatable, Sendable {
    /// The saved value is there but cannot be decoded; nothing was changed (data_migration.md §5.2).
    case unreadable(String)
}

/// U1: the saved computers. A read that cannot decode throws instead of returning an empty list (M91).
public struct DefaultsCredentialRouteStore: CredentialRouteStore {
    private let defaults: DefaultsStore
    private let receipt: MigrationReceipt

    public init(defaults: DefaultsStore, receipt: MigrationReceipt) {
        self.defaults = defaults
        self.receipt = receipt
    }

    public func load() async throws -> [ServerProfile] {
        switch await defaults.read(DefaultsKeys.serverProfiles) {
        case .absent: return []
        case let .ok(value): return value
        case .unreadable: throw DeviceKeyStoreError.unreadable(DefaultsKeys.serverProfiles.name)
        }
    }

    public func save(_ routes: [ServerProfile]) async throws {
        try await defaults.write(routes, to: DefaultsKeys.serverProfiles, receipt: receipt)
    }
}

/// K1 (and the K3 route slots, which use the same account form): ordinary saved passwords by owner id. A missing item
/// reads as "", as `CredentialStore.password` does; a Shinterm item is migrated on read (`KeychainStore`).
public struct KeychainOrdinaryPasswordStore: OrdinaryPasswordStore {
    private let keychain: KeychainStore

    public init(keychain: KeychainStore) {
        self.keychain = keychain
    }

    public func password(owner: String) async throws -> String {
        switch try await keychain.password(forServer: owner) {
        case .absent: return ""
        case let .ok(value): return value
        case .unreadable: throw DeviceKeyStoreError.unreadable("server.password")
        }
    }

    public func save(_ password: String, owner: String) async throws {
        guard !password.isEmpty else { return try await delete(owner: owner) }
        try await keychain.write(password, to: KeychainKeys.serverPassword(owner))
    }

    public func delete(owner: String) async throws {
        try await keychain.deletePassword(forServer: owner)
    }
}

/// U9: the protected-password write-ahead journal, one JSON object of records keyed by transaction id.
public actor DefaultsPasswordJournalStore: PasswordJournalStore {
    private let defaults: DefaultsStore
    private let receipt: MigrationReceipt

    public init(defaults: DefaultsStore, receipt: MigrationReceipt) {
        self.defaults = defaults
        self.receipt = receipt
    }

    public func load() async throws -> [String: PasswordJournalRecord] {
        let key = DefaultsKeys.protectedPasswordTransactions
        switch await defaults.read(key) {
        case .absent: return [:]
        case .unreadable: throw DeviceKeyStoreError.unreadable(key.name)
        case let .ok(value):
            guard let object = value.objectValue else { throw DeviceKeyStoreError.unreadable(key.name) }
            var records: [String: PasswordJournalRecord] = [:]
            for (id, raw) in object {
                guard let data = try? JSONEncoder().encode(raw),
                      let record = try? JSONDecoder().decode(PasswordJournalRecord.self, from: data)
                else { throw DeviceKeyStoreError.unreadable(key.name) }
                records[id] = record
            }
            return records
        }
    }

    public func save(_ id: String, _ record: PasswordJournalRecord?) async throws {
        var records = try await load()
        records[id] = record
        var object: [String: JSONValue] = [:]
        for (key, value) in records {
            object[key] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        }
        try await defaults.write(.object(object), to: DefaultsKeys.protectedPasswordTransactions, receipt: receipt)
    }
}

/// U2: the key list (public metadata only). Unknown fields of each entry are kept by `StoredSshKey`.
public struct DefaultsDeviceKeyMetadataStore: DeviceKeyMetadataStore {
    private let defaults: DefaultsStore
    private let receipt: MigrationReceipt

    public init(defaults: DefaultsStore, receipt: MigrationReceipt) {
        self.defaults = defaults
        self.receipt = receipt
    }

    public func load() async throws -> [StoredSshKey] {
        switch await defaults.read(DefaultsKeys.sshKeys) {
        case .absent: return []
        case let .ok(value): return value
        case .unreadable: throw DeviceKeyStoreError.unreadable(DefaultsKeys.sshKeys.name)
        }
    }

    public func save(_ keys: [StoredSshKey]) async throws {
        try await defaults.write(keys, to: DefaultsKeys.sshKeys, receipt: receipt)
    }
}

/// U20/U22: what a Hook reach learned about a computer (`private_notifications.dart`): end-to-end support is the
/// string "true"/"false" under `notification.e2e.<hostId>`, the applied Live Activity lines choice a bool under
/// `shinphony.liveActivityLines.applied.<hostId>`. Setup never fails on these writes (the Flutter build ignores them).
public struct DefaultsHookPrivacyStore: HookPrivacyStore {
    private let defaults: DefaultsStore
    private let receipt: MigrationReceipt

    public init(defaults: DefaultsStore, receipt: MigrationReceipt) {
        self.defaults = defaults
        self.receipt = receipt
    }

    public func rememberSupport(_ hostId: String, e2e: Bool) async {
        try? await defaults.write(e2e ? "true" : "false", to: DefaultsKeys.notificationE2E.key(hostId), receipt: receipt)
    }

    public func markLiveActivityLinesApplied(_ hostId: String, _ value: Bool) async {
        try? await defaults.write(value, to: DefaultsKeys.liveActivityLinesApplied.key(hostId), receipt: receipt)
    }
}

/// Every store `DeviceKeySetup` needs, built over the app's `DefaultsStore` and `KeychainStore`.
public struct DeviceKeyStores: Sendable {
    public let routes: any CredentialRouteStore
    public let ordinary: any OrdinaryPasswordStore
    public let protected: any ProtectedPasswordStore
    public let passwordJournal: any PasswordJournalStore
    public let slots: any RouteSlotStore
    public let metadata: any DeviceKeyMetadataStore
    public let migrationJournal: any DeviceKeyMigrationJournal

    public init(defaults: DefaultsStore, keychain: KeychainStore, receipt: MigrationReceipt,
                protected: any ProtectedPasswordStore) {
        routes = DefaultsCredentialRouteStore(defaults: defaults, receipt: receipt)
        ordinary = KeychainOrdinaryPasswordStore(keychain: keychain)
        self.protected = protected
        passwordJournal = DefaultsPasswordJournalStore(defaults: defaults, receipt: receipt)
        slots = DefaultsRouteSlotStore(store: defaults, receipt: receipt)
        metadata = DefaultsDeviceKeyMetadataStore(defaults: defaults, receipt: receipt)
        migrationJournal = DefaultsDeviceKeyMigrationJournal(store: defaults, receipt: receipt)
    }
}
