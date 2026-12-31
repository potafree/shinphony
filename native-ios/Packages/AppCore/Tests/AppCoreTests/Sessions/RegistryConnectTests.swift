@testable import AppCore
import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinModels
import ShinTrace
import XCTest

final class RegistryConnectTests: XCTestCase {
    private func restored(
        _ tabs: [TerminalWorkspaceTabState], access: Tri = .yes, policy: SessionPolicy = SessionPolicy()
    ) async -> World {
        let host = ServerProfile(id: "demo-host", name: "demo-host", host: "example.test", port: 22, username: "user")
        let world = World(
            servers: [host], layout: TerminalWorkspaceLayout(tabs: tabs, activeSessionId: tabs.first?.id),
            access: access, policy: policy)
        _ = await world.registry.restore(connect: false)
        return world
    }

    private let agentTitle = "Claude Code — Shinphony"
    private func agentTarget(event: String? = nil) -> RemoteSessionTarget { hc(displayName: agentTitle, event: event) }
    private func tab(_ id: String, title: String = "demo-host", target: RemoteSessionTarget? = nil) -> TerminalWorkspaceTabState {
        TerminalWorkspaceTabState(id: id, serverId: "demo-host", title: title, remoteTarget: target)
    }

    private func dropped(_ world: World) -> [[String: TraceValue]] { world.traced("connect.target_dropped").map(\.data) }
    private func waits(_ world: World) -> [[String: TraceValue]] { world.traced("connect.entitlement_wait").map(\.data) }

    func testEveryEntryConnectsThroughTheOneEnsurerWithItsIntent() async {
        let world = await restored([tab("a")])
        let registry = world.registry
        await registry.connectRestored()
        await registry.disconnect("a")
        await registry.retry("a")
        let behind = await world.open(World.prodLike, entry: .restore, focus: false)
        await registry.focus(behind.id)
        _ = await world.open(World.prodLike, hc("t9", created: 9), entry: .tap)
        world.sources.last("a")?.end(.disconnected)
        await eventually("a dropped") { await world.session("a").status == .disconnected }
        await registry.focus("a")
        let calls = await world.ensurer.calls
        XCTAssertEqual(calls.map(\.entry), [.restore, .retry, .switchTo, .tap, .switchTo])
        XCTAssertEqual(calls.map(\.intent), [.silent, .interactive, .interactive, .interactive, .interactive])
        XCTAssertEqual(Set(EnsureEntry.allCases.map(\.code)), ["return", "focus", "tap", "retry", "restore", "poll"])
    }

    func testAPushTargetWithNothingDurableRestoresAsAShellThatSaysWhatItWas() async {
        let pushed = RemoteSessionTarget(
            manager: .hc, name: "Task session", notificationEvent: "event-1",
            notificationBinary: String(repeating: "b", count: 64))
        let world = await restored([tab("pushed", title: agentTitle, target: pushed)])
        let session = await world.session("pushed")
        XCTAssertNil(session.target)
        XCTAssertEqual(session.title, "demo-host", "a plain shell is not named after an agent")
        XCTAssertEqual(session.formerTitle, agentTitle)
        XCTAssertEqual(dropped(world).count, 1)
        XCTAssertEqual(dropped(world).first?["cause"], .string("restored_push_target"))
        XCTAssertEqual(dropped(world).first?["push"], .bool(true))
        await world.registry.flushPersistence()
        let saved = await world.workspace.layout
        XCTAssertEqual(saved?.tabs.first?.formerTitle, agentTitle)
    }

    func testAPushTargetThatNamesAnHcTerminalKeepsItAcrossARestart() async {
        let world = await restored([tab("pushed", title: agentTitle, target: agentTarget(event: "event-1"))])
        let session = await world.session("pushed")
        XCTAssertEqual(session.target?.name, "t1zp")
        XCTAssertNil(session.target?.notificationEvent)
        XCTAssertEqual(session.title, agentTitle)
        XCTAssertEqual(dropped(world).count, 0)
    }

    func testOpeningTheTargetAgainReusesTheSessionThatLostIt() async {
        var fallen = tab("fallen")
        fallen.formerTitle = agentTitle
        fallen.formerTarget = agentTarget()
        let world = await restored([fallen])
        let session = await world.open(World.prodLike, agentTarget())
        let count = await world.registry.snapshot().sessions.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(session.id, "fallen")
        XCTAssertEqual(session.title, agentTitle)
        XCTAssertNil(session.formerTitle)
        XCTAssertEqual(session.target.map { SessionTargets.same($0, agentTarget()) }, true)
    }

    func testTheTargetDecisionDropsOnlyOnAKnownFreeTier() {
        XCTAssertEqual(TargetAccess.decide(.yes, waited: false), .attach)
        XCTAssertEqual(TargetAccess.decide(.no, waited: false), .drop)
        XCTAssertEqual(TargetAccess.decide(.unknown, waited: false), .wait)
        XCTAssertEqual(TargetAccess.decide(.unknown, waited: true), .attach)
        XCTAssertEqual(TargetAccess.decide(.no, waited: true), .drop)
        XCTAssertEqual(TargetAccess.decide(.yes, waited: true), .attach)
    }

    func testARestoredTargetWaitsForTheEntitlementAndAttachesWhenProArrives() async {
        let world = await restored([tab("agent", title: agentTitle, target: agentTarget())], access: .unknown)
        let connecting = Task { await world.registry.retry("agent") }
        await world.clock.waitForSleepers(1)
        let early = await world.ensurer.calls
        XCTAssertEqual(early, [], "no shell before the entitlement is known")
        XCTAssertEqual(dropped(world).count, 0)
        world.access.set(.yes)
        await connecting.value
        let session = await world.session("agent")
        XCTAssertEqual(session.status, .connected)
        XCTAssertEqual(dropped(world).count, 0, "never a plain shell")
        XCTAssertEqual(world.sources.attached.map { $0?.name }, ["t1zp"])
        XCTAssertEqual(session.target?.name, "t1zp")
        XCTAssertEqual(session.title, agentTitle)
        XCTAssertEqual(waits(world).map { $0["access"] }, [.string("yes")])
    }

    func testATargetStillNotKnownAfterTheBoundAttachesNeverDrops() async {
        let world = await restored(
            [tab("agent", title: agentTitle, target: agentTarget())], access: .unknown,
            policy: SessionPolicy(entitlementWait: .milliseconds(10)))
        await finish(world.clock) { await world.registry.retry("agent") }
        let session = await world.session("agent")
        XCTAssertEqual(session.status, .connected)
        XCTAssertEqual(dropped(world).count, 0)
        XCTAssertEqual(world.sources.attached.map { $0?.name }, ["t1zp"])
        XCTAssertEqual(waits(world).map { $0["access"] }, [.string("unknown")])
    }

    func testAKnownFreeTierDropsTheTargetAndProGivesItBack() async {
        let world = await restored([tab("agent", title: agentTitle, target: agentTarget())], access: .no)
        await world.registry.retry("agent")
        var session = await world.session("agent")
        XCTAssertEqual(dropped(world).map { $0["cause"] }, [.string("pro_required")])
        XCTAssertEqual(waits(world).count, 0, "a known answer needs no wait")
        XCTAssertNil(session.target)
        XCTAssertEqual(session.formerCause, "pro_required")
        await world.registry.flushPersistence()
        let saved = await world.workspace.layout
        XCTAssertEqual(saved?.tabs.first?.formerCause, "pro_required")
        XCTAssertEqual(session.status, .connected, "the plain shell is connected and the person's")
        await world.registry.accessChanged(.yes)
        session = await world.session("agent")
        XCTAssertNil(session.target)
        await world.registry.disconnect("agent")
        await world.registry.accessChanged(.no)
        await world.registry.accessChanged(.yes)
        session = await world.session("agent")
        XCTAssertEqual(session.target?.name, "t1zp")
        XCTAssertEqual(session.title, agentTitle)
        XCTAssertNil(session.formerCause)
    }

    func testSwitchingToASessionThatDroppedConnectsIt() async {
        let world = await restored([tab("a", title: agentTitle, target: agentTarget()), tab("b")])
        var a = await world.session("a"), b = await world.session("b")
        XCTAssertFalse(a.isConnected || b.isConnected)
        await world.registry.focus("b")
        b = await world.session("b")
        XCTAssertTrue(b.isConnected, "focus connects a dropped session, as Retry does")
        let first = await world.ensurer.calls.last
        XCTAssertEqual(first?.entry, .switchTo)
        await world.registry.focus("a")
        a = await world.session("a")
        XCTAssertTrue(a.isConnected)
        XCTAssertEqual(a.target?.name, "t1zp", "its target, not a plain shell")
        XCTAssertEqual(world.sources.attached.map { $0?.name }, [nil, "t1zp"])
    }

    func testASessionThePersonDisconnectedStaysDownOnFocusUntilRetry() async {
        let world = await restored([tab("a"), tab("b", title: "demo-host #2")])
        await world.registry.retry("a")
        var a = await world.session("a")
        XCTAssertTrue(a.isConnected)
        await world.registry.disconnect("a")
        await world.registry.focus("b")
        await world.registry.focus("a")
        a = await world.session("a")
        XCTAssertFalse(a.isConnected, "no surprise reconnect")
        XCTAssertTrue(a.userDisconnected)
        let held = await world.ensurer.calls.last
        XCTAssertEqual(held?.entry, .switchTo)
        let userDisconnects = await world.ensurer.disconnected
        XCTAssertEqual(userDisconnects, ["a"])
        await world.registry.retry("a")
        a = await world.session("a")
        XCTAssertTrue(a.isConnected)
        XCTAssertFalse(a.userDisconnected)
    }

    func testTheEnsureAnswerIsShownAsItIsForEveryEntry() async {
        let codes = EnsureEntry.allCases.map(\.code)
        XCTAssertEqual(codes, ["return", "focus", "tap", "retry", "restore", "poll"])
        let outcomes: [(EnsureOutcome, SessionStatus, SessionFailure?)] = [
            (.held(.background), .disconnected, nil),
            (.held(.userDisconnected), .disconnected, nil),
            (.needsUser(.jump(index: 0)), .needsUser(.jump(index: 0)), nil),
            (.cancelled, .disconnected, nil),
            (.targetGone(tmux("x")), .failed, .targetGone),
            (.failed(EnsureFailure(cause: .targetUnconfirmed, attach: nil, rounds: 3)), .failed, .targetUnconfirmed),
        ]
        for (outcome, status, failure) in outcomes {
            let world = await restored([tab("a", title: "work", target: tmux("work"))])
            await world.ensurer.script(outcome)
            await world.registry.retry("a")
            let session = await world.session("a")
            XCTAssertEqual(session.status, status)
            XCTAssertEqual(session.failure, failure)
            XCTAssertEqual(session.target?.name, "work", "the target is kept whatever the answer (M93)")
            XCTAssertEqual(world.sources.count, 0)
        }
    }

    func testATapOrAFocusMayPromptAndAReturnOrARestoreHolds() async {
        let world = await restored([tab("a"), tab("b", title: "demo-host #2")])
        await world.ensurer.script(.needsUser(.target), .needsUser(.target), .needsUser(.target))
        await world.registry.connectRestored()
        var a = await world.session("a")
        XCTAssertEqual(a.status, .needsUser(.target))
        await world.registry.focus("b")
        await world.registry.focus("a")
        a = await world.session("a")
        XCTAssertEqual(a.status, .needsUser(.target))
        _ = await world.registry.open(OpenRequest(serverID: "demo-host", target: nil, entry: .tap, focus: false))
        await world.registry.retry("a")
        a = await world.session("a")
        XCTAssertTrue(a.isConnected)
        let calls = await world.ensurer.calls.filter { $0.id == "a" }
        XCTAssertEqual(calls.map(\.intent), [.silent, .interactive, .interactive])
        XCTAssertEqual(calls.map(\.entry), [.restore, .switchTo, .retry])
    }

    func testEveryFailedConnectNamesACausePlainShellOrTarget() async {
        let refused = ConnectFailure(hop: .target, stage: .session, cause: .refused)
        for target in [nil, tmux("work")] {
            let world = await restored([tab("x", title: "x", target: target)])
            await world.ensurer.script(.failed(EnsureFailure(cause: .connect(refused), attach: target, rounds: 1)))
            await world.registry.retry("x")
            let session = await world.session("x")
            XCTAssertEqual(session.status, .failed)
            XCTAssertEqual(session.failure, .connect(refused))
        }
        let noKey = ServerProfile(
            id: "nokey", name: "nokey", host: "example.test", port: 22, username: "user", authMethod: .sshKey)
        let world = World(servers: [noKey])
        let session = await world.open(noKey, entry: .restore)
        XCTAssertEqual(session.status, .failed)
        XCTAssertEqual(session.failure, .identity(.targetKeyMissing(viaJump: false)))
        let calls = await world.ensurer.calls
        XCTAssertEqual(calls, [])
    }

    func testATargetSessionWhoseTargetIsGoneFailsAndKeepsItsTarget() async {
        let world = await restored([tab("agent", title: agentTitle, target: agentTarget())])
        await world.ensurer.script(.targetGone(agentTarget()))
        await world.registry.retry("agent")
        let session = await world.session("agent")
        XCTAssertEqual(session.status, .failed)
        XCTAssertEqual(session.failure, .targetGone)
        XCTAssertEqual(session.target?.name, "t1zp")
        XCTAssertEqual(session.title, agentTitle)
        XCTAssertEqual(world.sources.count, 0, "no replacement shell")
        XCTAssertEqual(dropped(world).count, 0)
    }

    func testNotificationRoutesAreOneShotAndLegacyTabsRestoreSafely() async {
        let event = tmux("term").with(event: "expired-event")
        let world = await restored([tab("legacy", title: "term", target: event)])
        var legacy = await world.session("legacy")
        XCTAssertNil(legacy.target)
        let behind = await world.open(World.prodLike, event, focus: false)
        await world.registry.flushPersistence()
        var saved = await world.workspace.layout
        XCTAssertEqual(saved?.tabs.allSatisfy { $0.remoteTarget == nil }, true, "a push event is never saved")
        let shown = await world.open(World.prodLike, event)
        XCTAssertEqual(shown.id, behind.id)
        var seen = await world.ensurer.calls.last
        XCTAssertEqual(seen?.attach?.notificationEvent, "expired-event")
        legacy = await world.session(shown.id)
        XCTAssertNil(legacy.target?.notificationEvent, "the push event is dropped, the session it attached is kept")
        XCTAssertEqual(legacy.target?.name, "term")

        await world.registry.disconnect(shown.id)
        await world.registry.retry(shown.id)
        seen = await world.ensurer.calls.last
        XCTAssertEqual(seen?.attach?.name, "term")
        XCTAssertNil(seen?.attach?.notificationEvent, "an ordinary reconnect never replays the event")
        legacy = await world.session(shown.id)
        XCTAssertEqual(legacy.status, .connected)

        await world.registry.disconnect(shown.id)
        let count = await world.registry.snapshot().sessions.count
        let again = await world.open(World.prodLike, event)
        seen = await world.ensurer.calls.last
        let after = await world.registry.snapshot().sessions.count
        XCTAssertEqual(again.id, shown.id, "the pane keeps its session")
        XCTAssertEqual(seen?.attach?.notificationEvent, "expired-event", "it attaches the event again")
        XCTAssertEqual(after, count)
        await world.registry.flushPersistence()
        saved = await world.workspace.layout
        XCTAssertEqual(saved?.tabs.count, 2)
    }

    func testConnectRetriesTransientShellStartupFailures() async {
        let world = await restored([tab("a")])
        let statuses = Log<SessionStatus>()
        let stream = await world.registry.updates()
        let reader = Task { for await snapshot in stream { statuses.add(snapshot.session("a")?.status ?? .failed) } }
        world.sources.failNext(2)
        await finish(world.clock) { await world.registry.retry("a") }
        let session = await world.session("a")
        let calls = await world.ensurer.calls.count
        XCTAssertEqual(session.status, .connected)
        XCTAssertEqual(world.sources.attemptCount, 3)
        XCTAssertEqual(calls, 3)
        await eventually("statuses") { statuses.values.last == .connected }
        XCTAssertTrue(statuses.values.contains(.reconnecting))
        let ended = await world.ensurer.ended
        XCTAssertEqual(ended, ["a", "a"], "a connection whose shell did not start is given back")
        reader.cancel()
    }

    func testConnectRejectsAShellThatNeverStarts() async {
        let world = await restored([tab("a")])
        world.sources.failNext(10)
        await finish(world.clock) { await world.registry.retry("a") }
        let session = await world.session("a")
        let closed = await world.ensurer.closedConnections()
        XCTAssertEqual(session.status, .failed)
        XCTAssertEqual(session.failure, .link)
        XCTAssertEqual(world.sources.attemptCount, 3)
        XCTAssertEqual(closed, 3)
        let linked = await world.registry.terminal(of: "a") as? LiveSession
        let hasLink = await linked?.hasLink
        XCTAssertEqual(hasLink, false)
    }

    func testAnActiveTransportCloseMarksTheSessionDisconnected() async {
        let world = await restored([tab("a")])
        await world.registry.retry("a")
        world.sources.last("a")?.end(.disconnected)
        await eventually("disconnected") { await world.session("a").status == .disconnected }
        let session = await world.session("a")
        let ended = await world.ensurer.ended
        XCTAssertNil(session.failure)
        XCTAssertFalse(session.userDisconnected)
        XCTAssertEqual(ended, ["a"])
        XCTAssertNil(world.sources.last("a")?.onOutput)
    }

    func testDisconnectClearsStaleTerminalTransportCallbacks() async {
        let world = await restored([tab("a")])
        await world.registry.retry("a")
        let terminal = await world.registry.terminal(of: "a")
        let source = world.sources.last("a")
        await terminal?.send("before\r")
        await terminal?.resize(columns: 100, rows: 40)
        await (terminal as? LiveSession)?.flushInput()
        await world.registry.disconnect("a")
        await terminal?.send("after\r")
        await terminal?.resize(columns: 120, rows: 50)
        await (terminal as? LiveSession)?.flushInput()
        let session = await world.session("a")
        XCTAssertEqual(source?.sent, ["before\r"])
        XCTAssertEqual(source?.sizes, [TerminalSize(columns: 100, rows: 40)])
        XCTAssertNil(source?.onOutput)
        XCTAssertEqual(session.status, .disconnected)
        XCTAssertEqual(source?.stopCount, 1)
    }

    func testATapOnAConnectedSessionAsksTheEnsurerAndKeepsALiveSource() async {
        let world = await restored([tab("a", title: "work", target: tmux("work"))])
        await world.registry.retry("a")
        let first = world.sources.last("a")
        _ = await world.open(World.prodLike, tmux("work"), entry: .tap)
        XCTAssertEqual(world.sources.count, 1, "an answering connection keeps its source")
        XCTAssertEqual(first?.stopCount, 0)
        await world.ensurer.drop("a")
        _ = await world.open(World.prodLike, tmux("work"), entry: .tap)
        let calls = await world.ensurer.calls.map(\.entry)
        let session = await world.session("a")
        XCTAssertEqual(calls, [.retry, .tap, .tap])
        XCTAssertEqual(world.sources.count, 2, "a redialled connection gets a new source")
        XCTAssertEqual(first?.stopCount, 1)
        XCTAssertEqual(session.status, .connected)
    }

    func testALateConnectAfterTheSessionClosedInstallsNothingAndIsClosed() async {
        let world = await restored([tab("a", title: "work", target: tmux("work"))])
        await world.ensurer.gate("work")
        let connecting = Task { await world.registry.retry("a") }
        await eventually("dialling") { await world.ensurer.waitingCount("work") == 1 }
        await world.registry.close("a")
        await world.ensurer.release("work")
        await connecting.value
        let closed = await world.ensurer.closedConnections()
        let sessions = await world.registry.snapshot().sessions
        XCTAssertEqual(sessions, [])
        XCTAssertEqual(world.sources.count, 0)
        XCTAssertEqual(closed, 1)
    }

    func testALateConnectAfterADisconnectIsClosedAndNothingStaleAttaches() async {
        let world = await restored([tab("a", title: "work", target: tmux("work"))])
        await world.ensurer.gate("work")
        let connecting = Task { await world.registry.retry("a") }
        await eventually("dialling") { await world.ensurer.waitingCount("work") == 1 }
        await world.registry.disconnect("a")
        await world.ensurer.release("work")
        await connecting.value
        let closed = await world.ensurer.closedConnections()
        let session = await world.session("a")
        let linked = await (world.registry.terminal(of: "a") as? LiveSession)?.hasLink
        XCTAssertEqual(closed, 1, "what arrived late is closed")
        XCTAssertEqual(world.sources.count, 0)
        XCTAssertEqual(linked, false)
        XCTAssertEqual(session.status, .disconnected)
        XCTAssertTrue(session.userDisconnected)
        XCTAssertEqual(session.target?.name, "work")
    }

    func testTheTargetTheHostResolvedSurvivesTheConnect() async {
        let world = await restored([tab("a", title: "task", target: tmux("task"))])
        let concrete = RemoteSessionTarget(manager: .tmux, name: "task", sessionId: "$1", serverPid: 2, sessionCreated: 3)
        let connection = FakeChainConnection(plan: try! ConnectionPlan(profile: World.prodLike))
        await world.ensurer.script(.connected(EnsuredConnection(connection: connection, attach: concrete, reused: false)))
        await world.registry.retry("a")
        var session = await world.session("a")
        var closed = await connection.closed
        XCTAssertEqual(session.target?.identity, concrete.identity)
        XCTAssertTrue(session.isConnected)
        XCTAssertFalse(closed)
        XCTAssertEqual(world.sources.attached.map { $0?.identity }, [concrete.identity])
        await world.registry.flushPersistence()
        let saved = await world.workspace.layout
        XCTAssertEqual(saved?.tabs.first?.remoteTarget?.identity, concrete.identity)
        await world.registry.close("a")
        session = await world.session("a")
        closed = await connection.closed
        XCTAssertEqual(session.title, "<gone>")
    }

    func testTwoCallersShareOneConnectOfASession() async {
        let world = await restored([tab("a", title: "work", target: tmux("work"))])
        await world.ensurer.gate("work")
        let first = Task { await world.registry.retry("a") }
        await eventually("dialling") { await world.ensurer.waitingCount("work") == 1 }
        let second = Task { await world.registry.retry("a") }
        for _ in 0..<200 { await Task.yield() }
        await world.ensurer.release("work")
        await first.value
        await second.value
        let calls = await world.ensurer.calls.count
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(world.sources.count, 1)
    }

    func testTheRegistryReasonsAreInTheTraceList() {
        for reason in SessionTraceReason.allCases {
            XCTAssertNotNil(TapReason.lookup("\(reason.step.rawValue).\(reason.code)"), reason.rawValue)
        }
    }

    /// #896: On foreground return of a previously `.connected` session, a slow silent probe must transition out of
    /// stale `.connected` after a brief grace, `.needsUser` must clear `.connected` and detach the dead link, and an
    /// interactive tap must trigger an interactive connect.
    func testForegroundReturnSlowProbeAndNeedsUserTransitionOutOfConnectedAndAllowInteractiveTap() async {
        let world = await restored([tab("a", title: "work", target: tmux("work"))])
        await world.registry.retry("a")
        var session = await world.session("a")
        XCTAssertEqual(session.status, .connected)

        await world.registry.phaseChanged(.background)
        await world.ensurer.gate("work")
        await world.registry.phaseChanged(.active)
        await eventually("silent foreground probe started") { await world.ensurer.waitingCount("work") == 1 }

        // While the silent probe hangs past the brief grace, status must not remain fake-green `.connected`.
        world.clock.advance(by: .seconds(1))
        await eventually("left stale connected") { await world.session("a").status == .reconnecting }
        session = await world.session("a")
        XCTAssertEqual(session.status, .reconnecting)

        // When the silent foreground ensure ends in `.needsUser`, status moves to `.needsUser` and detaches.
        await world.ensurer.ungate("work")
        await world.ensurer.release("work", .needsUser(.target))
        await eventually("needsUser surfaced") { await world.session("a").status == .needsUser(.target) }
        let linked = await (world.registry.terminal(of: "a") as? LiveSession)?.hasLink
        XCTAssertEqual(linked, false)

        // An interactive tap triggers an interactive connect so Face ID can prompt and reconnect.
        _ = await world.open(World.prodLike, tmux("work"), entry: .tap)
        session = await world.session("a")
        XCTAssertEqual(session.status, .connected)
        let afterInitial = await world.ensurer.calls.dropFirst()
        XCTAssertEqual(afterInitial.map(\.intent), [.silent, .interactive])
        XCTAssertEqual(afterInitial.map(\.entry), [.foreground, .tap])
    }

    /// #896: An interactive tap/retry joining an in-flight silent foreground connect that ends in `.cancelled`
    /// (`.disconnected`) or `.needsUser` must retry interactively rather than silently returning.
    func testInteractiveConnectJoiningSilentFlightEndingDisconnectedOrNeedsUserRetriesInteractively() async {
        for silentResult in [EnsureOutcome.needsUser(.target), EnsureOutcome.cancelled, EnsureOutcome.held(.background)] {
            let world = await restored([tab("a", title: "work", target: tmux("work"))])
            await world.registry.retry("a")
            await world.registry.phaseChanged(.background)
            await world.ensurer.gate("work")
            await world.registry.phaseChanged(.active)
            await eventually("silent foreground started") { await world.ensurer.waitingCount("work") == 1 }

            let done = Once()
            let finishedFlag = Log<Bool>()
            let interactive = Task {
                await world.registry.retry("a")
                done.run { finishedFlag.add(true) }
            }
            for _ in 0..<200 { await Task.yield() }
            await world.ensurer.ungate("work")
            await world.ensurer.release("work", silentResult)
            for _ in 0..<100 where finishedFlag.values.isEmpty {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard !finishedFlag.values.isEmpty else {
                interactive.cancel()
                XCTFail("interactive retry hung/livelocked after silent flight returned \(silentResult)")
                continue
            }

            let session = await world.session("a")
            XCTAssertEqual(session.status, .connected, "interactive retry must recover after \(silentResult)")
            let afterInitial = await world.ensurer.calls.dropFirst()
            XCTAssertEqual(afterInitial.map(\.intent), [.silent, .interactive], "\(silentResult)")
            XCTAssertEqual(afterInitial.map(\.entry), [.foreground, .retry], "\(silentResult)")
        }
    }

    /// #896: An interactive tap/retry never sits stuck behind a cancelled/stale silent foreground flight.
    func testInteractiveRetryNeverSticksBehindStoppedSilentForegroundFlight() async {
        let world = await restored([tab("a", title: "work", target: tmux("work"))])
        await world.registry.retry("a")
        await world.registry.phaseChanged(.background)
        await world.ensurer.gate("work")
        await world.registry.phaseChanged(.active)
        await eventually("silent foreground started") { await world.ensurer.waitingCount("work") == 1 }

        // Stop the in-flight foreground recovery while its ensurer call is still parked.
        await world.registry.serversChanged()
        await world.ensurer.ungate("work")

        // Interactive retry must succeed immediately without waiting for the stale silent flight to exit.
        await world.registry.retry("a")
        let session = await world.session("a")
        XCTAssertEqual(session.status, .connected)
        let afterInitial = await world.ensurer.calls.dropFirst()
        XCTAssertEqual(afterInitial.map(\.intent), [.silent, .interactive])
        XCTAssertEqual(afterInitial.map(\.entry), [.foreground, .retry])

        // Releasing the stale silent flight later closes its late connection without disturbing the live session.
        await world.ensurer.release("work")
        await eventually("stale closed") { await world.ensurer.closedConnections() == 1 }
        let stillUp = await world.session("a")
        XCTAssertEqual(stillUp.status, .connected)
    }
}

extension World {
    static let prodLike = ServerProfile(id: "demo-host", name: "demo-host", host: "example.test", port: 22, username: "user")
}

extension RemoteSessionTarget {
    func with(event: String) -> RemoteSessionTarget {
        var copy = self
        copy.notificationEvent = event
        copy.notificationBinary = String(repeating: "a", count: 64)
        return copy
    }
}
