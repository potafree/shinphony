import AppCore
import Foundation
import ShinModels
import ShinStore
import XCTest

struct MigrationAuditFixtureRow {
    let group: String
    let key: String
    let kind: String
    let status: String
    let file: String

    var storedName: String { "flutter." + key }
}

enum MigrationAuditFixtures {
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

    static func rows() throws -> [MigrationAuditFixtureRow] {
        let data = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let fixtures = try XCTUnwrap(manifest["fixtures"] as? [[String: Any]])
        return fixtures.map { row in
            MigrationAuditFixtureRow(
                group: row["group"] as? String ?? "",
                key: row["key"] as? String ?? "",
                kind: row["kind"] as? String ?? "",
                status: row["status"] as? String ?? "",
                file: row["file"] as? String ?? ""
            )
        }
    }

    static func validDefaults() throws -> [MigrationAuditFixtureRow] {
        try rows().filter { $0.kind.hasPrefix("defaults.") && $0.status == "valid" }
    }

    static func corruptDefaults() throws -> [MigrationAuditFixtureRow] {
        try rows().filter { $0.kind.hasPrefix("defaults.") && $0.status.hasPrefix("corrupt") }
    }

    static func text(_ row: MigrationAuditFixtureRow) throws -> String {
        let data = try Data(contentsOf: root.appendingPathComponent(row.file))
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    static func storedValue(_ row: MigrationAuditFixtureRow) throws -> DefaultsValue {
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

    static func allValidValues() throws -> [String: DefaultsValue] {
        var values: [String: DefaultsValue] = [:]
        for row in try validDefaults() {
            values[row.storedName] = try storedValue(row)
        }
        return values
    }
}

private struct PresentKeychain: MigrationKeychainChecking {
    var value: KeychainSeamHealth = .present

    func password(serverId: String) async -> KeychainSeamHealth { value }
    func privateKey(keyId: String) async -> KeychainSeamHealth { value }
    func notificationOwner(lane: String) async -> KeychainSeamHealth { value }
    func phoneTagSecret() async -> KeychainSeamHealth { value }
    func protectedPassword(id: String, binding: String) async -> KeychainSeamHealth { value }
    func notificationKey(hostId: String) async -> KeychainSeamHealth { value }
    func deviceKey(keyId: String) async -> KeychainSeamHealth { value }
}

private actor SuspendedKeychain: MigrationKeychainChecking {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var parked = false
    private(set) var didEnter = false

    private func park() async {
        guard !parked else { return }
        parked = true
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiting.append(continuation)
            didEnter = true
        }
    }

    func resumeAll() {
        let continuations = waiting
        waiting.removeAll()
        continuations.forEach { $0.resume() }
    }

    func password(serverId: String) async -> KeychainSeamHealth {
        await park()
        return .absent
    }

    func privateKey(keyId: String) async -> KeychainSeamHealth { .absent }
    func notificationOwner(lane: String) async -> KeychainSeamHealth { .absent }
    func phoneTagSecret() async -> KeychainSeamHealth { .absent }
    func protectedPassword(id: String, binding: String) async -> KeychainSeamHealth { .absent }
    func notificationKey(hostId: String) async -> KeychainSeamHealth { .absent }
    func deviceKey(keyId: String) async -> KeychainSeamHealth { .absent }
}

private actor RecordingKeychainBackend: KeychainBackend {
    private var items: [KeychainItemID: Data]
    private(set) var mutations = 0
    private(set) var reads = 0

    init(items: [KeychainItemID: Data]) {
        self.items = items
    }

    func data(for id: KeychainItemID) async throws -> Data? {
        reads += 1
        return items[id]
    }

    func add(_ data: Data, for id: KeychainItemID, accessibility: KeychainAccessibility) async throws {
        mutations += 1
    }

    func update(_ data: Data, for id: KeychainItemID) async throws {
        mutations += 1
    }

    func delete(_ id: KeychainItemID, _ deletion: KeychainDeletion) async throws {
        mutations += 1
    }

    func snapshot() -> [KeychainItemID: Data] {
        items
    }
}

final class FirstLaunchMigrationTests: XCTestCase {
    private func category(forFixtureGroup group: String) -> MigrationCategory? {
        switch group {
        case "U01": return .serverProfiles
        case "U02": return .sshKeyMetadata
        case "U03": return .knownHosts
        case "U04": return .terminalWorkspace
        case "U05": return .faceIDPolicy
        case "U06": return .deviceKeyFaceID
        case "U07": return .hardwareMigrationJournal
        case "U08": return .hardwareRouteSecrets
        case "U09": return .protectedPasswordJournal
        case "U10": return .revocationJournal
        default: return nil
        }
    }

    private func reader(
        values: [String: DefaultsValue],
        keychain: any MigrationKeychainChecking = PresentKeychain(value: .absent)
    ) -> (FirstLaunchMigrationReader, InMemoryDefaultsBackend) {
        let backend = InMemoryDefaultsBackend(values: values)
        return (FirstLaunchMigrationReader(backend: backend, keychain: keychain), backend)
    }

    private func row(_ rows: [MigrationAuditFixtureRow], fileSuffix: String) throws -> MigrationAuditFixtureRow {
        try XCTUnwrap(rows.first { $0.file.hasSuffix(fileSuffix) })
    }

    private func item(_ items: [MigrationRecoveryItem], kind: MigrationRecoveryItem.Kind) -> MigrationRecoveryItem? {
        items.first { $0.kind == kind }
    }

    func testEveryCorruptFixtureForU1ToU10IsUnreadableAndRawBytesAreUntouched() async throws {
        let corrupt = try MigrationAuditFixtures.corruptDefaults()
        XCTAssertEqual(corrupt.count, 30)
        for row in corrupt {
            let text = try MigrationAuditFixtures.text(row)
            let values = [row.storedName: DefaultsValue.string(text)]
            let (reader, backend) = reader(values: values)
            let audit = await reader.read()
            let category = try XCTUnwrap(category(forFixtureGroup: row.group), row.group)
            XCTAssertTrue(audit.status(for: category).isUnreadable, "\(row.file): \(audit.status(for: category))")
            let mutations = await backend.mutationCount
            XCTAssertEqual(mutations, 0, row.file)
            let snapshot = await backend.snapshot()
            XCTAssertEqual(snapshot, values, row.file)
        }
    }

    func testEveryValidFixtureForU1ToU10ReadsWithCounts() async throws {
        let values = try MigrationAuditFixtures.allValidValues()
        let (reader, backend) = reader(values: values, keychain: PresentKeychain(value: .present))
        let audit = await reader.read()
        XCTAssertEqual(audit.status(for: .serverProfiles), .ok(count: 2))
        XCTAssertEqual(audit.status(for: .sshKeyMetadata), .ok(count: 2))
        XCTAssertEqual(audit.status(for: .knownHosts), .ok(count: 1))
        XCTAssertEqual(audit.status(for: .terminalWorkspace), .ok(count: 3))
        XCTAssertEqual(audit.status(for: .faceIDPolicy), .ok(count: 6))
        XCTAssertEqual(audit.status(for: .deviceKeyFaceID), .ok(count: 1))
        XCTAssertEqual(audit.status(for: .hardwareMigrationJournal), .ok(count: 2))
        XCTAssertEqual(audit.status(for: .hardwareRouteSecrets), .ok(count: 1))
        XCTAssertEqual(audit.status(for: .protectedPasswordJournal), .ok(count: 1))
        XCTAssertEqual(audit.status(for: .revocationJournal), .ok(count: 2))
        XCTAssertEqual(audit.profiles.count, 2)
        XCTAssertEqual(audit.faceIDPolicy.policy, .keepWhileOpen)
        XCTAssertFalse(audit.faceIDPolicy.resetToStrictest)
        XCTAssertTrue(audit.credentialUseAllowed)
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }

    func testFaceIDPolicyFailsClosedToStrictestWhenAnyU5ValueIsUnreadable() async throws {
        var values = try MigrationAuditFixtures.allValidValues()
        let corrupt = try row(try MigrationAuditFixtures.corruptDefaults(), fileSuffix: "U05-security.biometricKeys-wrongtype.json")
        values[corrupt.storedName] = .string(try MigrationAuditFixtures.text(corrupt))
        let (reader, backend) = reader(values: values, keychain: PresentKeychain(value: .present))
        let audit = await reader.read()

        XCTAssertTrue(audit.status(for: .faceIDPolicy).isUnreadable)
        XCTAssertEqual(audit.faceIDPolicy.policy, .everyConnection)
        XCTAssertTrue(audit.faceIDPolicy.enabled)
        XCTAssertTrue(audit.faceIDPolicy.resetToStrictest)
        XCTAssertNil(audit.faceIDPolicy.windowMinutes)
        XCTAssertNil(audit.faceIDPolicy.keepOpenHours)
        let reset = try XCTUnwrap(item(MigrationRecoveryItem.items(for: audit), kind: .securityReset))
        XCTAssertEqual(reset.title, "Security settings reset to ask every connection")
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }

    func testSingleBrokenServerIsKeptAsNeedsRepairWhileWholeListStaysUsable() async throws {
        let valid = try MigrationAuditFixtures.allValidValues()
        let rawProfiles = try XCTUnwrap(valid["flutter.shinphony.serverProfiles.v1"].flatMap { value -> String? in
            guard case let .string(text) = value else { return nil }
            return text
        })
        let withBrokenServer = String(rawProfiles.dropLast()) + ",42]"
        var values = valid
        values["flutter.shinphony.serverProfiles.v1"] = .string(withBrokenServer)
        let (reader, backend) = reader(values: values, keychain: PresentKeychain(value: .present))
        let audit = await reader.read()

        XCTAssertEqual(audit.status(for: .serverProfiles), .ok(count: 2))
        XCTAssertEqual(audit.profiles.count, 2)
        let broken = audit.serverProfiles.filter {
            if case .unreadable = $0 { return true }
            return false
        }
        XCTAssertEqual(broken.count, 1)
        guard case let .unreadable(index, reason) = broken[0] else {
            return XCTFail("broken entry missing")
        }
        XCTAssertEqual(index, 2)
        XCTAssertFalse(reason.isEmpty)
        XCTAssertFalse(audit.serverProfilesWholeUnreadable)
        let repair = try XCTUnwrap(item(MigrationRecoveryItem.items(for: audit), kind: .serverNeedsRepair))
        XCTAssertEqual(repair.title, "Needs repair")
        let snapshot = await backend.snapshot()
        XCTAssertEqual(snapshot, values)
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }

    func testWholeServerProfileJsonUnreadableIsReportedWithoutRewriting() async throws {
        let corrupt = try row(try MigrationAuditFixtures.corruptDefaults(), fileSuffix: "U01-shinphony.serverProfiles.v1-truncated.json")
        let text = try MigrationAuditFixtures.text(corrupt)
        let values = [corrupt.storedName: DefaultsValue.string(text)]
        let (reader, backend) = reader(values: values)
        let audit = await reader.read()

        XCTAssertTrue(audit.status(for: .serverProfiles).isUnreadable)
        XCTAssertTrue(audit.serverProfilesWholeUnreadable)
        XCTAssertTrue(audit.profiles.isEmpty)
        XCTAssertTrue(MigrationRecoveryItem.items(for: audit).isEmpty)
        let snapshot = await backend.snapshot()
        XCTAssertEqual(snapshot, values)
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }

    func testKeychainSeamsReportCorruptDataAndNeverMutateOrDeleteItems() async throws {
        let values = try MigrationAuditFixtures.allValidValues()
        let profiles = try XCTUnwrap(values["flutter.shinphony.serverProfiles.v1"].flatMap { value -> [ServerProfile]? in
            guard case let .string(text) = value else { return nil }
            return try? JSONDecoder().decode([ServerProfile].self, from: Data(text.utf8))
        })
        let keys = try XCTUnwrap(values["flutter.shinphony.sshKeys.v1"].flatMap { value -> [StoredSshKey]? in
            guard case let .string(text) = value else { return nil }
            return try? JSONDecoder().decode([StoredSshKey].self, from: Data(text.utf8))
        })
        let profile = try XCTUnwrap(profiles.first)
        let importedKey = try XCTUnwrap(keys.first { !$0.hardwareBacked })
        let protectedId = try XCTUnwrap(profile.protectedPasswordRef)
        let protectedBinding = try XCTUnwrap(profile.protectedPasswordBinding)

        let corrupt = Data([0xFF, 0xFE, 0x00])
        let protected = KeychainItemID(
            service: "net.potafree.shinphony.ssh-password.biometry.v1",
            account: protectedId + "." + protectedBinding)
        let notification = KeychainItemID(
            service: KeychainKeys.notifyE2EService, account: profile.id, group: .shared)
        let items: [KeychainItemID: Data] = [
            KeychainKeys.serverPassword(profile.id).id: corrupt,
            KeychainKeys.privateKey(importedKey.id).id: corrupt,
            KeychainKeys.notificationOwner(lane: "production").id: corrupt,
            KeychainKeys.phoneTagSecret.id: corrupt,
            protected: corrupt,
            notification: corrupt,
        ]
        let keychainBackend = RecordingKeychainBackend(items: items)
        let scanner = KeychainHealthScanner(backend: keychainBackend, deviceKeyCheck: { _ in .unreadable(reason: "device key") })
        let backend = InMemoryDefaultsBackend(values: values)
        let reader = FirstLaunchMigrationReader(backend: backend, keychain: scanner)
        let audit = await reader.read()

        for category in [MigrationCategory.serverPasswords, .privateKeys, .notificationOwnerCredentials,
                         .phoneTagSecret, .protectedPasswords, .notificationE2EKeys, .deviceKeys] {
            XCTAssertTrue(audit.status(for: category).isUnreadable, "\(category): \(audit.status(for: category))")
        }
        let keychainMutations = await keychainBackend.mutations
        XCTAssertEqual(keychainMutations, 0)
        let stored = await keychainBackend.snapshot()
        XCTAssertEqual(stored, items)
        let reads = await keychainBackend.reads
        XCTAssertGreaterThan(reads, 0)
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }

    func testKeychainSeamScannerAcceptsValidCriticalItems() async throws {
        let values = try MigrationAuditFixtures.allValidValues()
        let profiles = try XCTUnwrap(values["flutter.shinphony.serverProfiles.v1"].flatMap { value -> [ServerProfile]? in
            guard case let .string(text) = value else { return nil }
            return try? JSONDecoder().decode([ServerProfile].self, from: Data(text.utf8))
        })
        let keys = try XCTUnwrap(values["flutter.shinphony.sshKeys.v1"].flatMap { value -> [StoredSshKey]? in
            guard case let .string(text) = value else { return nil }
            return try? JSONDecoder().decode([StoredSshKey].self, from: Data(text.utf8))
        })
        let profile = try XCTUnwrap(profiles.first)
        let protectedId = try XCTUnwrap(profile.protectedPasswordRef)
        let protectedBinding = try XCTUnwrap(profile.protectedPasswordBinding)
        let importedKey = try XCTUnwrap(keys.first { !$0.hardwareBacked })
        let protected = KeychainItemID(
            service: "net.potafree.shinphony.ssh-password.biometry.v1",
            account: protectedId + "." + protectedBinding)
        var items: [KeychainItemID: Data] = [:]
        items[KeychainKeys.serverPassword(profile.id).id] = Data("password".utf8)
        items[KeychainKeys.privateKey(importedKey.id).id] = Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8)
        for lane in ["sandbox", "testflight", "production"] {
            items[KeychainKeys.notificationOwner(lane: lane).id] = Data("owner".utf8)
        }
        items[KeychainKeys.phoneTagSecret.id] = Data("tag".utf8)
        items[protected] = Data("protected-password".utf8)
        for id in profiles.map(\.id) {
            items[KeychainItemID(service: KeychainKeys.notifyE2EService, account: id, group: .shared)] = Data(repeating: 1, count: 32)
        }
        let keychainBackend = RecordingKeychainBackend(items: items)
        let scanner = KeychainHealthScanner(backend: keychainBackend, deviceKeyCheck: { _ in .present })
        let reader = FirstLaunchMigrationReader(backend: InMemoryDefaultsBackend(values: values), keychain: scanner)
        let audit = await reader.read()

        XCTAssertEqual(audit.status(for: .serverPasswords), .ok(count: 1))
        XCTAssertEqual(audit.status(for: .privateKeys), .ok(count: 1))
        XCTAssertEqual(audit.status(for: .notificationOwnerCredentials), .ok(count: 3))
        XCTAssertEqual(audit.status(for: .phoneTagSecret), .ok(count: 1))
        XCTAssertEqual(audit.status(for: .protectedPasswords), .ok(count: 1))
        XCTAssertEqual(audit.status(for: .notificationE2EKeys), .ok(count: 2))
        XCTAssertEqual(audit.status(for: .deviceKeys), .ok(count: 1))
        let mutations = await keychainBackend.mutations
        XCTAssertEqual(mutations, 0)
    }

    func testDiagnosticRecordContainsOnlyCategoryStatusAndCounts() async throws {
        let corrupt = try row(try MigrationAuditFixtures.corruptDefaults(), fileSuffix: "U01-shinphony.serverProfiles.v1-truncated.json")
        let secretText = "secret-host.example alice /Users/alice/.ssh/id_ed25519 hunter2 " + (try MigrationAuditFixtures.text(corrupt))
        var values = try MigrationAuditFixtures.allValidValues()
        values[corrupt.storedName] = .string(secretText)
        let (reader, _) = reader(values: values, keychain: PresentKeychain(value: .present))
        let audit = await reader.read()
        let record = audit.diagnostic
        let json = record.jsonString
        for forbidden in ["secret-host.example", "alice", "/Users", "hunter2", "192.0.2", "ssh-ed25519", "Example server"] {
            XCTAssertFalse(json.contains(forbidden), "diagnostic leaked \(forbidden): \(json)")
        }
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(Set(parsed.keys), ["schema", "entries"])
        let entries = try XCTUnwrap(parsed["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, MigrationCategory.allCases.count)
        for entry in entries {
            XCTAssertEqual(Set(entry.keys), ["category", "status", "count"], "\(entry)")
            XCTAssertNotNil(entry["category"] as? String)
            XCTAssertTrue(["ok", "unreadable", "absent"].contains(try XCTUnwrap(entry["status"] as? String)))
            XCTAssertNotNil(entry["count"] as? Int)
        }
        let profileEntry = try XCTUnwrap(entries.first { ($0["category"] as? String) == MigrationCategory.serverProfiles.rawValue })
        XCTAssertEqual(profileEntry["status"] as? String, "unreadable")
    }

    func testDestructiveActionsAllowedIsFalseUntilTheReadCompletes() async throws {
        let keychain = SuspendedKeychain()
        let backend = InMemoryDefaultsBackend(values: try MigrationAuditFixtures.allValidValues())
        let reader = FirstLaunchMigrationReader(backend: backend, keychain: keychain)
        let before = await reader.destructiveActionsAllowed
        XCTAssertFalse(before)
        let task = Task { await reader.read() }
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if await keychain.didEnter { break }
            await Task.yield()
        }
        let entered = await keychain.didEnter
        XCTAssertTrue(entered)
        let during = await reader.destructiveActionsAllowed
        XCTAssertFalse(during)
        await keychain.resumeAll()
        let audit = await task.value
        XCTAssertTrue(audit.destructiveActionsAllowed)
        let after = await reader.destructiveActionsAllowed
        XCTAssertTrue(after)
    }

    func testRecoveryItemsCoverEveryUnreadableCategoryAndBlockOnJournal() async throws {
        var values = try MigrationAuditFixtures.allValidValues()
        for suffix in [
            "U03-shinphony.knownHosts.v1-truncated.json",
            "U05-security.biometricKeys-wrongtype.json",
            "U06-security.deviceKeys.noFaceId-truncated.json",
            "U07-ssh.hardwareMigration.v1.00000000-0000-4000-8000-000000000001-truncated.json",
            "U09-ssh.protectedPasswordTransactions.v1-wrongtype.json",
        ] {
            let corrupt = try row(try MigrationAuditFixtures.corruptDefaults(), fileSuffix: suffix)
            values[corrupt.storedName] = .string(try MigrationAuditFixtures.text(corrupt))
        }
        let rawProfiles = try XCTUnwrap(values["flutter.shinphony.serverProfiles.v1"].flatMap { value -> String? in
            guard case let .string(text) = value else { return nil }
            return text
        })
        values["flutter.shinphony.serverProfiles.v1"] = .string(String(rawProfiles.dropLast()) + ",42]")
        let brokenKeychain = PresentKeychain(value: .unreadable(reason: "malformed"))
        let (reader, _) = reader(values: values, keychain: brokenKeychain)
        let audit = await reader.read()
        let items = MigrationRecoveryItem.items(for: audit)
        let kinds = Set(items.map(\.kind))
        XCTAssertEqual(kinds, Set(MigrationRecoveryItem.Kind.allCases))

        let expectedTitles: [MigrationRecoveryItem.Kind: String] = [
            .serverNeedsRepair: "Needs repair",
            .passwordNeedsReentry: "Saved password needs to be re-entered",
            .privateKeyNeedsReimport: "Needs re-import",
            .deviceKeyNeedsPairing: "This computer needs to be paired again",
            .knownHostsUnreadable: "Previously trusted host keys could not be read",
            .notificationsNeedSetup: "Notifications need to be set up again",
            .securityReset: "Security settings reset to ask every connection",
        ]
        for (kind, title) in expectedTitles {
            XCTAssertEqual(item(items, kind: kind)?.title, title)
        }
        let journal = try XCTUnwrap(item(items, kind: .journalBlocksCredentials))
        XCTAssertTrue(journal.blocksCredentialUse)
        XCTAssertFalse(audit.credentialUseAllowed)
        for entry in items {
            let copy = (entry.title + " " + entry.message).lowercased()
            XCTAssertFalse(copy.contains("rejected"), entry.title)
        }
    }
}
