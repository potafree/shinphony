import AppWiring
import Foundation
import ShinKit
import ShinKitTesting
import XCTest

/// #979 PW-C2 (P1-3): the Home live snapshot refresher has no loop. A dirty visible session arms one delayed
/// refresh at `max(lastRefresh + interval, now)`; with nothing dirty (or Home hidden) it never wakes. The in-memory
/// path hands the decoded image to the card and encodes JPEG only for the throttled disk write. #811's
/// criterion (≤ 6 refreshes and ≤ 1 disk write for 5 s of 60 Hz output) stays in HomeLiveSnapshotRefresherTests.
@MainActor
final class HomeLiveSnapshotRefresherWakeupTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let target = HomeLiveSnapshotRefresher.Target(sessionID: "open-1", key: "target:s1/hc:t2sh")

    private final class Frame {}

    private func make(
        _ clock: ManualClock, power: FakePowerStateSource = FakePowerStateSource()
    ) -> (HomeLiveSnapshotRefresher, WakeupCounter) {
        let refresher = HomeLiveSnapshotRefresher()
        let encodes = WakeupCounter()
        refresher.now = { clock.wallTime }
        refresher.sleep = { try await clock.sleep(for: $0) }
        refresher.powerState = power
        let target = self.target
        refresher.visibleTargets = { [target] }
        refresher.capture = { _ in
            HomeLiveSnapshotRefresher.Captured(image: Frame(), capturedAt: clock.wallTime) {
                encodes.value += 1
                return Data([0xFF, 0xD8, 0xFF])
            }
        }
        return (refresher, encodes)
    }

    private func drain() async {
        for _ in 0..<20 { await Task.yield() }
    }

    func testHomeLiveSnapshotRefresherZeroWakeupsWhileClean() async {
        let clock = ManualClock(wallTime: start)
        let (refresher, _) = make(clock)
        refresher.start()
        for _ in 0..<60 {
            clock.advance(by: .seconds(1))
            await drain()
        }
        print("PW-C2 measured: clean 60 virtual s wakeups=\(refresher.wakeups) armed=\(clock.sleeperCount)")
        XCTAssertEqual(refresher.wakeups, 0, "60 virtual s with nothing dirty: 0 ticks")
        XCTAssertEqual(clock.sleeperCount, 0, "no timer is even armed")

        // Dirty but Home hidden: still nothing armed, forever.
        refresher.isVisible = { false }
        refresher.markDirty("open-1")
        for _ in 0..<60 {
            clock.advance(by: .seconds(1))
            await drain()
        }
        XCTAssertEqual(refresher.wakeups, 0, "Home hidden: 0 ticks")
        XCTAssertEqual(clock.sleeperCount, 0)

        // Dirty, but only for a session that is not on Home: nothing to refresh, nothing armed.
        refresher.isVisible = { true }
        refresher.markDirty("not-on-home")
        refresher.reconsider()
        await drain()
        XCTAssertEqual(refresher.memoryRefreshes, 1, "Home visible again re-arms once for the dirty card")
        clock.advance(by: .seconds(5))
        await drain()
        XCTAssertEqual(clock.sleeperCount, 0)
        let settled = refresher.wakeups
        for _ in 0..<60 {
            refresher.markDirty("not-on-home")
            clock.advance(by: .seconds(1))
            await drain()
        }
        XCTAssertEqual(refresher.wakeups, settled, "output of a session that is not on Home arms nothing")
    }

    func testDirtyVisibleSessionRefreshesOncePerSecondAndThreeSecondsUnderLowPowerMode() async {
        let clock = ManualClock(wallTime: start)
        let power = FakePowerStateSource()
        let (refresher, _) = make(clock, power: power)
        refresher.start()
        // 60 Hz output for 30 virtual s.
        for _ in 0..<1_800 {
            refresher.markDirty("open-1")
            clock.advance(by: .microseconds(16_667))
            await drain()
        }
        let nominal = refresher.memoryRefreshes
        XCTAssertGreaterThanOrEqual(nominal, 29)
        XCTAssertLessThanOrEqual(nominal, 31, "1 s pacing: ~30 refreshes in 30 s")
        XCTAssertEqual(refresher.wakeups, nominal, "every wakeup refreshes; none is idle")

        power.set(PowerStateSnapshot(isLowPowerMode: true))
        XCTAssertEqual(refresher.currentInterval, 3)
        for _ in 0..<1_800 {
            refresher.markDirty("open-1")
            clock.advance(by: .microseconds(16_667))
            await drain()
        }
        let lowPower = refresher.memoryRefreshes - nominal
        print("PW-C2 measured: 60 Hz output 30 virtual s refreshes nominal=\(nominal) lowPower=\(lowPower)")
        XCTAssertGreaterThanOrEqual(lowPower, 9)
        XCTAssertLessThanOrEqual(lowPower, 11, "Low Power Mode: 3 s pacing, ~10 refreshes in 30 s")

        power.set(PowerStateSnapshot(thermalState: .serious))
        XCTAssertEqual(refresher.currentInterval, 3, "thermal >= serious paces like Low Power Mode")
        power.set(.nominal)
        XCTAssertEqual(refresher.currentInterval, 1)

        // Output stops: after the last pending refresh nothing is armed.
        clock.advance(by: .seconds(5))
        await drain()
        let after = refresher.wakeups
        for _ in 0..<60 {
            clock.advance(by: .seconds(1))
            await drain()
        }
        XCTAssertEqual(refresher.wakeups, after, "clean again: 0 wakeups")
        XCTAssertEqual(clock.sleeperCount, 0)
    }

    func testHidingHomeCancelsThePendingRefresh() async {
        let clock = ManualClock(wallTime: start)
        let (refresher, _) = make(clock)
        refresher.start()
        refresher.markDirty("open-1")
        await drain()
        XCTAssertEqual(refresher.memoryRefreshes, 1, "the first dirty frame refreshes at once")
        refresher.markDirty("open-1")
        await clock.waitForSleepers(1)
        refresher.isScrolling = { true }
        refresher.reconsider()
        await drain()
        XCTAssertEqual(clock.sleeperCount, 0, "scrolling cancels the armed refresh")
        clock.advance(by: .seconds(10))
        await drain()
        XCTAssertEqual(refresher.memoryRefreshes, 1)
        refresher.isScrolling = { false }
        refresher.reconsider()
        await drain()
        XCTAssertEqual(refresher.memoryRefreshes, 2, "scroll end re-arms once for the dirty card")
        refresher.stop()
        refresher.markDirty("open-1")
        await drain()
        XCTAssertEqual(clock.sleeperCount, 0, "stopped: nothing arms")
    }

    func testMemoryRefreshPathEncodesZeroJPEG() async {
        let clock = ManualClock(wallTime: start)
        let (refresher, encodes) = make(clock)
        var applied: [AnyObject] = []
        refresher.applyMemory = { _, image, _ in applied.append(image) }
        var written: [Data] = []
        refresher.writeDisk = { _, data, _ in written.append(data) }

        // 60 Hz output for 5 s, ticked at 60 Hz (the #811 criterion).
        for step in 0 ..< 300 {
            refresher.markDirty("open-1")
            await refresher.tick(now: start.addingTimeInterval(Double(step) / 60.0))
        }
        print("PW-C2 measured: 60 Hz 5 s memoryRefreshes=\(refresher.memoryRefreshes) diskWrites=\(refresher.diskWrites) jpegEncodes=\(encodes.value)")
        XCTAssertGreaterThanOrEqual(refresher.memoryRefreshes, 1)
        XCTAssertLessThanOrEqual(refresher.memoryRefreshes, 6)
        XCTAssertEqual(refresher.diskWrites, 1)
        XCTAssertEqual(applied.count, refresher.memoryRefreshes)
        XCTAssertTrue(applied.allSatisfy { $0 is Frame }, "the card gets the decoded image, not JPEG bytes")
        XCTAssertEqual(encodes.value, 1, "JPEG is encoded only for the one disk write")
        XCTAssertEqual(refresher.jpegEncodes, refresher.diskWrites)
        XCTAssertEqual(refresher.memoryRefreshes - refresher.jpegEncodes, refresher.memoryRefreshes - 1,
                       "memory-only refreshes encode 0 JPEG")
        XCTAssertEqual(written, [Data([0xFF, 0xD8, 0xFF])])
    }

    func testHotCacheTimesFollowTheInMemoryFrameWithoutNewBytes() {
        let cache = HomeSnapshotHotCache()
        cache.store(Data("jpeg".utf8), capturedAt: start, key: "k", sessionID: "s")
        cache.touch(key: "k", shownAt: start.addingTimeInterval(4))
        XCTAssertEqual(cache.times["k"], start.addingTimeInterval(4))
        XCTAssertEqual(cache.times["s"], start.addingTimeInterval(4))
        XCTAssertEqual(cache.entry(for: "k")?.capturedAt, start, "the stored bytes keep their own time")
        cache.touch(key: "k", shownAt: start)
        XCTAssertEqual(cache.times["k"], start.addingTimeInterval(4), "never moves back")
        cache.touch(key: "missing", shownAt: start)
        XCTAssertNil(cache.times["missing"])
    }

    func testBackgroundExitCapturesOnlyFrontDirtySession() async {
        let refresher = HomeLiveSnapshotRefresher()
        let flushes = WakeupCounter()
        var captured: [String] = []
        let capture: (String) -> Bool = { id in
            captured.append(id)
            return true
        }
        let flush: @Sendable () async -> Void = { flushes.value += 1 }
        for id in ["a", "b", "c", "d", "e", "f", "g", "h"] { refresher.markDirty(id) }

        var exit = refresher.captureForBackgroundExit(front: "b", captureSync: capture, flushIndex: flush)
        XCTAssertEqual(exit, ["b"], "8 dirty sessions: only the front one is captured synchronously")
        XCTAssertFalse(refresher.isDirty("b"))
        XCTAssertTrue(refresher.isDirty("a"))

        exit = refresher.captureForBackgroundExit(front: "b", captureSync: capture, flushIndex: flush)
        XCTAssertEqual(exit, [], "a front session captured since its last output is not captured again")
        exit = refresher.captureForBackgroundExit(front: nil, captureSync: capture, flushIndex: flush)
        XCTAssertEqual(exit, [], "no front session (Home in front): no synchronous capture")
        exit = refresher.captureForBackgroundExit(front: "clean", captureSync: capture, flushIndex: flush)
        XCTAssertEqual(exit, [])
        XCTAssertEqual(captured, ["b"], "at most 1 synchronous capture per exit")

        refresher.markDirty("b")
        refresher.didCapture("b")
        XCTAssertFalse(refresher.isDirty("b"), "any capture clears the dirty mark")

        let flushed = expectation(description: "flushIndex once per exit")
        Task {
            while flushes.value < 4 { await Task.yield() }
            flushed.fulfill()
        }
        await fulfillment(of: [flushed], timeout: 5)
        XCTAssertEqual(flushes.value, 4, "flushIndex() runs once on every background exit")
    }
}

private final class WakeupCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0

    var value: Int {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}
