import AppWiring
import Foundation
import Security
import ShinAuth
import ShinAuthShared
import ShinKit
import ShinKitTesting
import ShinModels
import ShinPairing
import ShinStore
import XCTest

/// NR-99b criterion 1: every device-key store does write → read → delete against the real system store it uses in
/// the app: a file keychain through `SecItem*` for the Keychain stores (K1, K8; the login keychain is never touched),
/// a real `UserDefaults` suite for the UserDefaults stores (U1, U2, U7, U8, U9), exactly where the Flutter build
/// keeps each one (data_migration.md §2–3). Runs on the host under `swift test` (checks.d/70-app-wiring).
final class DeviceKeyStoreRoundTripTests: XCTestCase {
    private var suite = ""
    private var keychain: FileKeychain!

    override func setUp() async throws {
        suite = "nr99b-roundtrip-\(UUID().uuidString)"
        keychain = try FileKeychain()
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        keychain?.dispose()
    }

    private func defaults() async -> (DefaultsStore, MigrationReceipt, UserDefaults) {
        let store = DefaultsStore(backend: UserDefaultsBackend(suiteName: suite))
        return (store, await store.migrationRead().receipt, UserDefaults(suiteName: suite)!)
    }

    private func server(_ id: String) -> ServerProfile {
        ServerProfile(id: id, name: "Test computer", host: "192.0.2.10", port: 22, username: "alex")
    }

    func testCredentialRouteStoreRoundTrip() async throws {
        let (store, receipt, raw) = await defaults()
        let routes = DefaultsCredentialRouteStore(defaults: store, receipt: receipt)
        try await routes.save([server("a"), server("b")])
        XCTAssertNotNil(raw.string(forKey: "flutter.shinphony.serverProfiles.v1"))
        let loaded = try await routes.load()
        XCTAssertEqual(loaded.map(\.id), ["a", "b"])
        try await routes.save(loaded.filter { $0.id != "a" })
        let afterDelete = try await routes.load()
        XCTAssertEqual(afterDelete.map(\.id), ["b"])
        raw.set("[{\"id\":", forKey: "flutter.shinphony.serverProfiles.v1")
        do {
            _ = try await routes.load()
            XCTFail("a truncated U1 must not read as an empty list")
        } catch {
            XCTAssertEqual(error as? DeviceKeyStoreError, .unreadable("shinphony.serverProfiles.v1"))
        }
    }

    func testOrdinaryPasswordStoreRoundTrip() async throws {
        let store = KeychainOrdinaryPasswordStore(keychain: KeychainStore(backend: keychain.backend()))
        try await store.save("test password", owner: "server-1")
        let raw = keychain.rawItem(service: "flutter_secure_storage_service", account: "server.password.server-1")
        XCTAssertEqual(raw.data.map { String(decoding: $0, as: UTF8.self) }, "test password")
        let read = try await store.password(owner: "server-1")
        XCTAssertEqual(read, "test password")
        try await store.delete(owner: "server-1")
        let afterDelete = try await store.password(owner: "server-1")
        XCTAssertEqual(afterDelete, "")
        XCTAssertNil(keychain.rawItem(service: "flutter_secure_storage_service", account: "server.password.server-1").data)
    }

    /// Criterion 2: the attributes an item is created with. File keychains do not keep `kSecAttrAccessible`, so the
    /// item's accessibility and group are read from the recording backend the same `KeychainStore` writes through.
    /// #723: new saved passwords are this-device-only (never in backups); existing items keep what they were made with.
    func testOrdinaryPasswordItemKeepsTheFlutterAttributes() async throws {
        let backend = InMemoryKeychainBackend()
        let store = KeychainOrdinaryPasswordStore(keychain: KeychainStore(backend: backend))
        try await store.save("test password", owner: "jump-1")
        let id = KeychainItemID(service: "flutter_secure_storage_service", account: "server.password.jump-1")
        XCTAssertEqual(id.group, .appDefault, "no explicit access group: the first entitlement group (spike in this build)")
        let item = await backend.item(id)
        XCTAssertEqual(item?.accessibility, .whenUnlockedThisDeviceOnly)
        XCTAssertEqual(item.map { String(decoding: $0.data, as: UTF8.self) }, "test password")
        try await store.save("", owner: "jump-1")
        let cleared = await backend.item(id)
        XCTAssertNil(cleared, "saving an empty password deletes it, as CredentialStore.savePassword does")
    }

    func testProtectedPasswordStoreRoundTrip() async throws {
        let file = keychain!
        let store = await KeychainProtectedPasswordStore.make(
            lifecycle: ManualLifecyclePhaseSource(.active), clock: ManualClock(),
            makeContext: { FileKeychainProtectedContext(keychain: file) },
            deleteItem: { id, binding in try FileKeychainProtectedContext(keychain: file).delete(id: id, binding: binding) })
        let key = try XCTUnwrap(ProtectedPasswordKey(
            id: "pw-bio:" + UUID().uuidString.lowercased(), binding: String(repeating: "ab", count: 32)))
        let saved = await store.save("protected password", for: key)
        XCTAssertEqual(saved.value, true)
        let raw = keychain.rawItem(service: FileKeychainProtectedContext.service, account: key.id + "." + key.binding)
        XCTAssertEqual(raw.data.map { String(decoding: $0, as: UTF8.self) }, "protected password")
        let read = await store.read(key)
        XCTAssertEqual(read.value, "protected password")
        let deleted = await store.delete(key)
        XCTAssertEqual(deleted.value, true)
        XCTAssertNil(keychain.rawItem(service: FileKeychainProtectedContext.service, account: key.id + "." + key.binding).data)
        let missing = await store.read(key)
        guard case let .failed(failure) = missing else { return XCTFail("a deleted item must not read") }
        XCTAssertEqual(failure.reason, "item_read")
    }

    func testPasswordJournalStoreRoundTrip() async throws {
        let (store, receipt, raw) = await defaults()
        let journal = DefaultsPasswordJournalStore(defaults: store, receipt: receipt)
        let slot = try XCTUnwrap(ProtectedPasswordKey(
            id: "pw-bio:" + UUID().uuidString.lowercased(), binding: String(repeating: "cd", count: 32)))
        let record = PasswordJournalRecord(phase: .preparing, route: "route-1", added: StoredPasswordSlot(slot),
                                           removed: nil, legacyOwner: "server-1")
        try await journal.save("tx-1", record)
        let stored = try XCTUnwrap(raw.string(forKey: "flutter.ssh.protectedPasswordTransactions.v1"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [String: [String: Any]])
        XCTAssertEqual(object["tx-1"]?["phase"] as? String, "preparing")
        XCTAssertEqual(object["tx-1"]?["schema"] as? Int, 1)
        XCTAssertNil(object["tx-1"]?["removed"], "an absent slot is left out, as the Dart writer does")
        let loaded = try await journal.load()
        XCTAssertEqual(loaded, ["tx-1": record])
        try await journal.save("tx-1", nil)
        let afterDelete = try await journal.load()
        XCTAssertEqual(afterDelete, [:])
    }

    func testRouteSlotStoreRoundTrip() async throws {
        let (store, receipt, raw) = await defaults()
        let slots = DefaultsRouteSlotStore(store: store, receipt: receipt)
        try await slots.save("parent-1", ["slot-a", "slot-b"])
        XCTAssertEqual(raw.stringArray(forKey: "flutter.ssh.hardwareRouteSecrets.v1.parent-1"), ["slot-a", "slot-b"])
        let loaded = try await slots.load()
        XCTAssertEqual(loaded, ["parent-1": ["slot-a", "slot-b"]])
        try await slots.save("parent-1", [])
        let afterDelete = try await slots.load()
        XCTAssertEqual(afterDelete["parent-1"] ?? [], [])
    }

    func testDeviceKeyMetadataStoreRoundTrip() async throws {
        let (store, receipt, raw) = await defaults()
        let metadata = DefaultsDeviceKeyMetadataStore(defaults: store, receipt: receipt)
        let key = StoredSshKey(id: "hw-" + UUID().uuidString.lowercased(), name: "Mac mini · This device",
                               createdAt: Date(timeIntervalSince1970: 1_765_500_000), comment: "Secure Enclave · Device key")
        try await metadata.save([key])
        XCTAssertNotNil(raw.string(forKey: "flutter.shinphony.sshKeys.v1"))
        let loaded = try await metadata.load()
        XCTAssertEqual(loaded, [key])
        try await metadata.save([])
        let afterDelete = try await metadata.load()
        XCTAssertEqual(afterDelete, [])
    }

    func testDeviceKeyMigrationJournalRoundTrip() async throws {
        let (store, receipt, raw) = await defaults()
        let journal = DefaultsDeviceKeyMigrationJournal(store: store, receipt: receipt)
        let record: [String: JSONValue] = ["schema": .int(1), "target": .string("[\"192.0.2.10\",22,\"alex\"]"),
                                           "keyId": .string("hw-1"), "phase": .string("installing")]
        try await journal.write("route-1", record)
        XCTAssertNotNil(raw.string(forKey: "flutter.ssh.hardwareMigration.v1.route-1"))
        let loaded = try await journal.read("route-1")
        XCTAssertEqual(loaded, record)
        // The journal itself never deletes (a finished removal stays as `phase: revoked`, M30/R14); the user's
        // explicit removal goes through the same key.
        try await store.remove(DefaultsKeys.hardwareMigration.key("route-1"), receipt: receipt)
        let afterDelete = try await journal.read("route-1")
        XCTAssertNil(afterDelete)
    }
}

/// A throwaway file keychain under TMPDIR, so host tests never touch the login keychain.
@available(macOS, deprecated: 10.10, message: "file keychains are the only host-side keychain without entitlements")
final class FileKeychain: @unchecked Sendable {
    let path: String
    private let directory: URL
    let keychain: SecKeychain

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("nr99b-keychain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        path = directory.appendingPathComponent("test.keychain").path
        let password = "nr99b-test"
        var created: SecKeychain?
        let status = SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &created)
        guard status == errSecSuccess, let created else { throw KeychainError.status(status) }
        keychain = created
    }

    func backend() -> SecurityKeychainBackend {
        SecurityKeychainBackend(searchKeychain: keychain)
    }

    func rawItem(service: String, account: String) -> (data: Data?, account: String?) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecMatchSearchList as String: [keychain],
            kSecReturnData as String: true, kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let item = result as? [String: Any] else { return (nil, nil) }
        return (item[kSecValueData as String] as? Data, item[kSecAttrAccount as String] as? String)
    }

    func dispose() {
        SecKeychainDelete(keychain)
        try? FileManager.default.removeItem(at: directory)
    }
}

/// The K8 item exactly as `KeychainProtectedPasswordContext` names it (service, account `<id>.<binding>`, not
/// synchronizable), stored in the file keychain. The host has no biometry, so the `.biometryCurrentSet` access control
/// is the one attribute it cannot add; that part is device-checked (D, device-checklist-M4.md).
final class FileKeychainProtectedContext: ProtectedPasswordContext, @unchecked Sendable {
    static let service = "net.potafree.shinphony.ssh-password.biometry.v1"
    private let keychain: FileKeychain

    init(keychain: FileKeychain) {
        self.keychain = keychain
    }

    private func query(_ id: String, _ binding: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
         kSecAttrAccount as String: id + "." + binding, kSecAttrSynchronizable as String: false]
    }

    func perform(id: String, binding: String, saving: Data?) throws -> Data {
        if let saving {
            var add = query(id, binding)
            add[kSecValueData as String] = saving
            add[kSecUseKeychain as String] = keychain.keychain
            let status = SecItemAdd(add as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw ProtectedPasswordFailure.diagnosed(.storage, .add, Int(status), nil)
            }
        }
        var read = query(id, binding)
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        read[kSecMatchSearchList as String] = [keychain.keychain]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        if status == errSecItemNotFound { throw ProtectedPasswordFailure.diagnosed(.missing, .read, Int(status), nil) }
        guard status == errSecSuccess, let data = item as? Data else {
            throw ProtectedPasswordFailure.diagnosed(.unavailable, .read, Int(status), nil)
        }
        return data
    }

    func delete(id: String, binding: String) throws {
        var match = query(id, binding)
        match[kSecMatchSearchList as String] = [keychain.keychain]
        let status = SecItemDelete(match as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ProtectedPasswordFailure.diagnosed(.storage, .delete, Int(status), nil)
        }
    }

    func invalidate() {}
}
