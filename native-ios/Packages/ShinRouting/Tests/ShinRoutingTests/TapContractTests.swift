import Foundation
import XCTest
@testable import ShinRouting

/// Port of flutter_test/task_tap_contract_test.dart: the Hook's own payload fixtures
/// (fixtures/task_tap), through the native tap builders, into the decision.
final class TapContractTests: XCTestCase {
    static let dir = "fixtures/task_tap/"

    static var sealedRoute: [String: Any] {
        [
            "version": 1, "agent": "claude", "thread": "t1jv", "title": "Refactor the picker", "multiplexer": "hc",
            "session": "0123456789abcdef0123456789abcdef", "window": "0", "route": "sealed-route",
            "binary": TapFixtures.binaryA,
        ]
    }

    static func activity(_ name: String) -> [String: Any] {
        let fixture = FixturePaths.json(dir + name)
        return TapInputBuilder.activityTap(
            attributes: fixture["attributes"] as! [String: Any],
            contentState: fixture["contentState"] as! [String: Any]
        )
    }

    static func notification(_ payload: [String: Any]) -> [String: Any] {
        TapInputBuilder.notificationTap(payload: payload)
    }

    static func decide(_ raw: [String: Any], opens: [String: Any]? = nil) async -> RouteDestination {
        let tap = PushTap.parse(raw)
        XCTAssertNotNil(tap, "the app must accept what native hands it")
        let plan = await planTap(tap!, openRoute: TapFixtures.opener(opens))
        return decideTap(tap!, plan: plan)
    }

    func testRoutedEventNamesItsPaneOnceTheEnvelopeOpens() async {
        let tap = Self.activity("private_activity_routed.json")
        XCTAssertEqual(tap["hostRef"] as? String, "WBi3H4ssf9hb7_cJb6yMMn")
        XCTAssertNotNil(tap["route"], "the envelope survives the widget")
        let destination = await Self.decide(tap, opens: Self.sealedRoute)
        XCTAssertEqual(destination.kind, .attach)
        XCTAssertEqual(destination.route?.multiplexer, "hc")
        XCTAssertEqual(destination.route?.session, "0123456789abcdef0123456789abcdef")
    }

    func testRoutedEventWhoseEnvelopeWillNotOpenListsTheHost() async {
        let destination = await Self.decide(Self.activity("private_activity_routed.json"))
        XCTAssertEqual(destination.kind, .serverList)
        XCTAssertNil(destination.note)
    }

    func testUnroutedEventNeverClaimsTheSessionIsGone() async {
        let fixture = FixturePaths.json(Self.dir + "private_activity_unrouted.json")
        XCTAssertNil((fixture["contentState"] as! [String: Any])["route"])
        let destination = await Self.decide(Self.activity("private_activity_unrouted.json"))
        XCTAssertEqual(destination.kind, .serverList)
        XCTAssertNil(destination.note, "the relay had no route to carry, so nothing may be claimed")
    }

    func testPushToStartNamesNoPaneTheHostListNoRoute() async {
        let tap = Self.activity("private_activity_auto_start.json")
        XCTAssertNil(tap["route"])
        XCTAssertEqual(tap["hostRef"] as? String, "WBi3H4ssf9hb7_cJb6yMMn")
        let destination = await Self.decide(tap)
        XCTAssertEqual(destination.kind, .serverList)
        XCTAssertNil(destination.note)
        XCTAssertNil(destination.prefer)
    }

    func testActivityTheAppStartedItselfIsTheSameEmptyCase() async {
        let tap = Self.activity("local_waiting_activity.json")
        XCTAssertEqual(tap["eventId"] as? String, "activity")
        XCTAssertEqual(tap["status"] as? String, "attention", "\"waiting\" is not a push status")
        XCTAssertNil(tap["hostRef"])
        let destination = await Self.decide(tap)
        XCTAssertEqual(destination.kind, .serverList)
        XCTAssertNil(destination.note)
    }

    func testPlaintextLiveActivityStillOpensThePaneItNames() async {
        let tap = Self.activity("plaintext_activity.json")
        XCTAssertNotNil(tap["context"] as? [String: Any])
        let destination = await Self.decide(tap)
        XCTAssertEqual(destination.kind, .attach)
        XCTAssertEqual(destination.route?.multiplexer, "tmux")
        XCTAssertEqual(destination.route?.session, "flare")
    }

    func testSealedNotificationCarriesNoReadableTextAndNoRoute() {
        let payload = FixturePaths.json(Self.dir + "e2e_notification.json")["payload"] as! [String: Any]
        let shinphony = payload["shinphony"] as! [String: Any]
        XCTAssertNil(shinphony["context"])
        XCTAssertNil(shinphony["details"])
        XCTAssertNil(payload["route"])
        let alert = (payload["aps"] as! [String: Any])["alert"] as! [String: String]
        XCTAssertEqual(alert, ["title": "Shinphony", "body": "Needs your attention"],
                       "the relay writes generic copy; the NSE replaces it")
        XCTAssertNotNil(payload["hostRef"] as? String)
    }

    func testSealedNotificationTapIsPrivateAndNeverOpensTheLastSession() async {
        let payload = FixturePaths.json(Self.dir + "e2e_notification.json")["payload"] as! [String: Any]
        let destination = await Self.decide(Self.notification(payload))
        XCTAssertEqual(destination.kind, .serverList)
        XCTAssertNil(destination.note)
    }

    func testWithTheNSERouteOpenedItGoesToThePane() async {
        var payload = FixturePaths.json(Self.dir + "e2e_notification.json")["payload"] as! [String: Any]
        let json = try! JSONSerialization.data(withJSONObject: Self.sealedRoute)
        payload["contextJSON"] = String(decoding: json, as: UTF8.self)
        let destination = await Self.decide(Self.notification(payload))
        XCTAssertEqual(destination.kind, .attach)
        XCTAssertEqual(destination.route?.multiplexer, "hc")
    }
}
