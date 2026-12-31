import Foundation
import ShinModels
import XCTest
@testable import ShinRouting

/// Port of flutter_test/task_tap_decision_test.dart: every row is a tap the app can receive, and every row names one
/// destination. Cold and warm launches hand the same tap data over, so the decision has no cold-start input at all.
final class TapDecisionTests: XCTestCase {
    struct Row {
        var why: String
        var tap: [String: Any]
        var expect: DestinationKind
        var opens: [String: Any]? = TapFixtures.tappedRoute
        var sessionAlive = true
        var hostKnown = true
        var note: String?
        var openTabs: [OpenHostTab] = []
        var expectTab: String?
    }

    static var rows: [Row] {
        typealias F = TapFixtures
        return [
            Row(why: "live activity, routed, session open", tap: F.relayActivity, expect: .attach),
            Row(why: "live activity, routed, session gone", tap: F.relayActivity, expect: .serverList,
                sessionAlive: false, note: taskSessionGone),
            Row(why: "live activity, envelope will not open", tap: F.relayActivity, expect: .serverList, opens: nil),
            Row(why: "live activity, broken route, hostRef left", tap: F.tap(liveActivity: true, hostRef: F.hostRef),
                expect: .serverList, opens: nil),
            Row(why: "live activity, relay event with no route (old relay)",
                tap: F.tap(liveActivity: true, eventId: "sealed-route", route: F.envelope, hostRef: F.hostRef),
                expect: .serverList, opens: ["version": 1, "multiplexer": "rex", "route": "route_event"]),
            Row(why: "live activity, started by push-to-start (no route)", tap: F.autoStarted, expect: .serverList),
            Row(why: "live activity, started locally, waiting (no route, no hostRef)", tap: F.localWaiting,
                expect: .serverList),
            Row(why: "live activity, host removed", tap: F.localWaiting, expect: .home, hostKnown: false),
            Row(why: "live activity, no route, the host tab is in front", tap: F.localWaiting, expect: .reuseTab,
                openTabs: [OpenHostTab(tabId: "tab-front", isFront: true)], expectTab: "tab-front"),
            Row(why: "live activity, no route, the most recent tab is not in front", tap: F.autoStarted,
                expect: .reuseTab, openTabs: [OpenHostTab(tabId: "tab-recent")], expectTab: "tab-recent"),
            Row(why: "live activity, no route, only a closed tab: the list", tap: F.localWaiting, expect: .serverList,
                openTabs: [OpenHostTab(tabId: "tab-closed", connected: false)]),
            Row(why: "live activity, routed, the route is already open in a tab", tap: F.relayActivity,
                expect: .reuseTab,
                openTabs: [OpenHostTab(tabId: "tab-other"), OpenHostTab(tabId: "tab-route", isRoute: true)],
                expectTab: "tab-route"),
            Row(why: "private notification, NSE route opened", tap: F.privateNotification, expect: .attach),
            Row(why: "private notification, NSE route unusable",
                tap: F.tap(hostRef: F.hostRef,
                           contextJSON: "{\"version\":1,\"multiplexer\":\"hc\",\"session\":\"t1jv\",\"route\":\"bad value\"}"),
                expect: .serverList),
            Row(why: "private notification, route gone from the host", tap: F.privateNotification,
                expect: .serverList, sessionAlive: false, note: taskSessionGone),
            Row(why: "plaintext notification with a context", tap: F.plainNotification, expect: .attach),
            Row(why: "plaintext notification with a context, session gone", tap: F.plainNotification,
                expect: .serverList, sessionAlive: false, note: taskSessionGone),
            Row(why: "plaintext notification without a context: Home with its reason",
                tap: F.plainNotificationNoContext, expect: .home),
            Row(why: "legacy tap with no routing data: Home with its reason",
                tap: ["version": 1, "hostId": "host", "eventId": "event", "status": "completed"], expect: .home),
            Row(why: "notification for a removed host", tap: F.plainNotification, expect: .home, hostKnown: false),
        ]
    }

    static func decide(_ row: Row) async -> RouteDestination {
        let tap = PushTap.parse(row.tap)!
        let plan = await planTap(tap, openRoute: TapFixtures.opener(row.opens))
        return decideTap(
            tap, plan: plan, sessionAlive: row.sessionAlive, hostKnown: row.hostKnown, openTabs: row.openTabs
        )
    }

    func testEveryDecisionTableRowNamesOneDestination() async {
        for row in Self.rows {
            let first = await Self.decide(row)
            let again = await Self.decide(row)
            XCTAssertEqual(first, again, "\(row.why): a cold launch hands over the same data, same destination")
            XCTAssertEqual(first.kind, row.expect, row.why)
            switch first.kind {
            case .attach:
                XCTAssertNotNil(first.route, row.why)
                XCTAssertNil(first.note, "an opened session shows no list note")
            case .reuseTab:
                XCTAssertEqual(first.tabId, row.expectTab, "\(row.why): the tab to bring forward")
                XCTAssertNil(first.route, "a front tab opens no pane and no picker")
                XCTAssertNil(first.note)
            case .serverList:
                XCTAssertNil(first.route, "a list never opens a pane")
                XCTAssertEqual(first.note, row.note, "\(row.why): only a host answer may add a line")
            case .home:
                XCTAssertNil(first.route)
            }
        }
    }

    func testLiveActivityTapNeverPromptsOrOpensANewShell() async {
        for row in Self.rows where (row.tap["source"] as? String) == "liveActivity" {
            let destination = await Self.decide(row)
            switch destination {
            case .attach, .reuseTab, .serverList: break
            case let .home(reason):
                XCTAssertEqual(reason, .hostRemoved, "\(row.why): an activity is never asked about")
            }
        }
    }

    func testOpenedRouteNamesItsPaneAndMultiplexer() async {
        let destination = await Self.decide(Self.rows[0])
        XCTAssertEqual(destination.route?.multiplexer, "hc")
        XCTAssertEqual(destination.route?.session, "t1jv")
        XCTAssertEqual(destination.route?.route, "route_event")
    }

    func testLostTaskListsItsOwnKindFirst() async {
        let destination = await Self.decide(Self.rows[1])
        XCTAssertEqual(destination.prefer, .hc)
        XCTAssertEqual(destination.note, taskSessionGone)
    }

    func testActivityWithNoRouteShowsTheListAndSaysNothing() async {
        let destination = await Self.decide(Self.rows[6])
        XCTAssertNil(destination.prefer, "nothing names a multiplexer")
        XCTAssertNil(destination.note, "the list of that host's sessions explains itself")
    }

    func testOnlyAHostAnswerMakesTheListAProofD4() async {
        let unreachable = await ColdHost(.timeout).openOnColdStart(TapFixtures.relayActivity)
        XCTAssertNil(unreachable.destination.note)
        XCTAssertTrue(unreachable.destination.unreachable)
        let gone = await ColdHost(.notFound).openOnColdStart(TapFixtures.relayActivity)
        XCTAssertEqual(gone.destination.note, taskSessionGone)
        XCTAssertFalse(gone.destination.unreachable)
    }

    func testRemovedHostIsIgnoredWithNothingToOpen() async {
        let destination = await Self.decide(Self.rows[7])
        XCTAssertNil(destination.route)
        XCTAssertNil(destination.note)
        XCTAssertEqual(destination, .home(.hostRemoved))
    }

    func testTapOnTheActivityTheAppStartedOpensTheSessionList() {
        let tap = PushTap.parse(TapFixtures.localWaiting)!
        let snapshot = RoutingSnapshot(servers: ["host"])
        XCTAssertEqual(ShinRouting.decide(tap, plan: nil, in: snapshot), .serverList(ServerListSpec(hostId: "host")))
    }

    func testActivityTapOnALiveTabBringsItForwardNoList() {
        let tap = PushTap.parse(TapFixtures.localWaiting)!
        let tab = RouteTab(id: "tab-live", hostId: "host", target: RemoteSessionTarget(manager: .tmux, name: "s"),
                           connected: true)
        let snapshot = RoutingSnapshot(servers: ["host"], tabs: [tab], frontTabId: "tab-live")
        XCTAssertEqual(ShinRouting.decide(tap, plan: nil, in: snapshot),
                       .reuseTab(hostId: "host", tabId: "tab-live", reason: .decideFrontLive))
    }

    func testColdStartTransportTableOneRetryOneWait() async {
        let rows: [(ColdHost.Transport, DestinationKind, String?)] = [
            (.ready, .attach, nil),
            (.comesUpWhileWaiting, .attach, nil),
            (.notFound, .serverList, taskSessionGone),
            (.timeout, .serverList, nil),
            (.auth, .serverList, nil),
        ]
        for (transport, kind, note) in rows {
            let host = ColdHost(transport)
            let result = await host.openOnColdStart(TapFixtures.relayActivity)
            XCTAssertEqual(result.destination.kind, kind, "\(transport)")
            XCTAssertEqual(result.destination.note, note, "\(transport)")
            XCTAssertLessThanOrEqual(host.opens, 2, "one retry at most")
            XCTAssertLessThanOrEqual(host.waits, 1, "one bounded wait for the host")
        }
    }

    func testActivityTheAppStartedBehavesTheSameWay() async {
        let result = await ColdHost(.comesUpWhileWaiting).openOnColdStart(TapFixtures.localWaiting)
        XCTAssertEqual(result.destination.kind, .serverList)
        XCTAssertNil(result.destination.note)
    }
}

/// The host of the T6 table: answers per transport.
final class ColdHost: @unchecked Sendable {
    enum Transport { case ready, comesUpWhileWaiting, timeout, notFound, auth }
    let transport: Transport
    var opens = 0
    var waits = 0

    init(_ transport: Transport) { self.transport = transport }

    func reachable() async -> Bool {
        waits += 1
        return transport == .comesUpWhileWaiting
    }

    func open(_ target: RemoteSessionTarget) async throws -> String {
        opens += 1
        switch transport {
        case .ready: return "tab:\(target.name)"
        case .comesUpWhileWaiting:
            if opens == 1 { throw SocketFailure() }
            return "tab:\(target.name)"
        case .timeout: throw SocketFailure()
        case .auth: throw OpenFailure.unreachable
        case .notFound: throw OpenFailure.notFound
        }
    }

    func openOnColdStart(_ raw: [String: Any]) async -> TapOpenResult<String> {
        let tap = PushTap.parse(raw)!
        let plan = await planTap(tap, openRoute: TapFixtures.opener(TapFixtures.tappedRoute))
        return await openTappedSession(
            tap: tap, plan: plan, open: { try await self.open($0) }, awaitReachable: { await self.reachable() }
        )
    }
}
