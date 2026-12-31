import Foundation
import ShinAuth
import ShinModels
import XCTest
@testable import ShinPairing

/// `DeviceKeySetup.revoke` end to end over the fakes: the computer's Hook, the phone's device keys, the saved
/// connections and the journal (ported from `ssh_key_revocation_recovery_test.dart`, the moved NR-58 cases, and the
/// R14 / M23 / U10 rules).
final class KeyRevocationRecoveryTests: XCTestCase {
    private let computer = ServerProfile(id: "host", name: "Computer", host: "test.local", port: 22, username: "user")
    private let keyID = DeviceKeyID(jumpKeyOld)!

    private func harness(_ servers: [ServerProfile]? = nil) async -> KeySetupHarness {
        let h = await KeySetupHarness(servers: servers ?? [computer])
        await h.passwords.set("host", "test password")
        return h
    }

    /// Pairs `computer` with a device key, as the pairing and setup do; returns the key id.
    @discardableResult
    private func paired(_ h: KeySetupHarness) async throws -> DeviceKeyID {
        try await h.setup.setUp(await h.server, secret: "test password", biometry: true,
                                consent: { _, _ in .install(.remove) })
        let identity = await h.server.identityKeyId
        let text = try XCTUnwrap(identity)
        return try XCTUnwrap(DeviceKeyID(text))
    }

    private func record(_ h: KeySetupHarness, _ id: String = "host") async -> [String: JSONValue]? {
        await h.migration.read(id)
    }

    private func targetText(_ server: ServerProfile) -> String { DeviceKeyRoute.targetText(server) }

    func testCommandPairingWritesATrustedReceiptThatAFreshOfflineRevokerConsumes() async throws {
        let h = await harness()
        let id = try await paired(h)
        let current = await record(h)
        var saved = try XCTUnwrap(current)
        saved["verifiedHelperHash"] = .string(publishedHelperHash)
        await h.migration.set("host", saved)
        await h.preparer.setCdnOffline(true)
        let resumed = await h.restarted()
        try await resumed.revoke(await resumed.servers[0], password: "test password")
        let downloads = await h.preparer.downloads
        XCTAssertEqual(downloads, 0)
        let revoked = await h.hook.revoked
        XCTAssertEqual(revoked, [id.rawValue])
        let deleted = await h.scripted.deleted
        XCTAssertEqual(deleted, [id])
        let metadata = await h.metadata.values
        XCTAssertTrue(metadata.isEmpty)
        let phase = await record(h)?["revocationPhase"]
        XCTAssertEqual(phase, .string("complete"))
    }

    func testAnUnsafeExistingHelperIsNotExecutedEvenWithATrustedReceipt() async throws {
        let h = await harness()
        let id = try await paired(h)
        let current = await record(h)
        var saved = try XCTUnwrap(current)
        saved["verifiedHelperHash"] = .string(publishedHelperHash)
        await h.migration.set("host", saved)
        await h.preparer.setSafe(false)
        await h.preparer.setCdnOffline(true)
        let before = await h.hook.commands.count
        await XCTAssertThrowsAsync({ try await h.setup.revoke(await h.server, password: "test password") }) {
            XCTAssertEqual(($0 as? URLError)?.code, .notConnectedToInternet)
        }
        let after = await h.hook.commands.count
        XCTAssertEqual(after, before, "no keys command ran")
        let deleted = await h.scripted.deleted
        XCTAssertTrue(deleted.isEmpty)
        let metadata = await h.metadata.values.map(\.id)
        XCTAssertEqual(metadata, [id.rawValue])
    }

    func testFailureInterruptionResumesLocalCleanupWithoutSshOrCdn() async throws {
        for failure in ["native", "metadata", "profile-restart"] {
            let h = await harness()
            let id = try await paired(h)
            if failure == "native" { await h.scripted.setFailDelete(true) }
            if failure == "metadata" { await h.metadata.setFailSave(true) }
            if failure == "profile-restart" { await h.routes.failNextReadback() }
            await XCTAssertThrowsAsync({ try await h.setup.revoke(await h.server, password: "test password") }, failure)
            let interrupted = await record(h)
            XCTAssertTrue(DeviceKeyRevocation.needsLocalCleanup(interrupted), failure)
            let remoteCalls = await h.hook.commands.count
            let connections = await h.network.connects
            await h.network.setOffline(true)
            await h.preparer.setCdnOffline(true)
            let resumed = await h.restarted()
            let server = await resumed.servers[0]
            let pending = try await resumed.hasPendingCleanup(server)
            XCTAssertTrue(pending, failure)
            try await resumed.revoke(server, password: "")
            let connectsAfter = await h.network.connects
            XCTAssertEqual(connectsAfter, connections, failure)
            let commandsAfter = await h.hook.commands.count
            XCTAssertEqual(commandsAfter, remoteCalls, failure)
            let revoked = await h.hook.revoked
            XCTAssertEqual(revoked, [id.rawValue], failure)
            let metadata = await h.metadata.values
            XCTAssertTrue(metadata.isEmpty, failure)
            let identity = await resumed.servers[0].identityKeyId
            XCTAssertNil(identity, failure)
            let phase = await record(h)?["revocationPhase"]
            XCTAssertEqual(phase, .string("complete"), failure)
            if failure == "metadata" {
                let deleted = await h.scripted.deleted
                XCTAssertEqual(deleted, [id], failure)
            }
            let installs = await h.hook.installed
            XCTAssertEqual(installs, [id.rawValue], failure)
        }
    }

    func testLegacyRevokedCleanupRetainsKeysReferencedByAnotherProfile() async throws {
        for jump in [false, true] {
            let old = ServerProfile(id: "old", name: "Old", host: "test.local", port: 22, username: "user")
            let other = ServerProfile(id: "other", name: "Other", host: "other.local", port: 22, username: "user",
                                      authMethod: jump ? .password : .sshKey, identityKeyId: jump ? nil : jumpKeyOld,
                                      jumpChain: jump ? [SshJumpHost(id: "j", host: "jump.local", identityKeyId: jumpKeyOld)] : [])
            let h = await harness([old, other])
            await h.metadata.set([StoredSshKey(id: jumpKeyOld, name: "Shared device key")])
            await h.migration.set("old", ["schema": .int(1), "target": .string(targetText(old)), "keyId": .string(jumpKeyOld),
                                          "publicKey": .string("public"), "phase": .string("revoked")])
            await h.network.setOffline(true)
            await h.preparer.setCdnOffline(true)
            let setup = await h.restarted()
            try await setup.revoke(old, password: "")
            let deleted = await h.scripted.deleted
            XCTAssertTrue(deleted.isEmpty, "jump=\(jump)")
            let commands = await h.hook.commands
            XCTAssertTrue(commands.isEmpty, "jump=\(jump)")
            let connects = await h.network.connects
            XCTAssertEqual(connects, 0, "jump=\(jump)")
            let metadata = await h.metadata.values.map(\.id)
            XCTAssertEqual(metadata, [jumpKeyOld], "jump=\(jump)")
            let retained = await record(h, "old")?["localKeyRetained"]
            XCTAssertEqual(retained, .bool(true), "jump=\(jump)")
            let pending = try await setup.hasPendingCleanup(old)
            XCTAssertFalse(pending, "jump=\(jump)")
        }
    }

    func testLegacyRevokedRecordWithoutOtherReferencesCompletesCleanupOffline() async throws {
        let old = ServerProfile(id: "old", name: "Old", host: "test.local", port: 22, username: "user")
        let h = await harness([old])
        _ = await h.scripted.create(keyID, biometry: true)
        await h.metadata.set([StoredSshKey(id: jumpKeyOld, name: "Device")])
        await h.migration.set("old", ["schema": .int(1), "target": .string(targetText(old)), "keyId": .string(jumpKeyOld),
                                      "publicKey": .string("public"), "phase": .string("revoked")])
        await h.network.setOffline(true)
        await h.preparer.setCdnOffline(true)
        let setup = await h.restarted()
        try await setup.revoke(old, password: "")
        let deleted = await h.scripted.deleted
        XCTAssertEqual(deleted, [keyID])
        let metadata = await h.metadata.values
        XCTAssertTrue(metadata.isEmpty)
        let connects = await h.network.connects
        XCTAssertEqual(connects, 0)
        let pending = try await setup.hasPendingCleanup(old)
        XCTAssertFalse(pending)
    }

    func testLegacyHelperHashOfflineTrustRequiresIndependentlyVerifiedEvidence() async throws {
        for trusted in [true, false] {
            var legacy = computer
            legacy.id = "legacy"
            legacy.authMethod = .sshKey
            legacy.identityKeyId = jumpKeyOld
            let h = await harness([legacy])
            if trusted { await h.preparer.trust(publishedHelperHash) }
            await h.metadata.set([StoredSshKey(id: jumpKeyOld, name: "Device")])
            await h.migration.set("legacy", ["schema": .int(1), "target": .string(targetText(legacy)),
                                             "keyId": .string(jumpKeyOld), "publicKey": .string("public"),
                                             "phase": .string("complete"), "helperHash": .string(publishedHelperHash)])
            await h.preparer.setCdnOffline(true)
            let setup = await h.restarted()
            if trusted {
                try await setup.revoke(legacy, password: "test password")
                let verified = await record(h, "legacy")?["verifiedHelperHash"]
                XCTAssertEqual(verified, .string(publishedHelperHash))
            } else {
                await XCTAssertThrowsAsync({ try await setup.revoke(legacy, password: "test password") }) {
                    XCTAssertEqual(($0 as? URLError)?.code, .notConnectedToInternet)
                }
                let revoked = await h.hook.revoked
                XCTAssertTrue(revoked.isEmpty)
                let deleted = await h.scripted.deleted
                XCTAssertTrue(deleted.isEmpty)
                let commands = await h.hook.commands
                XCTAssertTrue(commands.isEmpty)
            }
        }
    }

    func testQrHelperGetsAReusableReceiptOnlyAfterIndependentPublisherVerification() async throws {
        let h = await harness()
        let id = try await paired(h)
        await h.hook.setFailRevoke(true)
        await XCTAssertThrowsAsync({ try await h.setup.revoke(await h.server, password: "test password") })
        let downloads = await h.preparer.downloads
        XCTAssertEqual(downloads, 1)
        let receipt = await record(h)?["verifiedHelperHash"]
        XCTAssertEqual(receipt, .string(publishedHelperHash))
        await h.preparer.setCdnOffline(true)
        let resumed = await h.restarted()
        try await resumed.revoke(await resumed.servers[0], password: "test password")
        let downloadsAfter = await h.preparer.downloads
        XCTAssertEqual(downloadsAfter, 1)
        let revoked = await h.hook.revoked
        XCTAssertEqual(revoked, [id.rawValue])
    }

    func testLocalCleanupSurvivesFailureAndPageReEntryWithoutBiometrics() async throws {
        for legacy in [false, true] {
            let host = ServerProfile(id: "cleanup", name: "Computer", host: "test.local", port: 22, username: "user")
            let h = await harness([host])
            _ = await h.scripted.create(keyID, biometry: true)
            var saved: [String: JSONValue] = ["schema": .int(1), "target": .string(targetText(host)),
                                              "keyId": .string(jumpKeyOld), "publicKey": .string("public"),
                                              "phase": .string(legacy ? "revoked" : "revoking")]
            if !legacy { saved["revocationPhase"] = .string("remoteRevoked") }
            await h.migration.set("cleanup", saved)
            await h.scripted.setFailDelete(true)
            let first = await h.restarted()
            let status = DeviceKeyStatus(host, record: await record(h, "cleanup"), supported: true)
            XCTAssertEqual(status, .cleanupPending, "legacy=\(legacy)")
            await XCTAssertThrowsAsync({ try await first.revoke(host, password: "") }, "legacy=\(legacy)") {
                XCTAssertEqual($0 as? DeviceKeySetupError,
                               .deviceKey(stage: "delete", outcome: .failed, reason: "hardware_key_delete_failed"))
            }
            let again = await h.restarted()
            try await again.revoke(host, password: "")
            let created = await h.scripted.created.count
            XCTAssertEqual(created, 1, "no enrollment and no Face ID prompt: only the fixture's own create")
            let signs = await h.scripted.signs
            XCTAssertTrue(signs.isEmpty, "legacy=\(legacy)")
            let connects = await h.network.connects
            XCTAssertEqual(connects, 0, "legacy=\(legacy)")
            let after = DeviceKeyStatus(host, record: await record(h, "cleanup"), supported: true)
            XCTAssertEqual(after, .notSetUp, "legacy=\(legacy)")
            XCTAssertEqual(DeviceKeyStatus.loginDescription(host), "Password login")
        }
    }

    func testAnInstalledButUnverifiedPendingKeyCanBeRemovedBeforeProfileMigration() async throws {
        let host = ServerProfile(id: "pending", name: "Computer", host: "example.invalid", port: 22, username: "user")
        let h = await harness([host])
        _ = await h.scripted.create(keyID, biometry: true)
        await h.migration.set("pending", ["schema": .int(1), "target": .string(targetText(host)),
                                          "keyId": .string(jumpKeyOld),
                                          "publicKey": .string("ecdsa-sha2-nistp256 public-fixture"),
                                          "phase": .string("verifying")])
        let before = DeviceKeyStatus(host, record: await record(h, "pending"), supported: true)
        XCTAssertFalse(before.isReady)
        XCTAssertEqual(DeviceKeyStatus.loginDescription(host), "Password login")
        let setup = await h.restarted()
        try await setup.revoke(host, password: "typed password")
        let attempt = await h.network.attempts.last
        XCTAssertEqual(attempt?.profile.authMethod, .password)
        XCTAssertEqual(attempt?.secret, "typed password")
        let revoked = await h.hook.revoked
        XCTAssertEqual(revoked, [jumpKeyOld])
        let deleted = await h.scripted.deleted
        XCTAssertEqual(deleted, [keyID])
        let server = await setup.servers[0]
        XCTAssertEqual(server.authMethod, .password)
        let phase = await record(h, "pending")?["revocationPhase"]
        XCTAssertEqual(phase, .string("complete"))
    }

    func testRevocationFollowsTheChainPasswordRecoveryDoesNotAlterUpstreamHardwareKey() async throws {
        let h = await KeySetupHarness()
        try await h.enroll(jumpID: "one")
        try await h.enroll()
        let hopKey = await h.server.jumpChain.first?.identityKeyId
        try await h.setup.revoke(await h.server, password: "recovery-target", jumpSecrets: ["one": "recovery-jump"],
                                 passwordJumpIDs: ["one"])
        let lastAttempt = await h.network.attempts.last
        let revokedConnection = try XCTUnwrap(lastAttempt)
        XCTAssertEqual(revokedConnection.profile.authMethod, .password)
        XCTAssertEqual(revokedConnection.secret, "recovery-target")
        XCTAssertEqual(revokedConnection.jumps.first, "recovery-jump")
        let server = await h.server
        XCTAssertEqual(server.jumpChain.first?.identityKeyId, hopKey)
        XCTAssertEqual(server.jumpChain.first?.authMethod, .sshKey)
        XCTAssertEqual(server.authMethod, .password)
        let revoked = await h.hook.revoked
        XCTAssertEqual(revoked.count, 1)
    }

    func testR14OnlyTheStateMachineWritesTheFinalRevokedState() async throws {
        let h = await harness()
        try await paired(h)
        await h.network.set(upstreamOnly: true)
        await XCTAssertThrowsAsync({
            try await h.setup.setUp(await h.server, secret: "test password", biometry: true,
                                    consent: { _, _ in .install(.remove) })
        })
        await h.network.set(upstreamOnly: false)
        await h.hook.setFailRevoke(true)
        await XCTAssertThrowsAsync({ try await h.setup.revoke(await h.server, password: "test password") })
        await h.scripted.setFailDelete(true)
        await XCTAssertThrowsAsync({ try await h.setup.revoke(await h.server, password: "test password") })
        let restarted = await h.restarted()
        _ = try await restarted.resumePendingRevocations()
        let history = await h.migration.history
        let revokedWrites = history.enumerated().filter { $0.element.record["phase"] == .string("revoked") }
        XCTAssertEqual(revokedWrites.count, 1, "only the finished revocation writes revoked")
        let only = try XCTUnwrap(revokedWrites.first)
        XCTAssertEqual(only.offset, history.count - 1)
        XCTAssertEqual(only.element.record["revocationPhase"], .string("complete"))
        let beforeFinal = history[only.offset - 1].record["revocationPhase"]
        XCTAssertEqual(beforeFinal, .string("localKeyRemoved"))
        try await paired(h)
        let later = await h.migration.history.dropFirst(history.count)
        XCTAssertFalse(later.contains { $0.record["phase"] == .string("revoked") })
    }

    func testM23SetupAfterRevokeUsesANewKeyReference() async throws {
        let h = await harness()
        let old = try await paired(h)
        try await h.setup.revoke(await h.server, password: "test password")
        let gone = await h.scripted.exists(old)
        XCTAssertFalse(gone)
        let fresh = try await paired(h)
        XCTAssertNotEqual(fresh, old)
        let installed = await h.hook.installed
        XCTAssertEqual(installed, [old.rawValue, fresh.rawValue])
        let saved = await record(h)
        XCTAssertEqual(saved?["keyId"], .string(fresh.rawValue))
        XCTAssertEqual(saved?["phase"], .string("complete"))
    }

    func testU10AnUnfinishedRevocationResumesAtAppStart() async throws {
        let other = ServerProfile(id: "other", name: "Other", host: "other.local", port: 22, username: "user",
                                  authMethod: .sshKey, identityKeyId: "se-p256:aaaaaaaa-1234-1234-1234-123456789abc")
        let h = await harness([computer, other])
        let id = try await paired(h)
        await h.migration.set("other", ["schema": .int(1), "target": .string(targetText(other)),
                                        "keyId": .string(other.identityKeyId!), "publicKey": .string("public"),
                                        "phase": .string("revoking"), "revocationPhase": .string("remotePending")])
        await h.scripted.setFailDelete(true)
        await XCTAssertThrowsAsync({ try await h.setup.revoke(await h.server, password: "test password") })
        let connects = await h.network.connects
        await h.network.setOffline(true)
        let started = await h.restarted()
        let report = try await started.resumePendingRevocations()
        XCTAssertEqual(report, RevocationResumeReport(completed: ["host"], needsPassword: ["other"], failed: []))
        let connectsAfter = await h.network.connects
        XCTAssertEqual(connectsAfter, connects, "local cleanup needs no SSH")
        let exists = await h.scripted.exists(id)
        XCTAssertFalse(exists)
        let phase = await record(h)?["revocationPhase"]
        XCTAssertEqual(phase, .string("complete"))
        let otherPhase = await record(h, "other")?["revocationPhase"]
        XCTAssertEqual(otherPhase, .string("remotePending"))
    }

    func testRevokeWaitsForStartupRecoveryLikeSetup() async throws {
        let slots = MemorySlots()
        await slots.hold()
        let h = await KeySetupHarness(servers: [computer], slots: slots)
        let setup = h.setup
        let loading = Task { await setup.load() }
        while await slots.loads == 0 { await Task.yield() }
        await XCTAssertThrowsAsync({ try await setup.revoke(self.computer, password: "test password") }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .busy)
        }
        let connects = await h.network.connects
        XCTAssertEqual(connects, 0)
        await slots.release()
        await loading.value
    }
}
