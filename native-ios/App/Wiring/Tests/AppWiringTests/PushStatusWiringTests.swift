import Foundation
import Inventory
import ShinNotify
import ShinRouting
import XCTest
@testable import AppWiring

/// NR-99c: pushes into the Home rows, and the delivered-notification sweep on launch and resume (B10).
final class PushStatusWiringTests: XCTestCase {
    final class FakeCenter: DeliveredNotificationCentering, @unchecked Sendable {
        private let lock = NSLock()
        var notes: [(id: String, date: Date, userInfo: [AnyHashable: Any])] = []
        private(set) var reads = 0
        private(set) var removed: [[String]] = []
        func delivered() async -> [(id: String, date: Date, userInfo: [AnyHashable: Any])] {
            lock.withLock { reads += 1; return notes }
        }
        func removeDelivered(ids: [String]) {
            lock.withLock { removed.append(ids); notes.removeAll { ids.contains($0.id) } }
        }
        var readCount: Int { lock.withLock { reads } }
        var removedIds: [[String]] { lock.withLock { removed } }
    }

    final class Trace: DeliveredSweepTracing, @unchecked Sendable {
        private let lock = NSLock()
        private var all: [SweepTraceRecord] = []
        func record(_ record: SweepTraceRecord) { lock.withLock { all.append(record) } }
        var records: [SweepTraceRecord] { lock.withLock { all } }
        var codes: [String] { records.map(\.code) }
    }

    private let t0 = Date(timeIntervalSince1970: 1_763_531_000)
    private var session: String { agentSessionKey(agent: "claude", thread: "th-1") }

    private func question(_ id: String, at seconds: Int) -> (id: String, date: Date, userInfo: [AnyHashable: Any]) {
        (id: id, date: t0.addingTimeInterval(TimeInterval(seconds)), userInfo: ["shinphony": [
            "version": 1, "hostId": "mac-mini", "eventId": "ev-\(id)", "status": "attention",
            "details": ["category": "question", "session": session],
        ] as [String: Any]])
    }

    private func tap(_ event: String, _ category: String, status: String = "completed", at seconds: Int) -> PushTap {
        PushTap(hostId: "mac-mini", eventId: event, status: status,
                context: AgentRouteContext(title: "claude", session: "default", thread: "th-1", route: event,
                                           multiplexer: "hc", window: "t7", agentSession: session),
                agent: "claude", session: session, category: category,
                at: t0.addingTimeInterval(TimeInterval(seconds)))
    }

    // Dart: 'launch sweeps once the servers loaded; resume sweeps; learned before load is held'
    // (flutter_test/delivered_clear_sweep_test.dart:329)
    func testLaunchSweepsOnceTheServersLoadedResumeSweepsLearnedBeforeLoadIsHeld() async {
        let center = FakeCenter()
        let trace = Trace()
        let status = AppPushStatus(center: center, trace: trace, clock: { [t0] in t0.addingTimeInterval(600) })
        await status.resumed()
        XCTAssertEqual(trace.codes, ["notify.held"])
        XCTAssertEqual(center.readCount, 0)

        await status.serversLoaded(["mac-mini"])
        XCTAssertEqual(trace.records.last?.data["trigger"], .string("launch"))
        await status.resumed()
        XCTAssertEqual(trace.records.last?.data["trigger"], .string("resume"))
        XCTAssertEqual(center.readCount, 2)
        await status.serversLoaded(["mac-mini"])
        XCTAssertEqual(center.readCount, 2, "the launch sweep runs once")
    }

    /// A question banner whose session the app since saw Done goes; one still asking stays (B10).
    func testASessionSeenDoneHasItsQuestionBannerRemovedOnResume() async {
        let center = FakeCenter()
        center.notes = [question("q", at: 10)]
        let status = AppPushStatus(center: center, trace: Trace(), clock: { [t0] in t0.addingTimeInterval(600) })
        await status.serversLoaded(["mac-mini"])
        XCTAssertEqual(center.removedIds, [], "nothing newer is known yet")
        status.record(tap("ev-done", "task_complete", at: 20), body: "Done")
        await status.resumed()
        XCTAssertEqual(center.removedIds, [["q"]])
    }

    /// The pushes reach the Home rows: Working, then Done; Needs you clears.
    func testRecordedPushesReachTheHomeRows() {
        let status = AppPushStatus(center: FakeCenter(), trace: Trace(), clock: { [t0] in t0.addingTimeInterval(600) })
        status.record(tap("e1", "question", status: "attention", at: 10), body: nil, question: "Which branch?")
        XCTAssertEqual(status.views(["mac-mini"])["mac-mini"]?.conversations.filter(\.needsYou).count, 1)
        status.record(tap("e2", "task_complete", at: 20), body: "Rebased")
        let rows = status.views(["mac-mini"])["mac-mini"]?.conversations ?? []
        XCTAssertEqual(rows.map(\.state), [.done])
        XCTAssertEqual(rows.first?.message, "Rebased")
    }

    /// A real push carries its routing under `shinphony` (Flutter ios/Runner/AppDelegate.swift:543, 671): it parses,
    /// with the private push's top-level `hostRef` / `contextJSON`, and keeps its details.
    func testARealPushPayloadUnderShinphonyParses() throws {
        let info: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "Claude", "body": "Done"]],
            "shinphony": ["version": 1, "hostId": "mac-mini", "eventId": "e1", "status": "completed",
                          "details": ["category": "task_complete", "session": session, "project": "Shinsoku"]] as [String: Any],
            "contextJSON": "{\"multiplexer\":\"hc\"}",
        ]
        let parsed = try XCTUnwrap(NotificationTapPayload.parse(info, deliveredAt: t0))
        XCTAssertEqual(parsed.tap.hostId, "mac-mini")
        XCTAssertEqual(parsed.tap.category, "task_complete")
        XCTAssertEqual(parsed.tap.session, session)
        XCTAssertEqual(parsed.tap.project, "Shinsoku")
        XCTAssertEqual(parsed.tap.contextJSON, "{\"multiplexer\":\"hc\"}")
        XCTAssertEqual(parsed.tap.at, t0)
    }

    /// The notification's line is its alert body; a long or control-laden body is bounded.
    func testTheNoteLineIsTheAlertBodyBounded() {
        let info: [String: Any] = ["aps": ["alert": ["title": "Claude", "body": "Done\u{0007} " + String(repeating: "x", count: 500)]]]
        let line = AppPushStatus.noteLine(info)
        XCTAssertEqual(line?.count, AppPushStatus.noteMax)
        XCTAssertFalse(line?.contains("\u{0007}") ?? true)
        XCTAssertNil(AppPushStatus.noteLine(["aps": ["alert": "   "]]))
    }
}
