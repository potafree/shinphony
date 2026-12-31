import Foundation
import ShinModels
import XCTest
@testable import ShinRouting

/// #913 PR 1: a federated hc address (`devbox/t6x`) is one pane like a local one (D13).
final class TabBookFederatedAddressTests: XCTestCase {
    private func hc(_ address: String) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .hc, name: address, hcCoreId: "core1", hcCreatedMs: 100, hcPid: 42)
    }

    private func hint(_ address: String, event: String) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .hc, name: address, notificationEvent: event,
                            notificationBinary: String(repeating: "a", count: 64))
    }

    func testPaneKeyAndOpenHcAcceptFederatedAddressAndRejectTraversal() throws {
        XCTAssertEqual(TabBook.paneKey(hc("devbox/t6x")), "hc:devbox/t6x")
        XCTAssertEqual(TabBook.paneKey(hc("win-box.1/t0")), "hc:win-box.1/t0")
        XCTAssertEqual(TabBook.paneKey(hc("t2sh")), "hc:t2sh")
        for bad in ["a/b/t1", "../t1", "-t1", "devbox/t1;id", "t1\n"] {
            var target = hc("t1")
            target.name = bad
            XCTAssertNil(TabBook.paneKey(target), bad.debugDescription)
        }

        var book = TabBook()
        book.create(host: "h", remoteTarget: hc("devbox/t6x"))
        book.create(host: "h", remoteTarget: hc("devbox/t6x"))
        XCTAssertEqual(book.panesWithSeveralTabs, ["h|hc:devbox/t6x"])

        // Two taps for different events on one federated helper reuse its tab by address.
        var taps = TabBook()
        let first = try taps.openHc(host: "h", hint: hint("devbox/t6x", event: "e1"), resolved: nil)
        let second = try taps.openHc(host: "h", hint: hint("devbox/t6x", event: "e2"), resolved: nil)
        XCTAssertEqual(first, second)
        XCTAssertEqual(taps.tabs.count, 1)
    }
}
