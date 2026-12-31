import AppWiring
import Foundation
import ShinAuth
import ShinAuthTesting
import ShinModels
import ShinPairing
import ShinStore
import XCTest

/// MO-1: a removal interrupted by a reboot leaves a journal record; the launch resumes local cleanup once (U10).
@MainActor
final class LaunchRecoveryTests: XCTestCase {
    func testResumeRunsOncePerProcess() async {
        let launch = LaunchRecovery()
        let calls = Counter()
        let first = await launch.resumePendingRevocations { await calls.add() }
        let second = await launch.resumePendingRevocations { await calls.add() }
        XCTAssertTrue(first)
        XCTAssertFalse(second)
        let count = await calls.value
        XCTAssertEqual(count, 1)
    }

    func testAPendingRevocationIsResumedOnceAtLaunch() async throws {
        let keyID = DeviceKeyID.generate()
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let stores = DeviceKeyStores(
            defaults: defaults, keychain: KeychainStore(backend: InMemoryKeychainBackend()), receipt: receipt,
            protected: FakeProtectedPasswordStore())
        let server = ServerProfile(
            id: "host", name: "Computer", host: "computer.local", port: 22, username: "user",
            authMethod: .sshKey, identityKeyId: keyID.rawValue)
        try await stores.routes.save([server])
        let keys = FakeDeviceKeyStore()
        _ = await keys.create(keyID, biometry: false)
        try await stores.metadata.save([StoredSshKey(id: keyID.rawValue, name: "Computer · This device")])
        let hook = KeysHook()
        let network = OneShellNetwork()
        let setup = DeviceKeySetup(
            routes: stores.routes, ordinary: stores.ordinary, protected: stores.protected,
            passwordJournal: stores.passwordJournal, migrationJournal: stores.migrationJournal, slots: stores.slots,
            deviceKeys: ObservedDeviceKeyStore(keys), network: network, metadata: stores.metadata,
            supported: { true }, hooks: FixedPreparer(runner: hook))
        try await stores.migrationJournal.write("host", [
            "schema": .int(1), "target": .string(DeviceKeyRoute.targetText(server)),
            "keyId": .string(keyID.rawValue), "publicKey": .string("public"),
            "phase": .string("revoking"), "revocationPhase": .string("remoteRevoked"),
        ])
        await setup.load()
        let pending = try await stores.migrationJournal.read("host")
        XCTAssertTrue(DeviceKeyRevocation.needsLocalCleanup(pending), "the journal says only local cleanup is left")

        let launch = LaunchRecovery()
        let first = await launch.resumePendingRevocations {
            _ = try? await setup.resumePendingRevocations()
        }
        let second = await launch.resumePendingRevocations {
            _ = try? await setup.resumePendingRevocations()
        }

        XCTAssertTrue(first)
        XCTAssertFalse(second, "a second launch in the same process does not resume again")
        let revoked = await hook.revoked
        XCTAssertTrue(revoked.isEmpty, "local cleanup needs no Hook command")
        let connects = await network.secrets
        XCTAssertTrue(connects.isEmpty, "local cleanup needs no SSH")
        let left = await keys.publicKey(keyID)
        XCTAssertNil(left.value, "the pending removal finished on the phone")
        let metadata = try await stores.metadata.load()
        XCTAssertTrue(metadata.isEmpty)
        let routes = try await stores.routes.load()
        XCTAssertEqual(routes.first?.authMethod, .password)
        XCTAssertNil(routes.first?.identityKeyId)
        let finished = try await stores.migrationJournal.read("host")
        XCTAssertEqual(finished?["revocationPhase"], .string("complete"))
    }
}
