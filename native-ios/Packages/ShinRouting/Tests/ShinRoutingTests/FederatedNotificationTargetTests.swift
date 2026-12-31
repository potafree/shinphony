import Inventory
import ShinModels
import XCTest
@testable import ShinRouting

/// #913 follow-up (STATE-HELPERS-PR1 note 3): a notification route for a federated helper (`machine/tN`) keeps its
/// address, so the tap reaches the helper's parent; invalid windows still fall back to "hc task".
final class FederatedNotificationTargetTests: XCTestCase {
    private func target(window: String) -> RemoteSessionTarget {
        notificationTarget(for: AgentRouteContext(
            title: "trust this folder", session: "card-a", thread: "e_1", route: "e_1", multiplexer: "hc",
            window: window))
    }

    func testFederatedHcWindowKeepsItsAddressAndInvalidOnesFallBack() {
        XCTAssertEqual(target(window: "t2sh").name, "t2sh")
        XCTAssertEqual(target(window: "devbox/t76").name, "devbox/t76")
        XCTAssertEqual(target(window: "win-box.1/t0").name, "win-box.1/t0")
        for bad in ["../t1", "a/b/t1", "devbox/t1;id", "-t1", "", "t1\n", String(repeating: "a", count: 80) + "/t1"] {
            XCTAssertEqual(target(window: bad).name, "hc task", bad)
        }
    }
}
