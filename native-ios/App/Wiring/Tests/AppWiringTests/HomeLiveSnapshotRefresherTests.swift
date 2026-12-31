import AppWiring
import Foundation
import XCTest

/// TF 235 (W2, #811) criterion 3: while Home is visible and idle the dirty connected sessions refresh at most
/// once a second, the JPEG write to disk is throttled to once per 10 s per key, and nothing refreshes while the
/// list scrolls or Home is off screen.
@MainActor
final class HomeLiveSnapshotRefresherTests: XCTestCase {
    func testDirtyConnectedSessionsRefreshAtMost1HzOnVisibleHomeAndPauseWhileScrolling() async {
        let refresher = HomeLiveSnapshotRefresher()
        let target = HomeLiveSnapshotRefresher.Target(sessionID: "open-1", key: "target:s1/hc:t2sh")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        refresher.visibleTargets = { [target] }
        refresher.capture = { _ in
            HomeLiveSnapshotRefresher.Captured(image: Data([0xFF, 0xD8, 0xFF]), capturedAt: start)
        }
        var applied: [HomeLiveSnapshotRefresher.Target] = []
        refresher.applyMemory = { target, _, _ in applied.append(target) }
        var written: [String] = []
        refresher.writeDisk = { key, _, _ in written.append(key) }

        // 60 Hz output for 5 s, ticked at 60 Hz: the built-in 1 s throttle caps the refreshes.
        for step in 0 ..< 300 {
            refresher.markDirty("open-1")
            await refresher.tick(now: start.addingTimeInterval(Double(step) / 60.0))
        }
        XCTAssertLessThanOrEqual(refresher.memoryRefreshes, 6, "at most ~1 Hz")
        XCTAssertGreaterThanOrEqual(refresher.memoryRefreshes, 1)
        XCTAssertLessThanOrEqual(refresher.diskWrites, 1, "the JPEG write is throttled to once per 10 s")
        XCTAssertEqual(applied.count, refresher.memoryRefreshes)
        XCTAssertEqual(applied.first?.sessionID, target.sessionID, "applyMemory carries the session id for the hot cache")
        XCTAssertEqual(applied.first?.key, target.key)
        XCTAssertEqual(written.count, refresher.diskWrites)
        let beforeScroll = refresher.memoryRefreshes

        refresher.isScrolling = { true }
        refresher.markDirty("open-1")
        await refresher.tick(now: start.addingTimeInterval(20))
        XCTAssertEqual(refresher.memoryRefreshes, beforeScroll, "0 refreshes while scrolling")

        refresher.isScrolling = { false }
        refresher.isVisible = { false }
        refresher.markDirty("open-1")
        await refresher.tick(now: start.addingTimeInterval(30))
        XCTAssertEqual(refresher.memoryRefreshes, beforeScroll, "0 refreshes while Home is hidden")

        refresher.isVisible = { true }
        refresher.isActive = { false }
        refresher.markDirty("open-1")
        await refresher.tick(now: start.addingTimeInterval(40))
        XCTAssertEqual(refresher.memoryRefreshes, beforeScroll, "0 refreshes while the app is in the background")
    }
}
