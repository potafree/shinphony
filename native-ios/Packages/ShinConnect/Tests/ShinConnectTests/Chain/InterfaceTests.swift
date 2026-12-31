import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import XCTest

final class InterfaceTests: XCTestCase {
    private let plan = ConnectionPlan(
        jumps: [Hop(scope: .jump(index: 0), host: "jump.example", port: 22, username: "alex",
                    credential: .password(credentialID: "jump-pw"))],
        target: Hop(scope: .target, host: "target.example", port: 2222, username: "example",
                    credential: .storedKey(keyID: "target-key")),
        route: .directTCPIP
    )

    func testScriptedConnectorRecordsPlanAndReturnsScriptedOutcomes() async throws {
        let failure = ConnectFailure(hop: .jump(index: 0), stage: .session, cause: .authRejected)
        let connection = FakeChainConnection(plan: plan)
        let connector = ScriptedChainConnector(outcomes: [.failed(failure), .connected(connection)])
        let hostKeys = ScriptedHopHostKeys(verdict: .trusted)
        let secrets = ScriptedHopSecrets(lookups: [:])

        guard case .failed(let first) = await connector.connect(plan, hostKeys: hostKeys, secrets: secrets) else {
            return XCTFail("expected the scripted failure")
        }
        XCTAssertEqual(first, failure)
        XCTAssertEqual(first.code, "jump_auth_rejected")
        XCTAssertFalse(first.isLocal)

        guard case .connected(let live) = await connector.connect(plan, hostKeys: hostKeys, secrets: secrets) else {
            return XCTFail("expected the scripted connection")
        }
        let channel = try await live.exec("true")
        let fake = try XCTUnwrap(channel as? FakeByteChannel)
        await fake.send(Data("hi".utf8))
        await fake.finish(exitStatus: 0)
        var received = Data()
        for try await chunk in channel.output { received.append(chunk) }
        XCTAssertEqual(String(decoding: received, as: UTF8.self), "hi")
        let status = await channel.exitStatus()
        XCTAssertEqual(status, 0)

        let recordedPlans = await connector.plans
        XCTAssertEqual(recordedPlans, [plan, plan])
        let commands = await connection.commands
        XCTAssertEqual(commands, [.exec("true")])
        guard case .cancelled = await connector.connect(plan, hostKeys: hostKeys, secrets: secrets) else {
            return XCTFail("an exhausted script answers cancelled")
        }
    }
}
