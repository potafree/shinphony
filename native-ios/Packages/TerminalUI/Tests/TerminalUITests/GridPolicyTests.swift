import CoreGraphics
import XCTest
@testable import TerminalUI

/// TF-239 §1.4.2: the pure grid-latch policy. The primary screen latches the
/// tallest grid seen for a latch key; an alt screen always fits the visible
/// rows; a cover freezes the grid; `.resizeGrid` restores today's behaviour.
final class GridPolicyTests: XCTestCase {
    private let baseKey = GridPolicy.LatchKey(cols: 80, cellPixelHeight: 51,
                                              windowSize: CGSize(width: 393, height: 852))

    private func input(policy: OcclusionPolicy = .viewportWindow,
                       frozen: Bool = false,
                       alt: Bool = false,
                       key: GridPolicy.LatchKey? = nil,
                       visibleCols: Int = 80,
                       visibleRows: Int,
                       current: (cols: Int, rows: Int)? = nil,
                       latch: GridPolicy.Latch? = nil,
                       hintRows: Int? = nil) -> GridPolicy.Input {
        GridPolicy.Input(policy: policy, isFrozen: frozen, isAltScreen: alt, key: key ?? baseKey,
                         visibleCols: visibleCols, visibleRows: visibleRows,
                         currentCols: current?.cols, currentRows: current?.rows,
                         latch: latch, hintRows: hintRows)
    }

    func testFirstLayoutLatchesTheVisibleRows() {
        let decision = GridPolicy.targetGrid(input(visibleRows: 38))
        XCTAssertEqual(decision.cols, 80)
        XCTAssertEqual(decision.rows, 38)
        XCTAssertEqual(decision.latch?.rows, 38)
        XCTAssertEqual(decision.latch?.key, baseKey)
    }

    func testLatchGrowsOnlyWhileTheKeyIsStable() {
        let tall = GridPolicy.targetGrid(input(visibleRows: 38))
        let shrunk = GridPolicy.targetGrid(input(visibleRows: 21, latch: tall.latch))
        XCTAssertEqual(shrunk.rows, 38, "a shorter view keeps the latched grid")
        XCTAssertEqual(shrunk.latch?.rows, 38)
        let grown = GridPolicy.targetGrid(input(visibleRows: 44, latch: shrunk.latch))
        XCTAssertEqual(grown.rows, 44, "a taller view grows the latch")
        XCTAssertEqual(grown.latch?.rows, 44)
    }

    func testRotationResetsTheLatch() {
        let tall = GridPolicy.targetGrid(input(visibleRows: 38))
        let rotatedKey = GridPolicy.LatchKey(cols: 120, cellPixelHeight: 51,
                                             windowSize: CGSize(width: 852, height: 393))
        let rotated = GridPolicy.targetGrid(input(key: rotatedKey, visibleCols: 120, visibleRows: 21,
                                                  latch: tall.latch))
        XCTAssertEqual(rotated.cols, 120)
        XCTAssertEqual(rotated.rows, 21, "the new width ratio needs a real resize")
        XCTAssertEqual(rotated.latch?.rows, 21)
        XCTAssertEqual(rotated.latch?.key, rotatedKey)
    }

    func testFontChangeResetsTheLatch() {
        let tall = GridPolicy.targetGrid(input(visibleRows: 38))
        let fontKey = GridPolicy.LatchKey(cols: 80, cellPixelHeight: 68,
                                          windowSize: CGSize(width: 393, height: 852))
        let changed = GridPolicy.targetGrid(input(key: fontKey, visibleRows: 28, latch: tall.latch))
        XCTAssertEqual(changed.rows, 28, "a new cell height is a new latch key")
        XCTAssertEqual(changed.latch?.key, fontKey)
    }

    func testWindowSizeChangeResetsTheLatch() {
        let tall = GridPolicy.targetGrid(input(visibleRows: 38))
        let stageManager = GridPolicy.LatchKey(cols: 80, cellPixelHeight: 51,
                                               windowSize: CGSize(width: 500, height: 600))
        let changed = GridPolicy.targetGrid(input(key: stageManager, visibleRows: 30, latch: tall.latch))
        XCTAssertEqual(changed.rows, 30)
        XCTAssertEqual(changed.latch?.key, stageManager)
    }

    func testAltScreenIgnoresTheLatchWhileLatched() {
        let tall = GridPolicy.targetGrid(input(visibleRows: 38))
        let alt = GridPolicy.targetGrid(input(alt: true, visibleRows: 21, latch: tall.latch))
        XCTAssertEqual(alt.rows, 21, "vim fits the visible rows")
        XCTAssertEqual(alt.latch?.rows, 38, "the latch survives the alt screen")
        let back = GridPolicy.targetGrid(input(alt: false, visibleRows: 21, latch: alt.latch))
        XCTAssertEqual(back.rows, 38, "exiting restores the latched rows")
    }

    func testFrozenKeepsTheCurrentGridAndLatch() {
        let tall = GridPolicy.targetGrid(input(visibleRows: 38))
        let frozen = GridPolicy.targetGrid(input(frozen: true, visibleRows: 21,
                                                 current: (cols: 80, rows: 38), latch: tall.latch))
        XCTAssertEqual(frozen.cols, 80)
        XCTAssertEqual(frozen.rows, 38, "a cover does not resize the grid")
        XCTAssertEqual(frozen.latch?.rows, 38)
    }

    func testFrozenAltScreenAlsoKeepsTheGrid() {
        let tall = GridPolicy.targetGrid(input(visibleRows: 38))
        let frozen = GridPolicy.targetGrid(input(frozen: true, alt: true, visibleRows: 38,
                                                 current: (cols: 80, rows: 38), latch: tall.latch))
        XCTAssertEqual(frozen.rows, 38, "a cover blocks the alt-screen fit too")
    }

    func testFrozenBeforeFirstLayoutStillFitsTheView() {
        let decision = GridPolicy.targetGrid(input(frozen: true, visibleRows: 21))
        XCTAssertEqual(decision.rows, 21, "no current grid to keep: the first layout fits")
    }

    func testResizeGridPolicyAlwaysFitsVisibleRows() {
        let latched = GridPolicy.targetGrid(input(visibleRows: 38))
        let shrunk = GridPolicy.targetGrid(input(policy: .resizeGrid, visibleRows: 21, latch: latched.latch))
        XCTAssertEqual(shrunk.rows, 21, "the kill switch is today's behaviour")
        let alt = GridPolicy.targetGrid(input(policy: .resizeGrid, alt: true, visibleRows: 17,
                                              latch: latched.latch))
        XCTAssertEqual(alt.rows, 17)
    }

    func testHintRowsRaiseTheLatchFloor() {
        let decision = GridPolicy.targetGrid(input(visibleRows: 21, hintRows: 38))
        XCTAssertEqual(decision.rows, 38, "the hint gives the full height before the keyboard closes")
        XCTAssertEqual(decision.latch?.rows, 38)
    }

    func testHintRowsBelowTheLatchDoNotShrinkIt() {
        let tall = GridPolicy.targetGrid(input(visibleRows: 38))
        let decision = GridPolicy.targetGrid(input(visibleRows: 21, latch: tall.latch, hintRows: 24))
        XCTAssertEqual(decision.rows, 38)
        XCTAssertEqual(decision.latch?.rows, 38)
    }

    func testWindowSizeIsNormalizedToWholePoints() {
        let a = GridPolicy.LatchKey(cols: 80, cellPixelHeight: 51,
                                    windowSize: CGSize(width: 393.2, height: 852.4))
        let b = GridPolicy.LatchKey(cols: 80, cellPixelHeight: 51,
                                    windowSize: CGSize(width: 393.0, height: 852.0))
        XCTAssertEqual(a, b, "sub-point layout jitter must not reset the latch")
        let nonFinite = GridPolicy.LatchKey(cols: 80, cellPixelHeight: 51,
                                            windowSize: CGSize(width: CGFloat.nan, height: CGFloat.infinity))
        XCTAssertEqual(nonFinite.windowSize, CGSize.zero)
    }
}
