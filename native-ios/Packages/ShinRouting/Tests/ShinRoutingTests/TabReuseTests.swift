import Foundation
import ShinModels
import XCTest
@testable import ShinRouting

/// Port of flutter_test/notification_tab_reuse_test.dart: `TabBook` (the TapTabs reducer) and the
/// `NotificationTabOpener` actor that serializes it. D13: one tab per pane.
final class TabReuseTests: XCTestCase {
    static func target(_ name: String = "term", event: String = "one", binary: Character = "a") -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .tmux, name: name, notificationEvent: event,
                            notificationBinary: String(repeating: binary, count: 64))
    }

    func testConcurrentTapsShareASinglePendingDestination() async throws {
        let opener = NotificationTabOpener()
        let ids = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<20 { group.addTask { try await opener.open(host: "host", target: Self.target()) } }
            var ids: [String] = []
            for try await id in group { ids.append(id) }
            return ids
        }
        XCTAssertEqual(Set(ids).count, 1)
        let count = await opener.book.tabs.count
        XCTAssertEqual(count, 1)
    }

    func testIdenticalRouteHintsOnAnotherHostCannotReuseThisHostTab() throws {
        var book = TabBook()
        let original = try book.openTmux(host: "one", target: Self.target("same"))
        book.update(original) { $0.remoteTarget = nil }
        let other = try book.openTmux(host: "two", target: Self.target("same"))
        XCTAssertNotEqual(other, original)
        XCTAssertEqual(book.tab(other)?.hostId, "two")
        XCTAssertEqual(try book.openTmux(host: "one", target: Self.target("same")), original)
    }

    func testSlowOldTransportCloseCannotUndoAReconnectedTabStatus() throws {
        var book = TabBook()
        let tab = try book.openTmux(host: "host", target: Self.target())
        book.update(tab) {
            $0.bound = true
            $0.status = .connected
            $0.remoteTarget = nil
        }
        book.markDropped(tab)
        let reused = try book.openTmux(host: "host", target: Self.target())
        XCTAssertEqual(reused, tab)
        book.update(tab) {
            $0.bound = true
            $0.status = .connected
        }
        XCTAssertEqual(try book.openTmux(host: "host", target: Self.target()), tab)
        XCTAssertEqual(book.tab(tab)?.status, .connected)
        XCTAssertEqual(book.tabs.count, 1)
    }

    func testRepeatedNotificationReusesItsDisconnectedTabAndRevalidatesRoute() throws {
        var book = TabBook()
        let target = Self.target(event: "event1")
        let tab = try book.openTmux(host: "host", target: target)
        book.update(tab) {
            $0.title = "My renamed tab"
            $0.remoteTarget = nil
        }
        book.markDropped(tab)
        XCTAssertEqual(try book.openTmux(host: "host", target: target), tab)
        XCTAssertEqual(book.tabs.count, 1)
        XCTAssertEqual(book.tab(tab)?.title, "My renamed tab")
        XCTAssertEqual(book.tab(tab)?.remoteTarget, target, "run validated attach-event again, not a name attach")
        XCTAssertEqual(try book.openTmux(host: "host", target: target), tab)
    }

    func testD13ADownTabOnTheTmuxSessionTakesItsNextEventAnyBinaryAPlainShellDoesNot() throws {
        for changeBinary in [false, true] {
            for state in ["pending", "attached", "plain shell"] {
                var book = TabBook()
                let target = Self.target(event: "event1")
                let old = try book.openTmux(host: "host", target: target)
                if state == "attached" { book.update(old) { $0.remoteTarget = target.withoutNotification() } }
                if state == "plain shell" { book.update(old) { $0.remoteTarget = nil } }
                let next = Self.target(event: "event2", binary: changeBinary ? "b" : "a")
                let opened = try book.openTmux(host: "host", target: next)
                let why = "\(state), binary changed: \(changeBinary)"
                if state == "plain shell" {
                    XCTAssertNotEqual(opened, old, why)
                    XCTAssertEqual(book.tabs.count, 2, why)
                } else {
                    XCTAssertEqual(opened, old, why)
                    XCTAssertEqual(book.tab(opened)?.remoteTarget, next, why)
                    XCTAssertEqual(book.tabs.count, 1, why)
                }
            }
        }
    }

    func testD13ATabThatCameUpOnTheTmuxSessionWhileTheTapWasOpeningIsBroughtForward() throws {
        var book = TabBook()
        let attached = RemoteSessionTarget(manager: .tmux, name: "term")
        let tab = book.create(host: "host", remoteTarget: attached)
        book.update(tab) {
            $0.bound = true
            $0.status = .connected
        }
        let next = Self.target(event: "event2", binary: "b")
        XCTAssertEqual(try book.openTmux(host: "host", target: next), tab)
        XCTAssertEqual(book.tabs.count, 1)
        XCTAssertEqual(book.tab(tab)?.remoteTarget, attached, "a live tab is focused as it is")
        XCTAssertEqual(book.tab(tab)?.bound, true)
        XCTAssertEqual(book.activeTabId, tab)
    }

    func testNotificationReusesHostVerifiedLiveTabNotItsDisplayName() async throws {
        let probes = Counter()
        let opener = NotificationTabOpener(verifyFocus: { _, _ in
            await probes.bump()
            return true
        })
        let existing = await opener.mutate { book in
            let id = book.create(host: "host", remoteTarget: nil, title: "Renamed by user")
            book.update(id) {
                $0.tty = "/dev/ttys001"
                $0.bound = true
                $0.status = .connected
            }
            return id
        }
        let target = Self.target(event: "event1")
        let first = try await opener.open(host: "host", target: target)
        let second = try await opener.open(host: "host", target: target)
        XCTAssertEqual(first, existing)
        XCTAssertEqual(second, existing)
        let book = await opener.book
        XCTAssertEqual(book.tabs.count, 1)
        XCTAssertEqual(book.activeTabId, existing)
        let calls = await probes.value
        XCTAssertEqual(calls, 2)
    }

    func testUnmatchedLiveTabIsNotHijackedRepeatedPendingTapIsReused() async throws {
        let opener = NotificationTabOpener(verifyFocus: { _, _ in false })
        let existing = await opener.mutate { book in
            let id = book.create(host: "host", remoteTarget: nil, title: "term")
            book.update(id) {
                $0.tty = "/dev/ttys001"
                $0.bound = true
                $0.status = .connected
            }
            return id
        }
        let target = Self.target(event: "event2")
        let pending = try await opener.open(host: "host", target: target)
        XCTAssertNotEqual(pending, existing)
        let again = try await opener.open(host: "host", target: target)
        XCTAssertEqual(again, pending)
        let count = await opener.book.tabs.count
        XCTAssertEqual(count, 2)
    }

    actor Counter {
        var value = 0
        func bump() { value += 1 }
    }
}
