import CoreGraphics
import XCTest
@testable import TerminalUI

/// P2-1: the pure 2D-drag → arrow-step math behind the spacebar trackpad
/// (`CursorTrackpadTracker`). Units: `hStep`/`vStep` are one cell/row of
/// travel in points; `h > 0` is right, `v > 0` is **up** (the previous line).
final class CursorTrackpadTrackerTests: XCTestCase {
    private let hStep: Double = 10
    private let vStep: Double = 20

    private func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    private func update(_ tracker: inout CursorTrackpadTracker, _ x: Double, _ y: Double,
                        dominance: Bool = true) -> CursorSteps {
        tracker.update(point(x, y), hStep: hStep, vStep: vStep, requireVerticalDominance: dominance)
    }

    /// A drag of exactly ten cells emits exactly ten → steps and no ↑/↓
    /// (UIKit reports a drag as many small updates).
    func testHorizontalDragOfTenCellsSendsTenSteps() {
        var tracker = CursorTrackpadTracker()
        tracker.begin(point(100, 100))
        var horizontal = 0
        var vertical = 0
        for cell in 1 ... 10 {
            let steps = update(&tracker, 100 + Double(cell) * hStep, 100)
            horizontal += steps.h
            vertical += steps.v
        }
        XCTAssertEqual(horizontal, 10)
        XCTAssertEqual(vertical, 0)
    }

    /// A 20-cell horizontal scrub with a ±0.4-row vertical wobble never
    /// fires a vertical step in the primary screen (no history jumps).
    func testHorizontalScrubWithVerticalWobbleNeverFiresVertical() {
        var tracker = CursorTrackpadTracker()
        tracker.begin(point(0, 0))
        var horizontal = 0
        var vertical = 0
        for cell in 1 ... 20 {
            let wobble = 0.4 * vStep * sin(Double(cell) * 0.3)
            let steps = update(&tracker, Double(cell) * hStep, wobble)
            horizontal += steps.h
            vertical += steps.v
        }
        XCTAssertEqual(horizontal, 20)
        XCTAssertEqual(vertical, 0)
    }

    /// A tiny vertical wobble at the start must not unlock vertical for the
    /// whole gesture: a later horizontal scrub still fires no ↑/↓.
    func testInitialTinyVerticalWobbleDoesNotUnlockVerticalBeforeHorizontalScrub() {
        var tracker = CursorTrackpadTracker()
        tracker.begin(point(100, 100))
        _ = update(&tracker, 100, 102) // 2 pt wobble, less than one row
        var horizontal = 0
        var vertical = 0
        for cell in 1 ... 8 {
            let drift: Double = cell % 2 == 0 ? 10 : -10 // ±10 pt drift during the scrub
            let steps = update(&tracker, 100 + Double(cell) * hStep, 100 + drift)
            horizontal += steps.h
            vertical += steps.v
        }
        XCTAssertEqual(horizontal, 8)
        XCTAssertEqual(vertical, 0)
    }

    /// A vertically dominant drag of three rows fires three ↑ steps.
    func testDominantVerticalDragFiresUpSteps() {
        var tracker = CursorTrackpadTracker()
        tracker.begin(point(200, 400))
        let steps = update(&tracker, 200, 400 - 3 * vStep)
        XCTAssertEqual(steps.h, 0)
        XCTAssertEqual(steps.v, 3)
    }

    /// The alternate screen allows vertical movement without waiting for the
    /// primary screen's 2× vertical dominance.
    func testAltScreenAllowsFreeVertical() {
        // net dx = two cells, net dy = one row up: neither axis is 2× larger,
        // so cross-axis wobble suppression does not apply.
        var alt = CursorTrackpadTracker()
        alt.begin(point(0, 0))
        let free = update(&alt, 2 * hStep, -1 * vStep, dominance: false)
        XCTAssertEqual(free.h, 2)
        XCTAssertEqual(free.v, 1)

        // The same gesture in the primary screen keeps vertical locked.
        var primary = CursorTrackpadTracker()
        primary.begin(point(0, 0))
        let gated = update(&primary, 2 * hStep, -1 * vStep, dominance: true)
        XCTAssertEqual(gated.h, 2)
        XCTAssertEqual(gated.v, 0)
    }

    /// Reversing direction on an axis drops the fractional remainder, so a
    /// half-cell of over-travel does not eat the first step back.
    func testReversalResetsRemainder() {
        var tracker = CursorTrackpadTracker()
        tracker.begin(point(0, 0))
        _ = update(&tracker, 9, 0)              // 0.9 cell right: no step, remainder 9
        let steps = update(&tracker, 9 - 15, 0) // reverse left by 1.5 cells
        XCTAssertEqual(steps.h, -1)
        XCTAssertEqual(steps.v, 0)
    }

    /// At most eight steps per axis per update; the backlog is dropped, not
    /// repaid by the next update.
    func testMaxEightStepsPerUpdate() {
        var tracker = CursorTrackpadTracker()
        tracker.begin(point(0, 0))
        XCTAssertEqual(update(&tracker, 100 * hStep, 0).h, 8)
        XCTAssertEqual(update(&tracker, 100 * hStep, 0).h, 0)
    }

    /// Non-finite points are ignored and leave the tracker usable.
    func testNonFinitePointsIgnored() {
        var tracker = CursorTrackpadTracker()
        tracker.begin(point(0, 0))
        XCTAssertEqual(update(&tracker, .nan, 0), .zero)
        XCTAssertEqual(update(&tracker, 0, .infinity), .zero)
        XCTAssertEqual(update(&tracker, 3 * hStep, 0).h, 3)
    }
}
