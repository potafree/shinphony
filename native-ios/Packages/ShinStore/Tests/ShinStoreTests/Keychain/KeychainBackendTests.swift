import Foundation
import Security
import XCTest
@testable import ShinStore

@available(macOS, deprecated: 10.10, message: "uses TestKeychain")
final class KeychainBackendTests: XCTestCase {
    private var testKeychain: TestKeychain!

    override func setUpWithError() throws {
        testKeychain = try TestKeychain()
    }

    override func tearDown() {
        testKeychain?.dispose()
        testKeychain = nil
    }

    func testCreateThenReadReturnsTheValue() async throws {
        let store = KeychainStore(backend: testKeychain.backend())
        try await store.write("example-password", to: KeychainKeys.serverPassword("server-a"))

        let read = try await store.read(KeychainKeys.serverPassword("server-a"))

        XCTAssertEqual(read, .ok("example-password"))
    }

    func testUpdateReplacesTheDataAndKeepsTheOriginalAccessibility() async throws {
        let backend = testKeychain.backend()
        let store = KeychainStore(backend: backend)
        let key = KeychainKeys.phoneTagSecret
        try await store.write("first", to: key)
        try await store.write("second", to: key)
        let read = try await store.read(key)
        XCTAssertEqual(read, .ok("second"))

        let update = KeychainQuery.updateAttributes(Data("second".utf8))
        XCTAssertEqual(Set(update.keys), [kSecValueData as String])

        let memory = InMemoryKeychainBackend(items: [
            key.id: .init(data: Data("first".utf8), accessibility: .whenUnlocked),
        ])
        try await KeychainStore(backend: memory).write("second", to: key)
        let item = await memory.item(key.id)
        XCTAssertEqual(item, .init(data: Data("second".utf8), accessibility: .whenUnlocked))
        let operations = await memory.operations
        XCTAssertEqual(operations, [.read(key.id), .update(key.id)])
    }

    func testAnAbsentItemReadsAsAbsent() async throws {
        let store = KeychainStore(backend: testKeychain.backend())

        let password = try await store.read(KeychainKeys.serverPassword("missing"))
        let pending = try await store.read(KeychainKeys.pairingPending)

        XCTAssertEqual(password, .absent)
        XCTAssertEqual(pending, .absent)
    }

    func testAValueOfTheWrongTypeIsUnreadableAndKept() async throws {
        let account = KeychainKeys.serverPassword("server-b").id.account
        let bytes = Data([0xFF, 0xFE, 0x00, 0xC3])
        XCTAssertEqual(testKeychain.addRaw(bytes, service: KeychainKeys.secureStorageService, account: account), errSecSuccess)
        let pairingBytes = Data("[1,2,3]".utf8)
        XCTAssertEqual(
            testKeychain.addRaw(pairingBytes, service: KeychainKeys.secureStorageService, account: "ssh.pairing.pending.v1"),
            errSecSuccess
        )
        let backend = testKeychain.backend()
        let store = KeychainStore(backend: backend)

        let password = try await store.read(KeychainKeys.serverPassword("server-b"))
        let pending = try await store.read(KeychainKeys.pairingPending)

        XCTAssertEqual(password, .unreadable(.wrongType(expected: .string)))
        XCTAssertEqual(pending.status, .unreadable)
        let storedPassword = try await backend.data(for: KeychainKeys.serverPassword("server-b").id)
        let storedPending = try await backend.data(for: KeychainKeys.pairingPending.id)
        XCTAssertEqual(storedPassword, bytes)
        XCTAssertEqual(storedPending, pairingBytes)
    }

    func testTwoServicesAreIsolated() async throws {
        let backend = testKeychain.backend()
        let store = KeychainStore(backend: backend)
        try await store.write("new-password", to: KeychainKeys.serverPassword("server-c"))
        XCTAssertEqual(
            testKeychain.addRaw(Data("old-password".utf8), service: KeychainKeys.legacyServerCredentialService, account: "server.password.server-c"),
            errSecSuccess
        )

        let current = try await store.read(KeychainKeys.serverPassword("server-c"))
        let legacy = try await backend.data(for: KeychainItemID(service: KeychainKeys.legacyServerCredentialService, account: "server.password.server-c"))
        let otherService = try await backend.data(for: KeychainItemID(service: KeychainKeys.activityService, account: "server.password.server-c"))

        XCTAssertEqual(current, .ok("new-password"))
        XCTAssertEqual(legacy, Data("old-password".utf8))
        XCTAssertNil(otherService)
    }

    func testMatchingQueriesCarryNoAccessibilityAndCreatesCarryTheOriginalOne() {
        let expected: [(String, KeychainItemID, KeychainAccessibility)] = [
            ("K1", KeychainKeys.serverPassword("s").id, .whenUnlockedThisDeviceOnly),
            ("K2", KeychainKeys.privateKey("k").id, .whenUnlockedThisDeviceOnly),
            ("K3", KeychainKeys.routeSecret("ssh-device-route:00").id, .whenUnlockedThisDeviceOnly),
            ("K4", KeychainKeys.notificationOwner(lane: "testflight").id, .whenUnlockedThisDeviceOnly),
            ("K5", KeychainKeys.phoneTagSecret.id, .afterFirstUnlockThisDeviceOnly),
            ("K6", KeychainKeys.pairingPending.id, .whenUnlockedThisDeviceOnly),
            ("K7", KeychainKeys.voiceKey(provider: "openai").id, .afterFirstUnlockThisDeviceOnly),
            ("K12", KeychainKeys.notifyPreview.id, .afterFirstUnlockThisDeviceOnly),
            ("K13", KeychainKeys.activity("a").id, .afterFirstUnlockThisDeviceOnly),
        ]
        let accessibilities: [String: KeychainAccessibility] = [
            "K1": KeychainKeys.serverPassword("s").accessibility,
            "K2": KeychainKeys.privateKey("k").accessibility,
            "K3": KeychainKeys.routeSecret("ssh-device-route:00").accessibility,
            "K4": KeychainKeys.notificationOwner(lane: "testflight").accessibility,
            "K5": KeychainKeys.phoneTagSecret.accessibility,
            "K6": KeychainKeys.pairingPending.accessibility,
            "K7": KeychainKeys.voiceKey(provider: "openai").accessibility,
            "K12": KeychainKeys.notifyPreview.accessibility,
            "K13": KeychainKeys.activity("a").accessibility,
        ]
        let groups = KeychainAccessGroups(teamPrefix: "TEAMID0000")
        for (name, id, accessibility) in expected {
            XCTAssertEqual(accessibilities[name], accessibility, name)
            let read = KeychainQuery.read(id, groups: groups)
            XCTAssertNil(read[kSecAttrAccessible as String], name)
            XCTAssertNil(KeychainQuery.match(id, groups: groups)[kSecAttrAccessible as String], name)
            let add = KeychainQuery.add(Data(), id, accessibility, groups: groups)
            XCTAssertEqual(add[kSecAttrAccessible as String] as? String, accessibility.secValue as String, name)
        }
        XCTAssertEqual(KeychainKeys.serverPassword("s").id.service, "flutter_secure_storage_service")
        XCTAssertEqual(KeychainKeys.serverPassword("s").id.account, "server.password.s")
        XCTAssertEqual(KeychainKeys.privateKey("k").id.account, "ssh.key.private.k")
        XCTAssertEqual(KeychainKeys.notificationOwner(lane: "testflight").id.account, "shinphony.taskNotifications.testflight.owner.v1")
        XCTAssertEqual(KeychainKeys.voiceKey(provider: "openai").id.account, "voice_key.openai")
    }

    func testAccessGroupOrderFollowsTheAppEntitlement() throws {
        let entitlements = try appEntitlementGroups().map {
            $0.replacingOccurrences(of: "$(AppIdentifierPrefix)", with: "TEAMID0000.")
        }
        let groups = try KeychainAccessGroups(entitlementOrder: entitlements)
        XCTAssertEqual(groups, KeychainAccessGroups(teamPrefix: "TEAMID0000"))
        XCTAssertEqual(groups.defaultGroup, "TEAMID0000.net.potafree.shinphony")
        XCTAssertThrowsError(try KeychainAccessGroups(entitlementOrder: entitlements.reversed())) {
            XCTAssertEqual($0 as? KeychainError, .accessGroupOrder)
        }

        let defaultQuery = KeychainQuery.match(KeychainKeys.serverPassword("s").id, groups: groups)
        let sharedQuery = KeychainQuery.match(KeychainKeys.notifyPreview.id, groups: groups)
        XCTAssertNil(defaultQuery[kSecAttrAccessGroup as String])
        XCTAssertEqual(sharedQuery[kSecAttrAccessGroup as String] as? String, "TEAMID0000.net.potafree.shinphony.shared")
        XCTAssertEqual(KeychainKeys.notifyHostRef("r").id.group, .shared)
        XCTAssertEqual(KeychainKeys.activity("a").id.group, .appDefault)
    }

    func testReadsWritesAndMigrationReadsNeverDelete() async throws {
        let memory = InMemoryKeychainBackend(items: [
            KeychainKeys.legacyServerPassword("server-d"): .init(data: Data("legacy".utf8), accessibility: .whenUnlocked),
            KeychainKeys.legacyPrivateKey("key-d"): .init(data: Data("legacy-key".utf8), accessibility: .whenUnlocked),
        ])
        let store = KeychainStore(backend: memory)
        _ = try await store.password(forServer: "server-d")
        _ = try await store.privateKey("key-d")
        _ = try await store.read(KeychainKeys.pairingPending)
        try await store.write("value", to: KeychainKeys.phoneTagSecret)
        try await store.write("value-2", to: KeychainKeys.phoneTagSecret)

        let operations = await memory.operations
        XCTAssertFalse(operations.contains { if case .delete = $0 { return true } else { return false } })

        try await store.deleteOnUserRequest(KeychainKeys.phoneTagSecret)
        let afterDelete = await memory.operations
        XCTAssertEqual(afterDelete.last, .delete(KeychainKeys.phoneTagSecret.id, .userRemovedItem))
    }

    func testADeletionCannotBeCreatedOutsideTheExplicitAPI() throws {
        let allowed = try KeychainTypecheck.run("""
        import ShinStore
        func removeOnUserRequest(store: KeychainStore) async throws {
            try await store.deletePassword(forServer: "s")
            try await store.deleteOnUserRequest(KeychainKeys.phoneTagSecret)
        }
        """)
        XCTAssertEqual(allowed.status, 0, allowed.output)
        let forged = try KeychainTypecheck.run("""
        import ShinStore
        func removeQuietly(backend: SecurityKeychainBackend) async throws {
            try await backend.delete(KeychainKeys.phoneTagSecret.id, KeychainDeletion(.userRemovedItem))
        }
        """)
        XCTAssertNotEqual(forged.status, 0)
        XCTAssertTrue(forged.output.contains("inaccessible"), forged.output)
    }

    private func appEntitlementGroups() throws -> [String] {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 {
            url = url.deletingLastPathComponent()
        }
        let nativeRoot = url.appendingPathComponent("native-ios")
        let data = try Data(contentsOf: nativeRoot.appendingPathComponent("App/Shinphony.entitlements"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let raw = try XCTUnwrap(plist["keychain-access-groups"] as? [String])
        let settings = try formalXcconfigValues(at: nativeRoot.appendingPathComponent("Extensions/Config/Formal.xcconfig"))
        return raw.map { entry in
            var expanded = entry
            for _ in 0..<4 {
                var changed = false
                for (key, value) in settings {
                    let token = "$(\(key))"
                    if expanded.contains(token) {
                        expanded = expanded.replacingOccurrences(of: token, with: value)
                        changed = true
                    }
                }
                if !changed { break }
            }
            return expanded
        }
    }

    private func formalXcconfigValues(at url: URL) throws -> [String: String] {
        let text = try String(contentsOf: url, encoding: .utf8)
        var values: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.components(separatedBy: "//").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { values[key] = value }
        }
        return values
    }
}

enum KeychainTypecheck {
    static func run(_ source: String) throws -> (status: Int32, output: String) {
        let modules = try modulesDirectory()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("shinstore-keychain-typecheck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Snippet.swift")
        try source.write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["swiftc", "-typecheck", "-swift-version", "6", "-target", "arm64-apple-macosx14.0", "-I", modules.path, file.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }

    private final class Anchor {}

    private static func modulesDirectory() throws -> URL {
        let products = Bundle(for: Anchor.self).bundleURL.deletingLastPathComponent()
        for candidate in [products.appendingPathComponent("Modules"), products] {
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("ShinStore.swiftmodule").path) {
                return candidate
            }
        }
        throw XCTSkip("ShinStore.swiftmodule not found next to \(products.path)")
    }
}
