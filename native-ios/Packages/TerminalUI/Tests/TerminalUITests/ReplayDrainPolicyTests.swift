import XCTest
@testable import TerminalUI

/// TF-239 §4.4 (P3-1): the pure replay-drain policy.
///
/// These cover every enter condition, the quiet threshold
/// `Q = max(150 ms, 1.5 × inter-chunk-gap p95)` with its 1 s cap, the 20 s hard
/// cap, the 700 ms indicator threshold, and that normal streaming never drains.
final class ReplayDrainPolicyTests: XCTestCase {
    private let clear = Data("\u{1B}[2J".utf8)

    private func bytes(_ count: Int) -> Data { Data(repeating: 0x78, count: count) }

    private func note(_ policy: inout ReplayDrainPolicy, _ data: Data, at now: Double,
                      rows: Int = 100, before: Int = 100, sync: Bool = false) -> ReplayDrainPolicy.Update {
        policy.noteChunk(data, at: now, totalRows: rows, totalBefore: before, isSynchronizedOutput: sync)
    }

    // MARK: Enter

    func testClearInsidePostResizeWindowEntersDrain() {
        var policy = ReplayDrainPolicy()
        policy.lastResizeReportAt = 9.5
        let update = note(&policy, clear, at: 10.0)

        XCTAssertEqual(update, .draining)
        XCTAssertTrue(policy.isDraining)
        XCTAssertEqual(policy.reason, .clearReplay)
        XCTAssertEqual(policy.bytesDrained, clear.count)
    }

    func testClearInsideAttachWindowEntersDrain() {
        var policy = ReplayDrainPolicy()
        policy.lastAttachAt = 9.0
        let update = note(&policy, clear, at: 10.0)

        XCTAssertEqual(update, .draining)
        XCTAssertEqual(policy.reason, .clearReplay)
    }

    func testScrollbackShrinkInsideWindowEntersDrain() {
        var policy = ReplayDrainPolicy()
        policy.lastResizeReportAt = 9.9
        let update = note(&policy, Data("plain".utf8), at: 10.0, rows: 80, before: 100)

        XCTAssertEqual(update, .draining)
        XCTAssertEqual(policy.reason, .clearReplay)
    }

    func testClearOutsideAllWindowsDoesNotEnter() {
        var policy = ReplayDrainPolicy()
        let update = note(&policy, clear, at: 10.0)

        XCTAssertEqual(update, .none)
        XCTAssertFalse(policy.isDraining)
    }

    func testSustainedBurstAfterClearEntersDrain() {
        var policy = ReplayDrainPolicy()
        let first = note(&policy, clear, at: 0, rows: 100, before: 100)
        XCTAssertEqual(first, .none, "a lone small clear is not a burst")

        let second = note(&policy, bytes(150 * 1024), at: 0.1)
        XCTAssertEqual(second, .none, "150 KiB is below the 256 KiB threshold")
        let third = note(&policy, bytes(150 * 1024), at: 0.2)
        XCTAssertEqual(third, .draining, "300 KiB within 500 ms of the clear")
        XCTAssertEqual(policy.reason, .clearReplay)
    }

    func testBurstOutsideWindowDoesNotEnter() {
        var policy = ReplayDrainPolicy()
        _ = note(&policy, clear, at: 0)
        let update = note(&policy, bytes(300 * 1024), at: 0.6)

        XCTAssertEqual(update, .none, "0.6 s after the clear is outside the 500 ms window")
        XCTAssertFalse(policy.isDraining)
    }

    func testSynchronizedBulkBlockEntersDrain() {
        var policy = ReplayDrainPolicy()
        _ = note(&policy, bytes(100 * 1024), at: 0, sync: true)
        _ = note(&policy, bytes(100 * 1024), at: 0.05, sync: true)
        XCTAssertFalse(policy.isDraining, "200 KiB stays on the fast synchronized path")
        let update = note(&policy, bytes(100 * 1024), at: 0.1, sync: true)

        XCTAssertEqual(update, .draining)
        XCTAssertEqual(policy.reason, .synchronizedBulk)
    }

    func testSmallSynchronizedBlockNeverDrains() {
        var policy = ReplayDrainPolicy()
        for step in 0 ..< 4 {
            let update = note(&policy, bytes(32 * 1024), at: Double(step) * 0.05, sync: true)
            XCTAssertEqual(update, .none)
        }
        XCTAssertFalse(policy.isDraining)
    }

    func testNormalStreamingNeverDrains() {
        var policy = ReplayDrainPolicy()
        for step in 0 ..< 256 {
            let update = note(&policy, bytes(4 * 1024), at: Double(step) * 0.001)
            XCTAssertEqual(update, .none, "no clear and no sync block at step \(step)")
        }
        XCTAssertFalse(policy.isDraining)
    }

    // MARK: Quiet threshold

    /// Q is shaped by gaps *inside* the drain (idle gaps before it do not count).
    private func drainingPolicy() -> ReplayDrainPolicy {
        var policy = ReplayDrainPolicy()
        policy.lastResizeReportAt = 0
        XCTAssertEqual(note(&policy, clear, at: 0), .draining)
        return policy
    }

    func testQuietThresholdScalesWithInterChunkGapP95() {
        var policy = drainingPolicy()
        for step in 1 ... 20 {
            _ = note(&policy, Data("x".utf8), at: Double(step) * 0.2)
        }
        XCTAssertEqual(policy.quietThreshold, 0.3, accuracy: 0.001, "1.5 × 200 ms")
    }

    func testQuietThresholdKeepsTheFloorForTightGaps() {
        var policy = drainingPolicy()
        for step in 1 ... 20 {
            _ = note(&policy, Data("x".utf8), at: Double(step) * 0.01)
        }
        XCTAssertEqual(policy.quietThreshold, 0.150, accuracy: 0.001)
    }

    /// Idle pauses outside a drain must not shape `Q`: four >=1 s gaps before a
    /// replay would otherwise pin a 5 ms LAN drain to the 1 s cap.
    func testIdlePausesBeforeDrainDoNotPolluteQuietThreshold() {
        var policy = ReplayDrainPolicy()
        for step in 0 ..< 5 {
            _ = note(&policy, Data("idle".utf8), at: Double(step) * 5.0)
        }
        XCTAssertEqual(policy.quietThreshold, 0.150, accuracy: 0.001,
                       "idle gaps before a drain do not move Q")

        policy.lastResizeReportAt = 25.0
        XCTAssertEqual(note(&policy, clear, at: 25.0), .draining)
        for step in 1 ... 5 {
            _ = note(&policy, Data("x".utf8), at: 25.0 + Double(step) * 0.01)
        }
        XCTAssertEqual(policy.quietThreshold, 0.150, accuracy: 0.001,
                       "a fast replay is not pinned to the 1 s cap by earlier idle pauses")
    }

    func testQuietThresholdIsCappedAtOneSecond() {
        var policy = drainingPolicy()
        for step in 1 ... 8 {
            _ = note(&policy, Data("x".utf8), at: Double(step) * 1.0)
        }
        XCTAssertEqual(policy.quietThreshold, 1.0, accuracy: 0.001, "a noisy link must not stall forever")
    }

    // MARK: Release

    func testReleaseOnClosingSynchronizedOutput() {
        var policy = ReplayDrainPolicy()
        policy.lastResizeReportAt = 0
        let entered = note(&policy, clear, at: 0, sync: true)
        XCTAssertEqual(entered, .draining)

        let update = note(&policy, Data("tail".utf8), at: 0.05, sync: false)
        XCTAssertEqual(update, .release)
        XCTAssertTrue(policy.isDraining, "the policy leaves the teardown to the view")
    }

    func testQuietReleaseAfterThreshold() {
        var policy = ReplayDrainPolicy()
        policy.lastResizeReportAt = 0
        _ = note(&policy, clear, at: 0)

        XCTAssertFalse(policy.shouldReleaseForQuiet(at: 0.10))
        XCTAssertTrue(policy.shouldReleaseForQuiet(at: 0.15))
    }

    func testMaxHoldCapIsTwentySeconds() {
        var policy = ReplayDrainPolicy()
        policy.lastResizeReportAt = 0
        _ = note(&policy, clear, at: 0)

        XCTAssertFalse(policy.shouldReleaseForMaxHold(at: 19.99))
        XCTAssertTrue(policy.shouldReleaseForMaxHold(at: 20.0))
    }

    func testUserDragSuppressesReentry() {
        var policy = ReplayDrainPolicy()
        policy.lastResizeReportAt = 0
        _ = note(&policy, clear, at: 0)
        XCTAssertTrue(policy.isDraining)

        policy.suppressReentry()
        policy.release()
        XCTAssertEqual(note(&policy, clear, at: 0.05), .none, "the user keeps control")
        XCTAssertEqual(note(&policy, clear, at: 1.0), .draining, "after a quiet gap a new replay drains")
    }

    // MARK: Status

    func testIndicatorTurnsOnAfterSevenHundredMilliseconds() {
        var policy = ReplayDrainPolicy()
        policy.lastResizeReportAt = 0
        _ = note(&policy, clear, at: 0)

        XCTAssertEqual(policy.status(at: 0.699)?.showsIndicator, false)
        XCTAssertEqual(policy.status(at: 0.700)?.showsIndicator, true)
        XCTAssertEqual(policy.status(at: 1.0)?.bytesDrained, clear.count)
        XCTAssertNil(ReplayDrainPolicy().status(at: 1.0), "no status while idle")
    }
}
