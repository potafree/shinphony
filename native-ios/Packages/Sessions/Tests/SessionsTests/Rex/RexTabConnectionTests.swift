import XCTest
import ShinModels
@testable import Sessions

@MainActor
final class RexTabWorld {
    struct Interrupted: RexUserFacingError {
        var userMessage: String { "The connection through the jump host was interrupted." }
        var retryable: Bool { false }
    }

    nonisolated static let stoppedText = "The Rex server is stopped or inaccessible. Start it on the server, then refresh."
    nonisolated static let pane = RemoteSessionTarget(
        manager: .rex, name: "block:01a2178c-2271-7b4a-b43e-54c8ae618a09",
        rexInstanceId: "11111111-1111-4111-8111-111111111111",
        rexSessionId: "session:01a2178c-2270-7290-9f15-0b946b419732", rexSocket: "/tmp/example/rex.sock",
        rexSessionLabel: "example", displayName: "example · build")
    nonisolated static let address = "192.0.2.10:22"

    var now = Date(timeIntervalSince1970: 1_795_000_000)
    var opens = 0
    var script: [() -> Error?] = []
    var events: [RexAttachEvents] = []
    var buffer = ""
    var traces: [(String, [String: String])] = []
    var statuses: [RexTabStatus] = []
    var labels: [String] = []
    private(set) var tab: RexTabConnection!

    init(target: RemoteSessionTarget = pane, focused: Bool = true) {
        tab = RexTabConnection(
            target: target, address: Self.address, baseDelay: 0,
            attach: { [unowned self] target, events in try await self.attach(target, events) },
            clock: { [unowned self] in self.now },
            sleep: { [unowned self] seconds in self.now += seconds })
        tab.isFocused = focused
        tab.writeLocal = { [unowned self] in self.buffer += $0 }
        tab.onTrace = { [unowned self] in self.traces.append(($0, $1)) }
    }

    func attach(_ target: RemoteSessionTarget, _ events: RexAttachEvents) async throws -> RexAttachment {
        opens += 1
        statuses.append(tab.status)
        labels.append(tab.statusLabel)
        if !script.isEmpty, let error = script.removeFirst()() { throw error }
        self.events.append(events)
        return RexAttachment(connectedMessage: "[Rex connected]", resolved: target, close: {})
    }

    func stoppedFailure() -> Error {
        RexFailure.opening(RexProvider.statusFailure(exitCode: 1, denied: false))
    }

    func stopped(times: Int, advancing seconds: TimeInterval = 0) {
        for _ in 0..<times {
            script.append { [unowned self] in
                now += seconds
                return stoppedFailure()
            }
        }
    }

    var lines: [String] {
        buffer.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func settle(timeout: TimeInterval = 5, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    func quiet() async {
        await settle(timeout: 0.1) { false }
    }
}

/// Port of flutter_test/rex_restart_test.dart (5) and
/// flutter_test/rex_connect_failure_test.dart (2).
@MainActor
final class RexRestartTests: XCTestCase {
    func testTheMarkerNamesTheRexSessionAndPaneNotTheBlockId() async {
        XCTAssertEqual(RexTabConnection.connectedMarker("[Rex connected]", RexTabWorld.pane),
                       "[Rex connected] · Rex:example · build")
        let world = RexTabWorld()
        let result = await world.tab.connect()
        XCTAssertTrue(result.connected)
        XCTAssertFalse(world.buffer.contains("[Rex connected]"))
    }

    func testARexTabWhoseServerWentAwayReconnectsByItself() async {
        let world = RexTabWorld()
        _ = await world.tab.connect()
        XCTAssertEqual(world.opens, 1)
        world.events.last?.failed(RexFailure("server_gone"))
        await world.settle { world.tab.status == .connected && world.opens == 2 }
        XCTAssertEqual(world.opens, 2)
        XCTAssertEqual(world.tab.status, .connected)
    }

    func testARexProgramThatExitedStaysClosed() async {
        let world = RexTabWorld()
        _ = await world.tab.connect()
        world.events.last?.closed()
        await world.settle { world.tab.status == .disconnected }
        await world.quiet()
        XCTAssertEqual(world.opens, 1)
        XCTAssertEqual(world.tab.status, .disconnected)
    }

    func testARexTabTheUserIsNotLookingAtWaitsForFocus() async {
        let world = RexTabWorld()
        _ = await world.tab.connect()
        world.tab.isFocused = false
        world.events.first?.failed(RexFailure("server_gone"))
        await world.quiet()
        XCTAssertNotEqual(world.tab.status, .connected)
        XCTAssertEqual(world.opens, 1)
        world.tab.isFocused = true
        await world.settle { world.tab.status == .connected }
        XCTAssertEqual(world.opens, 2)
        XCTAssertEqual(world.tab.status, .connected)
    }

    func testMarkerForOtherManagersIsUnchanged() {
        XCTAssertEqual(RexTabConnection.connectedMarker("[Connected]", RemoteSessionTarget(manager: .tmux, name: "work")),
                       "[Connected] · tmux:work")
        XCTAssertEqual(RexTabConnection.connectedMarker("[Connected]", nil), "[Connected]")
    }

    func testARexSnapshotThatCannotBeDecodedFailsOnceWithItsCode() async {
        let world = RexTabWorld()
        world.script = [{ RexFailure("snapshot_unsupported") }]
        let result = await world.tab.connect()
        XCTAssertFalse(result.connected)
        XCTAssertEqual(world.opens, 1)
        XCTAssertTrue(world.tab.lastError?.contains("Rex reported \"snapshot_unsupported\"") == true)
        XCTAssertEqual(world.buffer, "")
        let failed = world.traces.filter { $0.0 == RexTabConnection.traceConnectFailed }
        XCTAssertEqual(failed.count, 1)
        XCTAssertEqual(failed.first?.1["mux"], "rex")
        XCTAssertEqual(failed.first?.1["rex"], "snapshot_unsupported")
    }

    func testOnlyDeterministicRexFailuresStopTheReconnectLoop() {
        for code in ["snapshot_unsupported", "unsupported_snapshot", "invalid_snapshot", "snapshot_limit",
                     "update_required", "invalid_target"] {
            XCTAssertFalse(RexFailure(code).retryable, code)
            XCTAssertFalse(RexTabConnection.retryable(RexFailure(code)), code)
        }
        for code in ["disconnected", "data_rejected", "unavailable"] {
            XCTAssertTrue(RexFailure(code).retryable, code)
            XCTAssertTrue(RexTabConnection.retryable(RexFailure(code)), code)
        }
    }
}

/// Port of flutter_test/rex_stopped_test.dart (14).
@MainActor
final class RexStoppedTests: XCTestCase {
    func testARexTimeoutReadsAsASentenceWithARexCode() {
        let failure = RexFailure.opening(URLError(.timedOut))
        XCTAssertEqual((failure as? RexFailure)?.code, "timeout")
        XCTAssertEqual((RexFailure.opening(POSIXError(.ETIMEDOUT)) as? RexFailure)?.code, "timeout")
        let text = RexTabConnection.failureText(failure)
        XCTAssertFalse(text.contains("Error"))
        XCTAssertFalse(text.contains("Exception"))
        XCTAssertEqual(text, "Rex did not answer in time. Retry when ready.")
    }

    func testNoRawErrorReachesTheTab() async {
        let world = RexTabWorld()
        world.script = [
            { RexFailure.opening(URLError(.timedOut)) },
            { NSError(domain: "TimeoutException", code: 3, userInfo: [NSLocalizedDescriptionKey: "Future not completed"]) },
            { RexTabWorld.Interrupted() },
        ]
        _ = await world.tab.connect()
        XCTAssertEqual(world.opens, 3)
        let error = world.tab.lastError ?? ""
        XCTAssertEqual(error, RexTabWorld.Interrupted().userMessage)
        for raw in ["TimeoutException", "Future not completed", "Error Domain", "Rex: "] {
            XCTAssertFalse(world.buffer.contains(raw), raw)
            XCTAssertFalse(error.contains(raw), raw)
            XCTAssertFalse(world.labels.joined().contains(raw), raw)
        }
    }

    func testAStoppedRexServerEndsTheConnectWithOneStatusAndKeepsTheTarget() async {
        let world = RexTabWorld()
        world.stopped(times: 3)
        let result = await world.tab.connect()
        XCTAssertFalse(result.connected)
        XCTAssertEqual(world.opens, 1)
        XCTAssertEqual(world.tab.status, .failed)
        XCTAssertEqual(world.tab.lastError, RexTabWorld.stoppedText)
        XCTAssertTrue(world.tab.target.sameRexTerminal(RexTabWorld.pane))
        XCTAssertEqual(world.lines, [])
    }

    func testRetryAfterAStoppedServerAttachesTheKeptTarget() async {
        let world = RexTabWorld()
        world.stopped(times: 1)
        _ = await world.tab.connect()
        let result = await world.tab.connect()
        XCTAssertTrue(result.connected)
        XCTAssertEqual(world.opens, 2)
    }

    func testAnAppResumeReArmsATabWhoseRexServerWasStopped() async {
        let world = RexTabWorld()
        world.stopped(times: 1)
        _ = await world.tab.connect()
        XCTAssertEqual(world.opens, 1)
        world.tab.appDidEnterBackground()
        await world.tab.appDidBecomeActive()
        XCTAssertEqual(world.opens, 2)
        XCTAssertEqual(world.tab.status, .connected)
    }

    func testAServerStoppedAfterADropWaitsQuietlyInTheGraceThenEndsWithOneStatus() async {
        let world = RexTabWorld()
        _ = await world.tab.connect()
        world.stopped(times: 40, advancing: 3)
        world.events.last?.failed(RexFailure("server_gone"))
        await world.settle { world.opens > 1 && world.tab.status == .failed && !world.tab.isConnecting }
        XCTAssertEqual(world.tab.status, .failed)
        XCTAssertEqual(world.tab.lastError, RexTabWorld.stoppedText)
        XCTAssertGreaterThan(world.opens, 4)
        XCTAssertEqual(Set(world.statuses.dropFirst(2)), [.reconnecting])
        XCTAssertEqual(world.lines, [])
        XCTAssertTrue(world.tab.target.sameRexTerminal(RexTabWorld.pane))
        XCTAssertEqual(world.traces.filter { $0.0 == RexTabConnection.traceConnectFailed }.count, 1)
    }

    func testARexServerRestartIsWaitedForWithinTheBound() async {
        let world = RexTabWorld()
        _ = await world.tab.connect()
        world.stopped(times: 2)
        world.events.last?.failed(RexFailure("server_gone"))
        await world.settle { world.tab.status == .connected && world.opens == 4 }
        XCTAssertEqual(world.opens, 4)
        XCTAssertEqual(world.tab.status, .connected)
        XCTAssertEqual(world.lines, [])
    }

    func testServerUpSessionGoneTheD8GonePathNoRetry() async {
        let world = RexTabWorld()
        world.script = [{ RexFailure.opening(RexFailure("session_not_found")) }]
        let result = await world.tab.connect()
        XCTAssertEqual(result.cause, "target_gone")
        XCTAssertEqual(world.opens, 1)
        XCTAssertEqual(world.tab.lastError, RexTabConnection.sessionGoneText)
        XCTAssertTrue(world.tab.target.sameRexTerminal(RexTabWorld.pane))
        XCTAssertEqual(world.traces.first?.0, RexTabConnection.traceConnectOpenGone)
    }

    func testEachReconnectAttemptNamesItsReasonInTheStatusLabel() async {
        let world = RexTabWorld()
        world.script = [{ RexFailure("timeout") }, { RexFailure("timeout") }]
        let result = await world.tab.connect()
        XCTAssertTrue(result.connected)
        let timeout = RexFailure("timeout").message
        XCTAssertEqual(world.labels, ["Connecting", "Reconnecting 2 · \(timeout)", "Reconnecting 3 · \(timeout)"])
        XCTAssertEqual(world.lines, [])
        XCTAssertFalse(world.tab.statusLabel.contains(timeout))
    }

    func testConnectingWritesNoBannerAndNoMarker() async {
        let world = RexTabWorld()
        let result = await world.tab.connect()
        XCTAssertTrue(result.connected)
        XCTAssertEqual(world.lines, [])
    }

    func testAStoppedServerIsToldInTheTabStateNotTheBuffer() async {
        let world = RexTabWorld()
        world.stopped(times: 1)
        _ = await world.tab.connect()
        XCTAssertEqual(world.lines, [])
        XCTAssertEqual(world.tab.status, .failed)
        XCTAssertEqual(world.tab.lastError, RexTabWorld.stoppedText)
    }

    func testTheRestartWaitShowsItsReasonInTheStatusLabelOnly() async {
        let world = RexTabWorld()
        _ = await world.tab.connect()
        world.stopped(times: 40, advancing: 3)
        world.events.last?.failed(RexFailure("server_gone"))
        await world.settle { world.opens > 1 && world.tab.status == .failed && !world.tab.isConnecting }
        XCTAssertEqual(world.lines, [])
        XCTAssertGreaterThan(world.labels.count, 3)
        for label in world.labels.dropFirst(2) { XCTAssertTrue(label.contains(RexTabWorld.stoppedText), label) }
        XCTAssertEqual(world.tab.lastError, RexTabWorld.stoppedText)
    }

    func testAUserDisconnectWritesNothingIntoTheBuffer() async {
        let world = RexTabWorld()
        _ = await world.tab.connect()
        await world.tab.disconnect()
        XCTAssertEqual(world.tab.status, .disconnected)
        XCTAssertEqual(world.lines, [])
        world.events.last?.failed(RexFailure("server_gone"))
        await world.quiet()
        XCTAssertEqual(world.opens, 1)
    }

    func testATmuxTabKeepsItsBannerAndMarker() async {
        let world = RexTabWorld(target: RemoteSessionTarget(manager: .tmux, name: "work"))
        _ = await world.tab.connect()
        XCTAssertEqual(world.lines.first, "Connecting to \(RexTabWorld.address)...")
        XCTAssertTrue(world.lines.last?.hasSuffix("· tmux:work") == true, world.buffer)
    }
}
