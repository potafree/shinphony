import AppCore
import AppWiring
import CryptoKit
import Foundation
import MigrationHarness
import SettingsUI
import ShinModels
import ShinStore
import XCTest

private struct FixtureRow {
    let group: String
    let key: String
    let kind: String
    let status: String
    let file: String
    let sha256: String

    var storedName: String { "flutter." + key }
}

private enum Fixtures {
    static var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/" {
            let candidate = url.appendingPathComponent("native/migration_fixtures/manifest.json")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return url.appendingPathComponent("native/migration_fixtures")
            }
            url = url.deletingLastPathComponent()
        }
        return URL(fileURLWithPath: "/nonexistent")
    }

    static func rows() throws -> [FixtureRow] {
        let data = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let fixtures = try XCTUnwrap(manifest["fixtures"] as? [[String: Any]])
        return fixtures.map { row in
            FixtureRow(
                group: row["group"] as? String ?? "",
                key: row["key"] as? String ?? "",
                kind: row["kind"] as? String ?? "",
                status: row["status"] as? String ?? "",
                file: row["file"] as? String ?? "",
                sha256: row["sha256"] as? String ?? "")
        }
    }

    static func validDefaults() throws -> [FixtureRow] {
        try rows().filter { $0.kind.hasPrefix("defaults.") && $0.status == "valid" }
    }

    static func corruptDefaults() throws -> [FixtureRow] {
        try rows().filter { $0.kind.hasPrefix("defaults.") && $0.status.hasPrefix("corrupt") }
    }

    static func text(_ row: FixtureRow) throws -> String {
        let data = try Data(contentsOf: root.appendingPathComponent(row.file))
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    static func storedValue(_ row: FixtureRow) throws -> DefaultsValue {
        let text = try text(row)
        switch row.kind {
        case "defaults.string":
            return .string(text)
        case "defaults.bool":
            return .bool(try XCTUnwrap(["true": true, "false": false][text]))
        case "defaults.int":
            return .int(try XCTUnwrap(Int64(text)))
        case "defaults.stringList":
            return .stringList(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String]))
        default:
            throw XCTSkip("not a UserDefaults fixture: \(row.kind)")
        }
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func semanticallyEqual(_ lhs: DefaultsValue, _ rhs: DefaultsValue) -> Bool {
        guard case let .string(left) = lhs, case let .string(right) = rhs else { return lhs == rhs }
        guard let leftJSON = try? JSONSerialization.jsonObject(with: Data(left.utf8), options: [.fragmentsAllowed]),
              let rightJSON = try? JSONSerialization.jsonObject(with: Data(right.utf8), options: [.fragmentsAllowed])
        else { return left == right }
        return (leftJSON as AnyObject).isEqual(rightJSON)
    }

    static func jsonObject(_ value: DefaultsValue) throws -> Any? {
        guard case let .string(text) = value else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }
}

private func disappearedJSONKeys(base: Any, post: Any, path: String = "$") -> [String] {
    if let base = base as? [String: Any] {
        guard let post = post as? [String: Any] else { return ["\(path): object became non-object"] }
        var missing: [String] = []
        for key in base.keys.sorted() {
            guard let next = post[key] else {
                missing.append("\(path).\(key)")
                continue
            }
            missing.append(contentsOf: disappearedJSONKeys(base: base[key]!, post: next, path: "\(path).\(key)"))
        }
        return missing
    }
    if let base = base as? [Any] {
        guard let post = post as? [Any] else { return ["\(path): array became non-array"] }
        var missing: [String] = []
        if post.count < base.count { missing.append("\(path): array shrank") }
        for index in 0..<min(base.count, post.count) {
            missing.append(contentsOf: disappearedJSONKeys(base: base[index], post: post[index], path: "\(path)[\(index)]"))
        }
        return missing
    }
    if post is [String: Any] || post is [Any] {
        return ["\(path): scalar became container"]
    }
    return []
}

private struct AbsentKeychain: MigrationKeychainChecking {
    func password(serverId: String) async -> KeychainSeamHealth { .absent }
    func privateKey(keyId: String) async -> KeychainSeamHealth { .absent }
    func notificationOwner(lane: String) async -> KeychainSeamHealth { .absent }
    func phoneTagSecret() async -> KeychainSeamHealth { .absent }
    func protectedPassword(id: String, binding: String) async -> KeychainSeamHealth { .absent }
    func notificationKey(hostId: String) async -> KeychainSeamHealth { .absent }
    func deviceKey(keyId: String) async -> KeychainSeamHealth { .absent }
}

private struct FakeInventoryReader: DebugKeychainInventoryReading {
    let accountsByService: [String: [String]]

    func accounts(service: String) -> [String] {
        accountsByService[service] ?? []
    }
}

final class MigrationHarnessTests: XCTestCase {
    func testChecklistCatalogMatchesSection62AndTagsElevenSimulatorFourDeviceRows() {
        let rows = MigrationChecklist.rows
        XCTAssertEqual(rows.count, 15)
        XCTAssertEqual(rows.map(\.label), [
            "U1/K1", "U2/K2", "E1/K9/K10", "K8", "U3", "U4", "U5/U6", "U11-U15",
            "K4/K5/K11/K12", "U20/U21/K13", "U26", "U28", "U29/U30", "corrupt", "rollback",
        ])
        XCTAssertEqual(MigrationChecklist.simulatorRows.count, 11)
        XCTAssertEqual(MigrationChecklist.deviceRows.count, 4)
        XCTAssertEqual(Set(MigrationChecklist.deviceRows.map(\.label)), [
            "E1/K9/K10", "K8", "K4/K5/K11/K12", "U20/U21/K13",
        ])
        for row in rows {
            XCTAssertFalse(row.fillAction.isEmpty, row.label)
            XCTAssertFalse(row.passStandard.isEmpty, row.label)
            XCTAssertFalse(row.executableCheck.isEmpty, row.label)
            XCTAssertEqual(row.deviceOnly, !MigrationChecklist.simulatorRows.contains { $0.label == row.label })
        }
    }

    func testEverySimulatorRowNamesAnExecutableCheckOrCommand() {
        for row in MigrationChecklist.simulatorRows {
            XCTAssertTrue(
                row.executableCheck.contains("migration_run.sh")
                    || row.executableCheck.contains("MigrationHarnessTests")
                    || row.executableCheck.contains("migration_plist_diff.py"),
                "\(row.label): \(row.executableCheck)")
        }
        for row in MigrationChecklist.deviceRows {
            XCTAssertTrue(row.executableCheck.contains("D"), "\(row.label): \(row.executableCheck)")
        }
    }

    func testEveryValidDefaultsFixtureDecodesRoundTripsAndDisappearsNoJSONKeys() throws {
        let rows = try Fixtures.validDefaults()
        XCTAssertEqual(rows.count, 60)
        var decoded = 0
        for row in rows {
            let entry = try XCTUnwrap(DefaultsCatalog.entry(forStoredName: row.storedName), row.key)
            let stored = try Fixtures.storedValue(row)
            guard case let .ok(written) = entry.migrationRead(stored) else {
                XCTFail("not decoded: \(row.key)")
                continue
            }
            decoded += 1
            XCTAssertTrue(Fixtures.semanticallyEqual(stored, written), "round trip differs: \(row.key)")
            if let base = try Fixtures.jsonObject(stored) {
                let post = try XCTUnwrap(try Fixtures.jsonObject(written), "write-back is not JSON: \(row.key)")
                XCTAssertEqual(disappearedJSONKeys(base: base, post: post), [], row.key)
            }
        }
        XCTAssertEqual(decoded, rows.count)
    }

    func testServerProfileSSHKeyAndWorkspaceWriteBacksPreserveUnknownFields() throws {
        let rows = try Fixtures.validDefaults()
        func row(_ key: String) throws -> FixtureRow {
            try XCTUnwrap(rows.first { $0.key == key }, key)
        }

        let profilesText = try Fixtures.text(try row("shinphony.serverProfiles.v1"))
        var profiles = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(profilesText.utf8)) as? [[String: Any]])
        profiles[0]["futureNativeField"] = ["nested": [1, true, NSNull()]]
        var jumps = try XCTUnwrap(profiles[0]["jumpChain"] as? [[String: Any]])
        jumps[0]["futureHopField"] = "keep-me"
        profiles[0]["jumpChain"] = jumps
        let profileData = try JSONSerialization.data(withJSONObject: profiles, options: [.withoutEscapingSlashes])
        var decodedProfiles = try JSONDecoder().decode([ServerProfile].self, from: profileData)
        decodedProfiles[0] = decodedProfiles[0].copying(name: "Example server")
        let encodedProfiles = try JSONEncoder().encode(decodedProfiles)
        let profilePost = try XCTUnwrap(JSONSerialization.jsonObject(with: encodedProfiles) as? [[String: Any]])
        XCTAssertEqual(profilePost[0]["futureNativeField"] as? [String: Any] != nil, true)
        let postJumps = try XCTUnwrap(profilePost[0]["jumpChain"] as? [[String: Any]])
        XCTAssertEqual(postJumps[0]["futureHopField"] as? String, "keep-me")
        XCTAssertEqual(disappearedJSONKeys(base: profiles, post: profilePost), [])

        let keysText = try Fixtures.text(try row("shinphony.sshKeys.v1"))
        var keys = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(keysText.utf8)) as? [[String: Any]])
        keys[0]["futureKeyField"] = 7
        let keyData = try JSONSerialization.data(withJSONObject: keys, options: [.withoutEscapingSlashes])
        let decodedKeys = try JSONDecoder().decode([StoredSshKey].self, from: keyData)
        let encodedKeys = try JSONEncoder().encode(decodedKeys)
        let keyPost = try XCTUnwrap(JSONSerialization.jsonObject(with: encodedKeys) as? [[String: Any]])
        XCTAssertEqual(keyPost[0]["futureKeyField"] as? Int, 7)
        XCTAssertEqual(disappearedJSONKeys(base: keys, post: keyPost), [])

        let workspaceText = try Fixtures.text(try row("shinphony.terminalWorkspace.v1"))
        var workspace = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(workspaceText.utf8)) as? [String: Any])
        workspace["futureWorkspaceField"] = "keep-workspace"
        var tabs = try XCTUnwrap(workspace["tabs"] as? [[String: Any]])
        tabs[0]["futureTabField"] = ["ok": true]
        workspace["tabs"] = tabs
        let workspaceData = try JSONSerialization.data(withJSONObject: workspace, options: [.withoutEscapingSlashes])
        let decodedWorkspace = try JSONDecoder().decode(TerminalWorkspaceLayout.self, from: workspaceData)
        let encodedWorkspace = try JSONEncoder().encode(decodedWorkspace)
        let workspacePost = try XCTUnwrap(JSONSerialization.jsonObject(with: encodedWorkspace) as? [String: Any])
        XCTAssertEqual(workspacePost["futureWorkspaceField"] as? String, "keep-workspace")
        let postTabs = try XCTUnwrap(workspacePost["tabs"] as? [[String: Any]])
        XCTAssertNotNil(postTabs[0]["futureTabField"])
        XCTAssertEqual(disappearedJSONKeys(base: workspace, post: workspacePost), [])
    }

    @MainActor
    func testCorruptU1TruncatedJSONIsUnreadableRoutesToRecoveryEmitsAllowlistedAuditAndKeepsBytes() async throws {
        let row = try XCTUnwrap(
            try Fixtures.corruptDefaults().first {
                $0.group == "U01" && $0.file.hasSuffix("U01-shinphony.serverProfiles.v1-truncated.json")
            })
        let corruptText = try Fixtures.text(row)
        let beforeSHA = Fixtures.sha256(corruptText)
        XCTAssertEqual(beforeSHA, row.sha256)
        let backend = InMemoryDefaultsBackend(values: [row.storedName: .string(corruptText)])
        let diagnostics = SupportDiagnostics(platform: "ios", buildMode: "debug")
        let audit = await AppLaunchMigration.readAndRecord(
            defaultsBackend: backend, keychain: AbsentKeychain(), diagnostics: diagnostics)

        XCTAssertTrue(audit.serverProfilesWholeUnreadable)
        XCTAssertEqual(AppLaunchMigration.route(for: audit), .migrationUnreadable)
        let diagnosticJSON = audit.diagnostic.jsonString
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(diagnosticJSON.utf8)) as? [String: Any])
        XCTAssertEqual(payload["schema"] as? String, "shinphony.migration-audit.v1")
        XCTAssertEqual(Set(payload.keys), ["schema", "entries"])
        let entries = try XCTUnwrap(payload["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, MigrationCategory.allCases.count)
        for entry in entries {
            XCTAssertEqual(Set(entry.keys), ["category", "status", "count"])
        }
        let summary = diagnostics.summary()
        for forbidden in ["Example server", "192.0.2", "alex", "pw-bio", "ssh-ed25519", "hunter2"] {
            XCTAssertFalse(diagnosticJSON.contains(forbidden), "diagnostic leaked \(forbidden)")
            XCTAssertFalse(summary.contains(forbidden), "summary leaked \(forbidden)")
        }
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
        let snapshot = await backend.snapshot()
        XCTAssertEqual(snapshot, [row.storedName: .string(corruptText)])
        guard case let .string(after) = snapshot[row.storedName] else {
            return XCTFail("U1 changed type")
        }
        XCTAssertEqual(Fixtures.sha256(after), beforeSHA)
    }

    func testRollbackSimulationRenamesOneComputerInFlutterShapePreservingUnknownFieldsAndKeys() throws {
        let row = try XCTUnwrap(try Fixtures.validDefaults().first { $0.group == "U01" })
        let originalText = try Fixtures.text(row)
        var original = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(originalText.utf8)) as? [[String: Any]])
        original[0]["futureRollbackField"] = ["kept": true]
        let seededData = try JSONSerialization.data(withJSONObject: original, options: [.withoutEscapingSlashes])
        var profiles = try JSONDecoder().decode([ServerProfile].self, from: seededData)
        profiles[0] = profiles[0].copying(name: "Example server (renamed on native)")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let encoded = try encoder.encode(profiles)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [[String: Any]])

        XCTAssertEqual(written.count, 2)
        XCTAssertEqual(written[0]["name"] as? String, "Example server (renamed on native)")
        XCTAssertEqual(written[1]["name"] as? String, "Example minimal")
        XCTAssertNotNil(written[0]["futureRollbackField"])
        XCTAssertEqual(disappearedJSONKeys(base: original, post: written), [])
        for index in 0..<original.count {
            XCTAssertEqual(Set(original[index].keys), Set(written[index].keys), "profile \(index) key parity")
        }
        XCTAssertEqual(
            (original[0]["jumpChain"] as? [[String: Any]])?.first.map { Set($0.keys) },
            (written[0]["jumpChain"] as? [[String: Any]])?.first.map { Set($0.keys) })
        XCTAssertEqual(written[0]["id"] as? String, original[0]["id"] as? String)
        XCTAssertEqual(written[1]["host"] as? String, original[1]["host"] as? String)
        let reread = try JSONDecoder().decode([ServerProfile].self, from: encoded)
        XCTAssertEqual(reread.count, 2)
        XCTAssertEqual(reread[0].name, "Example server (renamed on native)")
    }

    func testDebugKeychainInventoryEntryOnlyEncodesServiceAccountPresent() throws {
        let entry = DebugKeychainInventoryEntry(
            service: "flutter_secure_storage_service", account: "server.password.example", present: true)
        let inventory = DebugKeychainInventory(entries: [entry])
        let data = try XCTUnwrap(inventory.jsonString.data(using: .utf8))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["schema", "entries"])
        XCTAssertEqual(object["schema"] as? String, "shinphony.debug-keychain-inventory.v1")
        let entries = try XCTUnwrap(object["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(Set(entries[0].keys), ["service", "account", "present"])
        XCTAssertEqual(entries[0]["present"] as? Bool, true)
        XCTAssertEqual(Mirror(reflecting: entry).children.count, 3)
        XCTAssertEqual(DebugKeychainInventory.schema, "shinphony.debug-keychain-inventory.v1")
    }

    func testDebugKeychainInventoryBuilderReportsPresentAndAbsentAcrossKServices() {
        let reader = FakeInventoryReader(accountsByService: [
            DebugKeychainInventoryCatalog.flutterSecureStorageService: [
                "server.password.00000000-0000-4000-8000-000000000001",
                "shinphony.phoneTag.secret.v1",
            ],
            DebugKeychainInventoryCatalog.notifyE2EService: ["00000000-0000-4000-8000-000000000001"],
        ])
        let expected = DebugKeychainInventoryCatalog.expectedAccounts(
            serverIds: ["00000000-0000-4000-8000-000000000001"],
            keyIds: [],
            hardwareKeyIds: [],
            routeSlots: [],
            hostIds: ["00000000-0000-4000-8000-000000000001"],
            protectedSlots: [])
        let inventory = DebugKeychainInventoryBuilder.build(reader: reader, expected: expected)
        let lookup = Dictionary(
            uniqueKeysWithValues: inventory.entries.map { ("\($0.service)|\($0.account)", $0.present) })
        XCTAssertEqual(
            lookup["flutter_secure_storage_service|server.password.00000000-0000-4000-8000-000000000001"], true)
        XCTAssertEqual(lookup["flutter_secure_storage_service|shinphony.phoneTag.secret.v1"], true)
        XCTAssertEqual(lookup["shinphony.notify.e2e|00000000-0000-4000-8000-000000000001"], true)
        XCTAssertEqual(
            lookup["flutter_secure_storage_service|shinphony.taskNotifications.production.owner.v1"], false)
        let services = Set(inventory.entries.map(\.service))
        XCTAssertTrue(services.isSuperset(of: [
            DebugKeychainInventoryCatalog.flutterSecureStorageService,
            DebugKeychainInventoryCatalog.notifyE2EService,
        ]))
        let sortedKeys = inventory.entries.map { "\($0.service)|\($0.account)" }
        XCTAssertEqual(sortedKeys, sortedKeys.sorted())
    }

    func testDebugKeychainInventoryRunnerWritesOnlyWithDumpArgument() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nr81-inventory-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("nested/inventory.json").path
        let reader = FakeInventoryReader(accountsByService: [
            DebugKeychainInventoryCatalog.notifyMetaService: ["preview"],
        ])
        let expected = DebugKeychainInventoryCatalog.expectedAccounts(
            serverIds: [], keyIds: [], hardwareKeyIds: [], routeSlots: [], hostIds: [], protectedSlots: [])

        XCTAssertFalse(DebugKeychainInventoryRunner.dumpIfRequested(
            arguments: ["Shinphony"], reader: reader, expected: expected))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertFalse(DebugKeychainInventoryRunner.dumpIfRequested(
            arguments: ["Shinphony", "--dump-keychain-inventory"], reader: reader, expected: expected))
        XCTAssertTrue(DebugKeychainInventoryRunner.dumpIfRequested(
            arguments: ["Shinphony", "--dump-keychain-inventory", path], reader: reader, expected: expected))
        let text = try String(contentsOfFile: path, encoding: .utf8)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let entries = try XCTUnwrap(object["entries"] as? [[String: Any]])
        XCTAssertTrue(entries.contains {
            ($0["service"] as? String) == DebugKeychainInventoryCatalog.notifyMetaService
                && ($0["account"] as? String) == "preview"
                && ($0["present"] as? Bool) == true
        })
        for entry in entries {
            XCTAssertEqual(Set(entry.keys), ["service", "account", "present"])
        }
    }

    func testDebugKeychainInventorySourceIsDebugOnlyAndNeverRequestsValues() throws {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/" {
            let candidate = url.appendingPathComponent("native-ios/App/DebugKeychainInventory.swift")
            if FileManager.default.fileExists(atPath: candidate.path) {
                let text = try String(contentsOf: candidate, encoding: .utf8)
                let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                XCTAssertEqual(first, "#if DEBUG")
                XCTAssertTrue(text.contains("#endif"))
                for forbidden in ["kSecReturnData", "kSecValueData", "kSecValueRef", "Secret ", "secretValue"] {
                    XCTAssertFalse(text.contains(forbidden), "DebugKeychainInventory source contains \(forbidden)")
                }
                XCTAssertTrue(text.contains("DebugKeychainInventoryEntry"))
                return
            }
            url = url.deletingLastPathComponent()
        }
        XCTFail("native-ios/App/DebugKeychainInventory.swift not found")
    }
}
