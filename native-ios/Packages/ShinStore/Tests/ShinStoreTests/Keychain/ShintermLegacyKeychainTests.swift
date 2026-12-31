import Foundation
import XCTest
@testable import ShinStore

final class ShintermLegacyKeychainTests: XCTestCase {
    private func item(_ text: String) -> InMemoryKeychainBackend.Item {
        .init(data: Data(text.utf8), accessibility: .whenUnlocked)
    }

    func testNewKeyAbsentReadsTheLegacyKeyAndCopiesIt() async throws {
        let memory = InMemoryKeychainBackend(items: [KeychainKeys.legacyServerPassword("server-1"): item("legacy-password")])
        let store = KeychainStore(backend: memory)

        let read = try await store.password(forServer: "server-1")

        XCTAssertEqual(read, .ok("legacy-password"))
        let copied = await memory.item(KeychainKeys.serverPassword("server-1").id)
        // #723: the copy is a new item, so it is this-device-only; the legacy item is left as it was.
        XCTAssertEqual(copied, .init(data: Data("legacy-password".utf8), accessibility: .whenUnlockedThisDeviceOnly))
    }

    func testTheLegacyKeyIsNotDeletedByReads() async throws {
        let memory = InMemoryKeychainBackend(items: [
            KeychainKeys.legacyServerPassword("server-1"): item("legacy-password"),
            KeychainKeys.legacyPrivateKey("key-1"): item("legacy-private-key"),
        ])
        let store = KeychainStore(backend: memory)

        _ = try await store.password(forServer: "server-1")
        _ = try await store.privateKey("key-1")
        _ = try await store.password(forServer: "server-1")
        _ = try await store.privateKey("key-1")

        let legacyPassword = await memory.item(KeychainKeys.legacyServerPassword("server-1"))
        let legacyKey = await memory.item(KeychainKeys.legacyPrivateKey("key-1"))
        XCTAssertEqual(legacyPassword?.data, Data("legacy-password".utf8))
        XCTAssertEqual(legacyKey?.data, Data("legacy-private-key".utf8))
        let operations = await memory.operations
        XCTAssertFalse(operations.contains { if case .delete = $0 { return true } else { return false } })
    }

    func testNewKeyPresentIgnoresTheLegacyKey() async throws {
        let memory = InMemoryKeychainBackend(items: [
            KeychainKeys.serverPassword("server-1").id: item("current-password"),
            KeychainKeys.legacyServerPassword("server-1"): item("legacy-password"),
        ])
        let store = KeychainStore(backend: memory)

        let read = try await store.password(forServer: "server-1")

        XCTAssertEqual(read, .ok("current-password"))
        let operations = await memory.operations
        XCTAssertEqual(operations, [.read(KeychainKeys.serverPassword("server-1").id)])
    }

    func testADeletedPasswordDoesNotComeBackOnTheNextRead() async throws {
        let memory = InMemoryKeychainBackend(items: [
            KeychainKeys.legacyServerPassword("server-1"): item("legacy-password"),
            KeychainKeys.legacyPrivateKey("key-1"): item("legacy-private-key"),
        ])
        let store = KeychainStore(backend: memory)
        _ = try await store.password(forServer: "server-1")
        _ = try await store.privateKey("key-1")

        try await store.deletePassword(forServer: "server-1")
        try await store.deletePrivateKey("key-1")

        let password = try await store.password(forServer: "server-1")
        let key = try await store.privateKey("key-1")
        XCTAssertEqual(password, .absent)
        XCTAssertEqual(key, .absent)
        let operations = await memory.operations
        let deletes = operations.filter { if case .delete = $0 { return true } else { return false } }
        XCTAssertEqual(deletes, [
            .delete(KeychainKeys.serverPassword("server-1").id, .userDeletedServerPassword),
            .delete(KeychainKeys.legacyServerPassword("server-1"), .userDeletedServerPassword),
            .delete(KeychainKeys.privateKey("key-1").id, .userDeletedPrivateKey),
            .delete(KeychainKeys.legacyPrivateKey("key-1"), .userDeletedPrivateKey),
        ])
    }

    func testCredentialStoreMigratesOriginalKeychainSecrets() async throws {
        let memory = InMemoryKeychainBackend(items: [
            KeychainItemID(service: "com.shinterm.server-credential", account: "server-id"): item("legacy-password"),
            KeychainItemID(service: "com.shinterm.ssh-key", account: "key-id"): item("legacy-private-key"),
        ])
        let store = KeychainStore(backend: memory)

        let firstPassword = try await store.password(forServer: "server-id")
        let firstKey = try await store.privateKey("key-id")
        let secondPassword = try await store.password(forServer: "server-id")
        let secondKey = try await store.privateKey("key-id")
        XCTAssertEqual(firstPassword, .ok("legacy-password"))
        XCTAssertEqual(firstKey, .ok("legacy-private-key"))
        XCTAssertEqual(secondPassword, .ok("legacy-password"))
        XCTAssertEqual(secondKey, .ok("legacy-private-key"))
        let legacyReads = await memory.operations.filter {
            if case let .read(id) = $0 { return id.service.hasPrefix("com.shinterm.") }
            return false
        }
        XCTAssertEqual(legacyReads, [
            .read(KeychainItemID(service: "com.shinterm.server-credential", account: "server-id")),
            .read(KeychainItemID(service: "com.shinterm.ssh-key", account: "key-id")),
        ])

        try await store.deletePassword(forServer: "server-id")
        try await store.deletePrivateKey("key-id")
        let operations = await memory.operations
        XCTAssertEqual(Array(operations.suffix(4)), [
            .delete(KeychainItemID(service: KeychainKeys.secureStorageService, account: "server.password.server-id"), .userDeletedServerPassword),
            .delete(KeychainItemID(service: "com.shinterm.server-credential", account: "server-id"), .userDeletedServerPassword),
            .delete(KeychainItemID(service: KeychainKeys.secureStorageService, account: "ssh.key.private.key-id"), .userDeletedPrivateKey),
            .delete(KeychainItemID(service: "com.shinterm.ssh-key", account: "key-id"), .userDeletedPrivateKey),
        ])
    }
}
