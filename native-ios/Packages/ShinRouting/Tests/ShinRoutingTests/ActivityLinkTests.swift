import Foundation
import XCTest
@testable import ShinRouting

/// NR-66: `shinphony://activity?host=<id>[&answer=<n>]`, the Live Activity's tap link. Routing only parses it; the
/// app resolves the host's running activity (never anything the URL itself claims) and decides its tap.
final class ActivityLinkTests: XCTestCase {
    func testAnActivityLinkParsesItsHostAndAnswer() throws {
        XCTAssertEqual(ActivityLink.parse(URL(string: "shinphony://activity?host=devbox")!),
                       ActivityLink(hostId: "devbox", answer: nil))
        XCTAssertEqual(ActivityLink.parse(URL(string: "shinphony://activity?host=devbox&answer=3")!),
                       ActivityLink(hostId: "devbox", answer: 3))
        XCTAssertEqual(decideLink(URL(string: "shinphony://activity?host=devbox")!),
                       .home(.activityLink(ActivityLink(hostId: "devbox", answer: nil))))
    }

    func testAForgedOrMalformedActivityLinkIsRefused() {
        for text in [
            "shinphony://activity", "shinphony://activity?host=", "shinphony://activity?host=a%20b",
            "shinphony://activity?host=\(String(repeating: "h", count: 65))", "https://activity?host=devbox",
            "shinphony://activities?host=devbox", "shinphony://activity?host=a&host=b",
        ] {
            XCTAssertNil(ActivityLink.parse(URL(string: text)!), text)
        }
        for bad in ["0", "5", "-1", "x", "1.5"] {
            XCTAssertEqual(ActivityLink.parse(URL(string: "shinphony://activity?host=h&answer=\(bad)")!),
                           ActivityLink(hostId: "h", answer: nil), bad)
        }
        XCTAssertEqual(decideLink(URL(string: "shinphony://activity?host=")!), .home(.unsupportedLink))
    }

    func testTheActivityPayloadBecomesALiveActivityTapForThatHostOnly() {
        let payload: [String: Any] = [
            "version": 2, "hostId": "devbox", "eventId": "plain-event", "status": "completed",
            "source": "liveActivity", "details": ["project": "Shinphony", "category": "task_complete"],
        ]
        let link = ActivityLink(hostId: "devbox", answer: nil)
        let tap = link.tap(payload: payload)
        XCTAssertEqual(tap?.hostId, "devbox")
        XCTAssertEqual(tap?.eventId, "plain-event")
        XCTAssertEqual(tap?.liveActivity, true)
        XCTAssertEqual(tap?.project, "Shinphony")
        XCTAssertNil(ActivityLink(hostId: "other", answer: nil).tap(payload: payload), "a payload for another host")
        XCTAssertNil(link.tap(payload: ["hostId": "devbox"]), "a payload PushTap refuses")
    }
}
