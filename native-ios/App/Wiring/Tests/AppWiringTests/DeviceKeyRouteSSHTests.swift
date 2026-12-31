import AppWiring
import Foundation
import ShinAuth
import ShinAuthTesting
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinModels
import ShinPairing
import ShinSSH
import ShinStore
import XCTest

/// NR-99b: `SSHDeviceKeyRouteNetwork` over the real `ChainRunner` with a recording dialer.
final class DeviceKeyRouteSSHTests: XCTestCase {
    private func route(target: AuthMethod, targetKey: String? = nil, jumps: [SshJumpHost] = []) -> ServerProfile {
        var profile = ServerProfile(id: "wire", name: "Target", host: "192.0.2.30", port: 22, username: "alex",
                                    authMethod: target, identityKeyId: targetKey)
        profile.jumpChain = jumps
        return profile
    }

    private func jump(_ id: String, host: String, method: AuthMethod, key: String? = nil) -> SshJumpHost {
        SshJumpHost(id: id, name: id, host: host, port: 22, username: "alex", identityKeyId: key, authMethod: method)
    }

    private func network(_ dialer: RecordingDialer, ordinary: any OrdinaryPasswordStore = MemoryOrdinary(),
                         knownHosts: any KnownHostRecords = MemoryKnownHosts(),
                         preparer: (any VerifiedHookPreparer)? = nil) -> SSHDeviceKeyRouteNetwork {
        SSHDeviceKeyRouteNetwork(
            connector: ChainRunner(dialer: TargetMarkingDialer(dialer), clock: ManualClock()),
            hostKeys: { ScriptedHopHostKeys(verdict: .trusted) }, knownHosts: knownHosts, ordinary: ordinary,
            keychain: KeychainStore(backend: InMemoryKeychainBackend()), preparer: preparer)
    }

    func testEachHopGetsOnlyItsOwnSecret() async throws {
        let ordinary = MemoryOrdinary()
        try await ordinary.save("saved jump password", owner: "j2")
        let dialer = RecordingDialer(signer: { _ in nil })
        let profile = route(target: .password, jumps: [jump("j1", host: "192.0.2.1", method: .password),
                                                       jump("j2", host: "192.0.2.2", method: .password)])
        let connection = try await network(dialer, ordinary: ordinary)
            .connect(profile, secret: "target password", oneTimeJumpPasswords: ["j1": "typed jump password"])
        await connection.close()
        let used = await dialer.passwords
        XCTAssertEqual(used, ["192.0.2.1": "typed jump password", "192.0.2.2": "saved jump password",
                              "192.0.2.30": "target password"])
    }

    func testAMissingPasswordFailsWithoutDialingFurther() async throws {
        let dialer = RecordingDialer(signer: { _ in nil })
        let profile = route(target: .password, jumps: [jump("j1", host: "192.0.2.1", method: .password)])
        do {
            _ = try await network(dialer).connect(profile, secret: "target password", oneTimeJumpPasswords: [:])
            XCTFail("a jump without its own password must not connect")
        } catch let error as DeviceKeyRouteNetworkError {
            XCTAssertEqual(error, DeviceKeyRouteNetworkError(code: "password_unavailable", isJump: true))
        }
        let used = await dialer.passwords
        XCTAssertEqual(used, [:], "the target's password never goes to a jump host")
    }

    /// M41: a jump host signing with the key is not proof that the target accepted it.
    func testOnlyTheTargetSignInProvesTheKey() async throws {
        let keys = FakeDeviceKeyStore()
        let key = DeviceKeyID.generate()
        _ = await keys.create(key, biometry: false)
        let observed = ObservedDeviceKeyStore(keys)
        let dialer = RecordingDialer(signer: DeviceKeySigners.signer(observed))
        let net = network(dialer)

        let viaJump = route(target: .password, jumps: [jump("j1", host: "192.0.2.1", method: .sshKey, key: key.rawValue)])
        let jumpProof = try await observed.prove(key) {
            try await net.connect(viaJump, secret: "target password", oneTimeJumpPasswords: [:])
        }
        await jumpProof.value.close()
        XCTAssertFalse(jumpProof.signed)

        let direct = route(target: .sshKey, targetKey: key.rawValue)
        let targetProof = try await observed.prove(key) {
            try await net.connect(direct, secret: nil, oneTimeJumpPasswords: [:])
        }
        await targetProof.value.close()
        XCTAssertTrue(targetProof.signed)
    }

    func testTrustedHostKeysAreTheTargetsKnownHosts() async throws {
        let known = MemoryKnownHosts(entries: [
            KnownHostEntry(host: "192.0.2.30", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:target",
                           trustedAt: "2026-12-12T00:00:00Z"),
            KnownHostEntry(host: "192.0.2.30", port: 2222, keyType: "ssh-ed25519", fingerprint: "SHA256:other-port",
                           trustedAt: "2026-12-12T00:00:00Z"),
            KnownHostEntry(host: "192.0.2.1", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:jump",
                           trustedAt: "2026-12-12T00:00:00Z"),
        ])
        let pins = try await network(RecordingDialer(signer: { _ in nil }), knownHosts: known)
            .trustedHostKeys(for: route(target: .password))
        XCTAssertEqual(pins, ["SHA256:target"])
    }

    func testTheConnectionHookNeverRunsUnverified() async throws {
        let dialer = RecordingDialer(signer: { _ in nil })
        let connection = try await network(dialer).connect(route(target: .password), secret: "pw", oneTimeJumpPasswords: [:])
        do {
            _ = try await connection.hook.run(["keys", "list"], input: nil)
            XCTFail("without a preparer the Hook must refuse")
        } catch {
            XCTAssertEqual(error as? DeviceKeySetupError, .hookNotVerified)
        }
        await connection.close()
        let commands = await dialer.commands
        XCTAssertEqual(commands, [], "nothing ran on the computer")
    }
}

actor MemoryOrdinary: OrdinaryPasswordStore {
    private var values: [String: String] = [:]
    func password(owner: String) -> String { values[owner] ?? "" }
    func save(_ password: String, owner: String) { values[owner] = password }
    func delete(owner: String) { values[owner] = nil }
}

struct MemoryKnownHosts: KnownHostRecords {
    var entries: [KnownHostEntry] = []
    func load() async -> KnownHostsRead { .readable(KnownHostBook(entries)) }
    func save(_ book: KnownHostBook) async -> KnownHostsWrite { .saved }
}

/// A `HopDialer` that accepts every handshake, records each hop's password, signs device-key sign-ins with `signer`
/// (as `SSHHopSession` does) and records exec commands.
actor RecordingDialer: HopDialer {
    private(set) var passwords: [String: String] = [:]
    private(set) var commands: [String] = []
    private let signer: @Sendable (String) async -> (any SSHSigner)?

    init(signer: @escaping @Sendable (String) async -> (any SSHSigner)?) {
        self.signer = signer
    }

    nonisolated func handshake(
        _ hop: Hop, via previous: (any HopSession)?, hostKeyAlgorithms: [String],
        verify: @escaping @Sendable (PresentedHostKey) async -> Bool
    ) async throws -> any HopSession {
        guard await verify(PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: "SHA256:\(hop.host)")) else {
            throw ConnectFailure(hop: hop.scope, stage: .session, cause: .hostKeyUntrusted)
        }
        return RecordingSession(dialer: self, scope: hop.scope)
    }

    func record(_ host: String, password: String) { passwords[host] = password }
    func record(command: String) { commands.append(command) }

    private(set) var authorisedSignatures = 0

    /// #735: a signer the secrets already authorised; the dialer never asks the store again.
    func sign(authorised signer: any AnyObject & Sendable) async throws {
        guard let signer = signer as? any SSHSigner else {
            throw ConnectFailure(hop: .target, stage: .session, cause: .signerFailed)
        }
        _ = try await signer.sign(Data("session".utf8))
        authorisedSignatures += 1
    }

    nonisolated func sign(_ keyID: String) async throws {
        guard let signer = await signer(keyID) else {
            throw ConnectFailure(hop: .target, stage: .session, cause: .keyUnavailable)
        }
        _ = try await signer.sign(Data("session".utf8))
    }
}

struct RecordingSession: HopSession {
    let dialer: RecordingDialer
    let scope: HopScope

    func authenticate(_ hop: Hop, with secret: HopSecret) async throws {
        switch secret {
        case let .password(value): await dialer.record(hop.host, password: value)
        case let .deviceKey(keyID): try await dialer.sign(keyID)
        case let .signer(_, signer): try await dialer.sign(authorised: signer)
        case .privateKey: break
        }
    }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { throw ConnectFailure(hop: scope, stage: .channel, cause: .local) }
    func exec(_ command: String, pty: ShellRequest?) async throws -> any ByteChannel {
        await dialer.record(command: command)
        throw ConnectFailure(hop: scope, stage: .channel, cause: .local)
    }
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { throw ConnectFailure(hop: scope, stage: .channel, cause: .local) }
    func openSFTPStream() async throws -> any ByteChannel { throw ConnectFailure(hop: scope, stage: .channel, cause: .local) }
    func close() async {}
}

/// #939: the target-marking wrapper must not hide the target socket's peer address from Remote Screen's UDP pre-flight.
final class TargetMarkedSessionPeerTests: XCTestCase {
    private struct PeerSession: HopSession {
        func authenticate(_ hop: Hop, with secret: HopSecret) async throws {}
        func openShell(_ request: ShellRequest) async throws -> any ByteChannel { throw ConnectFailure(hop: .target, stage: .channel, cause: .local) }
        func exec(_ command: String, pty: ShellRequest?) async throws -> any ByteChannel { throw ConnectFailure(hop: .target, stage: .channel, cause: .local) }
        func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { throw ConnectFailure(hop: .target, stage: .channel, cause: .local) }
        func openSFTPStream() async throws -> any ByteChannel { throw ConnectFailure(hop: .target, stage: .channel, cause: .local) }
        var peerAddress: HopPeerAddress? { get async { HopPeerAddress(bytes: [198, 51, 100, 4], scopeID: 0) } }
        func close() async {}
    }

    private struct PeerDialer: HopDialer {
        func handshake(
            _ hop: Hop, via previous: (any HopSession)?, hostKeyAlgorithms: [String],
            verify: @escaping @Sendable (PresentedHostKey) async -> Bool
        ) async throws -> any HopSession { PeerSession() }
    }

    func testTargetMarkedSessionForwardsPeerAddress() async throws {
        let hop = Hop(scope: .target, host: "workstation.example", port: 22, username: "alex",
                      credential: .password(credentialID: "t"))
        let session = try await TargetMarkingDialer(PeerDialer()).handshake(hop, via: nil, hostKeyAlgorithms: [],
                                                                            verify: { _ in true })
        let peer = await session.peerAddress
        XCTAssertEqual(peer, HopPeerAddress(bytes: [198, 51, 100, 4], scopeID: 0))
    }
}
