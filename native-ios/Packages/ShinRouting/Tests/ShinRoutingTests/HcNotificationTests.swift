import Foundation
import Inventory
import ShinModels
import XCTest
@testable import ShinRouting

/// Port of flutter_test/hc_mobile_notification_test.dart: the routing half (resolve-event replies, tab reuse).
/// The startup command, the detach tracker and presence are other packages' (see the STATE ledger).
final class HcNotificationTests: XCTestCase {
    static func concrete(created: Int = 100) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core-a", hcCreatedMs: created, hcPid: 42,
                            displayName: "Project")
    }

    static func hint(_ event: String) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .hc, name: "hc task", notificationEvent: event,
                            notificationBinary: TapFixtures.binaryA, displayName: "Project")
    }

    static func resolved(_ request: RemoteSessionTarget, created: Int = 100) -> RemoteSessionTarget {
        var target = concrete(created: created)
        target.notificationEvent = request.notificationEvent
        target.notificationBinary = request.notificationBinary
        return target
    }

    static func snapshot(_ request: RemoteSessionTarget, mutate: (inout [String: Any]) -> Void = { _ in }) -> String {
        var value: [String: Any] = [
            "multiplexer": "hc", "route": request.notificationEvent ?? "", "binary": request.notificationBinary ?? "",
            "hc": [
                "coreId": "core-a", "address": "t1", "createdMs": 100, "pid": 42, "session": "default",
                "socket": "/private/local-only",
            ] as [String: Any],
        ]
        mutate(&value)
        return String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    func testHcPushAcceptsOnlyKnownProviderAndBoundedOpaqueRoute() {
        var value: [String: Any] = [
            "version": 1, "agent": "codex", "multiplexer": "hc", "thread": "thread", "route": "event",
            "binary": TapFixtures.binaryA, "title": "task", "session": "project",
        ]
        XCTAssertEqual(AgentRouteContext.parsePlaintext(value)?.multiplexer, "hc")
        value["multiplexer"] = "shell"
        XCTAssertNil(AgentRouteContext.parsePlaintext(value))
        value["multiplexer"] = "hc"
        let tap = PushTap.parse(["version": 1, "hostId": "host", "eventId": "other", "status": "completed",
                                 "context": value])
        XCTAssertNil(tap?.context, "a context for another event is dropped")
        XCTAssertTrue(Self.hint("event").isValid)
        XCTAssertFalse(Self.hint("event").hasHcIdentity)
        XCTAssertEqual(HcResolve.parseResolved(Self.snapshot(Self.hint("event")), hint: Self.hint("event"))?.hasHcIdentity, true)
        XCTAssertNil(HcResolve.parseResolved(Self.snapshot(Self.hint("other")), hint: Self.hint("event")))
        let bad = Self.snapshot(Self.hint("event")) { value in
            var hc = value["hc"] as! [String: Any]
            hc["pid"] = 0
            value["hc"] = hc
        }
        XCTAssertNil(HcResolve.parseResolved(bad, hint: Self.hint("event")))
    }

    func testTerminalOnlyResolveOpensTheTerminalWithoutTheEvent() {
        let only = Self.snapshot(Self.hint("event")) { value in
            value["terminalOnly"] = true
            value["route"] = ""
            value["binary"] = ""
        }
        let target = HcResolve.parseResolved(only, hint: Self.hint("event"))
        XCTAssertNotNil(target)
        XCTAssertEqual(target?.hasHcIdentity, true)
        XCTAssertNil(target?.notificationEvent, "no event to replay: the startup attaches the terminal itself")
        XCTAssertNil(target?.notificationBinary)
        let withRoute = Self.snapshot(Self.hint("event")) { value in
            value["terminalOnly"] = true
            value["route"] = "event"
            value["binary"] = ""
        }
        XCTAssertNil(HcResolve.parseResolved(withRoute, hint: Self.hint("event")))
        let emptyRoute = Self.snapshot(Self.hint("event")) { value in
            value["route"] = ""
            value["binary"] = ""
        }
        XCTAssertNil(HcResolve.parseResolved(emptyRoute, hint: Self.hint("event")))
    }

    func testValidatedNotificationRetainsCustomEndpointForDirectRestore() {
        let raw = Self.snapshot(Self.hint("event")) { value in
            var hc = value["hc"] as! [String: Any]
            hc["session"] = "named-test"
            value["hc"] = hc
        }
        let target = HcResolve.parseResolved(raw, hint: Self.hint("event"))!
        XCTAssertEqual(target.hcSocket, "/private/local-only")
        let data = try! JSONEncoder().encode(target.withoutNotification())
        let restored = try! JSONDecoder().decode(RemoteSessionTarget.self, from: data)
        XCTAssertNil(restored.notificationEvent)
        XCTAssertEqual(restored.hcSession, "named-test")
        XCTAssertEqual(restored.hcSocket, "/private/local-only")
    }

    func testVerifiedHcNotificationReusesPickerTabOnlineAndAcrossEventsOffline() async throws {
        let resolver = Resolver()
        let opener = NotificationTabOpener(resolveHc: { _, hint in await resolver.resolve(hint) })
        let tab = try await opener.mutate { book in
            let id = try book.openRemote(host: "host", target: Self.concrete())
            book.update(id) {
                $0.title = "My tab"
                $0.bound = true
                $0.status = .connected
            }
            return id
        }
        let first = try await opener.open(host: "host", target: Self.hint("one"))
        XCTAssertEqual(first, tab)
        var book = await opener.book
        XCTAssertEqual(book.tab(tab)?.title, "My tab")
        XCTAssertEqual(book.tab(tab)?.bound, false, "a connected tab is re-attached on the verified event")
        await opener.mutate { $0.markConnected(tab) }
        book = await opener.book
        XCTAssertNil(book.tab(tab)?.remoteTarget?.notificationEvent, "the one-shot route is consumed")
        XCTAssertEqual(book.tab(tab)?.hcNotificationEvent, "one")
        await opener.mutate { $0.markDropped(tab) }
        let second = try await opener.open(host: "host", target: Self.hint("two"))
        XCTAssertEqual(second, tab)
        book = await opener.book
        XCTAssertEqual(book.tabs.count, 1)
    }

    func testReplacementIdentityCreatesADifferentTabAndConcurrentRoutesCoalesce() async throws {
        let resolver = Resolver()
        let opener = NotificationTabOpener(resolveHc: { _, hint in await resolver.resolve(hint) })
        let old = try await opener.mutate { try $0.openRemote(host: "host", target: Self.concrete()) }
        await resolver.set(created: 101)
        let ids = try await withThrowingTaskGroup(of: String.self) { group in
            for index in 0..<10 {
                group.addTask { try await opener.open(host: "host", target: Self.hint("event\(index)")) }
            }
            var ids: [String] = []
            for try await id in group { ids.append(id) }
            return ids
        }
        XCTAssertEqual(Set(ids).count, 1)
        XCTAssertNotEqual(ids.first, old)
        let count = await opener.book.tabs.count
        XCTAssertEqual(count, 2)
    }

    func testExpiredNotificationReusesItsTabByEventAndGoneListsWithTheNote() async throws {
        let resolver = Resolver()
        let opener = NotificationTabOpener(resolveHc: { _, hint in await resolver.resolve(hint) })
        let tab = try await opener.mutate { try $0.openRemote(host: "host", target: Self.concrete()) }
        let first = try await opener.open(host: "host", target: Self.hint("expires"))
        XCTAssertEqual(first, tab)
        await opener.mutate { $0.markConnected(tab) }
        await resolver.set(expired: true)
        await opener.mutate { $0.markDropped(tab) }
        var book = await opener.book
        XCTAssertTrue(HcResolve.sameTerminal(book.tab(tab)?.remoteTarget, Self.concrete()),
                      "an ordinary reconnect keeps the concrete identity, not the old event")
        let again = try await opener.open(host: "host", target: Self.hint("expires"))
        XCTAssertEqual(again, tab)
        book = await opener.book
        XCTAssertEqual(book.tabs.count, 1)
        XCTAssertEqual(book.tab(tab)?.remoteTarget?.notificationEvent, "expires")
        let tap = PushTap(hostId: "host", eventId: "expires", status: "attention",
                          context: AgentRouteContext(route: "expires", binary: TapFixtures.binaryA, multiplexer: "hc"))
        let gone = decideTap(tap, plan: .open(tap.context!), sessionAlive: false)
        XCTAssertEqual(gone.list?.hostId, "host")
        XCTAssertEqual(gone.note, taskSessionGone)
    }

    actor Resolver {
        var created = 100
        var expired = false
        func set(created: Int) { self.created = created }
        func set(expired: Bool) { self.expired = expired }
        func resolve(_ hint: RemoteSessionTarget) -> RemoteSessionTarget? {
            expired ? nil : HcNotificationTests.resolved(hint, created: created)
        }
    }
}
