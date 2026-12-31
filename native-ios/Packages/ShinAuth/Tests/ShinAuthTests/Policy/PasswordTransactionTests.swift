import Foundation
import ShinAuth
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

private func thrown(_ body: () async throws -> Void) async -> (any Error)? {
    do {
        try await body()
        return nil
    } catch {
        return error
    }
}

final class ProtectedPasswordTransactionTests: XCTestCase {
    func testNoDefaultRetentionChoiceAndCancellationNeverChangeCredentials() async throws {
        let rig = try await PasswordRig().start()
        let error = await thrown { try await rig.enroll(nil) }
        XCTAssertEqual(error as? PasswordTransactionError, .choiceRequired)
        let installed = await rig.login.installed
        XCTAssertTrue(installed.isEmpty)
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertEqual(ordinary, "correct-password")
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        let method = await rig.route()?.authMethod
        XCTAssertEqual(method, .password)
    }

    func testKeepUsesIndependentProtectedSlotBeforeKeyCommitAndRemovesOnlyOldOwner() async throws {
        let rig = try await PasswordRig().start()
        try await rig.enroll(.keepProtected)
        let saved = try await rig.requireRoute()
        XCTAssertEqual(saved.authMethod, .sshKey)
        let slot = try XCTUnwrap(saved.protectedPassword)
        XCTAssertTrue(slot.id.hasPrefix("pw-bio:"))
        let stored = await rig.protected.values[slot.id]
        XCTAssertEqual(stored, "correct-password")
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertNil(ordinary)
        let journalEmpty = await rig.journal.isEmpty
        XCTAssertTrue(journalEmpty)
        let complete = await rig.login.isComplete(PasswordRig.keyID, routeID: "target")
        XCTAssertTrue(complete)
        let persisted = String(decoding: try JSONEncoder().encode(await rig.routes.values), as: UTF8.self)
        let journal = await rig.journal.encoded
        XCTAssertFalse(persisted.contains("correct-password"))
        XCTAssertFalse(journal.contains("correct-password"))
        let secret = try await rig.coordinator.profileSecret(saved, prompted: nil)
        XCTAssertEqual(secret, "")
        let reads = await rig.protected.reads
        XCTAssertEqual(reads, 0)
    }

    func testSharedOrdinaryOwnerAndCachedPromptCannotSupplyThisProtectedConnection() async throws {
        let rig = try await PasswordRig().start()
        try await rig.enroll(.keepProtected)
        var protected = try await rig.requireRoute()
        protected.authMethod = .password
        await rig.coordinator.replaceCurrent([protected])
        await rig.routes.put([protected])
        await rig.ordinary.put("target", "ordinary-shadow")
        let saved = try await rig.coordinator.savedPassword("target")
        XCTAssertEqual(saved, "")
        let secret = try await rig.coordinator.profileSecret(protected, prompted: "cached-shadow")
        XCTAssertEqual(secret, "")
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertEqual(ordinary, "ordinary-shadow")
        let error = await thrown { try await rig.coordinator.saveOrdinaryPassword("target", "unguarded") }
        XCTAssertEqual(error as? PasswordTransactionError, .protectedOnlyThroughLogin)
        let after = await rig.ordinary.values["target"]
        XCTAssertEqual(after, "ordinary-shadow")
    }

    func testRemoveDetachesThisConnectionButPreservesSharedAndNestedOrdinaryOwners() async throws {
        let linked = ServerProfile(
            id: "other", name: "Other", host: "other.invalid", port: 22, username: "other",
            jumpChain: [SshJumpHost(id: "outer", host: "outer.invalid"),
                        SshJumpHost(id: "linked", host: "target.invalid", username: "user", linkedServerId: "target")])
        let rig = try await PasswordRig().start([linked])
        try await rig.enroll(.remove)
        let route = try await rig.requireRoute()
        XCTAssertTrue(route.passwordRemoved)
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertEqual(ordinary, "correct-password")
        let has = try await rig.coordinator.hasSavedLoginPassword("target")
        XCTAssertFalse(has)
        let secret = try await rig.coordinator.profileSecret(route, prompted: nil)
        XCTAssertEqual(secret, "")
        let current = await rig.coordinator.current
        XCTAssertTrue(ServerProfile.needsOrdinaryCredential(current, owner: "target"))
    }

    func testProtectionFailureDoesNotInstallKeyOrLoseOldCredentialAndOrphanGetsCleaned() async throws {
        let rig = try await PasswordRig().start()
        await rig.protected.setSaveAnswer(.failed(AuthFailure(.unavailable, reason: "password_unavailable")))
        let error = await thrown { try await rig.enroll(.keepProtected) }
        XCTAssertEqual(error as? PasswordTransactionError, .protection(.unlockUnavailable))
        let installed = await rig.login.installed
        XCTAssertTrue(installed.isEmpty)
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertEqual(ordinary, "correct-password")
        let ref = await rig.route()?.protectedPassword
        XCTAssertNil(ref)
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        let journalEmpty = await rig.journal.isEmpty
        XCTAssertTrue(journalEmpty)
    }

    func testCancelledProtectionWhoseNativeWriteStillLandsIsCleanedAndReportedAsCancelled() async throws {
        let rig = try await PasswordRig().start()
        await rig.protected.setSaveAnswer(.cancelled(reason: "caller_cancelled"))
        let error = await thrown { try await rig.enroll(.keepProtected) }
        XCTAssertEqual(error as? PasswordTransactionError, .protection(.faceIDCancelled))
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        let journalEmpty = await rig.journal.isEmpty
        XCTAssertTrue(journalEmpty)
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertEqual(ordinary, "correct-password")
    }

    func testTargetProofFailureKeepsOldLoginAndCleansUnreferencedProtectedSlot() async throws {
        let rig = try await PasswordRig().start()
        await rig.login.setUpstreamOnly(true)
        let error = await thrown { try await rig.enroll(.keepProtected) }
        XCTAssertNotNil(error)
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertEqual(ordinary, "correct-password")
        let method = await rig.route()?.authMethod
        XCTAssertEqual(method, .password)
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        let complete = await rig.login.isComplete(PasswordRig.keyID, routeID: "target")
        XCTAssertFalse(complete)
    }

    func testJournalIntentFailurePreventsProtectedWritesAndRemoteInstallation() async throws {
        let rig = try await PasswordRig().start()
        await rig.journal.failOnWrite(1)
        let error = await thrown { try await rig.enroll(.keepProtected) }
        XCTAssertTrue(error is InjectedFailure)
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        let installed = await rig.login.installed
        XCTAssertTrue(installed.isEmpty)
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertEqual(ordinary, "correct-password")
    }

    func testPersistedProfileWithFailedAcknowledgementRetainsProtectedCredentialForRestart() async throws {
        let rig = try await PasswordRig().start()
        await rig.routes.failNextReadback()
        let error = await thrown { try await rig.enroll(.keepProtected) }
        XCTAssertNotNil(error)
        let durable = try await rig.durableTarget()
        let slot = try XCTUnwrap(durable.protectedPassword)
        var stored = await rig.protected.values[slot.id]
        XCTAssertEqual(stored, "correct-password")
        let complete = await rig.login.isComplete(PasswordRig.keyID, routeID: "target")
        XCTAssertFalse(complete)
        var journalEmpty = await rig.journal.isEmpty
        XCTAssertFalse(journalEmpty)
        await rig.reloadFromDurable()
        try await rig.coordinator.recover()
        journalEmpty = await rig.journal.isEmpty
        XCTAssertTrue(journalEmpty)
        stored = await rig.protected.values[slot.id]
        XCTAssertEqual(stored, "correct-password")
    }

    func testRemoveReadbackFailureRetainsCleanupJournalUntilSavedStateIsReloaded() async throws {
        let rig = try await PasswordRig().start()
        try await rig.enroll(.keepProtected)
        let route = try await rig.requireRoute()
        let oldSlot = try XCTUnwrap(route.protectedPassword)
        await rig.routes.failNextReadback()
        let error = await thrown { try await rig.coordinator.changeLogin("target", removeSaved: true) }
        XCTAssertNotNil(error)
        var journalEmpty = await rig.journal.isEmpty
        XCTAssertFalse(journalEmpty)
        let stored = await rig.protected.values[oldSlot.id]
        XCTAssertEqual(stored, "correct-password")
        await rig.reloadFromDurable()
        try await rig.coordinator.recover()
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        journalEmpty = await rig.journal.isEmpty
        XCTAssertTrue(journalEmpty)
    }

    func testJournalStageFailureNeverLosesTheLastSavedCredentialOrClaimsComplete() async throws {
        for failedPhase in [2, 3] {
            let rig = try await PasswordRig().start()
            await rig.journal.failOnWrite(failedPhase)
            let error = await thrown { try await rig.enroll(.keepProtected) }
            XCTAssertNotNil(error, "stage \(failedPhase)")
            let durable = try await rig.durableTarget()
            let slot = try XCTUnwrap(durable.protectedPassword, "stage \(failedPhase)")
            let stored = await rig.protected.values[slot.id]
            XCTAssertEqual(stored, "correct-password", "stage \(failedPhase)")
            let complete = await rig.login.isComplete(PasswordRig.keyID, routeID: "target")
            XCTAssertFalse(complete, "stage \(failedPhase)")
            let revoked = await rig.login.revoked
            XCTAssertEqual(revoked, 0)
        }
    }

    func testProfileEditsCannotReplaceProtectedPasswordThroughOrdinaryStorage() async throws {
        let rig = try await PasswordRig().start()
        try await rig.enroll(.keepProtected)
        let keyed = try await rig.requireRoute()
        let slot = try XCTUnwrap(keyed.protectedPassword)
        let error = await thrown { try await rig.coordinator.saveRoute(keyed, password: "unprotected-replacement") }
        XCTAssertEqual(error as? PasswordTransactionError, .protectedOnlyThroughLogin)
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertNil(ordinary)
        var stored = await rig.protected.values[slot.id]
        XCTAssertEqual(stored, "correct-password")
        var renamed = keyed
        renamed.name = "Renamed"
        try await rig.coordinator.saveRoute(renamed)
        let ref = await rig.route()?.protectedPassword
        XCTAssertEqual(ref, slot)
        stored = await rig.protected.values[slot.id]
        XCTAssertEqual(stored, "correct-password")
    }

    func testChangingAProtectedTargetClearsItsReferenceOnlyAfterDurableSave() async throws {
        let rig = try await PasswordRig().start()
        try await rig.enroll(.keepProtected)
        var moved = try await rig.requireRoute()
        moved.host = "changed.invalid"
        try await rig.coordinator.saveRoute(moved)
        let route = try await rig.requireRoute()
        XCTAssertNil(route.protectedPassword)
        XCTAssertTrue(route.passwordRemoved)
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        let secret = try await rig.coordinator.profileSecret(route, prompted: nil)
        XCTAssertEqual(secret, "")
    }

    func testCleanupFailureRemainsJournaledAndBlocksOperationsUntilRecoverySucceeds() async throws {
        let rig = try await PasswordRig().start()
        await rig.protected.setSaveAnswer(.failed(AuthFailure(.unavailable, reason: "password_unavailable")))
        await rig.protected.setFailDelete(true)
        let error = await thrown { try await rig.enroll(.keepProtected) }
        XCTAssertNotNil(error)
        var journalEmpty = await rig.journal.isEmpty
        XCTAssertFalse(journalEmpty)
        let blocked = await thrown { _ = try await rig.coordinator.savedPassword("target") }
        XCTAssertEqual(blocked as? PasswordTransactionError, .recoveryPending)
        await rig.protected.setFailDelete(false)
        try await rig.coordinator.recover()
        journalEmpty = await rig.journal.isEmpty
        XCTAssertTrue(journalEmpty)
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertEqual(ordinary, "correct-password")
    }

    func testWrongPasswordKeepsDeviceMethodAndGrantAndOneTimeSwitchDoesNotSaveIt() async throws {
        let rig = try await PasswordRig().start()
        try await rig.enroll(.remove)
        let keyed = try await rig.requireRoute()
        let wrong = await thrown {
            try await rig.coordinator.changeLogin("target", method: .password, password: "wrong")
        }
        XCTAssertNotNil(wrong)
        var route = try await rig.requireRoute()
        XCTAssertEqual(route.authMethod, .sshKey)
        try await rig.coordinator.changeLogin("target", method: .password, password: "correct-password")
        route = try await rig.requireRoute()
        XCTAssertEqual(route.authMethod, .password)
        XCTAssertEqual(route.identityKeyId, keyed.identityKeyId)
        let revoked = await rig.login.revoked
        XCTAssertEqual(revoked, 0)
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        let ordinary = await rig.ordinary.values["target"]
        XCTAssertNil(ordinary)
        try await rig.coordinator.changeLogin("target", method: .sshKey, keyID: keyed.identityKeyId,
                                              login: rig.login)
        route = try await rig.requireRoute()
        XCTAssertEqual(route.authMethod, .sshKey)
        let installed = await rig.login.installed
        XCTAssertEqual(installed.count, 1)
    }

    func testProtectingPasswordWhileOnDeviceKeyVerifiesPasswordAndKeepsMethod() async throws {
        let rig = try await PasswordRig().start()
        try await rig.enroll(.remove)
        let keyed = try await rig.requireRoute()
        try await rig.coordinator.changeLogin("target", password: "correct-password", saveProtected: true)
        let route = try await rig.requireRoute()
        XCTAssertEqual(route.authMethod, .sshKey)
        XCTAssertEqual(route.identityKeyId, keyed.identityKeyId)
        let protected = await rig.protected.values
        XCTAssertEqual(protected.count, 1)
        let verifications = await rig.proof.verifications
        XCTAssertEqual(verifications, 1)
    }

    func testRemovingSavedPasswordNeverRevokesDeviceKeyAndRespectsSharedProtectedReferences() async throws {
        let rig = try await PasswordRig().start()
        try await rig.enroll(.keepProtected)
        let keyed = try await rig.requireRoute()
        let slot = try XCTUnwrap(keyed.protectedPassword)
        var copy = keyed
        copy.id = "copy"
        let current = await rig.coordinator.current
        await rig.coordinator.replaceCurrent(current + [copy])
        await rig.routes.put(current + [copy])
        try await rig.coordinator.changeLogin("target", removeSaved: true)
        let route = try await rig.requireRoute()
        XCTAssertNil(route.protectedPassword)
        XCTAssertTrue(route.passwordRemoved)
        let stored = await rig.protected.values[slot.id]
        XCTAssertEqual(stored, "correct-password")
        let revoked = await rig.login.revoked
        XCTAssertEqual(revoked, 0)
        try await rig.coordinator.changeLogin("copy", removeSaved: true)
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
    }

    func testLegacyRecordsRemainOrdinaryUntilExplicitProtection() throws {
        let old = try JSONDecoder().decode(
            ServerProfile.self, from: Data(#"{"id":"old","name":"Old","host":"old.invalid","username":"old"}"#.utf8))
        XCTAssertNil(old.protectedPassword)
        XCTAssertFalse(old.passwordRemoved)
        let hop = try JSONDecoder().decode(SshJumpHost.self,
                                           from: Data(#"{"id":"legacy-hop","host":"hop.invalid"}"#.utf8))
        XCTAssertNil(hop.protectedPassword)
        XCTAssertFalse(hop.passwordRemoved)
    }

    func testStoredProfileKeysCarryTheSlotAndAnInvalidRefStillCountsAsProtected() throws {
        let slot = try XCTUnwrap(ProtectedPasswordKey(id: "pw-bio:00000000-0000-0000-0000-000000000002",
                                                     binding: String(repeating: "b", count: 64)))
        var profile = PasswordRig.server
        profile.protectedPassword = slot
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any]
        XCTAssertEqual(json?["protectedPasswordRef"] as? String, slot.id)
        XCTAssertEqual(json?["protectedPasswordBinding"] as? String, slot.binding)
        let decoded = try JSONDecoder().decode(ServerProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(decoded.protectedSlots, [slot])
        profile.protectedPasswordBinding = "not-a-binding"
        XCTAssertNil(profile.protectedPassword)
        XCTAssertTrue(profile.hasProtectedPassword)
        XCTAssertFalse(ServerProfile.needsOrdinaryCredential([profile], owner: "target"))
    }

    func testProtectedServerPasswordCleanupKeepsImportedKeyPassphraseOwners() throws {
        let slot = try XCTUnwrap(ProtectedPasswordKey(id: "pw-bio:00000000-0000-0000-0000-000000000001",
                                                     binding: String(repeating: "a", count: 64)))
        var imported = PasswordRig.server
        imported.authMethod = .sshKey
        imported.identityKeyId = "imported-key"
        imported.protectedPassword = slot
        XCTAssertTrue(ServerProfile.needsOrdinaryCredential([imported], owner: "target"))
        var viaHop = PasswordRig.server
        viaHop.id = "nested-parent"
        viaHop.jumpChain = [SshJumpHost(id: "imported-hop", host: "hop.invalid", identityKeyId: "imported-key",
                                        protectedPasswordRef: slot.id, protectedPasswordBinding: slot.binding,
                                        authMethod: .sshKey, linkedServerId: "target")]
        XCTAssertTrue(ServerProfile.needsOrdinaryCredential([viaHop], owner: "target"))
    }

    func testBindingChangesWithHostPortUsernameOwnerOrTrustedHostKey() throws {
        let server = PasswordRig.server
        let base = try ProtectedPasswordBinding.make(server, owner: "owner", pins: ["a"])
        var host = server
        host.host = "new"
        var port = server
        port.port = 23
        var user = server
        user.username = "new"
        for target in [host, port, user] {
            XCTAssertNotEqual(try ProtectedPasswordBinding.make(target, owner: "owner", pins: ["a"]), base)
        }
        XCTAssertNotEqual(try ProtectedPasswordBinding.make(server, owner: "another-owner", pins: ["a"]), base)
        XCTAssertNotEqual(try ProtectedPasswordBinding.make(server, owner: "owner", pins: ["b"]), base)
        XCTAssertEqual(base, "c66eaeffd497c6fc846d0c94b3f30f70b4c1d0187f3a1e13b8fc9483760cbc63")
        XCTAssertThrowsError(try ProtectedPasswordBinding.make(server, owner: "owner", pins: []))
    }

    func testRecoveryNeverReadsProtectedPasswordsAndRemovesUncommittedOrphanOnRestart() async throws {
        let rig = PasswordRig()
        let slot = try XCTUnwrap(ProtectedPasswordKey(id: "pw-bio:00000000-0000-0000-0000-000000000002",
                                                     binding: String(repeating: "a", count: 64)))
        let transactions = ProtectedPasswordTransactions(journal: rig.journal, passwords: rig.protected)
        _ = try await transactions.begin(added: slot, legacyOwner: "target", route: "target")
        await rig.protected.put(slot.id, "uncommitted")
        await rig.protected.setFailRead(true)
        let cleaned = CleanupLog()
        try await transactions.recover([PasswordRig.server]) { owner in await cleaned.add(owner) }
        let protected = await rig.protected.values
        XCTAssertTrue(protected.isEmpty)
        let owners = await cleaned.owners
        XCTAssertTrue(owners.isEmpty)
        let journalEmpty = await rig.journal.isEmpty
        XCTAssertTrue(journalEmpty)
        let reads = await rig.protected.reads
        XCTAssertEqual(reads, 0)
    }

    func testForegroundOperationRejectsBackgroundOrChangedTargetBeforeCredentialCallback() async {
        let current = Flag(true)
        let lifecycle = ManualLifecyclePhaseSource(.active)
        let changed = await thrown {
            let operation = PasswordOperation(lifecycle: lifecycle) { current.value }
            try await operation.run {
                current.value = false
                try await operation.check(usingCredential: true)
            }
        }
        XCTAssertEqual(changed as? PasswordTransactionError, .operationEnded)
        current.value = true
        let inactive = await thrown {
            let operation = PasswordOperation(lifecycle: lifecycle) { current.value }
            try await operation.run {
                lifecycle.set(.inactive)
                try await operation.check(usingCredential: true)
            }
        }
        XCTAssertEqual(inactive as? PasswordTransactionError, .operationEnded)
        lifecycle.set(.active)
        let background = await thrown {
            let operation = PasswordOperation(lifecycle: lifecycle) { current.value }
            try await operation.run {
                lifecycle.set(.background)
                try await operation.check()
            }
        }
        XCTAssertEqual(background as? PasswordTransactionError, .operationEnded)
    }
}

actor CleanupLog {
    private(set) var owners: [String] = []
    func add(_ owner: String) { owners.append(owner) }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool

    init(_ value: Bool) {
        stored = value
    }

    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
