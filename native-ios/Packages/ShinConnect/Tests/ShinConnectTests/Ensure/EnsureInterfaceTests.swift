import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinModels
import XCTest

final class EnsureInterfaceTests: XCTestCase {
    private let target = EnsureTarget(
        id: "session-1",
        plan: ConnectionPlan(
            jumps: [],
            target: Hop(scope: .target, host: "target.example", port: 22, username: "example",
                        credential: .storedKey(keyID: "device-key")),
            route: .directTCPIP),
        attach: RemoteSessionTarget(manager: .tmux, name: "work"))

    func testScriptedEnsurerRecordsEveryCallAndAnswersInOrder() async {
        let connection = FakeChainConnection(plan: target.plan)
        let ensurer = ScriptedConnectionEnsurer(outcomes: [
            .needsUser(.target),
            .connected(EnsuredConnection(connection: connection, attach: target.attach, reused: false)),
        ])

        guard case .needsUser(.target) = await ensurer.ensureConnected(target, intent: .silent, entry: .foreground)
        else { return XCTFail("expected the scripted needsUser") }
        guard case .connected(let ensured) = await ensurer.ensureConnected(target, intent: .interactive, entry: .tap)
        else { return XCTFail("expected the scripted connection") }
        XCTAssertEqual(ensured.attach, RemoteSessionTarget(manager: .tmux, name: "work"))
        XCTAssertFalse(ensured.reused)
        guard case .cancelled = await ensurer.ensureConnected(target, intent: .interactive, entry: .retry)
        else { return XCTFail("an exhausted script answers cancelled") }
        await ensurer.disconnect("session-1")
        await ensurer.connectionEnded("session-1")

        let calls = await ensurer.calls
        XCTAssertEqual(calls.map(\.entry), [.foreground, .tap, .retry])
        XCTAssertEqual(calls.map(\.intent), [.silent, .interactive, .interactive])
        XCTAssertEqual(calls.map(\.target), [target, target, target])
        let disconnected = await ensurer.disconnected
        let ended = await ensurer.ended
        XCTAssertEqual(disconnected, ["session-1"])
        XCTAssertEqual(ended, ["session-1"])
    }
}

final class EnsureSessionTargetTests: XCTestCase {
    private static let rex = RemoteSessionTarget(
        manager: .rex, name: "build", sessionId: "rex-7", directory: "/srv/app", agent: "claude",
        rexInstanceId: "instance-1", rexSessionId: "rex-session-7", rexSocket: "/tmp/rex.sock",
        rexSessionLabel: "build")
    private static let zellij = RemoteSessionTarget(manager: .zellij, name: "dev", sessionId: "zellij-dev",
                                                    directory: "/home/example")

    func testARexTargetKeepsEveryFieldThroughAFailedRound() async throws {
        try await keepsTarget(Self.rex)
    }

    func testAZellijTargetKeepsEveryFieldThroughAFailedRound() async throws {
        try await keepsTarget(Self.zellij)
    }

    private func keepsTarget(_ attach: RemoteSessionTarget) async throws {
        let failing = EnsureWorld(connector: ScriptConnector(then: .fail(.unreachable)))
        let failed = await failing.drive(failing.ensure(EnsureWorld.target(attach: attach), .interactive, .retry))
        let failure = try await XCTUnwrapAsync(failed.failure)
        XCTAssertEqual(failure.attach, attach)
        XCTAssertGreaterThan(failure.rounds, 1)

        let world = EnsureWorld(connector: ScriptConnector([.fail(.unreachable)], then: .connect))
        let outcome = await world.drive(world.ensure(EnsureWorld.target(attach: attach), .interactive, .tap))
        let ensured = try await XCTUnwrapAsync(outcome.connected)
        XCTAssertEqual(ensured.attach, attach)
        let checked = await world.check.checks
        XCTAssertEqual(checked, [attach])
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 2)
    }
}
