import CryptoKit
import Foundation
import ShinKit
import XCTest
@testable import ShinTrace

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

final class FakeStore: TapTraceStore, @unchecked Sendable {
    private let lock = NSLock()
    private var savedLines: [String] = []
    var broken = false

    var saved: [String] { lock.withLock { savedLines } }

    func load() throws -> [String] {
        if broken { throw NSError(domain: "fake", code: 1) }
        return lock.withLock { savedLines }
    }

    func save(_ lines: [String]) throws {
        if broken { throw NSError(domain: "fake", code: 1) }
        lock.withLock { savedLines = lines }
    }

    func clear() throws {
        if broken { throw NSError(domain: "fake", code: 1) }
        lock.withLock { savedLines = [] }
    }
}

func makeClock(_ start: Date) -> (now: @Sendable () -> Date, advance: @Sendable (TimeInterval) -> Void) {
    let box = ClockBox(start)
    let now: @Sendable () -> Date = { box.lock.lock(); defer { box.lock.unlock() }; return box.value }
    let advance: @Sendable (TimeInterval) -> Void = { seconds in box.lock.lock(); defer { box.lock.unlock() }; box.value = box.value.addingTimeInterval(seconds) }
    return (now, advance)
}

final class ClockBox: @unchecked Sendable {
    var value: Date
    let lock = NSLock()
    init(_ value: Date) { self.value = value }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try body() }
}

let traceEvent = "ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12"
let traceSession = "3d1c25ed3d987a5f3c7bef99e08c918c"

final class TapTraceTests: XCTestCase {
    func testTraceTabIdIsAppLocalCounterStablePerTab() {
        let a = traceTabId("tab-uuid-a")
        let b = traceTabId("tab-uuid-b")
        XCTAssertGreaterThan(a, 0)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(traceTabId("tab-uuid-a"), a)
    }

    func testRecordHasTraceV1Shape() throws {
        let t0 = Date(timeIntervalSince1970: 1_764_000_000)
        let clock = makeClock(t0)
        let trace = TapTrace(clock: clock.now)
        trace.record(.tapNotification, event: traceEvent, session: traceSession)
        trace.record(.decideSessionGone, event: traceEvent, session: traceSession, data: ["kind": .string("sessionList"), "note": .bool(true)])
        let json = trace.records.last!.jsonObject()
        XCTAssertEqual(json["v"], JSONValue.int(1))
        XCTAssertEqual(json["layer"], JSONValue.string("app"))
        XCTAssertEqual(json["event"], JSONValue.string(traceEvent))
        XCTAssertEqual(json["session"], JSONValue.string(traceSession))
        XCTAssertEqual(json["step"], JSONValue.string("decide"))
        XCTAssertEqual(json["outcome"], JSONValue.string("ok"))
        XCTAssertEqual(json["reason"], JSONValue.string("decide.session_gone"))
        XCTAssertEqual(json["data"], JSONValue.object(["kind": JSONValue.string("sessionList"), "note": JSONValue.bool(true)]))
        let at = json["at"]!.stringValue!
        XCTAssertTrue(at.hasSuffix("Z"))
        XCTAssertEqual(TapTraceRecord(json: json)?.jsonObject(), json)
    }

    func testNonHookIdBecomesInHexAndBadSessionDropped() {
        let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
        let trace = TapTrace(clock: clock.now)
        trace.record(stop: .fail, reason: .pushInvalid, event: "x y")
        trace.record(.rowRead, session: "not-a-session")
        for record in trace.records {
            XCTAssertNotNil(record.event.range(of: #"^in-[a-f0-9]{16}$"#, options: .regularExpression))
            XCTAssertNil(record.session)
        }
    }

    func testConnectAndShownBelongToTapForAWhile() {
        let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
        let trace = TapTrace(clock: clock.now)
        trace.record(.tapLiveActivity, event: traceEvent, session: traceSession)
        clock.advance(30)
        trace.record(.connectAlive)
        XCTAssertEqual(trace.records.last!.event, traceEvent)
        XCTAssertEqual(trace.records.last!.session, traceSession)
        clock.advance(TapTrace.tapWindow)
        trace.record(.connectReconnected)
        XCTAssertTrue(trace.records.last!.event.hasPrefix("in-"))
    }

    func testRingKeepsMemoryLimitAndKeptLimitSurviveLaunch() async {
        let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
        let store = FakeStore()
        let trace = TapTrace(clock: clock.now, store: store)
        for i in 0..<(TapTrace.memoryLimit + 50) {
            trace.record(.rowRead, data: ["i": .int(i)])
        }
        await trace.flush()
        XCTAssertEqual(trace.records.count, TapTrace.memoryLimit)
        XCTAssertEqual(trace.records.first!.data?["i"], JSONValue.int(50))
        XCTAssertEqual(store.saved.count, TapTrace.keptLimit)

        let next = TapTrace(clock: clock.now, store: store)
        next.record(.tapRow, event: traceEvent)
        await next.load()
        XCTAssertEqual(next.records.count, TapTrace.keptLimit + 1)
        XCTAssertEqual(next.records.last!.reason, .tapRow)
        XCTAssertEqual(next.records.first!.data?["i"], JSONValue.int(TapTrace.memoryLimit + 50 - TapTrace.keptLimit))
    }

    func testSecondsBucketedToLowerBound() {
        XCTAssertEqual(traceSeconds(0), 0)
        XCTAssertEqual(traceSeconds(9), 0)
        XCTAssertEqual(traceSeconds(10), 10)
        XCTAssertEqual(traceSeconds(599), 300)
        XCTAssertEqual(traceSeconds(600), 600)
        XCTAssertEqual(traceSeconds(18_000), 14_400)
        XCTAssertEqual(traceSeconds(259_200), 86_400)
        XCTAssertEqual(traceSeconds(-5), 0)
    }

    func testStickyStepsKeepOwnNewestAcrossLaunches() async {
        let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
        let store = FakeStore()
        let trace = TapTrace(clock: clock.now, store: store)
        trace.record(.appLaunched, data: ["prev": .string("none")])
        for i in 0..<(TapTrace.stickyLimit + 20) {
            trace.record(.unlockPrompted, data: ["i": .int(i)])
        }
        for i in 0..<(TapTrace.memoryLimit + 50) {
            trace.record(.rowRead, data: ["i": .int(i)])
        }
        await trace.flush()
        let sticky = trace.records.filter { TapTrace.stickySteps.contains($0.step) }
        XCTAssertEqual(sticky.count, TapTrace.stickyLimit)
        XCTAssertEqual(trace.records.filter { !TapTrace.stickySteps.contains($0.step) }.count, TapTrace.memoryLimit)
        XCTAssertEqual(sticky.first!.data?["i"], JSONValue.int(20))
        XCTAssertEqual(sticky.last!.data?["i"], JSONValue.int(TapTrace.stickyLimit + 19))

        let next = TapTrace(clock: clock.now, store: store)
        await next.load()
        XCTAssertEqual(next.records.filter { TapTrace.stickySteps.contains($0.step) }.count, TapTrace.stickyLimit)
        XCTAssertEqual(next.records.filter { !TapTrace.stickySteps.contains($0.step) }.count, TapTrace.keptLimit)
        XCTAssertEqual(next.records.first!.step, TapStep.unlock)
    }

    func testAppLaunchedNamesGapAndPrevOncePerProcess() async {
        let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
        let store = FakeStore()
        let before = TapTrace(clock: clock.now, store: store)
        before.record(.appForeground)
        clock.advance(60)
        before.record(.appBackground)
        clock.advance(60)
        before.record(.rowRead)
        await before.flush()

        clock.advance(7_200)
        let next = TapTrace(clock: clock.now, store: store)
        await next.load()
        next.recordLaunch()
        next.recordLaunch()
        let launches = next.records.filter { $0.reason == .appLaunched }
        XCTAssertEqual(launches.count, 1)
        XCTAssertEqual(launches[0].data, ["since_last_record_s": JSONValue.int(3_600), "prev": JSONValue.string("app.background"), "clean": JSONValue.bool(true)] as [String: JSONValue])

        let fresh = TapTrace(clock: clock.now, store: FakeStore())
        await fresh.load()
        fresh.recordLaunch()
        XCTAssertEqual(fresh.records.last!.data, ["prev": JSONValue.string("none"), "clean": JSONValue.bool(false)] as [String: JSONValue])
    }

func testReadIsTracedOnlyWhenRowsChanged() {
        let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
        let trace = TapTrace(clock: clock.now)
        var lastRows: [String]?
        func read(_ rows: [String]) {
            if rows != lastRows {
                trace.record(.rowSnapshot, data: ["rows": .int(rows.count)])
                lastRows = rows
            }
            trace.record(.rowRead, data: ["rows": .int(rows.count)])
        }
        for _ in 0..<5 { read(["c_1:working"]) }
        XCTAssertEqual(trace.records.count(where: { $0.reason == .rowSnapshot }), 1)
        read(["c_1:done"])
        XCTAssertEqual(trace.records.count(where: { $0.reason == .rowSnapshot }), 2)
        XCTAssertEqual(trace.records.count(where: { $0.reason == .rowRead }), 6)
    }

    func testBrokenStoreCountsFailuresAndNeverThrows() async {
        let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
        let store = FakeStore()
        store.broken = true
        let trace = TapTrace(clock: clock.now, store: store)
        trace.record(.tapRow, event: traceEvent)
        await trace.flush()
        await trace.load()
        XCTAssertEqual(trace.failures, 2)
        XCTAssertEqual(trace.records.count, 1)
    }

    func testBundleHoldsWindowAndAppRecords() {
        let t0 = Date(timeIntervalSince1970: 1_764_000_000)
        let clock = makeClock(t0)
        let trace = TapTrace(clock: clock.now)
        trace.record(.tapRow, event: traceEvent)
        clock.advance(3_600)
        trace.record(.tapNotification, event: traceEvent)
        let bundle = trace.bundle(since: 1_800)
        XCTAssertEqual(bundle.version, 1)
        XCTAssertTrue(bundle.hook.isEmpty)
        XCTAssertEqual(bundle.app.count, 1)
        XCTAssertEqual(bundle.windowFrom, clock.now())
    }

    func testExportedTraceNamesNoHostUserPathOrText() throws {
        let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
        let trace = TapTrace(clock: clock.now)
        trace.record(.tapNotification, event: traceEvent, session: traceSession, data: [
            "host": .string(traceHost("secret-host-id")),
            "kind": .string("session"),
        ])
        let text = try traceExportText(trace.bundle())
        for secret in ["secret-host-id", "example-mac.local", "/Users/", "xxxxx", "\"dev\""] {
            XCTAssertFalse(text.contains(secret), secret)
        }
        XCTAssertFalse(text.contains("secret-host"))
        for record in trace.records where record.outcome != .ok {
            XCTAssertNotNil(record.reason)
        }
        let digest = SHA256.hash(data: Data("secret-host-id".utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(traceHost("secret-host-id"), String(digest.prefix(12)))
    }

    func testRecordingTenThousandEventsWithin50ms() throws {
        try perfBudgetGate()
        var best = Double.greatestFiniteMagnitude
        var runs: [Double] = []
        for _ in 0..<3 {
            let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
            let trace = TapTrace(clock: clock.now)
            let start = DispatchTime.now()
            for _ in 0..<10_000 {
                trace.record(.rowRead, data: ["i": .int(1)])
            }
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds &- start.uptimeNanoseconds) / 1_000_000
            runs.append(elapsedMs)
            best = min(best, elapsedMs)
            XCTAssertLessThanOrEqual(trace.records.count, TapTrace.memoryLimit + TapTrace.stickyLimit)
        }
        print("PERF_BUDGET name=shintrace-10k-appends best_ms=\(best) budget_ms=50 runs_ms=\(runs)")
        XCTAssertLessThanOrEqual(best, 50, "10k appends best-of-3 \(runs) ms")
    }

    func testEveryEarlyReturnRequiresTraceReason() {
        let sink = TapTrace(clock: { Date(timeIntervalSince1970: 1_764_000_000) })
        for reason in TapReason.allCases {
            sink.record(stop: .fail, reason: reason, event: traceEvent)
            sink.record(stop: .skip, reason: reason, event: traceEvent)
            sink.record(TraceEntry.stopped(.retry, reason: reason, event: traceEvent))
        }
        XCTAssertEqual(sink.records.count, TapReason.allCases.count * 3)
        XCTAssertTrue(sink.records.allSatisfy { $0.reason != nil })
        XCTAssertEqual(TapReason.allCases.count, 91)
        for reason in TapReason.allCases {
            XCTAssertEqual(reason.step.rawValue + "." + reason.code, reason.rawValue)
        }
    }

    /// PW-7: `formatTraceDate` built a fresh `ISO8601DateFormatter` per record (up to 200 every 30 s).
    func testFormatterIsReusedAcrossManyEvents() throws {
        _ = try TapTraceRecord(at: Date(timeIntervalSince1970: 1_764_000_000), step: .row, event: "warmup").encodedLine()
        let created = TraceDateFormatters.instancesCreated
        for index in 0..<200 {
            _ = try TapTraceRecord(at: Date(timeIntervalSince1970: 1_764_000_000 + Double(index)),
                                   step: .row, event: "evt-\(index)").encodedLine()
        }
        XCTAssertEqual(TraceDateFormatters.instancesCreated, created, "encoding 200 events allocates no formatter")
    }

    func testSinkAcceptsShinKitEntries() {
        let sink = TapTrace(clock: { Date(timeIntervalSince1970: 1_764_000_000) })
        let gate: any TraceSink = sink
        gate.record(.passed(reason: TapReason.tapRow, event: traceEvent))
        XCTAssertEqual(sink.records.count, 1)
    }
}
