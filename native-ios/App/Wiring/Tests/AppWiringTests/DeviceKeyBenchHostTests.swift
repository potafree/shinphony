import AppWiring
import Foundation
import ShinAuth
import ShinAuthTesting
import ShinConnect
import ShinConnectSSH
import ShinKit
import ShinKitTesting
import ShinModels
import ShinPairing
import ShinStore
import XCTest

/// NR-99b criterion 3 (Astra runs it): `DeviceKeyRouteNetwork` over real SSH installs a device key on the bench host
/// through the verified Hook, proves the target signed with it, then revokes it with the password, and reads
/// `authorized_keys` after each step. Skipped (XCTSkip, reported as skipped) unless `SHIN_B_HOST`, `SHIN_B_USER` and
/// `SHIN_B_PASSWORD` are set; `SHIN_B_PORT` defaults to 22. The bench host needs to reach the Hook release server.
/// The device key is a software P-256 key (`FakeDeviceKeyStore`): the Secure Enclave and Face ID are device-checked (D).
final class DeviceKeyBenchHostTests: XCTestCase {
    struct Bench {
        let host: String
        let port: Int
        let user: String
        let password: String
    }

    private func bench() throws -> Bench {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["SHIN_B_HOST"], !host.isEmpty, let user = env["SHIN_B_USER"], !user.isEmpty,
              let password = env["SHIN_B_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("bench host: set SHIN_B_HOST, SHIN_B_USER and SHIN_B_PASSWORD (Astra only)")
        }
        return Bench(host: host, port: Int(env["SHIN_B_PORT"] ?? "") ?? 22, user: user, password: password)
    }

    func testDeviceKeyRouteInstallAndRevokeOnTheBenchHost() async throws {
        let bench = try bench()
        let backend = InMemoryDefaultsBackend()
        let defaults = DefaultsStore(backend: backend)
        let receipt = await defaults.migrationRead().receipt
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let stores = DeviceKeyStores(defaults: defaults, keychain: keychain, receipt: receipt,
                                     protected: FakeProtectedPasswordStore())
        let observed = ObservedDeviceKeyStore(FakeDeviceKeyStore())
        let distribution = HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt))
        let preparer = HookKeyHelperPreparer(distribution: distribution)
        let network = SSHDeviceKeyRouteNetwork(
            connector: ChainRunner(dialer: TargetMarkingDialer(SSHHopDialer(signer: DeviceKeySigners.signer(observed))),
                                   clock: SystemAppClock()),
            hostKeys: { TrustOnFirstUse.shared }, knownHosts: TrustOnFirstUse.shared, ordinary: stores.ordinary,
            keychain: keychain, preparer: preparer)
        let server = ServerProfile(id: "bench-" + UUID().uuidString.lowercased(), name: "Bench", host: bench.host,
                                   port: bench.port, username: bench.user, authMethod: .password)
        try await stores.routes.save([server])
        try await stores.ordinary.save(bench.password, owner: server.id)
        let setup = DeviceKeySetup(
            routes: stores.routes, ordinary: stores.ordinary, protected: stores.protected,
            passwordJournal: stores.passwordJournal, migrationJournal: stores.migrationJournal, slots: stores.slots,
            deviceKeys: observed, network: network, metadata: stores.metadata, supported: { true }, hooks: preparer)
        await setup.load()

        try await setup.setUp(server, secret: bench.password, biometry: false, consent: { _, preview in
            preview.savedPasswordChoiceRequired ? .install(.remove) : .install(nil)
        })
        let afterSetup = await setup.servers
        let keyed = try XCTUnwrap(afterSetup.first { $0.id == server.id })
        XCTAssertEqual(keyed.authMethod, .sshKey)
        let keyID = try XCTUnwrap(keyed.identityKeyId.flatMap(DeviceKeyID.init))
        let installed = try await authorizedKeys(network, server, bench.password)
        XCTAssertTrue(installed.contains("shinphony:\(keyID.rawValue)"), "the key line is in authorized_keys")
        print("BENCH install: authorized_keys has shinphony:\(keyID.rawValue)")

        try await setup.revoke(keyed, password: bench.password)
        let revoked = try await authorizedKeys(network, server, bench.password)
        XCTAssertFalse(revoked.contains("shinphony:\(keyID.rawValue)"), "the key line is gone after revoke")
        let afterRevoke = await setup.servers
        let after = try XCTUnwrap(afterRevoke.first { $0.id == server.id })
        XCTAssertEqual(after.authMethod, .password)
        let metadata = try await stores.metadata.load()
        XCTAssertFalse(metadata.contains { $0.id == keyID.rawValue })
        print("BENCH revoke: authorized_keys no longer has the key")
    }

    /// `authorized_keys` read over a fresh password login (never the device key).
    private func authorizedKeys(_ network: SSHDeviceKeyRouteNetwork, _ server: ServerProfile, _ password: String)
        async throws -> String {
        var route = server
        route.authMethod = .password
        route.identityKeyId = nil
        let connection = try await network.connect(route, secret: password, oneTimeJumpPasswords: [:])
        defer { Task { await connection.close() } }
        guard let shell = (connection as? any HookShellSession)?.shell else { throw XCTSkip("no shell") }
        let result = try await shell.run("cat ~/.ssh/authorized_keys 2>/dev/null || true", input: nil)
        return result.output
    }
}

/// Bench only: trusts the first key each host:port presents for the life of the test, then requires the same key.
actor TrustOnFirstUse: HopHostKeys, KnownHostRecords {
    static let shared = TrustOnFirstUse()
    private var book = KnownHostBook()

    func verify(_ key: PresentedHostKey, for hop: Hop) -> HostKeyVerdict {
        switch book.check(host: hop.host, port: hop.port, algorithm: key.algorithm, fingerprint: key.fingerprint) {
        case .trusted: return .trusted
        case .changed: return .rejected(.hostKeyChanged)
        case .unknown:
            book = book.trusting(host: hop.host, port: hop.port, algorithm: key.algorithm, fingerprint: key.fingerprint,
                                 trustedAt: Date())
            return .trusted
        }
    }

    func hostKeyAlgorithms(for hop: Hop) -> [String] {
        book.hostKeyAlgorithms(host: hop.host, port: hop.port)
    }

    func load() -> KnownHostsRead { .readable(book) }
    func save(_ book: KnownHostBook) -> KnownHostsWrite {
        self.book = book
        return .saved
    }
}
