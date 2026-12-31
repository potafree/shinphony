import Foundation
import ShinAuth
import ShinModels
import XCTest
@testable import ShinPairing

/// The staged revocation state machine on its own: remote confirm → local delete → complete, each stage journaled
/// first and retryable (ported from `ssh_key_revocation_journal_test.dart`, plus failure injection per stage).
final class DeviceKeyRevocationTests: XCTestCase {
    private final class Counts: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: Int] = [:]
        subscript(_ name: String) -> Int { lock.withLock { values[name, default: 0] } }
        func add(_ name: String) { lock.withLock { values[name, default: 0] += 1 } }
    }

    /// Fails the named operation the next `n` times it runs.
    private final class Faults: @unchecked Sendable {
        private let lock = NSLock()
        private var remaining: [String: Int] = [:]
        init(_ name: String? = nil, times: Int = 1) { if let name { remaining[name] = times } }
        func check(_ name: String) throws {
            try lock.withLock {
                guard let left = remaining[name], left > 0 else { return }
                remaining[name] = left - 1
                throw FakeFailure("injected \(name) failure")
            }
        }
    }

    private let target = #"["target",22,"user"]"#
    private let keyID = DeviceKeyID(jumpKeyOld)!

    private func run(_ journal: MemoryMigrationJournal, _ counts: Counts, faults: Faults = Faults(),
                     referenced: Bool = false, keyID: DeviceKeyID? = nil, target: String? = nil) async throws {
        try await DeviceKeyRevocation(journal: journal).run(
            routeID: "host", target: target ?? self.target, keyID: keyID ?? self.keyID,
            revokeRemote: { counts.add("remote"); try faults.check("remote") },
            savePasswordProfiles: { counts.add("profiles"); try faults.check("profiles") },
            stillReferenced: { referenced },
            deleteLocalKey: { counts.add("deleted"); try faults.check("deleted") },
            removeMetadata: { counts.add("metadata"); try faults.check("metadata") }
        )
    }

    private func phase(_ journal: MemoryMigrationJournal) async -> (JSONValue?, JSONValue?) {
        let record = await journal.read("host")
        return (record?["phase"], record?["revocationPhase"])
    }

    func testRestartAtStagePreservesTheRemoteLocalCleanupBoundary() async throws {
        for stage in ["remotePending", "remoteRevoked", "localKeyRemoved", "complete"] {
            let journal = MemoryMigrationJournal()
            await journal.setFailAt(stage)
            let counts = Counts()
            await XCTAssertThrowsAsync({ try await self.run(journal, counts) }, stage)
            let calls = counts["remote"]
            if stage == "remotePending" { XCTAssertEqual(counts["remote"], 0, stage) }
            if stage == "remoteRevoked" {
                XCTAssertEqual(counts["deleted"], 0, stage)
                XCTAssertEqual(counts["profiles"], 0, stage)
            }
            try await run(journal, counts)
            if stage == "localKeyRemoved" || stage == "complete" { XCTAssertEqual(counts["remote"], calls, stage) }
            XCTAssertEqual(counts["remote"], stage == "remoteRevoked" ? 2 : 1, stage)
            XCTAssertEqual(counts["deleted"], stage == "localKeyRemoved" ? 2 : 1, stage)
            XCTAssertEqual(counts["metadata"], stage == "complete" ? 2 : 1, stage)
            let (phase, revocation) = await phase(journal)
            XCTAssertEqual(phase, .string("revoked"), stage)
            XCTAssertEqual(revocation, .string("complete"), stage)
        }
    }

    func testCleanupRejectsAChangedTargetOrKeyBeforeInvokingAnyOperation() async throws {
        for changed in ["target", "keyId"] {
            let journal = MemoryMigrationJournal()
            var record: [String: JSONValue] = ["schema": .int(1), "target": .string(target), "keyId": .string(jumpKeyOld),
                                               "phase": .string("revoking"), "revocationPhase": .string("remoteRevoked")]
            record[changed] = .string("changed")
            await journal.set("host", record)
            let counts = Counts()
            await XCTAssertThrowsAsync({ try await self.run(journal, counts) }, changed) {
                XCTAssertEqual($0 as? DeviceKeySetupError, .changedDuringRemoval)
            }
            XCTAssertEqual(counts["remote"] + counts["profiles"] + counts["deleted"] + counts["metadata"], 0, changed)
            let stored = await journal.read("host")
            XCTAssertEqual(stored, record, changed)
        }
    }

    func testPhaseRecoveryCannotBeOverwrittenByANewEnrollment() async throws {
        for phase in ["revoking", "revoked"] {
            let journal = MemoryMigrationJournal()
            await journal.set("host", ["schema": .int(1), "target": .string(target), "keyId": .string(jumpKeyOld),
                                       "phase": .string(phase)])
            var created = false
            await XCTAssertThrowsAsync({
                _ = try await DeviceKeyMigration(journal: journal).run(
                    routeID: "host", target: self.target,
                    create: { id in created = true; return PublicDeviceKey(id: id, publicKey: "unused") },
                    install: { _ in }, verify: { _ in }, commit: { _ in }, deleteSavedPassword: {}
                )
            }, phase) { XCTAssertEqual($0 as? DeviceKeySetupError, .removalPending) }
            XCTAssertFalse(created, phase)
            let stored = await journal.read("host")?["phase"]
            XCTAssertEqual(stored, .string(phase), phase)
        }
    }

    func testFailureBeforeTheRemoteCheckpointRunsNothingAndRetries() async throws {
        let journal = MemoryMigrationJournal()
        await journal.setFailWrites(true)
        let counts = Counts()
        await XCTAssertThrowsAsync({ try await self.run(journal, counts) })
        XCTAssertEqual(counts["remote"] + counts["deleted"], 0)
        let empty = await journal.read("host")
        XCTAssertNil(empty)
        await journal.setFailWrites(false)
        try await run(journal, counts)
        XCTAssertEqual(counts["remote"], 1)
        let (_, revocation) = await phase(journal)
        XCTAssertEqual(revocation, .string("complete"))
    }

    func testRemoteRevokeFailureStaysRemotePendingAndTouchesNothingLocal() async throws {
        let journal = MemoryMigrationJournal()
        let counts = Counts()
        await XCTAssertThrowsAsync({ try await self.run(journal, counts, faults: Faults("remote")) })
        let (phase, revocation) = await phase(journal)
        XCTAssertEqual(phase, .string("revoking"))
        XCTAssertEqual(revocation, .string("remotePending"))
        XCTAssertEqual(counts["profiles"] + counts["deleted"] + counts["metadata"], 0)
        let record = await journal.read("host")
        XCTAssertFalse(DeviceKeyRevocation.needsLocalCleanup(record))
        XCTAssertTrue(DeviceKeyRevocation.inProgress(record))
        try await run(journal, counts)
        XCTAssertEqual(counts["remote"], 2)
        XCTAssertEqual(counts["deleted"], 1)
    }

    func testLostRemoteAcknowledgementRepeatsOnlyTheRevoke() async throws {
        let journal = MemoryMigrationJournal()
        await journal.setFailAt("remoteRevoked")
        let counts = Counts()
        await XCTAssertThrowsAsync({ try await self.run(journal, counts) })
        let (_, revocation) = await phase(journal)
        XCTAssertEqual(revocation, .string("remotePending"))
        try await run(journal, counts)
        XCTAssertEqual(counts["remote"], 2)
        XCTAssertEqual(counts["deleted"], 1)
        XCTAssertEqual(counts["profiles"], 1)
    }

    func testProfileSaveFailureKeepsRemoteRevokedAndNeverCallsTheComputerAgain() async throws {
        let journal = MemoryMigrationJournal()
        let counts = Counts()
        await XCTAssertThrowsAsync({ try await self.run(journal, counts, faults: Faults("profiles")) })
        let record = await journal.read("host")
        XCTAssertEqual(record?["revocationPhase"], .string("remoteRevoked"))
        XCTAssertTrue(DeviceKeyRevocation.needsLocalCleanup(record))
        XCTAssertEqual(counts["deleted"], 0)
        try await run(journal, counts)
        XCTAssertEqual(counts["remote"], 1)
        XCTAssertEqual(counts["profiles"], 2)
        XCTAssertEqual(counts["deleted"], 1)
    }

    func testLocalKeyDeleteFailureIsRetriedWithoutTheComputer() async throws {
        let journal = MemoryMigrationJournal()
        let counts = Counts()
        await XCTAssertThrowsAsync({ try await self.run(journal, counts, faults: Faults("deleted", times: 2)) })
        await XCTAssertThrowsAsync({ try await self.run(journal, counts, faults: Faults("deleted")) })
        let (_, pending) = await phase(journal)
        XCTAssertEqual(pending, .string("remoteRevoked"))
        try await run(journal, counts)
        XCTAssertEqual(counts["remote"], 1)
        XCTAssertEqual(counts["deleted"], 3)
        XCTAssertEqual(counts["metadata"], 1)
    }

    func testLostLocalDeleteCheckpointDeletesAgainIdempotently() async throws {
        let journal = MemoryMigrationJournal()
        await journal.setFailAt("localKeyRemoved")
        let counts = Counts()
        await XCTAssertThrowsAsync({ try await self.run(journal, counts) })
        let (_, revocation) = await phase(journal)
        XCTAssertEqual(revocation, .string("remoteRevoked"))
        try await run(journal, counts)
        XCTAssertEqual(counts["remote"], 1)
        XCTAssertEqual(counts["deleted"], 2)
    }

    func testMetadataFailureAfterTheKeyIsGoneNeverDeletesTwice() async throws {
        let journal = MemoryMigrationJournal()
        let counts = Counts()
        await XCTAssertThrowsAsync({ try await self.run(journal, counts, faults: Faults("metadata")) })
        let (_, revocation) = await phase(journal)
        XCTAssertEqual(revocation, .string("localKeyRemoved"))
        try await run(journal, counts)
        XCTAssertEqual(counts["remote"], 1)
        XCTAssertEqual(counts["deleted"], 1)
        XCTAssertEqual(counts["metadata"], 2)
    }

    func testLostCompleteCheckpointFinishesWithoutRemoteOrDelete() async throws {
        let journal = MemoryMigrationJournal()
        await journal.setFailAt("complete")
        let counts = Counts()
        await XCTAssertThrowsAsync({ try await self.run(journal, counts) })
        let (phase, revocation) = await phase(journal)
        XCTAssertEqual(phase, .string("revoking"))
        XCTAssertEqual(revocation, .string("localKeyRemoved"))
        try await run(journal, counts)
        XCTAssertEqual(counts["remote"], 1)
        XCTAssertEqual(counts["deleted"], 1)
        let (done, _) = await self.phase(journal)
        XCTAssertEqual(done, .string("revoked"))
    }

    func testACompletedRevocationIsNotRunAgain() async throws {
        let journal = MemoryMigrationJournal()
        let counts = Counts()
        try await run(journal, counts)
        try await run(journal, counts)
        XCTAssertEqual(counts["remote"], 1)
        XCTAssertEqual(counts["deleted"], 1)
    }

    func testAKeyStillReferencedElsewhereIsRetainedAndTheRecordSaysSo() async throws {
        let journal = MemoryMigrationJournal()
        let counts = Counts()
        try await run(journal, counts, referenced: true)
        XCTAssertEqual(counts["deleted"] + counts["metadata"], 0)
        let record = await journal.read("host")
        XCTAssertEqual(record?["localKeyRetained"], .bool(true))
        XCTAssertEqual(record?["revocationPhase"], .string("complete"))
    }

    func testHookRevokeMustAnswerRevokedOrTheRemoteStageStaysPending() async throws {
        let host = FakeHookHost()
        let installer = DeviceKeyInstaller(runner: host)
        await host.setRevokeState("installed")
        await XCTAssertThrowsAsync({ try await installer.revoke(self.keyID) }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .hook(code: "keys_revoke_not_verified"))
        }
        await host.setFailRevoke(true)
        await host.setRevokeState("revoked")
        await XCTAssertThrowsAsync({ try await installer.revoke(self.keyID) }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .hook(code: "keys_revoke_interrupted"))
        }
        try await installer.revoke(keyID)
        let commands = await host.commands
        XCTAssertEqual(commands.last?.argv, ["keys", "revoke"])
        XCTAssertEqual(commands.last?.input, #"{"id":"\#(jumpKeyOld)"}"#)
        XCTAssertFalse(DeviceKeyInstaller.readOnlyCommands.contains(["keys", "revoke"]))
    }
}
