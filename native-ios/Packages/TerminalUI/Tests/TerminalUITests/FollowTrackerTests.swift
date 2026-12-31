import XCTest
@testable import TerminalUI

/// Stick-to-bottom decisions (M102): decided against the laid-out range,
/// a finger-started fling or spring back that ends at the bottom keeps
/// following, and "at the bottom" allows 1/devicePixelRatio of slack.
final class FollowTrackerTests: XCTestCase {
    private let scale = 3.0
    private func tracker(max: Double = 1000) -> FollowTracker {
        let t = FollowTracker(tolerance: 1 / scale)
        t.didLayout(maxOffset: max)
        return t
    }

    func testStartsFollowing() {
        XCTAssertTrue(tracker().isFollowing)
    }

    func testDraggingUpAwayFromTheBottomStopsFollowing() {
        let t = tracker()
        t.userBeganDragging()
        t.didScroll(offset: 900)
        XCTAssertFalse(t.isFollowing)
        XCTAssertEqual(t.outputArrived(), .none)
    }

    func testReleasingWithinOnePhysicalPixelOfTheEndFollowsAgain() {
        let t = tracker()
        t.userBeganDragging()
        t.didScroll(offset: 500)
        t.didScroll(offset: 1000 - 0.3) // bouncing physics rests within 1/dpr
        t.userEndedDragging(offset: 1000 - 0.3, willDecelerate: false, targetOffset: 1000 - 0.3)
        XCTAssertTrue(t.isFollowing)
    }

    func testOneFullPixelAboveTheEndIsNotTheBottom() {
        let t = tracker()
        t.userBeganDragging()
        t.didScroll(offset: 999)
        t.userEndedDragging(offset: 999, willDecelerate: false, targetOffset: 999)
        XCTAssertFalse(t.isFollowing)
    }

    func testNewOutputWhileIdleAndFollowingSnapsToTheNewBottom() {
        let t = tracker()
        XCTAssertEqual(t.outputArrived(), .snapToBottom)
    }

    func testFlingBackDownKeepsFollowingWhenOutputArrivesDuringTheSpringBack() {
        // M102 / XM-16: scrolled up, fling back down; the spring settles at
        // the end that existed when the fling started. Output arriving in
        // between must still end up visible.
        let t = tracker()
        t.userBeganDragging()
        t.didScroll(offset: 400)
        XCTAssertFalse(t.isFollowing)
        t.didScroll(offset: 700)
        t.userEndedDragging(offset: 700, willDecelerate: true, targetOffset: 1000)
        XCTAssertTrue(t.isFollowing)
        t.didScroll(offset: 980)
        t.didScroll(offset: 1012) // overshoot into the bounce
        XCTAssertEqual(t.outputArrived(), .afterSettling)
        t.didScroll(offset: 1003)
        t.didScroll(offset: 1000)
        XCTAssertEqual(t.didEndDecelerating(offset: 1000), .snapToBottom)
        XCTAssertTrue(t.isFollowing)
    }

    func testScrollTickBetweenNewOutputAndLayoutComparesWithTheLaidOutEnd() {
        // Output grew the content to 1040 but layout has not run: a scroll
        // tick at the old end must not read as "40 pt above the bottom".
        let t = tracker()
        t.userBeganDragging()
        t.didScroll(offset: 600)
        t.userEndedDragging(offset: 600, willDecelerate: true, targetOffset: 1000)
        _ = t.outputArrived()
        t.didScroll(offset: 999.8)
        XCTAssertTrue(t.isFollowing)
        t.didLayout(maxOffset: 1040)
        XCTAssertEqual(t.didEndDecelerating(offset: 1000), .snapToBottom)
    }

    func testRubberBandPastTheEndCountsAsTheBottom() {
        let t = tracker()
        t.userBeganDragging()
        t.didScroll(offset: 1030)
        XCTAssertTrue(t.isFollowing)
    }

    func testFlingUpwardFromTheBottomStopsFollowing() {
        let t = tracker()
        t.userBeganDragging()
        t.didScroll(offset: 990)
        t.userEndedDragging(offset: 990, willDecelerate: true, targetOffset: 300)
        XCTAssertFalse(t.isFollowing)
        t.didScroll(offset: 600)
        XCTAssertEqual(t.didEndDecelerating(offset: 300), .none)
        XCTAssertFalse(t.isFollowing)
    }

    func testOutputUnderAFingerRestingAtTheBottomWaitsForRelease() {
        let t = tracker()
        t.userBeganDragging()
        t.didScroll(offset: 1000)
        XCTAssertEqual(t.outputArrived(), .afterSettling)
        t.didLayout(maxOffset: 1080)
        XCTAssertEqual(t.userEndedDragging(offset: 1000, willDecelerate: false, targetOffset: 1000), .snapToBottom)
    }

    func testStatusBarScrollToTopStopsFollowingAndScrollToBottomResumes() {
        let t = tracker()
        t.didScrollToTop()
        XCTAssertFalse(t.isFollowing)
        XCTAssertEqual(t.outputArrived(), .none)
        t.didRequestBottom()
        XCTAssertTrue(t.isFollowing)
        XCTAssertEqual(t.outputArrived(), .snapToBottom)
    }

    func testProgrammaticScrollsWithoutAFingerDoNotChangeFollowing() {
        let t = tracker()
        t.didScroll(offset: 0) // e.g. contentSize reset during resize
        XCTAssertTrue(t.isFollowing)
    }

    func testScrollGeometryMapsOffsetsToRowsAndBack() {
        let g = ScrollGeometry(rowHeight: 17, totalRows: 1024, visibleRows: 24, viewportHeight: 24 * 17)
        XCTAssertEqual(g.contentHeight, 1024 * 17)
        XCTAssertEqual(g.maxOffset, Double(1000 * 17))
        XCTAssertEqual(g.topRow(forOffset: 17 * 10 + 5).row, 10)
        XCTAssertEqual(g.topRow(forOffset: 17 * 10 + 5).pixelOffset, 5, accuracy: 1e-9)
        XCTAssertEqual(g.topRow(forOffset: -40).row, 0)
        XCTAssertEqual(g.topRow(forOffset: 99_999).row, 1000)
        XCTAssertEqual(g.offset(forTopRow: 12), 204)
        let short = ScrollGeometry(rowHeight: 17, totalRows: 5, visibleRows: 24, viewportHeight: 24 * 17)
        XCTAssertEqual(short.maxOffset, 0)
    }
}
