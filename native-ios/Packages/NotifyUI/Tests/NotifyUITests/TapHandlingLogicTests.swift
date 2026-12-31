import Foundation
import Inventory
import NotifyUI
import ShinModels
import ShinRouting
import XCTest

@MainActor
final class TapHandlingLogicTests: XCTestCase {
    private func routeContext() -> AgentRouteContext {
        AgentRouteContext(
            title: "验证移动端", session: "term", thread: "thread1", route: "event1",
            binary: String(repeating: "a", count: 64), preview: "one\ntwo", multiplexer: "tmux")
    }

    private func tap(_ context: AgentRouteContext?) -> PushTap {
        PushTap(hostId: "host", eventId: "event1", status: "attention", context: context)
    }

    private func target(_ event: String, session: String = "term") -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .tmux, name: session, notificationEvent: event,
            notificationBinary: String(repeating: "a", count: 64))
    }

    // NR-67 criterion 1 (case A): the target session is already open on its
    // route pane -> reuse that tab, never a second one.
    func testTapReusesTabAlreadyOnRoutePane() async {
        let ctx = routeContext()
        var destinations: [RouteDestination] = []
        let coordinator = NotificationTapCoordinator(
            snapshot: {
                RoutingSnapshot(servers: ["host"], tabs: [
                    RouteTab(id: "tab-1", hostId: "host", target: self.target("other-event"), connected: true),
                ], frontTabId: "tab-1")
            },
            onDestination: { destinations.append($0) })
        let dest = await coordinator.handle(tap(ctx))
        XCTAssertEqual(dest, .reuseTab(hostId: "host", tabId: "tab-1", reason: .decideFrontRoute))
        XCTAssertEqual(destinations, [dest])
    }

    // NR-67 criterion 1 (case B): a Live Activity tap whose tab already
    // carries this event -> that tab comes forward.
    func testLiveActivityTapReusesTabWithSameEvent() async {
        let ctx = routeContext()
        var tap = tap(ctx)
        tap.liveActivity = true
        let coordinator = NotificationTapCoordinator(
            snapshot: {
                RoutingSnapshot(servers: ["host"], tabs: [
                    RouteTab(id: "tab-9", hostId: "host", target: self.target("event1"), connected: true),
                ], frontTabId: "tab-9")
            },
            onDestination: { _ in })
        let dest = await coordinator.handle(tap)
        XCTAssertEqual(dest, .reuseTab(hostId: "host", tabId: "tab-9", reason: .decideFrontRoute))
    }

    // NR-67 criterion 1: the session is gone -> ShinRouting's fallback, the
    // host list with the one line only a host answer earns.
    func testMissingSessionFallsBackToListWithNote() async {
        let ctx = routeContext()
        let coordinator = NotificationTapCoordinator(
            snapshot: { RoutingSnapshot(servers: ["host"]) },
            onDestination: { _ in })
        let dest = await coordinator.handle(tap(ctx), sessionAlive: false)
        guard case let .serverList(spec) = dest else {
            return XCTFail("expected serverList, got \(dest)")
        }
        XCTAssertEqual(spec.note, taskSessionGone)
        XCTAssertFalse(spec.unreachable)
    }

    // Unreachable is not gone: no note, the list still opens.
    func testUnreachableSessionFallsBackWithoutNote() async {
        let ctx = routeContext()
        let coordinator = NotificationTapCoordinator(
            snapshot: { RoutingSnapshot(servers: ["host"]) },
            onDestination: { _ in })
        let dest = await coordinator.handle(tap(ctx), sessionAlive: false, unreachable: true)
        guard case let .serverList(spec) = dest else {
            return XCTFail("expected serverList, got \(dest)")
        }
        XCTAssertNil(spec.note)
        XCTAssertTrue(spec.unreachable)
    }

    // Dart (task_push_dialog): a new tap replaces the old one, and a host
    // that is no longer saved cannot open a terminal.
    func testNewTapForMissingHostCannotOpenTerminal() async {
        let ctx = routeContext()
        var destinations: [RouteDestination] = []
        let coordinator = NotificationTapCoordinator(
            snapshot: { RoutingSnapshot(servers: ["host"]) },
            onDestination: { destinations.append($0) })
        _ = await coordinator.handle(tap(ctx))
        var missing = tap(ctx)
        missing.hostId = "missing"
        let dest = await coordinator.handle(missing)
        XCTAssertEqual(dest, .home(.hostRemoved))
        XCTAssertEqual(destinations.count, 2, "each tap decides once; the new tap stands")
        XCTAssertEqual(destinations.last, dest)
    }

    // NR-67 criterion 1: a question tap landing on the agent's pane presents
    // the panel once; one landing on the list does not.
    func testQuestionTapOnPanePresentsPanelOnce() async {
        let ctx = routeContext()
        let question = TaskQuestion(text: "Continue?", options: ["Yes", "No"])
        var presented: [TaskQuestion] = []
        let tab = target("event1")
        let coordinator = NotificationTapCoordinator(
            snapshot: {
                RoutingSnapshot(servers: ["host"], tabs: [
                    RouteTab(id: "tab-1", hostId: "host", target: tab, connected: true),
                ], frontTabId: "tab-1")
            },
            onDestination: { _ in },
            onQuestion: { q, _ in presented.append(q) })
        var live = tap(ctx)
        live.liveActivity = true
        _ = await coordinator.handle(live, question: question)
        XCTAssertEqual(presented, [question])

        let gone = NotificationTapCoordinator(
            snapshot: { RoutingSnapshot(servers: ["host"]) },
            onDestination: { _ in },
            onQuestion: { q, _ in presented.append(q) })
        _ = await coordinator2(gone, tap: tap(ctx), question: question)
        XCTAssertEqual(presented, [question], "no second presentation for a gone session")
    }

    private func coordinator2(_ c: NotificationTapCoordinator, tap: PushTap, question: TaskQuestion) async -> RouteDestination {
        await c.handle(tap, question: question, sessionAlive: false)
    }

    // NR-67 criterion 1: foreground banner suppressed for the viewed
    // session only.
    func testForegroundBannerSuppressedForViewedSessionOnly() {
        let ctx = routeContext()
        let viewed = ViewedSession(hostId: "host", sessionKey: "sess-key-1")
        var sameTap = tap(ctx)
        sameTap.session = "sess-key-1"
        XCTAssertFalse(decideForegroundPresentation(tap: sameTap, viewed: viewed).showsBanner)

        sameTap.session = "other-key"
        XCTAssertTrue(decideForegroundPresentation(tap: sameTap, viewed: viewed).showsBanner)

        XCTAssertTrue(decideForegroundPresentation(tap: sameTap, viewed: nil).showsBanner)

        var otherHost = tap(ctx)
        otherHost.hostId = "other-host"
        otherHost.session = "sess-key-1"
        XCTAssertTrue(decideForegroundPresentation(tap: otherHost, viewed: viewed).showsBanner)
    }

    // The route event and the pane also identify the viewed session when
    // the push carries no hashed session key.
    func testForegroundSuppressionByRouteAndPane() {
        let ctx = routeContext()
        let byRoute = ViewedSession(hostId: "host", routeEvent: "event1")
        XCTAssertFalse(decideForegroundPresentation(tap: tap(ctx), viewed: byRoute).showsBanner)

        let byPane = ViewedSession(hostId: "host", paneKey: "tmux:term")
        XCTAssertFalse(decideForegroundPresentation(tap: tap(ctx), viewed: byPane).showsBanner)

        let otherPane = ViewedSession(hostId: "host", paneKey: "tmux:elsewhere")
        XCTAssertTrue(decideForegroundPresentation(tap: tap(ctx), viewed: otherPane).showsBanner)
    }
}
