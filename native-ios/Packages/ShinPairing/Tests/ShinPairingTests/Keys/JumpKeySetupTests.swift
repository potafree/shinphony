import Foundation
import ShinAuth
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

final class JumpKeySetupTests: XCTestCase {
    private func json(_ hop: SshJumpHost) throws -> SshJumpHost {
        try JSONDecoder().decode(SshJumpHost.self, from: JSONEncoder().encode(hop))
    }

    func testOldRecordsInheritAsBeforeExplicitEmptyIdentityStaysEmpty() throws {
        let old = try JSONDecoder().decode(SshJumpHost.self, from: Data(#"{"id":"old","host":"old.invalid"}"#.utf8))
        XCTAssertTrue(old.allowSecretFallback)
        XCTAssertTrue(old.inheritIdentity)
        var keyed = jumpParent
        keyed.authMethod = .sshKey
        keyed.identityKeyId = jumpKeyOld
        XCTAssertEqual(old.effectiveIdentityKeyId(destination: keyed), jumpKeyOld)
        let frozen = DeviceKeyRoute.explicitHop(old, parent: jumpParent)
            .copying(credentialSourceId: .some("owner"), allowSecretFallback: false)
        let roundTrip = try json(frozen)
        XCTAssertNil(roundTrip.effectiveIdentityKeyId(destination: keyed))
        XCTAssertEqual(roundTrip.credentialOwner, "owner")
        XCTAssertFalse(roundTrip.allowSecretFallback)
    }

    func testTargetFirstMigrationIsolatesInheritedTwoHopCredentialsAndPreservesOrder() async throws {
        let h = await KeySetupHarness()
        try await h.enroll()
        let updated = await h.server
        XCTAssertEqual(updated.authMethod, .sshKey)
        XCTAssertEqual(updated.jumpChain.map(\.id), ["one", "two"])
        for hop in updated.jumpChain {
            XCTAssertEqual(hop.authMethod, .password)
            XCTAssertEqual(hop.username, "target-user")
            XCTAssertNil(hop.effectiveIdentityKeyId(destination: updated))
            XCTAssertFalse(hop.allowSecretFallback)
            let value = await h.passwords.values[hop.credentialOwner]
            XCTAssertEqual(value, "target-secret")
        }
        let lastRead = await h.network.attempts.last
        let last = try XCTUnwrap(lastRead)
        XCTAssertEqual(last.jumps, ["target-secret", "target-secret"])
        XCTAssertNil(last.secret)
        let parentSecret = await h.passwords.values["parent"]
        XCTAssertNil(parentSecret)
        let journals = await h.migration.values
        XCTAssertFalse(PairJSON.encode(.object(journals.mapValues { .object($0) })).contains("target-secret"))
        let slotLists = await h.slots.values
        XCTAssertFalse(slotLists.values.joined().contains("target-secret"))
    }

    func testEachNodeRemainsIndependentlyUsableWhenFirstIsEnabledFirst() async throws {
        for first in ["one", "two", "target"] {
            let h = await KeySetupHarness()
            let order = [first] + ["one", "two", "target"].filter { $0 != first }
            for node in order {
                try await h.enroll(jumpID: node == "target" ? nil : node)
            }
            let server = await h.server
            XCTAssertTrue(server.jumpChain.allSatisfy { $0.authMethod == .sshKey }, first)
            XCTAssertEqual(server.authMethod, .sshKey, first)
            let installed = await h.hook.installed
            XCTAssertEqual(Set(installed).count, 3, first)
            let prefixes = await h.network.attempts.filter { $0.secret != nil }.map(\.profile.jumpChain.count)
            XCTAssertEqual(prefixes, order.map { $0 == "one" ? 0 : $0 == "two" ? 1 : 2 }, first)
        }
    }

    func testLinkedHopChangesOnlyThisConnectionAndKeepsSharedOwnerPassword() async throws {
        var linked = jumpParent
        linked.id = "saved-jump"
        linked.host = "one.invalid"
        linked.jumpChain = []
        var other = jumpParent
        other.id = "other"
        other.jumpChain = [SshJumpHost(id: "other-hop", host: "one.invalid", authMethod: .password,
                                       linkedServerId: "saved-jump")]
        var mine = jumpParent
        mine.jumpChain = [SshJumpHost(id: "one", host: "one.invalid", linkedServerId: "saved-jump")]
        let h = await KeySetupHarness(servers: [mine, linked, other])
        await h.passwords.set("saved-jump", "shared-secret")
        try await h.enroll(jumpID: "one")
        let rest = Array(await h.setup.servers.dropFirst())
        XCTAssertEqual(rest, [linked, other])
        let shared = await h.passwords.values["saved-jump"]
        XCTAssertEqual(shared, "shared-secret")
        let erased = await h.passwords.erased
        XCTAssertFalse(erased.contains("saved-jump"))
    }

    func testUpstreamSameKeySigningCannotSatisfyFinalTargetProof() async throws {
        var upstream = jumpParent
        upstream.jumpChain = [SshJumpHost(id: "one", host: "one.invalid", identityKeyId: jumpKeyOld, authMethod: .sshKey)]
        let h = await KeySetupHarness(servers: [upstream])
        let old = try XCTUnwrap(DeviceKeyID(jumpKeyOld))
        _ = await h.scripted.create(old, biometry: true)
        await h.migration.set("parent", [
            "schema": .int(1), "target": .string(#"["target.invalid",22,"target-user"]"#), "keyId": .string(jumpKeyOld),
            "phase": .string("verifying"), "publicKey": .string(ScriptedDeviceKeys.line(old)),
        ])
        await h.network.set(upstreamOnly: true)
        await XCTAssertThrowsAsync({ try await h.enroll() }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .targetNotProven)
        }
        let signs = await h.scripted.signs
        XCTAssertTrue(signs.contains(old))
        let method = await h.server.authMethod
        XCTAssertEqual(method, .password)
        let kept = await h.passwords.values["parent"]
        XCTAssertEqual(kept, "target-secret")
        let phase = await h.migration.read("parent")?["phase"]
        XCTAssertEqual(phase, .string("verifying"))
    }

    func testFailureFailureRetainsTargetPasswordAndCanRetrySafely() async throws {
        for failure in ["install", "host", "sign", "readback", "changed"] {
            let h = await KeySetupHarness()
            await h.hook.setFailInstall(failure == "install")
            await h.network.set(rejectVerification: failure == "host")
            await h.scripted.setFailSigning(failure == "sign")
            if failure == "readback" { await h.routes.failNextReadback() }
            if failure == "changed" {
                let setup = h.setup
                await h.network.setDuringVerify {
                    var moved = jumpParent
                    moved.host = "different.invalid"
                    await setup.replaceServers([moved])
                }
            }
            await XCTAssertThrowsAsync({ try await h.enroll() }, failure)
            let kept = await h.passwords.values["parent"]
            XCTAssertEqual(kept, "target-secret", failure)
            guard failure != "changed" else { continue }
            await h.hook.setFailInstall(false)
            await h.network.set(rejectVerification: false)
            await h.scripted.setFailSigning(false)
            await h.setup.replaceServers(try await h.routes.load())
            try await h.enroll()
            let method = await h.server.authMethod
            XCTAssertEqual(method, .sshKey, failure)
        }
    }

    func testFailedSecureSlotReadbackAndOrphanDeletionSurviveRestartRecovery() async throws {
        let h = await KeySetupHarness()
        await h.passwords.setFailures(read: true, delete: true)
        await XCTAssertThrowsAsync { try await h.enroll() }
        let orphaned = await h.passwords.values.keys.contains { $0.hasPrefix("ssh-device-route:") }
        XCTAssertTrue(orphaned)
        let kept = await h.passwords.values["parent"]
        XCTAssertEqual(kept, "target-secret")
        await h.passwords.setFailures(delete: false)
        try await RouteSecretVault.recover(passwords: h.passwords, profiles: try await h.routes.load(), store: h.slots)
        let left = await h.passwords.values.keys.contains { $0.hasPrefix("ssh-device-route:") }
        XCTAssertFalse(left)
        try await h.enroll()
    }

    func testDuplicateIDsAndRetargetedReorderedRecordsCannotAliasADifferentHost() async throws {
        let duplicate = { var p = jumpParent; p.jumpChain = [jumpParent.jumpChain[0], jumpParent.jumpChain[0]]; return p }()
        let h = await KeySetupHarness(servers: [duplicate])
        await XCTAssertThrowsAsync({ try await h.enroll(jumpID: "one") }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .duplicateHopIDs)
        }
        let none = await h.network.attempts
        XCTAssertTrue(none.isEmpty)
        await h.use([jumpParent])
        await h.hook.setFailInstall(true)
        await XCTAssertThrowsAsync { try await h.enroll(jumpID: "one") }
        await h.hook.setFailInstall(false)
        var altered = jumpParent
        altered.jumpChain[0].host = "changed.invalid"
        await h.use([altered])
        await XCTAssertThrowsAsync({ try await h.enroll(jumpID: "one") }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .serverChangedDuringSetup)
        }
        let installed = await h.hook.installed
        XCTAssertTrue(installed.isEmpty)
    }

    func testLegacyMissingHopIDsAreStableAndDuplicateLegacyHopsFailClosed() throws {
        let legacy = Data(#"{"host":"old.invalid","username":"legacy"}"#.utf8)
        let first = try JSONDecoder().decode(SshJumpHost.self, from: legacy)
        let again = try JSONDecoder().decode(SshJumpHost.self, from: legacy)
        XCTAssertEqual(first.id, again.id)
        XCTAssertEqual(try json(first).id, first.id)
        var both = jumpParent
        both.jumpChain = [first, again]
        XCTAssertThrowsError(try DeviceKeyRoute.target(both)) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .duplicateHopIDs)
        }
        var ab = jumpParent
        ab.id = "a:b"
        var a = jumpParent
        a.id = "a"
        XCTAssertNotEqual(DeviceKeyRoute.journalID(ab, jumpID: "c"), DeviceKeyRoute.journalID(a, jumpID: "b:c"))
    }

    func testInFlightReorderAbortsExplicitRetryStaysBoundToTheSelectedHop() async throws {
        let h = await KeySetupHarness()
        let original = try DeviceKeyRoute.target(jumpParent, jumpID: "two")
        let reordered = { var p = jumpParent; p.jumpChain.reverse(); return p }()
        let setup = h.setup
        let routes = h.routes
        await h.network.setDuringVerify {
            await routes.set([reordered])
            await setup.replaceServers([reordered])
        }
        await XCTAssertThrowsAsync({ try await h.enroll(jumpID: "two") }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .routeChanged)
        }
        let firstMethod = await h.server.jumpChain.first?.authMethod
        XCTAssertNil(firstMethod)
        let erased = await h.passwords.erased
        XCTAssertFalse(erased.contains("parent"))
        let pendingRead = await h.migration.read(original.id)
        let pending = try XCTUnwrap(pendingRead)
        XCTAssertEqual(pending["phase"], .string("verifying"))
        await h.network.setDuringVerify(nil)
        try await h.enroll(jumpID: "two")
        let lastRead = await h.network.attempts.last
        let last = try XCTUnwrap(lastRead)
        XCTAssertEqual(last.profile.host, "two.invalid")
        XCTAssertTrue(last.profile.jumpChain.isEmpty)
        let server = await h.server
        XCTAssertEqual(server.jumpChain.first?.identityKeyId.map(JSONValue.string), pending["keyId"])
        XCTAssertNil(server.jumpChain.last?.identityKeyId)
        let other = await h.migration.read(DeviceKeyRoute.journalID(jumpParent, jumpID: "one"))
        XCTAssertNil(other)
    }

    func testNewIsolatedSlotsNeverOverwriteSharedSlotsAndRecoveryHonorsAllReferences() async throws {
        let passwords = MemoryPasswords(["parent": "target-secret"])
        let slots = MemorySlots()
        let vault = RouteSecretVault(parentID: jumpParent.id, passwords: passwords, store: slots)
        let hop = DeviceKeyRoute.explicitHop(jumpParent.jumpChain[0], parent: jumpParent)
        let first = try await vault.copy(hop, "original-slot-password")
        let second = try await vault.copy(hop, "different-password")
        XCTAssertNotEqual(first, second)
        var nested = jumpParent
        nested.id = "other-parent"
        nested.jumpChain = [hop.copying(id: "other-hop", credentialSourceId: .some(first), allowSecretFallback: false)]
        var regular = jumpParent
        regular.id = first
        regular.jumpChain = []
        try await vault.cleanup([nested])
        let kept = await passwords.values[first]
        XCTAssertEqual(kept, "original-slot-password")
        let removed = await passwords.values[second]
        XCTAssertNil(removed)
        XCTAssertTrue(ServerProfile.needsOrdinaryCredential([regular], owner: first))
        XCTAssertTrue(ServerProfile.needsOrdinaryCredential([nested], owner: first))
        var stale = regular
        stale.identityKeyId = jumpKeyOld
        XCTAssertTrue(ServerProfile.needsOrdinaryCredential([stale], owner: first))
        try await vault.cleanup([regular])
        let still = await passwords.values[first]
        XCTAssertEqual(still, "original-slot-password")
        try await RouteSecretVault.recover(passwords: passwords, profiles: [], store: slots)
        let gone = await passwords.values[first]
        XCTAssertNil(gone)
    }

    func testOrdinaryPromptsResolveEveryIsolatedHopWithoutPersistingOrLeakingTargetSecrets() async throws {
        var frozen = jumpParent
        frozen.jumpChain = jumpParent.jumpChain.map {
            DeviceKeyRoute.explicitHop($0, parent: jumpParent).copying(allowSecretFallback: false)
        }
        let h = await KeySetupHarness(servers: [frozen])
        let needs = try await h.setup.needsSecret(frozen)
        XCTAssertTrue(needs)
        let firstRead = try await h.setup.secretPrompt(frozen)
        let first = try XCTUnwrap(firstRead)
        XCTAssertEqual(first.id, "one")
        await h.setup.prompted.remember(first, "temporary-first")
        let secondRead = try await h.setup.secretPrompt(frozen)
        let second = try XCTUnwrap(secondRead)
        XCTAssertEqual(second.id, "two")
        await h.setup.prompted.remember(second, "temporary-second")
        let done = try await h.setup.needsSecret(frozen)
        XCTAssertFalse(done)
        let targetSecret = try await h.setup.profileSecret(frozen)
        XCTAssertEqual(targetSecret, "target-secret")
        let typed = await h.setup.prompted.secret(for: first)
        XCTAssertEqual(typed, "temporary-first")
        var otherHost = first
        otherHost.host = "different.invalid"
        var otherUser = first
        otherUser.username = "different"
        var keyed = first
        keyed.authMethod = .sshKey
        keyed.identityKeyId = jumpKeyOld
        for variant in [otherHost, otherUser, keyed] {
            let leaked = await h.setup.prompted.secret(for: variant)
            XCTAssertNil(leaked)
        }
        let stored = await h.passwords.values.keys.sorted()
        XCTAssertEqual(stored, ["parent"])
        await h.setup.prompted.removeAll()
        let again = try await h.setup.needsSecret(frozen)
        XCTAssertTrue(again)
    }

    func testPasswordModeIgnoresAnUnusedOldHardwareIdentityWhenEnrolling() async throws {
        var stale = jumpParent
        stale.identityKeyId = jumpKeyOld
        let h = await KeySetupHarness(servers: [stale])
        try await h.enroll()
        let server = await h.server
        XCTAssertEqual(server.authMethod, .sshKey)
        XCTAssertNotEqual(server.identityKeyId, jumpKeyOld)
        let first = await h.network.attempts.first?.profile.authMethod
        XCTAssertEqual(first, .password)
    }

    func testStartupRecoveryFailureIsVisibleAndBlocksCredentialsUntilExplicitRecovery() async throws {
        let slots = MemorySlots()
        await slots.setFail(true)
        let h = await KeySetupHarness(slots: slots)
        await h.network.setGate(h.setup)
        await h.setup.load()
        let recovery = await h.setup.recovery
        XCTAssertEqual(recovery, .failed)
        let error = await h.setup.lastError
        XCTAssertTrue(error?.contains("recovery read failed") ?? false)
        let blocked: (any Error) -> Void = { XCTAssertEqual($0 as? DeviceKeySetupError, .recoveryPending) }
        await XCTAssertThrowsAsync({ _ = try await h.setup.savedPassword("parent") }, "", blocked)
        await XCTAssertThrowsAsync({ _ = try await h.setup.profileSecret(jumpParent) }, "", blocked)
        await XCTAssertThrowsAsync({ try await h.setup.saveProfileSecret("parent", "must-not-write") }, "", blocked)
        await XCTAssertThrowsAsync({ _ = try await h.network.connect(jumpParent, secret: nil, oneTimeJumpPasswords: [:]) },
                                   "", blocked)
        let kept = await h.passwords.values["parent"]
        XCTAssertEqual(kept, "target-secret")
        await slots.setFail(false)
        try await h.setup.recoverRouteCredentials()
        let saved = try await h.setup.savedPassword("parent")
        XCTAssertEqual(saved, "target-secret")
    }

    func testPendingStartupRecoveryExcludesEnrollmentRevocationWritesAndAuthentication() async throws {
        let slots = MemorySlots()
        await slots.hold()
        let h = await KeySetupHarness(slots: slots)
        await h.network.setGate(h.setup)
        let setup = h.setup
        let loading = Task { await setup.load() }
        while await slots.loads == 0 { await Task.yield() }
        let recovery = await h.setup.recovery
        XCTAssertEqual(recovery, .running)
        await XCTAssertThrowsAsync({ try await h.enroll() }) { XCTAssertEqual($0 as? DeviceKeySetupError, .busy) }
        await XCTAssertThrowsAsync({ try await h.setup.saveProfileSecret("parent", "must-not-write") }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .recoveryPending)
        }
        await XCTAssertThrowsAsync({ _ = try await h.network.connect(jumpParent, secret: nil, oneTimeJumpPasswords: [:]) }) {
            XCTAssertEqual($0 as? DeviceKeySetupError, .recoveryPending)
        }
        let erased = await h.passwords.erased
        XCTAssertTrue(erased.isEmpty)
        await slots.release()
        await loading.value
        let error = await h.setup.lastError
        XCTAssertNil(error)
        let saved = try await h.setup.savedPassword("parent")
        XCTAssertEqual(saved, "target-secret")
    }

    func testDefaultProfileStorePersistsRecoveryIntentAcrossStoreReconstruction() async throws {
        let backend = InMemoryDefaultsBackend()
        let firstDefaults = DefaultsStore(backend: backend)
        let firstStore = DefaultsRouteSlotStore(store: firstDefaults, receipt: await firstDefaults.migrationRead().receipt)
        let passwords = MemoryPasswords(["parent": "target-secret"])
        let slot = try await RouteSecretVault(parentID: jumpParent.id, passwords: passwords, store: firstStore)
            .copy(DeviceKeyRoute.explicitHop(jumpParent.jumpChain[0], parent: jumpParent), "orphan")
        let nextDefaults = DefaultsStore(backend: backend)
        let nextStore = DefaultsRouteSlotStore(store: nextDefaults, receipt: await nextDefaults.migrationRead().receipt)
        let listed = try await nextStore.load()[jumpParent.id]
        XCTAssertEqual(listed, [slot])
        try await RouteSecretVault.recover(passwords: passwords, profiles: [], store: nextStore)
        let gone = await passwords.values[slot]
        XCTAssertNil(gone)
        let empty = try await nextStore.load()[jumpParent.id]
        XCTAssertEqual(empty, [])
    }

    func testCodeBeforePublicKeyConsentNeverInstallsOrDeletesCredentials() async throws {
        let outcomes: [AuthOutcome<String>] = [
            .cancelled(reason: "biometry_cancelled"),
            .interrupted(reason: "biometry_interrupted"),
            .failed(AuthFailure(.unavailable, reason: "biometry_locked_out")),
            .interrupted(reason: "foreground_required"),
        ]
        for outcome in outcomes {
            let h = await KeySetupHarness()
            await h.scripted.setCreateOutcome(outcome)
            let consents = Counter()
            await XCTAssertThrowsAsync({
                try await h.setup.setUp(jumpParent, secret: "target-secret", biometry: true,
                                        consent: { _, _ in await consents.add(); return .install(.remove) })
            }) {
                guard case .deviceKey(stage: "create", _, _)? = $0 as? DeviceKeySetupError else {
                    return XCTFail("unexpected \($0)")
                }
            }
            let count = await consents.value
            XCTAssertEqual(count, 0)
            let installed = await h.hook.installed
            XCTAssertTrue(installed.isEmpty)
            let kept = await h.passwords.values["parent"]
            XCTAssertEqual(kept, "target-secret")
            let method = await h.server.authMethod
            XCTAssertEqual(method, .password)
            let recordRead = await h.migration.read(jumpParent.id)
            let record = try XCTUnwrap(recordRead)
            XCTAssertEqual(record["phase"], .string("authorizing"))
            XCTAssertNil(record["publicKey"])
        }
    }

    func testCancellingActualPublicKeyConsentKeepsRemoteKeyAndPasswordUnchanged() async throws {
        let h = await KeySetupHarness()
        await XCTAssertThrowsAsync({
            try await h.setup.setUp(jumpParent, secret: "target-secret", biometry: true, consent: { _, _ in .cancel })
        }) { XCTAssertEqual($0 as? DeviceKeySetupError, .consentCancelled) }
        let installed = await h.hook.installed
        XCTAssertTrue(installed.isEmpty)
        let kept = await h.passwords.values["parent"]
        XCTAssertEqual(kept, "target-secret")
        let method = await h.server.authMethod
        XCTAssertEqual(method, .password)
        let metadata = await h.metadata.values
        XCTAssertTrue(metadata.isEmpty)
    }
}

actor Counter {
    private(set) var value = 0
    func add() { value += 1 }
}
