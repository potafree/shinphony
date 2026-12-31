import Foundation
import Inventory
import ShinModels
import XCTest
@testable import ShinRouting

/// Port of flutter_test/rex_route_test.dart.
final class RexRouteTests: XCTestCase {
    static let instance = "c3eb79e4-a357-407e-8d31-522a272eb27e"
    static let session = "session:01a21754-37a7-754f-8ab2-7e336da4a309"
    static let block = "block:01a21754-37a9-79c4-b09f-30768f8bed90"
    static let otherBlock = "block:01a21754-37a9-79c4-b09f-30768f8bed91"

    static var alertRoute: [String: Any] {
        [
            "version": 1, "agent": "claude", "thread": "a1431400-0000-4000-8000-000000000001",
            "title": "Claude Code \u{00B7} a1431400", "multiplexer": "rex", "session": "demo", "window": block,
            "route": "evt_example", "binary": TapFixtures.binaryB,
            "rex": ["instance": instance, "session": session, "block": block],
        ]
    }

    static var activityRoute: [String: Any] {
        ["version": 1, "multiplexer": "rex", "window": block, "route": "evt_example", "binary": TapFixtures.binaryB]
    }

    static func openTab(_ name: String) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .rex, name: name, rexInstanceId: instance, rexSessionId: session,
                            rexSocket: "/tmp/example/rex.sock")
    }

    func testFullAlertRouteNamesTheRexPane() {
        let route = AgentRouteContext.fromRoute(Self.alertRoute)!
        XCTAssertEqual(route.multiplexer, "rex")
        XCTAssertEqual(route.window, Self.block)
        XCTAssertEqual(route.session, "demo")
        XCTAssertEqual(route.rexInstance, Self.instance)
        XCTAssertEqual(route.rexSession, Self.session)
    }

    func testLiveActivityRouteTrimmedToItsWindowStillOpens() {
        let route = AgentRouteContext.fromRoute(Self.activityRoute)!
        XCTAssertEqual(route.window, Self.block)
        XCTAssertNil(route.rexInstance)
        XCTAssertNil(route.rexSession)
        let target = notificationTarget(for: route)
        XCTAssertEqual(target.manager, .rex)
        XCTAssertEqual(target.name, Self.block)
        XCTAssertNil(target.rexSessionId)
        XCTAssertNil(target.rexSocket)
    }

    func testRexRouteThatNamesNoBlockOrTwoIsRefused() {
        func alert(_ rex: Any) -> [String: Any] {
            var value = Self.alertRoute
            value["rex"] = rex
            return value
        }
        func activity(window: String) -> [String: Any] {
            var value = Self.activityRoute
            value["window"] = window
            return value
        }
        let broken: [[String: Any]] = [
            activity(window: ""),
            activity(window: "t7"),
            alert(["instance": Self.instance, "session": Self.session, "block": Self.otherBlock]),
            alert(["instance": "nope", "session": Self.session, "block": Self.block]),
            alert(["instance": Self.instance, "session": "demo", "block": Self.block]),
            alert("flat"),
        ]
        for value in broken {
            XCTAssertNil(AgentRouteContext.fromRoute(value), "\(value)")
        }
    }

    func testPlaintextContextNeverCarriesARexRoute() {
        XCTAssertNil(AgentRouteContext.parsePlaintext(Self.alertRoute))
        let tap = PushTap.parse(TapFixtures.tap(eventId: "evt_example", context: Self.alertRoute))!
        XCTAssertNil(tap.context)
    }

    func testFullRouteOpensTheRexTargetItNamesWithNoSocket() {
        let target = notificationTarget(for: AgentRouteContext.fromRoute(Self.alertRoute)!)
        XCTAssertEqual(target.manager, .rex)
        XCTAssertEqual(target.name, Self.block)
        XCTAssertEqual(target.rexSessionId, Self.session)
        XCTAssertEqual(target.rexInstanceId, Self.instance)
        XCTAssertNil(target.rexSocket)
        XCTAssertEqual(target.displayName, "demo")
        XCTAssertEqual(target.notificationEvent, "evt_example")
    }

    func testTabOnThatBlockIsTheRoutePaneEvenAfterARestart() {
        let route = AgentRouteContext.fromRoute(Self.activityRoute)!
        XCTAssertTrue(tabOnRoutePane(Self.openTab(Self.block), route))
        XCTAssertFalse(tabOnRoutePane(Self.openTab(Self.otherBlock), route))
        let target = notificationTarget(for: route)
        XCTAssertTrue(target.sameIdentity(Self.openTab(Self.block)))
        XCTAssertFalse(target.sameIdentity(Self.openTab(Self.otherBlock)))
    }

    func testRexAgentsRowIsMatchedAndOpenedByItsBlock() {
        let row = AgentConversation(id: "example", title: "Claude Code", mux: "rex", session: "demo", window: Self.block)
        XCTAssertTrue(row.matchesTarget(multiplexer: "rex", name: Self.block))
        XCTAssertFalse(row.matchesTarget(multiplexer: "rex", name: Self.otherBlock))
        XCTAssertEqual(row.pane?.name, Self.block)
        let pane = TapPane(mux: row.pane!.mux, name: row.pane!.name)
        XCTAssertEqual(pane.manager, .rex)
        XCTAssertTrue(pane.matches(Self.openTab(Self.block)))
        XCTAssertEqual(sessionManager(forMux: "rex"), .rex)
    }

    func testRexRouteTargetIsAValidTargetToOpen() {
        for route in [Self.alertRoute, Self.activityRoute] {
            let target = notificationTarget(for: AgentRouteContext.fromRoute(route)!)
            XCTAssertTrue(target.isValid, "\(route)")
            XCTAssertTrue(target.hasRexRoute, "\(route)")
            XCTAssertFalse(target.hasRexIdentity, "\(route)")
        }
        XCTAssertFalse(RemoteSessionTarget(manager: .rex, name: "t7", notificationEvent: "evt_example",
                                           notificationBinary: TapFixtures.binaryB).isValid)
        XCTAssertTrue(Self.openTab(Self.block).isValid)
    }

    func testRexPaneTheHostNoLongerHasIsGoneAsForTmux() {
        for code in ["target_gone", "session_not_found"] {
            XCTAssertEqual(rexOpenFailure(code: code), .notFound, code)
        }
        XCTAssertEqual(rexOpenFailure(code: "disconnected"), .unreachable)
    }
}
