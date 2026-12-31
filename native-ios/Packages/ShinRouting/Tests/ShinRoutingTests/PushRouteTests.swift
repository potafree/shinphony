import Foundation
import Inventory
import ShinModels
import XCTest
@testable import ShinRouting

/// Port of flutter_test/task_push_route_test.dart (the logic cases; the two picker widget cases moved to NR-67).
final class PushRouteTests: XCTestCase {
    typealias F = TapFixtures

    static var hcRoute: [String: Any] {
        ["v": 1, "multiplexer": "hc", "session": "t1jv", "terminal": "t1jv-g0", "eventId": "route_event", "binary": F.binaryA]
    }

    static var tmuxRoute: [String: Any] {
        ["v": 1, "multiplexer": "tmux", "session": "shinphony", "pane": "%3", "eventId": "route_event"]
    }

    static func privateActivity(contextJSON: String? = nil, sealed: Bool = true, context: [String: Any]? = nil) -> PushTap {
        var value: [String: Any] = [
            "version": 1, "hostId": "host", "eventId": "route_event", "status": "attention", "source": "liveActivity",
            "hostRef": F.hostRef,
        ]
        if sealed { value["route"] = F.envelope }
        if let contextJSON { value["contextJSON"] = contextJSON }
        if let context {
            value["context"] = context
            value.removeValue(forKey: "hostRef")
        }
        return PushTap.parse(value)!
    }

    func testPrivateTapCarriesTheSealedEnvelopeAndHostReference() {
        let tap = Self.privateActivity()
        XCTAssertEqual(tap.route, RouteEnvelope(epk: F.epk, n: F.nonce, ct: F.ct))
        XCTAssertEqual(tap.hostRef, F.hostRef)
        XCTAssertTrue(tap.isPrivate)
        XCTAssertNil(tap.context, "the widget never decrypts")
    }

    func testMalformedEnvelopeIsDroppedNotPartlyTrusted() {
        let broken: [Any] = [
            ["v": 2, "epk": F.epk, "n": F.nonce, "ct": F.ct],
            ["v": 1, "epk": "short", "n": F.nonce, "ct": F.ct],
            ["v": 1, "epk": F.epk, "n": F.nonce, "ct": "not+base64url"],
            ["v": 1, "epk": F.epk, "n": F.nonce],
            "sealed",
        ]
        for value in broken {
            let tap = PushTap.parse([
                "version": 1, "hostId": "host", "eventId": "route_event", "status": "attention",
                "hostRef": F.hostRef, "route": value,
            ])!
            XCTAssertNil(tap.route, "\(value)")
            XCTAssertTrue(tap.isPrivate, "hostRef still marks it private")
        }
    }

    func testHcRouteAndTmuxRouteBothResolve() {
        let hc = AgentRouteContext.fromRoute(Self.hcRoute)!
        XCTAssertEqual(hc.multiplexer, "hc")
        XCTAssertEqual(hc.session, "t1jv")
        XCTAssertEqual(hc.route, "route_event")
        XCTAssertEqual(hc.binary, F.binaryA)
        let tmux = AgentRouteContext.fromRoute(Self.tmuxRoute)!
        XCTAssertEqual(tmux.multiplexer, "tmux")
        XCTAssertEqual(tmux.session, "shinphony")
        XCTAssertEqual(tmux.binary, "")
    }

    func testPlaintextTaskContextShapeStillResolves() {
        let context = AgentRouteContext.fromRoute([
            "version": 1, "agent": "codex", "thread": "thread", "title": "Refactor", "multiplexer": "tmux",
            "session": "flare", "window": "0", "route": "route_event", "binary": F.binaryB,
        ])!
        XCTAssertEqual(context.session, "flare")
        XCTAssertEqual(context.route, "route_event")
        XCTAssertEqual(context.title, "Refactor")
    }

    func testNoUsableRouteIsRejectedNeverGuessed() {
        func with(_ key: String, _ value: Any) -> [String: Any] {
            var route = Self.hcRoute
            route[key] = value
            return route
        }
        let broken: [[String: Any]?] = [
            nil,
            with("multiplexer", "rex"),
            with("multiplexer", "herdr"),
            with("eventId", "bad value"),
            with("eventId", NSNull()),
            with("binary", "not-a-digest"),
            with("binary", 5),
            with("session", 5),
            with("title", String(repeating: "x", count: 121)),
        ]
        for value in broken {
            XCTAssertNil(AgentRouteContext.fromRoute(value), "\(String(describing: value))")
        }
        XCTAssertNil(routeContext(fromJSON: "\"text\""), "a bare string is no route")
    }

    func testRouteThatOpensGoesStraightToThePane() async {
        let plan = await planTap(Self.privateActivity(), openRoute: { host, envelope, _ in
            XCTAssertEqual(host, "host")
            XCTAssertEqual(envelope.v, 1)
            return Self.hcRoute
        })
        XCTAssertEqual(plan?.listsSessions, false)
        XCTAssertEqual(plan?.route?.multiplexer, "hc")
        XCTAssertEqual(plan?.route?.route, "route_event")
    }

    func testRouteThatCannotBeOpenedListsTheHostSessions() async {
        let plan = await planTap(Self.privateActivity(), openRoute: F.opener(nil))
        XCTAssertEqual(plan?.listsSessions, true, "never the last session")
        XCTAssertNil(plan?.route)
        XCTAssertEqual(plan?.note, taskSessionGone)
        XCTAssertNil(plan?.prefer, "an envelope that will not open names no multiplexer")
    }

    func testRouteThatOpensToSomethingUnusableListsTheSessions() async {
        var unknown = Self.hcRoute
        unknown["multiplexer"] = "unknown"
        let plan = await planTap(Self.privateActivity(), openRoute: F.opener(unknown))
        XCTAssertEqual(plan?.listsSessions, true)
        XCTAssertNil(plan?.prefer, "unknown is not a multiplexer to list")
    }

    func testLostNotificationNamesItsTaskKindForTheList() async {
        let tap = Self.privateActivity(
            contextJSON: "{\"v\":1,\"multiplexer\":\"hc\",\"session\":\"t1jv\",\"eventId\":\"bad value\"}", sealed: false
        )
        let plan = await planTap(tap, openRoute: F.opener(nil))
        XCTAssertEqual(plan?.listsSessions, true)
        XCTAssertEqual(plan?.prefer, .hc)
        XCTAssertEqual(plan?.note, taskSessionGone)
    }

    func testThrowingOpenerIsAMissingRouteNotAnError() async {
        let plan = await planTap(Self.privateActivity(), openRoute: { _, _, _ in throw SocketFailure() })
        XCTAssertEqual(plan?.listsSessions, true)
        XCTAssertEqual(plan?.note, taskSessionGone)
    }

    func testNotificationExtensionRouteOpensWithoutTheChannel() async {
        let tap = Self.privateActivity(
            contextJSON: "{\"v\":1,\"multiplexer\":\"tmux\",\"session\":\"flare\",\"eventId\":\"route_event\"}",
            sealed: false
        )
        let plan = await planTap(tap, openRoute: { _, _, _ in
            XCTFail("the route was already opened")
            return nil
        })
        XCTAssertEqual(plan?.listsSessions, false)
        XCTAssertEqual(plan?.route?.multiplexer, "tmux")
        XCTAssertEqual(plan?.route?.session, "flare")
    }

    func testPrivateTapWithNoRouteAtAllListsTheSessions() async {
        let tap = Self.privateActivity(sealed: false)
        XCTAssertNotNil(tap.hostRef)
        let plan = await planTap(tap, openRoute: F.opener(nil))
        XCTAssertEqual(plan?.listsSessions, true)
        XCTAssertEqual(plan?.note, taskSessionGone)
        XCTAssertNil(plan?.prefer)
    }

    func testPlaintextContextKeepsTheOldPathAndNeverOpensAnEnvelope() async {
        let tap = Self.privateActivity(sealed: false, context: [
            "version": 1, "agent": "codex", "thread": "thread", "multiplexer": "tmux", "session": "flare",
            "route": "route_event", "binary": F.binaryB,
        ])
        let plan = await planTap(tap, openRoute: { _, _, _ in
            XCTFail("plaintext taps never decrypt")
            return nil
        })
        XCTAssertEqual(plan?.listsSessions, false)
        XCTAssertEqual(plan?.route?.session, "flare")
    }

    func testLegacyTapWithNoRoutingDataLeavesTheOldFlowAlone() async {
        let tap = PushTap.parse(["version": 1, "hostId": "host", "eventId": "event", "status": "completed"])!
        XCTAssertFalse(tap.isPrivate)
        let plan = await planTap(tap, openRoute: F.opener(nil))
        XCTAssertNil(plan)
    }

    func testTabOnTheRoutePaneIsTheRouteTabWhateverItsEvent() {
        func route(_ mux: String, window: String = "", session: String = "") -> AgentRouteContext {
            AgentRouteContext(session: session, thread: "e_done", route: "e_done", binary: F.binaryA,
                              multiplexer: mux, window: window)
        }
        let hcTab = RemoteSessionTarget(manager: .hc, name: "t7", notificationEvent: "e_question")
        let tmuxTab = RemoteSessionTarget(manager: .tmux, name: "shinsoku")
        XCTAssertTrue(tabOnRoutePane(hcTab, route("hc", window: "t7")))
        XCTAssertFalse(tabOnRoutePane(hcTab, route("hc", window: "t2")))
        XCTAssertFalse(tabOnRoutePane(hcTab, route("hc", session: "t7")), "an old Hook's route names no address")
        XCTAssertFalse(tabMatchesRoute(hcTab, route("hc", window: "t7")))
        XCTAssertTrue(tabOnRoutePane(tmuxTab, route("tmux", session: "shinsoku")))
        XCTAssertFalse(tabOnRoutePane(tmuxTab, route("hc", window: "shinsoku")))
    }
}
