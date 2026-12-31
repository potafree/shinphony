@testable import AppCore
import Foundation
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

final class RegistryLifecycleTests: XCTestCase {
    private func connected(
        _ count: Int, settings: BackgroundKeepAliveSettings = BackgroundKeepAliveSettings(),
        policy: SessionPolicy = SessionPolicy()
    ) async -> (World, [String]) {
        let world = World(policy: policy)
        world.settings.set(settings)
        _ = await world.registry.restore(connect: false)
        var ids: [String] = []
        for _ in 0..<count { ids.append(await world.open(World.prod, entry: .restore).id) }
        return (world, ids)
    }

    private func modes(_ world: World, _ ids: [String]) async -> [OutputMode?] {
        var modes: [OutputMode?] = []
        for id in ids { modes.append(await (world.registry.terminal(of: id) as? LiveSession)?.outputMode) }
        return modes
    }

    private func returns(_ world: World) async -> [SeenEnsure] { await returnCalls(world) }

    private func settle() async {
        for _ in 0..<2_000 { await Task.yield() }
    }

    func testGoingToTheBackgroundFlushesTheTraceExactlyOnce() async {
        let (world, _) = await connected(1)
        let registry = world.registry
        await registry.phaseChanged(.inactive)
        XCTAssertEqual(world.traceLifecycle.flushes, 0)
        await registry.phaseChanged(.background)
        XCTAssertEqual(world.traceLifecycle.flushes, 1)
        await registry.phaseChanged(.background)
        await registry.phaseChanged(.inactive)
        await registry.phaseChanged(.active)
        XCTAssertEqual(world.traceLifecycle.flushes, 1)
        await registry.phaseChanged(.inactive)
        await registry.phaseChanged(.background)
        XCTAssertEqual(world.traceLifecycle.flushes, 2)
    }

    func testAnInactiveRoundTripIsNotAReturnCycle() async {
        let (world, ids) = await connected(2)
        let before = await world.ensurer.calls.count
        await world.registry.phaseChanged(.inactive)
        let inactive = await modes(world, ids)
        XCTAssertEqual(inactive, [.live, .live])
        await world.registry.phaseChanged(.active)
        world.sources.last(ids[1])?.end(.disconnected)
        await eventually("dropped") { await world.session(ids[1]).status == .disconnected }
        await settle()
        let after = await world.ensurer.calls.count
        let session = await world.session(ids[1])
        XCTAssertEqual(after, before, "a system sheet or Face ID is not a return: nothing reconnects")
        XCTAssertFalse(session.reconnectOnForeground)
        XCTAssertEqual(world.traceLifecycle.flushes, 0)
        XCTAssertEqual(world.background.begins, 0)
    }

    func testTheMostRecentSessionKeepsReadingInTheBackgroundAndTheRestPause() async {
        let (world, ids) = await connected(3)
        await world.registry.phaseChanged(.background)
        let background = await modes(world, ids)
        XCTAssertEqual(background, [.paused, .paused, .keepLatest])
        XCTAssertEqual(world.background.begins, 1)
        await world.registry.focus(ids[0])
        await world.registry.phaseChanged(.active)
        let front = await modes(world, ids)
        XCTAssertEqual(front, [.live, .live, .live])
    }

    func testBackgroundOutputPolicySupportsReadAndDiscard() async {
        let (world, ids) = await connected(1, settings: BackgroundKeepAliveSettings(strategy: .readAndDiscard))
        let reader = OutputReader()
        if let terminal = await world.registry.terminal(of: ids[0]) { await reader.read(terminal) }
        await world.registry.phaseChanged(.background)
        var mode = await modes(world, ids)
        XCTAssertEqual(mode, [.discard])
        world.sources.last(ids[0])?.emit("dropped")
        await eventually("discarded") {
            await (world.registry.terminal(of: ids[0]) as? LiveSession)?.discardedBytes == 7
        }
        world.settings.set(BackgroundKeepAliveSettings(strategy: .pauseReading))
        await world.registry.settingsChanged()
        mode = await modes(world, ids)
        XCTAssertEqual(mode, [.paused])
        world.settings.set(BackgroundKeepAliveSettings(strategy: .readAndBuffer))
        await world.registry.settingsChanged()
        mode = await modes(world, ids)
        XCTAssertEqual(mode, [.keepLatest])
        await world.registry.phaseChanged(.active)
        world.sources.last(ids[0])?.emit("shown")
        await eventually("shown") { reader.text == "shown" }
    }

    func testBackgroundPinnedScopeUpdatesOutputPolicyAndNativeTaskWhileSuspended() async {
        let (world, ids) = await connected(2, settings: BackgroundKeepAliveSettings(scope: .pinned))
        await world.registry.phaseChanged(.background)
        var mode = await modes(world, ids)
        XCTAssertEqual(mode, [.paused, .paused])
        XCTAssertEqual(world.background.begins, 0)
        await world.registry.setPinnedForBackground(ids[0], true)
        mode = await modes(world, ids)
        XCTAssertEqual(mode, [.keepLatest, .paused])
        XCTAssertEqual(world.background.begins, 1)
        await world.registry.setPinnedForBackground(ids[0], false)
        mode = await modes(world, ids)
        XCTAssertEqual(mode, [.paused, .paused])
        XCTAssertEqual(world.background.ends, 1)
        world.settings.set(BackgroundKeepAliveSettings(scope: .all))
        await world.registry.settingsChanged()
        mode = await modes(world, ids)
        XCTAssertEqual(mode, [.keepLatest, .keepLatest])
        XCTAssertEqual(world.background.begins, 2)
    }

    func testBackgroundSuspensionSkipsNativeKeepaliveTaskWithoutSessions() async {
        let (world, ids) = await connected(1)
        await world.registry.disconnect(ids[0])
        await world.registry.phaseChanged(.background)
        XCTAssertEqual(world.background.begins, 0)
        XCTAssertEqual(world.traceLifecycle.flushes, 1)
        await world.registry.phaseChanged(.active)
        XCTAssertEqual(world.background.ends, 0)
    }

    func testOutputKeptInTheBackgroundIsShownOnReturnWithItsGap() async {
        let (world, ids) = await connected(1, policy: SessionPolicy(backgroundBufferLimit: 8))
        let reader = OutputReader()
        guard let terminal = await world.registry.terminal(of: ids[0]) as? LiveSession else { return XCTFail("no terminal") }
        await reader.read(terminal)
        await world.registry.phaseChanged(.background)
        world.sources.last(ids[0])?.emit("0123456789AB")
        await eventually("held") { await terminal.heldInBackground == 8 }
        XCTAssertEqual(reader.text, "")
        await world.registry.phaseChanged(.active)
        await eventually("shown") { reader.text == "<gap 4>456789AB" }
    }

    func testSessionsInScopeAreDisconnectedInOrderBeforeTheTimeEndsAndMarked() async {
        let (world, ids) = await connected(3, settings: BackgroundKeepAliveSettings(scope: .all))
        await world.registry.phaseChanged(.background)
        world.background.expire()
        await eventually("all down") { await world.registry.snapshot().sessions.allSatisfy { $0.status == .disconnected } }
        await eventually("task ended") { world.background.ends == 1 }
        let sessions = await world.registry.snapshot().sessions
        let ended = await world.ensurer.ended
        let held = await world.ensurer.disconnected
        XCTAssertEqual(ended, ids, "in the order of the sessions")
        XCTAssertEqual(held, [], "not a disconnect of the person's")
        XCTAssertEqual(sessions.map(\.reconnectOnForeground), [true, true, true])
        XCTAssertEqual(sessions.map(\.userDisconnected), [false, false, false])
        XCTAssertEqual(ids.map { world.sources.last($0)?.stopCount }, [1, 1, 1])
    }

    func testTheGraceBoundDisconnectsWhenTheSystemNeverCalls() async {
        let (world, ids) = await connected(2)
        await world.registry.phaseChanged(.background)
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(24))
        await settle()
        var statuses = await world.registry.snapshot().sessions.map(\.status)
        XCTAssertEqual(statuses, [.connected, .connected])
        world.clock.advance(by: .seconds(1))
        await eventually("task ended") { world.background.ends == 1 }
        statuses = await world.registry.snapshot().sessions.map(\.status)
        let marks = await world.registry.snapshot().sessions.map(\.reconnectOnForeground)
        let ended = await world.ensurer.ended
        XCTAssertEqual(statuses, [.disconnected, .disconnected])
        XCTAssertEqual(ended, [ids[1], ids[0]], "the session in scope first")
        XCTAssertEqual(marks, [false, true], "only what was kept comes back by itself")
    }

    func testAReturnBeforeTheTimeEndsKeepsEveryConnection() async {
        let (world, ids) = await connected(2)
        await world.registry.phaseChanged(.background)
        await world.registry.phaseChanged(.inactive)
        await world.registry.phaseChanged(.active)
        await eventually("checked") { await returnCalls(world).count == 1 }
        await settle()
        world.clock.advance(by: .seconds(60))
        await settle()
        let sessions = await world.registry.snapshot().sessions
        let front = await modes(world, ids)
        let checks = await returns(world)
        XCTAssertEqual(sessions.map(\.status), [.connected, .connected])
        XCTAssertEqual(front, [.live, .live])
        XCTAssertEqual(world.background.ends, 1)
        XCTAssertEqual(world.sources.count, 2, "a connection that answers keeps its source")
        XCTAssertEqual(checks.map(\.id), [ids[1]], "the session in front is checked through the one connect path")
        XCTAssertEqual(checks.map(\.intent), [.silent])
    }

    func testAReturnReconnectsTheMarkedSessionsOnceWithoutPrompting() async {
        let (world, ids) = await connected(2, settings: BackgroundKeepAliveSettings(scope: .all))
        await world.registry.phaseChanged(.background)
        world.background.expire()
        await eventually("task ended") { world.background.ends == 1 }
        await world.registry.phaseChanged(.active)
        await eventually("back") { await world.registry.snapshot().sessions.allSatisfy(\.isConnected) }
        var calls = await returns(world)
        XCTAssertEqual(Set(calls.map(\.id)), Set(ids))
        XCTAssertEqual(calls.map(\.intent), [.silent, .silent])
        await world.registry.phaseChanged(.inactive)
        await world.registry.phaseChanged(.active)
        await settle()
        calls = await returns(world)
        let marks = await world.registry.snapshot().sessions.map(\.reconnectOnForeground)
        XCTAssertEqual(calls.count, 2, "once per return")
        XCTAssertEqual(marks, [false, false])
        XCTAssertEqual(world.sources.count, 4)
    }

    func testAConnectionLostInTheBackgroundReconnectsOnReturn() async {
        let (world, ids) = await connected(1)
        await world.registry.phaseChanged(.background)
        world.sources.last(ids[0])?.end(.disconnected)
        await eventually("lost") { await world.session(ids[0]).reconnectOnForeground }
        let lost = await world.session(ids[0])
        XCTAssertEqual(lost.status, .disconnected)
        await world.registry.phaseChanged(.active)
        await eventually("back") { await world.session(ids[0]).isConnected }
        let calls = await returns(world)
        XCTAssertEqual(calls.map(\.intent), [.silent])
        XCTAssertEqual(world.sources.count, 2)
    }

    func testAConnectionLossJustAfterTheReturnReconnectsOnce() async {
        let (world, ids) = await connected(1)
        await world.registry.phaseChanged(.background)
        await world.registry.phaseChanged(.active)
        await eventually("checked") { await returnCalls(world).count == 1 }
        await settle()
        world.sources.last(ids[0])?.end(.disconnected)
        await eventually("reconnected") { world.sources.count == 2 }
        await eventually("connected") { await world.session(ids[0]).isConnected }
        world.sources.last(ids[0])?.end(.disconnected)
        await eventually("dropped") { await world.session(ids[0]).status == .disconnected }
        await settle()
        var calls = await returns(world)
        XCTAssertEqual(calls.count, 2, "the check and one reconnect")
        XCTAssertEqual(world.sources.count, 2)

        let (late, lateIDs) = await connected(1)
        await late.registry.phaseChanged(.background)
        await late.registry.phaseChanged(.active)
        await eventually("checked") { await returnCalls(late).count == 1 }
        await settle()
        late.clock.advance(by: .seconds(4))
        late.sources.last(lateIDs[0])?.end(.disconnected)
        await eventually("dropped") { await late.session(lateIDs[0]).status == .disconnected }
        await settle()
        calls = await returns(late)
        XCTAssertEqual(calls.count, 1, "after the window a loss is an ordinary loss")
    }

    func testLegacyPreferenceDefaultsOnAndExplicitOffStopsTheReturnRecovery() async throws {
        let legacy = try JSONDecoder().decode(BackgroundKeepAliveSettings.self, from: Data("{}".utf8))
        let off = try JSONDecoder().decode(
            BackgroundKeepAliveSettings.self, from: Data(#"{"reconnectOnReturn":false}"#.utf8))
        XCTAssertTrue(legacy.reconnectOnReturn)
        XCTAssertFalse(off.reconnectOnReturn)
        let (world, ids) = await connected(1, settings: off)
        await world.registry.phaseChanged(.background)
        world.background.expire()
        await eventually("task ended") { world.background.ends == 1 }
        await world.registry.phaseChanged(.active)
        await settle()
        let session = await world.session(ids[0])
        let calls = await returns(world)
        XCTAssertEqual(calls, [])
        XCTAssertEqual(session.status, .disconnected)
        XCTAssertFalse(session.reconnectOnForeground)
        await world.registry.focus(ids[0])
        let focused = await world.session(ids[0])
        XCTAssertTrue(focused.isConnected, "the person still brings it back")
    }

    func testAReturnRecoveryInFlightIsDroppedWhenItsGroundChanges() async {
        for change in ["background", "servers", "off"] {
            let (world, ids) = await connected(1)
            await world.registry.phaseChanged(.background)
            world.sources.last(ids[0])?.end(.disconnected)
            await eventually("lost") { await world.session(ids[0]).reconnectOnForeground }
            await world.ensurer.gate("shell")
            await world.registry.phaseChanged(.active)
            await eventually("dialling") { await world.ensurer.waitingCount("shell") == 1 }
            switch change {
            case "background": await world.registry.phaseChanged(.background)
            case "servers": await world.registry.serversChanged()
            default:
                world.settings.set(BackgroundKeepAliveSettings(reconnectOnReturn: false))
                await world.registry.settingsChanged()
            }
            await world.ensurer.release("shell")
            await eventually("closed \(change)") { await world.ensurer.closedConnections() == 1 }
            await settle()
            let session = await world.session(ids[0])
            XCTAssertEqual(session.status, .disconnected, change)
            XCTAssertEqual(world.sources.count, 1, "nothing late is installed: \(change)")
            XCTAssertEqual(session.reconnectOnForeground, change == "background", change)
        }
    }

    func testAnotherSessionInFrontEndsTheReturnWindow() async {
        let (world, ids) = await connected(2)
        await world.registry.phaseChanged(.background)
        await world.registry.phaseChanged(.active)
        await eventually("checked") { await returnCalls(world).count == 1 }
        await settle()
        await world.registry.focus(ids[0])
        world.sources.last(ids[1])?.end(.disconnected)
        await eventually("dropped") { await world.session(ids[1]).status == .disconnected }
        await settle()
        let calls = await returns(world)
        XCTAssertEqual(calls.count, 1, "a session that is not in front does not reconnect by itself")
    }

    func testThePasswordIsNotAskedWhileTheAppIsNotInFront() async {
        let (world, _) = await connected(0)
        await world.registry.phaseChanged(.background)
        let opened = await world.open(World.prod, tmux("agents"), entry: .tap)
        var calls = await world.ensurer.calls
        XCTAssertEqual(calls, [], "nothing connects, so nothing can ask")
        XCTAssertEqual(opened.status, .disconnected)
        await world.registry.phaseChanged(.inactive)
        await settle()
        calls = await world.ensurer.calls
        XCTAssertEqual(calls, [])
        await world.registry.phaseChanged(.active)
        await eventually("connected") { await world.session(opened.id).isConnected }
        calls = await world.ensurer.calls
        XCTAssertEqual(calls.map(\.entry), [.tap])
        XCTAssertEqual(calls.map(\.intent), [.interactive], "the tap is the person's and may ask once the app is in front")
    }

    func testAConnectInFlightIsStoppedByTheBackgroundAndRunsAgainOnReturn() async {
        let (world, _) = await connected(0)
        let session = await world.open(World.prod, tmux("work"), entry: .tap, focus: false)
        await world.ensurer.gate("work")
        let connecting = Task { await world.registry.retry(session.id) }
        await eventually("dialling") { await world.ensurer.waitingCount("work") == 1 }
        await world.registry.phaseChanged(.background)
        var now = await world.session(session.id)
        XCTAssertEqual(now.status, .disconnected)
        XCTAssertTrue(now.reconnectOnForeground)
        await world.ensurer.release("work", .held(.background))
        await connecting.value
        await world.ensurer.ungate("work")
        await world.registry.phaseChanged(.active)
        await eventually("connected") { await world.session(session.id).isConnected }
        now = await world.session(session.id)
        let last = await world.ensurer.calls.last
        XCTAssertEqual(last?.entry, .foreground)
        XCTAssertEqual(last?.intent, .silent)
        XCTAssertEqual(now.target?.name, "work")
    }

    func testNoBackgroundTimeFromTheSystemDisconnectsAtOnce() async {
        let (world, ids) = await connected(1)
        world.background.refuse()
        await world.registry.phaseChanged(.background)
        let session = await world.session(ids[0])
        XCTAssertEqual(session.status, .disconnected)
        XCTAssertTrue(session.reconnectOnForeground)
        XCTAssertEqual(world.background.begins, 1)
        XCTAssertEqual(world.background.ends, 0)
    }

    func testTheAppRecordsOneLaunchPerProcessAfterTheKeptTraceLoads() async {
        let layout = TerminalWorkspaceLayout(
            tabs: [TerminalWorkspaceTabState(id: "a", serverId: "production", title: "Production")], activeSessionId: "a")
        let world = World(layout: layout)
        await world.registry.start()
        await world.registry.start()
        let session = await world.session("a")
        let calls = await world.ensurer.calls
        XCTAssertEqual(world.traceLifecycle.events, ["load", "launch"])
        XCTAssertTrue(session.isConnected, "the last session is restored (U4)")
        XCTAssertEqual(calls.map(\.entry), [.restore])
        XCTAssertEqual(calls.map(\.intent), [.silent])
    }

    /// #716: the launch loads the open sessions without connecting, so Home renders before the restore connect, which
    /// waits for an unknown entitlement; `connectRestored` connects the one in front afterwards.
    func testStartWithoutConnectLoadsTheTabsAndLeavesTheRestoreConnectForLater() async {
        var tab = TerminalWorkspaceTabState(id: "a", serverId: "production", title: "Production")
        tab.remoteTarget = tmux("work")
        let world = World(layout: TerminalWorkspaceLayout(tabs: [tab], activeSessionId: "a"), access: .unknown)
        await world.registry.start(connectRestored: false)
        let calls = await world.ensurer.calls
        XCTAssertTrue(calls.isEmpty, "no connect before Home renders")
        let titles = await world.titles()
        XCTAssertEqual(titles, ["Production"])
        XCTAssertEqual(world.traceLifecycle.events, ["load", "launch"])
        world.access.set(.yes)
        await world.registry.connectRestored()
        let after = await world.ensurer.calls
        XCTAssertEqual(after.map(\.entry), [.restore])
        XCTAssertEqual(after.map(\.intent), [.silent])
    }

    func testStartWatchesTheEntitlementAndGivesTargetsBack() async {
        var fallen = TerminalWorkspaceTabState(id: "fallen", serverId: "production", title: "Production #2")
        fallen.formerTitle = "agents"
        fallen.formerTarget = tmux("agents")
        fallen.formerCause = "pro_required"
        let layout = TerminalWorkspaceLayout(
            tabs: [TerminalWorkspaceTabState(id: "a", serverId: "production", title: "Production"), fallen],
            activeSessionId: "a")
        let world = World(layout: layout, access: .unknown)
        await world.registry.start()
        world.access.set(.yes)
        await eventually("given back") { await world.session("fallen").target?.name == "agents" }
        let session = await world.session("fallen")
        XCTAssertEqual(session.title, "agents")
    }

    func testRunFollowsTheOnePhaseSource() async {
        let (world, _) = await connected(1)
        let phases = ManualLifecyclePhaseSource(.active)
        let running = Task { await world.registry.run(phases) }
        await settle()
        phases.set(.inactive)
        phases.set(.background)
        await eventually("background") { world.traceLifecycle.flushes == 1 }
        phases.set(.inactive)
        phases.set(.active)
        await eventually("front") { world.background.ends == 1 }
        phases.set(.background)
        await eventually("background again") { world.traceLifecycle.flushes == 2 }
        running.cancel()
    }
}

private func returnCalls(_ world: World) async -> [SeenEnsure] {
    await world.ensurer.calls.filter { $0.entry == .foreground }
}
