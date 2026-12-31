import Foundation
import ShinAuth
import ShinModels
import XCTest
@testable import ShinPairing

final class DeviceKeyMigrationTests: XCTestCase {
    private final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        var list: [String] { lock.withLock { items } }
        func add(_ item: String) { lock.withLock { items.append(item) } }
    }

    private let target = #"["host",22,"user"]"#

    private func key(_ id: DeviceKeyID, _ line: String = "public-only") -> PublicDeviceKey {
        PublicDeviceKey(id: id, publicKey: line)
    }

    func testPasswordDeletionFollowsVerifiedKeyLoginAndDurableProfileSave() async throws {
        let journal = MemoryMigrationJournal()
        let events = Events()
        _ = try await DeviceKeyMigration(journal: journal).run(
            routeID: "host", target: target,
            create: { id in events.add("create"); return self.key(id) },
            install: { _ in events.add("install") },
            verify: { _ in events.add("verify") },
            commit: { _ in events.add("commit") },
            deleteSavedPassword: { events.add("delete") }
        )
        XCTAssertEqual(events.list, ["create", "install", "verify", "commit", "delete"])
        let recordRead = await journal.read("host")
        let record = try XCTUnwrap(recordRead)
        XCTAssertEqual(record["phase"], .string("complete"))
        XCTAssertNil(record["password"])
        XCTAssertEqual(Set(record.keys), ["schema", "target", "keyId", "publicKey", "phase"])
    }

    func testFailureFailureNeverRemovesThePasswordOrClaimsCompletion() async throws {
        for failure in ["create", "install", "verify", "commit"] {
            let journal = MemoryMigrationJournal()
            let events = Events()
            let stage: (String) throws -> Void = { name in
                events.add(name)
                if name == failure { throw FakeFailure(name) }
            }
            await XCTAssertThrowsAsync({
                _ = try await DeviceKeyMigration(journal: journal).run(
                    routeID: "host", target: self.target,
                    create: { id in try stage("create"); return self.key(id) },
                    install: { _ in try stage("install") },
                    verify: { _ in try stage("verify") },
                    commit: { _ in try stage("commit") },
                    deleteSavedPassword: { try stage("delete") }
                )
            }, failure)
            XCTAssertFalse(events.list.contains("delete"), failure)
            let phase = await journal.read("host")?["phase"]
            XCTAssertNotEqual(phase, .string("complete"), failure)
        }
    }

    func testCleanupRetryReusesTheSameKeyAndRechecksTheSavedLogin() async throws {
        let journal = MemoryMigrationJournal()
        let ids = Events()
        let events = Events()
        let failCleanup = Events()
        failCleanup.add("on")
        func run() async throws {
            _ = try await DeviceKeyMigration(journal: journal).run(
                routeID: "host", target: target,
                create: { id in ids.add(id.rawValue); return self.key(id) },
                install: { _ in },
                verify: { _ in events.add("verify") },
                commit: { _ in events.add("commit") },
                deleteSavedPassword: {
                    events.add("delete")
                    if failCleanup.list.count == 1 { throw FakeFailure("keychain locked") }
                }
            )
        }
        await XCTAssertThrowsAsync { try await run() }
        let phase = await journal.read("host")?["phase"]
        XCTAssertEqual(phase, .string("removingPassword"))
        failCleanup.add("off")
        try await run()
        XCTAssertEqual(ids.list.count, 2)
        XCTAssertEqual(ids.list[0], ids.list[1])
        XCTAssertEqual(events.list, ["verify", "commit", "delete", "verify", "commit", "delete"])
        let done = await journal.read("host")?["phase"]
        XCTAssertEqual(done, .string("complete"))
    }

    func testCannotCreateAKeyIfItsRecoveryJournalCannotBeSaved() async {
        let journal = MemoryMigrationJournal()
        await journal.setFailWrites(true)
        let events = Events()
        await XCTAssertThrowsAsync {
            _ = try await DeviceKeyMigration(journal: journal).run(
                routeID: "host", target: self.target,
                create: { id in events.add("create"); return self.key(id, "public") },
                install: { _ in }, verify: { _ in }, commit: { _ in }, deleteSavedPassword: {}
            )
        }
        XCTAssertEqual(events.list, [])
    }

    func testEnrollingAfterRevocationUsesANewKeyReference() async throws {
        let journal = MemoryMigrationJournal()
        await journal.set("host", ["schema": .int(1), "target": .string(target), "keyId": .string(jumpKeyOld),
                                   "publicKey": .string("old"), "phase": .string("revoked"),
                                   "revocationPhase": .string("complete")])
        let created = try await DeviceKeyMigration(journal: journal).run(
            routeID: "host", target: target,
            create: { id in self.key(id, "new") },
            install: { _ in }, verify: { _ in }, commit: { _ in }, deleteSavedPassword: {}
        )
        XCTAssertNotEqual(created.id.rawValue, jumpKeyOld)
        let phase = await journal.read("host")?["phase"]
        XCTAssertEqual(phase, .string("complete"))
    }

    func testM22NoObservedTargetLoginKeepsThePassword() async throws {
        let h = await KeySetupHarness(servers: [ServerProfile(id: "parent", name: "Target", host: "target.invalid",
                                                              port: 22, username: "target-user")])
        await h.network.set(upstreamOnly: true)
        await XCTAssertThrowsAsync({ try await h.enroll() }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .targetNotProven)
        }
        let kept = await h.passwords.values["parent"]
        XCTAssertEqual(kept, "target-secret")
        let method = await h.server.authMethod
        XCTAssertEqual(method, .password)
        let phase = await h.migration.read("parent")?["phase"]
        XCTAssertEqual(phase, .string("verifying"))
    }

    func testM22UnconfirmedSaveKeepsThePassword() async throws {
        let h = await KeySetupHarness(servers: [ServerProfile(id: "parent", name: "Target", host: "target.invalid",
                                                              port: 22, username: "target-user")])
        await h.routes.failNextReadback()
        await XCTAssertThrowsAsync { try await h.enroll() }
        let kept = await h.passwords.values["parent"]
        XCTAssertEqual(kept, "target-secret")
        let erased = await h.passwords.erased
        XCTAssertFalse(erased.contains("parent"))
        let phase = await h.migration.read("parent")?["phase"]
        XCTAssertEqual(phase, .string("saving"))
    }
}
