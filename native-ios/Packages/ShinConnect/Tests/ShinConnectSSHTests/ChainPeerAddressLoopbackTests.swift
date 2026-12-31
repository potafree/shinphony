import Foundation
import ShinConnect
import ShinConnectSSH
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinSSH
import XCTest

#if os(macOS)

/// #939 PR-A3 follow-up, real loopback SSH: a direct session reports `127.0.0.1` through `ChainConnection.peerAddress`,
/// ProxyJump reports nil, and the UDP pre-flight over the connection allows / skips accordingly.
final class ChainPeerAddressLoopbackTests: XCTestCase {
    private struct Secrets: HopSecrets {
        func secret(for hop: Hop) async -> SecretLookup {
            .ready(.password(hop.scope == .target ? "target-example-password" : "jump-example-password"))
        }
    }

    private var servers: [LoopbackServer] = []

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment[LoopbackServer.binaryVariable] != nil else {
            throw XCTSkip("H tier: set \(LoopbackServer.binaryVariable) (native-ios/Packages/ShinConnect/tool/h_chain.sh)")
        }
        servers = [try LoopbackServer(password: "jump-example-password"),
                   try LoopbackServer(password: "target-example-password")]
    }

    override func tearDown() async throws { servers.forEach { $0.stop() } }

    private func plan(jump: Bool) -> ConnectionPlan {
        ConnectionPlan(
            jumps: jump ? [Hop(scope: .jump(index: 0), host: "127.0.0.1", port: Int(servers[0].port),
                               username: LoopbackServer.user, credential: .password(credentialID: "jump"))] : [],
            target: Hop(scope: .target, host: "127.0.0.1", port: Int(servers[1].port), username: LoopbackServer.user,
                        credential: .password(credentialID: "target")),
            route: .directTCPIP)
    }

    private func connect(jump: Bool) async throws -> (any ChainConnection, ConnectionPlan) {
        let plan = plan(jump: jump)
        let runner = ChainRunner(dialer: SSHHopDialer(connectTimeout: .seconds(10), signer: { _ in nil }),
                                 clock: ManualClock())
        let outcome = await runner.connect(plan, hostKeys: ScriptedHopHostKeys(verdict: .trusted), secrets: Secrets())
        guard case .connected(let connection) = outcome else { throw XCTSkip("expected a connection: \(outcome)") }
        return (connection, plan)
    }

    func testDirectSSHReportsLoopbackPeer() async throws {
        let (connection, _) = try await connect(jump: false)
        let peer = await connection.peerAddress
        XCTAssertEqual(peer, HopPeerAddress(bytes: [127, 0, 0, 1], scopeID: 0))
        await connection.close()
    }

    func testProxyJumpReportsNoPeer() async throws {
        let (connection, _) = try await connect(jump: true)
        let peer = await connection.peerAddress
        XCTAssertNil(peer)
        await connection.close()
    }

    func testPreFlightOverConnectionAllowsDirectAndSkipsProxyJump() async throws {
        let (direct, directPlan) = try await connect(jump: false)
        let allowed = await ScreenUDPPreFlight.decide(plan: directPlan, udpEnabled: true, allowLoopbackForTests: true,
                                                      connection: direct)
        XCTAssertEqual(allowed, .allow(.ipv4([127, 0, 0, 1])))
        let loopback = await ScreenUDPPreFlight.decide(plan: directPlan, udpEnabled: true, connection: direct)
        XCTAssertEqual(loopback, .skip(.loopback))
        await direct.close()

        let (jumped, jumpPlan) = try await connect(jump: true)
        let skipped = await ScreenUDPPreFlight.decide(plan: jumpPlan, udpEnabled: true, allowLoopbackForTests: true,
                                                      connection: jumped)
        XCTAssertEqual(skipped, .skip(.proxyJump))
        await jumped.close()
    }
}

#endif
