import Foundation
import Inventory
import XCTest
@testable import ShinNotify

/// Port of flutter_test/delivered_clear_sweep_test.dart (logic part), on a fake center.
final class DeliveredSweepTests: XCTestCase {
    static let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func at(_ seconds: Int) -> Date { Self.t0.addingTimeInterval(TimeInterval(seconds)) }
    var s1: String { agentSessionKey(agent: "claude", thread: "thread-1") }

    final class FakeTrace: DeliveredSweepTracing, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var records: [SweepTraceRecord] = []
        func record(_ record: SweepTraceRecord) {
            lock.withLock { records.append(record) }
        }
        var codes: [String] { records.map(\.code) }
    }

    final class FakePort: DeliveredNotificationsPort, @unchecked Sendable {
        private let lock = NSLock()
        var facts: [[String: Any]]?
        var activities: [LiveActivityFact] = []
        var removeError: Error?
        private(set) var calls: [String] = []
        private(set) var removed: [[String]] = []
        private var snapshot: Set<String> = []

        func deliveredFacts() async -> [[String: Any]]? {
            lock.withLock {
                calls.append("deliveredFacts")
                snapshot = Set((facts ?? []).compactMap { $0["id"] as? String })
                return facts
            }
        }

        func removeDelivered(_ ids: [String]) async throws -> Int {
            let outcome: Result<Int, Error> = lock.withLock {
                calls.append("removeDelivered")
                if let removeError { return .failure(removeError) }
                let kept = ids.filter { snapshot.contains($0) }
                removed.append(kept)
                return .success(kept.count)
            }
            return try outcome.get()
        }

        func activityFacts() async -> [LiveActivityFact] {
            lock.withLock {
                calls.append("activityFacts")
                return activities
            }
        }

        func clearCalls() { lock.withLock { calls = [] } }
        var callList: [String] { lock.withLock { calls } }
        var removedList: [[String]] { lock.withLock { removed } }
    }

    struct Boom: Error {}

    func deliveredFact(_ id: String, _ seconds: Int, status: String = "attention", category: String = "question") -> [String: Any] {
        [
            "id": id, "date": Int(at(seconds).timeIntervalSince1970 * 1000), "hostId": "h1",
            "eventId": "ev-\(id)", "status": status, "category": category, "session": s1,
        ]
    }

    func makeSweeper(
        port: FakePort, trace: FakeTrace, ready: @escaping @Sendable () -> Bool,
        news: @escaping @Sendable () -> [SessionNews],
        coalesce: TimeInterval = 0.02, clock: @escaping @Sendable () -> Date = { Date() }
    ) -> DeliveredSweeper {
        DeliveredSweeper(
            port: port, ready: ready, news: news,
            activitySession: { _ in nil }, trace: trace, coalesce: coalesce, clock: clock
        )
    }

    func testBeforeServersLoadedNothingReadTracedHeld() async {
        let port = FakePort(); let trace = FakeTrace()
        let sweeper = makeSweeper(port: port, trace: trace, ready: { false }, news: { [] })
        await sweeper.request(.resume)
        await sweeper.idle()
        XCTAssertTrue(port.callList.isEmpty)
        XCTAssertEqual(trace.codes, ["notify.held"])
        await sweeper.dispose()
    }

    func testSweepRemovesOnlyPlannedAndTraces() async {
        let port = FakePort(); let trace = FakeTrace()
        port.facts = [
            deliveredFact("old", 10), deliveredFact("new", 30),
            deliveredFact("done", 5, status: "completed", category: "task_complete"),
        ]
        let news = [SessionNews(hostId: "h1", session: s1, at: at(20), needsYou: false)]
        let sweeper = makeSweeper(port: port, trace: trace, ready: { true }, news: { news })
        await sweeper.request(.launch)
        await sweeper.idle()
        XCTAssertEqual(port.removedList, [["old"]])
        XCTAssertEqual(trace.codes, ["notify.cleared", "notify.kept_newer", "notify.sweep"])
        let last = trace.records.last
        XCTAssertEqual(last?.data["trigger"], .string("launch"))
        XCTAssertEqual(last?.data["delivered"], .int(3))
        XCTAssertEqual(last?.data["removed"], .int(1))
        XCTAssertEqual(last?.data["keptNotNeedsYou"], .int(1))
        await sweeper.dispose()
    }

    func testNothingKnownNothingRemoved() async {
        let port = FakePort(); let trace = FakeTrace()
        port.facts = [deliveredFact("q", 10)]
        let sweeper = makeSweeper(port: port, trace: trace, ready: { true }, news: { [] })
        await sweeper.request(.resume)
        await sweeper.idle()
        XCTAssertFalse(port.callList.contains("removeDelivered"))
        XCTAssertEqual(trace.records.last?.data["keptUnknown"], .int(1))
        await sweeper.dispose()
    }

    func testNoChannelNothingRemovedSweepSaysSo() async {
        let port = FakePort(); let trace = FakeTrace()
        port.facts = nil
        let sweeper = makeSweeper(port: port, trace: trace, ready: { true }, news: { [] })
        await sweeper.request(.launch)
        await sweeper.idle()
        XCTAssertEqual(port.callList, ["deliveredFacts"])
        XCTAssertEqual(trace.codes, ["notify.sweep"])
        XCTAssertEqual(trace.records.last?.outcome, .skip)
        await sweeper.dispose()
    }

    func testFailedRemoveTracedNeverSilent() async {
        let port = FakePort(); let trace = FakeTrace()
        port.facts = [deliveredFact("q", 10)]
        port.removeError = Boom()
        let news = [SessionNews(hostId: "h1", session: s1, at: at(20), needsYou: false)]
        let sweeper = makeSweeper(port: port, trace: trace, ready: { true }, news: { news })
        await sweeper.request(.launch)
        await sweeper.idle()
        XCTAssertTrue(trace.codes.contains("notify.remove_failed"))
        XCTAssertEqual(trace.records.last?.data["removed"], .int(0))
        await sweeper.dispose()
    }

    func testLearnedRequestsCoalescedAtMostOnePerWindow() async {
        let port = FakePort(); let trace = FakeTrace()
        port.facts = [deliveredFact("q", 10)]
        let news = [SessionNews(hostId: "h1", session: s1, at: at(20), needsYou: false)]
        let clock = Locked<Date>(at(0))
        let sweeper = makeSweeper(port: port, trace: trace, ready: { true }, news: { news }, coalesce: 2, clock: { clock.value })
        for _ in 0..<5 { await sweeper.request(.learned) }
        await sweeper.idle()
        func sweeps() -> Int { port.callList.filter { $0 == "deliveredFacts" }.count }
        XCTAssertEqual(sweeps(), 1)
        XCTAssertEqual(trace.records.last?.data["trigger"], .string("learned"))

        clock.value = at(1)
        await sweeper.request(.learned)
        await sweeper.idle()
        XCTAssertEqual(sweeps(), 1, "within the window: dropped")

        await sweeper.request(.resume)
        await sweeper.idle()
        XCTAssertEqual(sweeps(), 2, "resume is never coalesced")

        clock.value = at(3)
        await sweeper.request(.learned)
        await sweeper.idle()
        XCTAssertEqual(sweeps(), 3, "after the window: runs")
        await sweeper.dispose()
    }

    func testLearnedSweepThatChangedNothingLeavesNoRecord() async {
        let port = FakePort(); let trace = FakeTrace()
        let state = Locked<[SessionNews]>([])
        port.facts = [deliveredFact("q", 10)]
        let sweeper = makeSweeper(port: port, trace: trace, ready: { true }, news: { state.value })
        await sweeper.request(.learned)
        await sweeper.idle()
        port.facts = nil
        try? await Task.sleep(nanoseconds: 30_000_000)
        await sweeper.request(.learned)
        await sweeper.idle()
        XCTAssertEqual(port.callList.filter { $0 == "deliveredFacts" }.count, 2)
        XCTAssertTrue(trace.codes.isEmpty)

        state.value = [SessionNews(hostId: "h1", session: s1, at: at(20), needsYou: false)]
        try? await Task.sleep(nanoseconds: 30_000_000)
        port.facts = [deliveredFact("q", 10)]
        await sweeper.request(.learned)
        await sweeper.idle()
        XCTAssertEqual(trace.codes, ["notify.cleared", "notify.sweep"])
        XCTAssertEqual(trace.records.last?.data["removed"], .int(1))

        port.facts = []
        await sweeper.request(.launch)
        await sweeper.idle()
        await sweeper.request(.resume)
        await sweeper.idle()
        let triggers = trace.records.compactMap { $0.data["trigger"] }.suffix(2)
        XCTAssertEqual(triggers, [.string("launch"), .string("resume")])
        await sweeper.dispose()
    }

    func testRequestDuringSweepRunsOnceAfter() async {
        let port = FakePort(); let trace = FakeTrace()
        port.facts = []
        let sweeper = makeSweeper(port: port, trace: trace, ready: { true }, news: { [] })
        await sweeper.request(.launch)
        await sweeper.request(.resume)
        await sweeper.request(.resume)
        await sweeper.idle()
        XCTAssertEqual(port.callList.filter { $0 == "deliveredFacts" }.count, 2)
        await sweeper.dispose()
    }

    func testRoutedLiveActivityClearsReadOnlyWhenNeeded() async {
        let port = FakePort(); let trace = FakeTrace()
        port.activities = [LiveActivityFact(hostId: "h1", eventId: "la", status: "completed", category: "task_started", at: at(20))]
        port.facts = [deliveredFact("done", 5, status: "completed", category: "task_complete")]
        let sessionKey = s1
        let sweeper = DeliveredSweeper(
            port: port, ready: { true }, news: { [] },
            activitySession: { _ in sessionKey }, trace: trace, coalesce: 0.02, clock: { Date() }
        )
        await sweeper.request(.resume)
        await sweeper.idle()
        XCTAssertFalse(port.callList.contains("activityFacts"), "no Needs you delivered: no Live Activity read")

        port.clearCalls()
        port.facts = [deliveredFact("q", 10)]
        await sweeper.request(.resume)
        await sweeper.idle()
        XCTAssertTrue(port.callList.contains("activityFacts"))
        XCTAssertEqual(port.removedList, [["q"]])
        await sweeper.dispose()
    }

    func testRecordedDonePushIsNewsReadCallsOnLearned() {
        let store = AgentInventoryStore(clock: { self.at(100) })
        let learned = Locked(0)
        store.onLearned = { learned.mutate { $0 += 1 } }
        store.recordPush("h1", AgentPushInput(hostId: "h1", eventId: "ev", status: "completed", category: "task_complete", session: s1, at: at(20)))
        XCTAssertEqual(learned.value, 1)
        var latest = latestBySession(newsFromRows(hostId: "h1", rows: store.conversationsFor("h1")))
        XCTAssertEqual(latest[SessionRef(hostId: "h1", session: s1)]?.at, at(20))
        XCTAssertEqual(latest[SessionRef(hostId: "h1", session: s1)]?.asks, false)
        store.recordPush("h1", AgentPushInput(hostId: "h1", eventId: "ev2", status: "completed", category: "session_ended", session: s1, at: at(40)))
        XCTAssertEqual(learned.value, 2)
        XCTAssertEqual(store.endedCount("h1"), 1)
        latest = latestBySession(newsFromEnded(hostId: "h1", ended: [s1: at(40)]))
        XCTAssertEqual(latest[SessionRef(hostId: "h1", session: s1)]?.at, at(40))
        XCTAssertEqual(latest[SessionRef(hostId: "h1", session: s1)]?.asks, false)
    }

    func testBridgeSpeaksDeliveredFactsRemoveDeliveredActivityFacts() async {
        let port = FakePort(); let trace = FakeTrace()
        port.facts = [deliveredFact("q", 10)]
        let news = [SessionNews(hostId: "h1", session: s1, at: at(20), needsYou: false)]
        let sweeper = makeSweeper(port: port, trace: trace, ready: { true }, news: { news })
        await sweeper.request(.launch)
        await sweeper.idle()
        XCTAssertEqual(port.removedList, [["q"]])
        XCTAssertEqual(port.callList, ["deliveredFacts", "activityFacts", "removeDelivered"])
        await sweeper.dispose()
    }

    func testFakeCenterReceivesExactlyPlannedRemovals() async {
        let port = FakePort(); let trace = FakeTrace()
        port.facts = [deliveredFact("a", 1), deliveredFact("b", 2), deliveredFact("c", 30)]
        let news = [SessionNews(hostId: "h1", session: s1, at: at(5), needsYou: false)]
        let sweeper = makeSweeper(port: port, trace: trace, ready: { true }, news: { news })
        await sweeper.request(.launch)
        await sweeper.idle()
        XCTAssertEqual(port.removedList, [["a", "b"]])

        let count = try? await port.removeDelivered(["a", "zzz"])
        XCTAssertEqual(count, 1)
        await sweeper.dispose()
    }

    func testPerfSweep500Within5ms() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
                          "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
        var delivered: [DeliveredNotice] = []
        var news: [SessionNews] = []
        for i in 0..<500 {
            let session = agentSessionKey(agent: "claude", thread: "t-\(i % 50)")
            delivered.append(notice(i, session: session))
            news.append(SessionNews(hostId: "h1", session: session, at: at(100), needsYou: false))
        }
        let latest = latestBySession(news)
        var best = TimeInterval.greatestFiniteMagnitude
        for _ in 0..<20 {
            let start = Date()
            _ = planDeliveredClear(delivered: delivered, latest: latest)
            best = min(best, Date().timeIntervalSince(start))
        }
        print(String(format: "PERF_BUDGET shinnotifySweep500Ms=%.3f budgetMs=5 delivered=500", best * 1000))
        XCTAssertLessThanOrEqual(best * 1000, 5, "500-notice sweep took \(best * 1000) ms")
    }

    func notice(_ index: Int, session: String) -> DeliveredNotice {
        DeliveredNotice.parse([
            "id": "n-\(index)", "date": Int(at(10).timeIntervalSince1970 * 1000), "hostId": "h1",
            "eventId": "ev-\(index)", "status": "attention", "category": "question", "session": session,
        ])!
    }
}
