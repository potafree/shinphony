import Foundation
import ShinConnect
import ShinConnectSSH
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import XCTest

#if os(macOS)

final class ChainLoopbackTests: XCTestCase {
    private actor Secrets: HopSecrets {
        let passwords: [HopScope: String]
        private(set) var asked: [HopScope] = []
        init(_ passwords: [HopScope: String]) { self.passwords = passwords }
        func secret(for hop: Hop) -> SecretLookup {
            asked.append(hop.scope)
            return passwords[hop.scope].map { .ready(.password($0)) } ?? .failed(.passwordUnavailable)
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

    override func tearDown() async throws {
        servers.forEach { $0.stop() }
    }

    private var plan: ConnectionPlan {
        ConnectionPlan(
            jumps: [Hop(scope: .jump(index: 0), host: "127.0.0.1", port: Int(servers[0].port),
                        username: LoopbackServer.user, credential: .password(credentialID: "jump"))],
            target: Hop(scope: .target, host: "127.0.0.1", port: Int(servers[1].port), username: LoopbackServer.user,
                        credential: .password(credentialID: "target")),
            route: .directTCPIP
        )
    }

    private func runner() -> ChainRunner {
        ChainRunner(dialer: SSHHopDialer(connectTimeout: .seconds(10), signer: { _ in nil }), clock: ManualClock())
    }

    func testTwoHopChainRunsACommandOnTheTarget() async throws {
        let secrets = Secrets([.jump(index: 0): "jump-example-password", .target: "target-example-password"])
        let outcome = await runner().connect(plan, hostKeys: ScriptedHopHostKeys(verdict: .trusted), secrets: secrets)
        guard case .connected(let connection) = outcome else { return XCTFail("expected a connection: \(outcome)") }
        let channel = try await connection.exec("echo chain-ok")
        var output = Data()
        for try await chunk in channel.output { output.append(chunk) }
        XCTAssertEqual(String(decoding: output, as: UTF8.self), "chain-ok\n")
        await connection.close()
        XCTAssertEqual(servers[0].events().filter { $0.hasPrefix("auth password") },
                       ["auth password user=\(LoopbackServer.user) ok=true"])
        XCTAssertEqual(servers[1].events().filter { $0.hasPrefix("auth password") },
                       ["auth password user=\(LoopbackServer.user) ok=true"])
        XCTAssertTrue(servers[0].events().contains { $0.hasPrefix("direct-tcpip host=127.0.0.1 port=\(servers[1].port) ok=true") })
    }

    func testAWrongTargetPasswordIsTheTargetsRefusalNotTheJumps() async throws {
        let secrets = Secrets([.jump(index: 0): "jump-example-password", .target: "wrong-example-password"])
        let outcome = await runner().connect(plan, hostKeys: ScriptedHopHostKeys(verdict: .trusted), secrets: secrets)
        guard case .failed(let failure) = outcome else { return XCTFail("expected a failure: \(outcome)") }
        XCTAssertEqual(failure, ConnectFailure(hop: .target, stage: .session, cause: .authRejected))
        XCTAssertEqual(servers[0].events().filter { $0.hasPrefix("auth password") },
                       ["auth password user=\(LoopbackServer.user) ok=true"])
    }

    func testADirectTargetOpensAWorkingSFTPStream() async throws {
        let direct = ConnectionPlan(
            jumps: [],
            target: Hop(scope: .target, host: "127.0.0.1", port: Int(servers[1].port), username: LoopbackServer.user,
                        credential: .password(credentialID: "target")),
            route: .directTCPIP
        )
        let outcome = await runner().connect(direct, hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                                             secrets: Secrets([.target: "target-example-password"]))
        guard case .connected(let connection) = outcome else { return XCTFail("expected a connection: \(outcome)") }
        let stream = try await connection.openSFTPStream()
        try await stream.write(Data([0, 0, 0, 5, 1, 0, 0, 0, 3]))
        var reply = Data()
        for try await chunk in stream.output {
            reply.append(chunk)
            if reply.count >= 9 { break }
        }
        XCTAssertGreaterThanOrEqual(reply.count, 9)
        XCTAssertEqual(reply.dropFirst(4).first, 2)
        XCTAssertEqual(Array(reply.dropFirst(5).prefix(4)), [0, 0, 0, 3])
        await stream.close()
        await connection.close()
        XCTAssertTrue(servers[1].events().contains("subsystem sftp"))
    }

    func testAChangedTargetKeyStopsBeforeAnyTargetSecret() async throws {
        let secrets = Secrets([.jump(index: 0): "jump-example-password", .target: "target-example-password"])
        let hostKeys = ScriptedHopHostKeys(verdict: .trusted, overrides: [.target: .rejected(.hostKeyChanged)])
        let outcome = await runner().connect(plan, hostKeys: hostKeys, secrets: secrets)
        guard case .failed(let failure) = outcome else { return XCTFail("expected a failure: \(outcome)") }
        XCTAssertEqual(failure, ConnectFailure(hop: .target, stage: .session, cause: .hostKeyChanged))
        let asked = await secrets.asked
        XCTAssertEqual(asked, [.jump(index: 0)])
        XCTAssertTrue(servers[1].events().filter { $0.hasPrefix("auth") }.isEmpty)
    }
}

#endif
