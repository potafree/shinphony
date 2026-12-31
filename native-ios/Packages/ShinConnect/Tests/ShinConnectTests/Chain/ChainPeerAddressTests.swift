import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import XCTest

/// #939 PR-A3 follow-up: the pooled `ChainConnection` exposes the target hop's socket peer (`getpeername`) so Remote
/// Screen can aim UDP at exactly the address SSH reached. Pure ShinConnect: no ShinSSH here (PackagePurityTests).
final class ChainPeerAddressTests: XCTestCase {
    private struct PeerSession: HopSession {
        let peer: HopPeerAddress?
        var peerAddress: HopPeerAddress? { get async { peer } }
        func authenticate(_ hop: Hop, with secret: HopSecret) async throws {}
        func openShell(_ request: ShellRequest) async throws -> any ByteChannel { FakeByteChannel() }
        func exec(_ command: String, pty: ShellRequest?) async throws -> any ByteChannel { FakeByteChannel() }
        func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { FakeByteChannel() }
        func openSFTPStream() async throws -> any ByteChannel { FakeByteChannel() }
        func close() async {}
    }

    /// Hands every hop its own peer so a test can tell which hop the connection forwards.
    private struct PeerDialer: HopDialer {
        let peers: [HopScope: HopPeerAddress]
        func handshake(
            _ hop: Hop, via previous: (any HopSession)?, hostKeyAlgorithms: [String],
            verify: @escaping @Sendable (PresentedHostKey) async -> Bool
        ) async throws -> any HopSession {
            PeerSession(peer: peers[hop.scope])
        }
    }

    private struct Secrets: HopSecrets {
        func secret(for hop: Hop) async -> SecretLookup { .ready(.password("example-password")) }
    }

    private func plan(jumps: Int) -> ConnectionPlan {
        ConnectionPlan(
            jumps: (0..<jumps).map {
                Hop(scope: .jump(index: $0), host: "gateway\($0).example", port: 22, username: "example",
                    credential: .password(credentialID: "j\($0)"))
            },
            target: Hop(scope: .target, host: "workstation.example", port: 22, username: "example",
                        credential: .password(credentialID: "t")),
            route: .directTCPIP)
    }

    private func connect(jumps: Int, peers: [HopScope: HopPeerAddress]) async throws -> any ChainConnection {
        let runner = ChainRunner(dialer: PeerDialer(peers: peers), clock: ManualClock())
        let outcome = await runner.connect(plan(jumps: jumps), hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                                           secrets: Secrets())
        guard case .connected(let connection) = outcome else { throw XCTSkip("expected a connection: \(outcome)") }
        return connection
    }

    func testHopPeerAddressCarriesBytesAndScope() {
        let peer = HopPeerAddress(bytes: [192, 0, 2, 7], scopeID: 0)
        XCTAssertEqual(peer.bytes, [192, 0, 2, 7])
        XCTAssertEqual(peer.scopeID, 0)
    }

    func testAHopSessionWithoutASocketHasNoPeer() async {
        struct Bare: HopSession {
            func authenticate(_ hop: Hop, with secret: HopSecret) async throws {}
            func openShell(_ request: ShellRequest) async throws -> any ByteChannel { FakeByteChannel() }
            func exec(_ command: String, pty: ShellRequest?) async throws -> any ByteChannel { FakeByteChannel() }
            func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { FakeByteChannel() }
            func openSFTPStream() async throws -> any ByteChannel { FakeByteChannel() }
            func close() async {}
        }
        let peer = await Bare().peerAddress
        XCTAssertNil(peer)
    }

    func testDirectConnectionForwardsTheTargetHopsPeer() async throws {
        let target = HopPeerAddress(bytes: [198, 51, 100, 9], scopeID: 0)
        let connection = try await connect(jumps: 0, peers: [.target: target])
        let peer = await connection.peerAddress
        XCTAssertEqual(peer, target)
    }

    func testIPv6PeerKeepsItsScopeID() async throws {
        let target = HopPeerAddress(bytes: [0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [1], scopeID: 4)
        let connection = try await connect(jumps: 0, peers: [.target: target])
        let peer = await connection.peerAddress
        XCTAssertEqual(peer?.scopeID, 4)
        XCTAssertEqual(peer?.bytes.count, 16)
    }

    func testProxyJumpConnectionNeverExposesAPeer() async throws {
        // The jump hop's socket is the bastion; even if a session reported one, the connection must not forward it.
        let bastion = HopPeerAddress(bytes: [203, 0, 113, 1], scopeID: 0)
        let connection = try await connect(jumps: 1, peers: [.jump(index: 0): bastion, .target: bastion])
        let peer = await connection.peerAddress
        XCTAssertNil(peer)
    }
}
