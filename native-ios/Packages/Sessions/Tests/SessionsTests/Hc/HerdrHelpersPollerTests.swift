import Foundation
import ShinModels
import XCTest
@testable import Sessions

/// Deterministic virtual clock: work runs only when the test advances time.
final class VirtualPollClock: HerdrPollClock {
    private struct Event {
        let at: Int
        let seq: Int
        let work: () -> Void
        let token: HerdrPollCancel
    }

    private(set) var nowMs: Int
    private var events: [Event] = []
    private var seq = 0

    init(nowMs: Int) { self.nowMs = nowMs }

    @discardableResult
    func schedule(after seconds: Double, _ work: @escaping () -> Void) -> HerdrPollCancel {
        let token = HerdrPollCancel()
        seq += 1
        events.append(Event(at: nowMs + Int((max(0, seconds) * 1000).rounded()), seq: seq, work: work, token: token))
        return token
    }

    var pendingCount: Int { events.filter { !$0.token.isCancelled }.count }

    func advance(byMs delta: Int) {
        let end = nowMs + delta
        while true {
            events.removeAll { $0.token.isCancelled }
            guard let next = events.filter({ $0.at <= end }).min(by: { ($0.at, $0.seq) < ($1.at, $1.seq) })
            else { break }
            events.removeAll { $0.seq == next.seq }
            nowMs = max(nowMs, next.at)
            next.work()
        }
        nowMs = end
    }

    func advance(bySeconds seconds: Double) { advance(byMs: Int((seconds * 1000).rounded())) }
}

/// Fake herdr-core: answers after `latency` on the virtual clock and records every call.
final class FakeHelpersRPC: HerdrHelpersRPC {
    struct Call: Equatable {
        let method: String
        let address: String?
        let atMs: Int
    }

    let clock: VirtualPollClock
    let startMs: Int
    var latency: Double = 0
    var terminals: [[String: Any]] = []
    var complete = false
    private(set) var calls: [Call] = []
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0
    private(set) var cancelled = 0
    private(set) var paramsSeen: [[String: Any]] = []

    init(clock: VirtualPollClock) {
        self.clock = clock
        startMs = clock.nowMs
    }

    func call(
        _ method: String, params: [String: Any], completion: @escaping (Result<[String: Any], Error>) -> Void
    ) -> HerdrPollCancel {
        calls.append(Call(method: method, address: params["terminal"] as? String, atMs: clock.nowMs - startMs))
        paramsSeen.append(params)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        let token = HerdrPollCancel()
        let reply: [String: Any] = method == "terminal.list"
            ? ["terminals": terminals, "hidden_finished": 0]
            : ["text": "out \(calls.count)", "complete": complete, "how": "stitched"]
        let replyEvent = clock.schedule(after: latency) { [weak self] in
            guard let self, !token.isCancelled else { return }
            token.cancel()
            self.inFlight -= 1
            completion(.success(reply))
        }
        // Cancelling a call closes it: its reply event leaves the clock too.
        return HerdrPollCancel { [weak self] in
            guard let self, !token.isCancelled else { return }
            token.cancel()
            replyEvent.cancel()
            self.cancelled += 1
            self.inFlight -= 1
        }
    }

    func times(_ method: String) -> [Double] {
        calls.filter { $0.method == method }.map { Double($0.atMs) / 1000 }
    }

    func reset() { calls = [] }
}

final class HerdrHelpersPollerTests: XCTestCase {
    static let t0 = 1_800_000_000_000

    private func row(
        _ address: String, parent: String? = "t2sh", status: String? = nil, finished: Bool = false,
        turn: Int? = nil, statusMs: Int? = nil
    ) -> [String: Any] {
        var row: [String: Any] = [
            "address": address, "state": finished ? "finished" : "live", "created_ms": Self.t0 - 60_000, "pid": 77,
        ]
        if let parent { row["parent"] = parent }
        if let status { row["status"] = ["state": status] }
        if finished {
            row["finished_ms"] = Self.t0 - 30_000
            row["exit_code"] = 0
        }
        if let turn { row["turn"] = turn }
        if let statusMs { row["status_ms"] = statusMs }
        return row
    }

    private func make(
        _ terminals: [[String: Any]], latency: Double = 0, select: String? = nil
    ) -> (VirtualPollClock, FakeHelpersRPC, HerdrHelpersPoller) {
        let clock = VirtualPollClock(nowMs: Self.t0)
        let rpc = FakeHelpersRPC(clock: clock)
        rpc.terminals = terminals
        rpc.latency = latency
        let poller = HerdrHelpersPoller(
            rootAddress: "t2sh", rpc: rpc, clock: clock, coreId: "mac-core", windows: false, initialSelection: select)
        return (clock, rpc, poller)
    }

    func testAdaptiveCadenceNonOverlappingGuardLifecycleStopAndIdleAutoPause() {
        // 1. Nothing before start(): 0 calls, 0 timers.
        do {
            let (clock, rpc, poller) = make([row("t5", status: "working")])
            clock.advance(bySeconds: 60)
            XCTAssertEqual(rpc.calls.count, 0)
            XCTAssertEqual(clock.pendingCount, 0)
            XCTAssertFalse(poller.isPolling)
        }

        // 2. Working: read every 2.0 s post-completion, list every 2nd tick (4.0 s); caller never sent.
        do {
            let (clock, rpc, poller) = make([row("t5", status: "working"), row("t6", status: "done")])
            var updates: [HerdrHelpersPollerSnapshot] = []
            poller.onUpdate = { updates.append($0) }
            poller.start()
            clock.advance(bySeconds: 10)
            XCTAssertEqual(rpc.times("terminal.read"), [0, 2, 4, 6, 8, 10])
            XCTAssertEqual(rpc.times("terminal.list"), [0, 4, 8])
            XCTAssertEqual(Set(rpc.calls.compactMap(\.address)), ["t5"], "initial selection: first in canonical order")
            XCTAssertTrue(rpc.paramsSeen.allSatisfy { $0["caller"] == nil })
            XCTAssertEqual(rpc.paramsSeen.first as NSDictionary?, ["all": true] as NSDictionary)
            XCTAssertEqual(rpc.paramsSeen[1]["lines"] as? Int, 160)
            XCTAssertEqual(updates.last?.subtree.visible.map(\.address), ["t5", "t6"])
            XCTAssertEqual(updates.last?.selected, "t5")
            XCTAssertEqual(updates.last?.reads["t5"]?.complete, false)
            XCTAssertEqual(rpc.maxInFlight, 1)

            // Blocked keeps the 2.0 s cadence; selecting is an interaction and refreshes at once.
            rpc.terminals = [row("t5", status: "working"), row("t7", status: "blocked")]
            rpc.reset()
            clock.advance(bySeconds: 1)
            poller.select("t7")
            clock.advance(bySeconds: 6)
            XCTAssertEqual(rpc.times("terminal.read"), [11, 13, 15, 17])
            XCTAssertEqual(rpc.times("terminal.list"), [11, 15], "a new selection starts a fresh tick")
            XCTAssertEqual(Set(rpc.calls.compactMap(\.address)), ["t7"])

            // Lifecycle: .inactive stops at once (in-flight call cancelled, 0 later calls); .active resumes.
            rpc.latency = 1.0
            rpc.reset()
            clock.advance(bySeconds: 2.5)
            XCTAssertEqual(rpc.inFlight, 1)
            poller.setLifecycle(.inactive)
            XCTAssertEqual(rpc.inFlight, 0)
            XCTAssertEqual(rpc.cancelled, 1)
            let before = rpc.calls.count
            clock.advance(bySeconds: 120)
            XCTAssertEqual(rpc.calls.count, before)
            XCTAssertEqual(clock.pendingCount, 0)
            poller.setLifecycle(.background)
            clock.advance(bySeconds: 30)
            XCTAssertEqual(rpc.calls.count, before)
            poller.setLifecycle(.active)
            XCTAssertEqual(rpc.calls.count, before + 1, "resume ticks immediately")
            XCTAssertEqual(rpc.calls.last?.method, "terminal.list")

            // stop(): in-flight cancelled, completion ignored, 0 further calls.
            poller.stop()
            XCTAssertEqual(rpc.inFlight, 0)
            let stopped = rpc.calls.count
            let updatesAtStop = updates.count
            clock.advance(bySeconds: 120)
            XCTAssertEqual(rpc.calls.count, stopped)
            XCTAssertEqual(updates.count, updatesAtStop)
            XCTAssertEqual(clock.pendingCount, 0)
            XCTAssertFalse(poller.isPolling)
        }

        // 3. Done / idle: 4.0 s, list every tick, read only when turn / status_ms changed.
        do {
            let (clock, rpc, poller) = make([row("t6", status: "done", turn: 2, statusMs: Self.t0)])
            poller.start()
            clock.advance(bySeconds: 12)
            XCTAssertEqual(rpc.times("terminal.list"), [0, 4, 8, 12])
            XCTAssertEqual(rpc.times("terminal.read"), [0])
            rpc.terminals = [row("t6", status: "idle", turn: 3, statusMs: Self.t0 + 13_000)]
            clock.advance(bySeconds: 4)
            XCTAssertEqual(rpc.times("terminal.read"), [0, 16])
            clock.advance(bySeconds: 8)
            XCTAssertEqual(rpc.times("terminal.read"), [0, 16])
            XCTAssertEqual(rpc.times("terminal.list"), [0, 4, 8, 12, 16, 20, 24])
            // Live but never reported a status: read each tick.
            rpc.terminals = [row("t6")]
            clock.advance(bySeconds: 8)
            XCTAssertEqual(rpc.times("terminal.read"), [0, 16, 28, 32])
            poller.stop()
        }

        // 4. Finished + complete: 0 more reads; list every 5.0 s only while a sibling is live, else 0 calls.
        do {
            let (clock, rpc, poller) = make(
                [row("t8", finished: true), row("t5", status: "working")], select: "t8")
            rpc.complete = true
            poller.start()
            clock.advance(bySeconds: 15)
            XCTAssertEqual(rpc.times("terminal.read"), [0])
            XCTAssertEqual(rpc.times("terminal.list"), [0, 5, 10, 15])
            rpc.terminals = [row("t8", finished: true), row("t5", finished: true)]
            clock.advance(bySeconds: 5)
            let settled = rpc.calls.count
            clock.advance(bySeconds: 300)
            XCTAssertEqual(rpc.calls.count, settled, "nothing live: 0 calls")
            XCTAssertEqual(rpc.times("terminal.read"), [0])
            XCTAssertEqual(clock.pendingCount, 0)
            // Selecting another helper starts again at once.
            poller.select("t5")
            XCTAssertEqual(rpc.calls.count, settled + 1)
            poller.stop()
        }

        // 5. 3.5 s latency: never two calls at once; the next tick waits 2.0 s after the last reply.
        do {
            let (clock, rpc, poller) = make([row("t5", status: "working")], latency: 3.5)
            poller.start()
            clock.advance(bySeconds: 40)
            XCTAssertEqual(rpc.maxInFlight, 1)
            XCTAssertEqual(rpc.times("terminal.list"), [0, 14.5, 29])
            XCTAssertEqual(rpc.times("terminal.read"), [3.5, 9, 18, 23.5, 32.5, 38])
            // Selecting while a call is in flight waits for it: still one at a time.
            poller.select("t5")
            clock.advance(bySeconds: 20)
            XCTAssertEqual(rpc.maxInFlight, 1)
            poller.stop()
        }

        // 6. 10-minute touch idle: auto-pause, 0 calls; an interaction resumes immediately.
        do {
            let (clock, rpc, poller) = make([row("t5", status: "working")])
            poller.start()
            clock.advance(bySeconds: 900)
            XCTAssertEqual(rpc.times("terminal.read").last, 598)
            XCTAssertTrue(rpc.calls.allSatisfy { $0.atMs < 600_000 })
            XCTAssertEqual(poller.pauseReason, .idle)
            XCTAssertFalse(poller.isPolling)
            XCTAssertEqual(clock.pendingCount, 0)
            poller.noteInteraction()
            XCTAssertEqual(rpc.calls.last?.atMs, 900_000)
            XCTAssertNil(poller.pauseReason)
            XCTAssertTrue(poller.isPolling)
            poller.stop()
        }
    }
    /// Round 2 P1-1: dropping a running poller cancels its in-flight call and its timers at once.
    func testDeinitCancelsInFlightCallAndTimersSynchronously() {
        let clock = VirtualPollClock(nowMs: Self.t0)
        let rpc = FakeHelpersRPC(clock: clock)
        rpc.terminals = [row("t5", status: "working")]
        rpc.latency = 1.0
        var poller: HerdrHelpersPoller? = HerdrHelpersPoller(
            rootAddress: "t2sh", rpc: rpc, clock: clock, coreId: "mac-core", windows: false)
        weak var weakPoller = poller
        poller?.start()
        XCTAssertEqual(rpc.inFlight, 1)
        XCTAssertGreaterThan(clock.pendingCount, 0)
        poller = nil
        XCTAssertNil(weakPoller, "no retain cycle through clock or RPC closures")
        XCTAssertEqual(rpc.inFlight, 0)
        XCTAssertEqual(rpc.cancelled, 1)
        XCTAssertEqual(clock.pendingCount, 0, "call timeout timer cancelled too")
        let calls = rpc.calls.count
        clock.advance(bySeconds: 60)
        XCTAssertEqual(rpc.calls.count, calls)
    }

    /// Round 2 P1-2: an explicitly selected helper that leaves `terminal.list` falls back to the next visible one.
    func testRemovedExplicitSelectionFallsBackToNextVisibleHelper() {
        let (clock, rpc, poller) = make([row("t5", status: "working"), row("t6", status: "done")], select: "t6")
        var updates: [HerdrHelpersPollerSnapshot] = []
        poller.onUpdate = { updates.append($0) }
        poller.start()
        clock.advance(bySeconds: 1)
        XCTAssertEqual(poller.selected, "t6")
        XCTAssertEqual(rpc.calls.last?.address, "t6")
        rpc.terminals = [row("t5", status: "working")]
        rpc.reset()
        clock.advance(bySeconds: 4)
        XCTAssertEqual(poller.selected, "t5")
        XCTAssertEqual(updates.last?.selected, "t5")
        XCTAssertEqual(rpc.calls.map(\.method), ["terminal.list", "terminal.read"])
        XCTAssertEqual(rpc.calls.last?.address, "t5", "the removed helper is never read again")
        rpc.reset()
        clock.advance(bySeconds: 20)
        XCTAssertFalse(rpc.calls.contains { $0.address == "t6" })
        XCTAssertEqual(poller.selected, "t5")
        poller.stop()
    }
}
