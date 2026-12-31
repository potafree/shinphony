#if canImport(UIKit)
import QuartzCore
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// TF-239 §1.4.2/§1.4.6/§1.5 a/a′/b/b′/c/e: height-only occlusion in the
/// primary screen latches the grid and shifts a cursor-anchored window instead
/// of sending `SIGWINCH`; an alt-screen app immediately fits the visible rows;
/// a modal cover freezes the grid in both screens.
@MainActor
final class TerminalOcclusionTests: XCTestCase {
    private let scale: CGFloat = 3

    private func makeView(rows: Int = 38, width: CGFloat = 393,
                          policy: OcclusionPolicy = .viewportWindow) throws -> (TerminalView, Terminal) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer,
                                    configuration: TerminalViewConfiguration(occlusionPolicy: policy),
                                    scale: scale)
        view.frame = CGRect(origin: .zero, size: CGSize(width: width, height: CGFloat(rows) * rowHeight(view)))
        view.layoutIfNeeded()
        return (view, terminal)
    }

    private func rowHeight(_ view: TerminalView) -> CGFloat { view.controller.cellSize.height }

    /// Resizes the view to exactly `rows` whole rows and lays out, as the
    /// keyboard or Composer does.
    private func resize(_ view: TerminalView, rows: Int, width: CGFloat = 393) {
        view.frame = CGRect(origin: .zero, size: CGSize(width: width, height: CGFloat(rows) * rowHeight(view)))
        view.layoutIfNeeded()
    }

    private func cursorRow(_ terminal: Terminal) -> Int {
        terminal.cursorScreenRow - terminal.scrollbackRows
    }

    /// 38 -> 21 -> 38 -> 21 -> 17 -> 21 -> 20/18/21 (IME jitter), then a wait:
    /// the primary screen sends no `SIGWINCH` and never reallocates the drawable.
    func testKeyboardImeComposerTogglesInPrimarySendNoResize() throws {
        let (view, terminal) = try makeView(rows: 38)
        XCTAssertEqual(terminal.rows, 38, "precondition: the first layout latched the full rows")
        let latchedRows = terminal.rows
        let drawable = view.metalView.metalLayer.drawableSize
        var reports = 0
        view.onResize = { _, _ in reports += 1 }

        for step in [21, 38, 21, 17, 21, 20, 18, 21] {
            resize(view, rows: step)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.40))

        XCTAssertEqual(reports, 0, "no keyboard/IME/Composer toggle reaches the remote")
        XCTAssertEqual(terminal.rows, latchedRows)
        XCTAssertEqual(view.metalView.metalLayer.drawableSize, drawable, "0 drawable reallocations")
    }

    func testOccludedPromptSitsAtBottomOfView() throws {
        let (view, terminal) = try makeView(rows: 38)
        resize(view, rows: 21)
        view.feed(Data(String(repeating: "\r\n", count: 37).utf8))
        view.feed(Data("prompt$ ".utf8))
        XCTAssertEqual(cursorRow(terminal), 37)
        let caret = view.caretRectInView()
        let rowH = rowHeight(view)
        XCTAssertGreaterThan(caret.maxY, view.bounds.height - rowH - 1)
        XCTAssertLessThanOrEqual(caret.maxY, view.bounds.height + 0.5, "the caret sits on the last visible row")
    }

    /// §1.5 a: fresh shell, cursor row 3 of 38, keyboard up (21 visible) ->
    /// `windowTop == 0`, no blank rows scrolled in.
    func testShortContentStaysTopAlignedWhenOccluded() throws {
        let (view, terminal) = try makeView(rows: 38)
        resize(view, rows: 21)
        view.feed(Data("a\r\nb\r\nc\r\n".utf8))
        XCTAssertEqual(cursorRow(terminal), 3)
        XCTAssertEqual(view.controller.windowTop, 0, "short content is top-aligned")
        XCTAssertEqual(view.controller.windowShiftRows, 0)
        XCTAssertEqual(view.controller.scrollGeometry.maxOffset, 0, accuracy: 0.001)
    }

    /// §1.5 a′: output grows past the visible rows while occluded; the window
    /// follows the content bottom and keeps the cursor on the last visible row.
    func testWindowFollowsCursorAsOutputGrowsWhileOccluded() throws {
        let (view, terminal) = try makeView(rows: 38)
        resize(view, rows: 21)
        view.feed(Data((0 ..< 30).map { "line \($0)\r\n" }.joined().utf8))
        let cursor = cursorRow(terminal)
        XCTAssertEqual(cursor, 30)
        XCTAssertEqual(view.controller.windowTop, cursor - 20, "the window follows the cursor")
        XCTAssertEqual(view.controller.windowShiftRows, cursor - 20)
    }

    /// §1.5 b: `vim`/`less`/`htop` start with the keyboard up; the alt-screen
    /// flip fits the visible rows at once with no 300 ms wait.
    func testAltScreenEntryWhileOccludedFitsVisibleRowsImmediately() throws {
        let (view, terminal) = try makeView(rows: 38)
        resize(view, rows: 21)
        var reports = 0
        view.onResize = { _, _ in reports += 1 }
        view.feed(Data("\u{1B}[?1049h".utf8))
        XCTAssertTrue(terminal.isAltScreen)
        XCTAssertEqual(terminal.rows, 21, "the alt screen fits the visible rows")
        XCTAssertEqual(reports, 1, "reported immediately, no 300 ms wait")
    }

    /// §1.5 b′: leaving the alt screen restores the latched rows with one report.
    func testAltScreenExitRestoresLatchedRows() throws {
        let (view, terminal) = try makeView(rows: 38)
        resize(view, rows: 21)
        view.feed(Data("\u{1B}[?1049h".utf8))
        XCTAssertEqual(terminal.rows, 21)
        var reports = 0
        view.onResize = { _, _ in reports += 1 }
        view.feed(Data("\u{1B}[?1049l".utf8))
        XCTAssertFalse(terminal.isAltScreen)
        XCTAssertEqual(terminal.rows, 38, "the latch is restored on exit")
        XCTAssertEqual(reports, 1)
    }

    /// §1.5 c: a picker/settings cover freezes the grid in the primary screen
    /// and the alt screen; the alt fit happens once, after the cover ends.
    func testCoveredViewFreezesGridPrimaryAndAlt() throws {
        let (view, terminal) = try makeView(rows: 38)
        resize(view, rows: 21)
        var reports = 0
        view.onResize = { _, _ in reports += 1 }

        view.frozenOverride = true
        resize(view, rows: 17)
        XCTAssertEqual(terminal.rows, 38, "primary grid frozen while covered")
        XCTAssertEqual(reports, 0)

        view.feed(Data("\u{1B}[?1049h".utf8))
        XCTAssertTrue(terminal.isAltScreen)
        XCTAssertEqual(terminal.rows, 38, "alt entry frozen while covered")
        XCTAssertEqual(reports, 0)

        view.frozenOverride = false
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertEqual(terminal.rows, 17, "alt screen fits the visible rows after the cover")
        RunLoop.main.run(until: Date().addingTimeInterval(0.40))
        XCTAssertEqual(reports, 1)

        view.frozenOverride = true
        view.feed(Data("\u{1B}[?1049l".utf8))
        XCTAssertEqual(terminal.rows, 17, "alt exit frozen while covered")

        view.frozenOverride = false
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertEqual(terminal.rows, 38, "the latch is restored after the cover")
    }

    /// #979 PW-B: no timer re-checks a cover. The event that ends it (the committed dismissal, window keyness,
    /// scene activation, or the input backstop) re-evaluates presence, and that must request a layout so the
    /// unfrozen grid is applied.
    func testCoverEndReevaluationTriggersLayoutWhenCoverDismisses() throws {
        let (view, terminal) = try makeView(rows: 38)
        resize(view, rows: 21)
        view.feed(Data("\u{1B}[?1049h".utf8))
        XCTAssertEqual(terminal.rows, 21, "the alt screen fits the visible rows")

        view.coverProvider = { .partial }
        view.reevaluatePresence()
        resize(view, rows: 17)
        XCTAssertEqual(terminal.rows, 21, "frozen: the alt grid is held")

        // The cover dismisses: the re-evaluation must request a layout so the unfrozen grid is applied.
        view.coverProvider = { .none }
        view.reevaluatePresence()
        view.layoutIfNeeded()
        XCTAssertEqual(terminal.rows, 17, "the re-evaluation re-lays out after the cover")
        XCTAssertEqual(view.controller.actualVisibleRows, 17)
    }

    /// A height-only occlusion change keeps the grid but moves the window.
    /// The no-grid-change path must still re-anchor `displayTop` and re-measure
    /// follow against the new `maxOffset`.
    ///
    /// Runs on a bare controller: the view path also has `updateContentSize` +
    /// `setOffset`, which mask the early return; `layout` must be correct on its
    /// own.
    func testHeightOnlyOcclusionUpdatesDisplayTopAndFollowGeometryWithoutResizingGrid() throws {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: fonts.metrics.cellWidth,
                                                cellPixelHeight: fonts.metrics.cellHeight, scale: Double(scale))
        controller.occlusionPolicy = .viewportWindow
        let rowH = controller.cellSize.height
        func size(rows: Int) -> CGSize { CGSize(width: 393, height: CGFloat(rows) * rowH) }

        _ = controller.layout(viewSize: size(rows: 38))
        XCTAssertEqual(terminal.rows, 38)
        controller.feed(Data((0 ..< 200).map { "line \($0)\r\n" }.joined().utf8))
        XCTAssertTrue(controller.follow.isFollowing)
        XCTAssertEqual(controller.displayTop, controller.maxTopRow)
        let fullMax = controller.scrollGeometry.maxOffset

        _ = controller.layout(viewSize: size(rows: 21))
        XCTAssertEqual(terminal.rows, 38, "the grid is latched while occluded")
        XCTAssertEqual(controller.actualVisibleRows, 21)
        XCTAssertGreaterThan(controller.windowTop, 0)
        XCTAssertTrue(controller.follow.isFollowing)
        XCTAssertEqual(controller.displayTop, controller.maxTopRow,
                       "displayTop re-anchors to the new maxTopRow without a grid change")
        XCTAssertNotEqual(controller.scrollGeometry.maxOffset, fullMax, "maxOffset follows the window")

        _ = controller.layout(viewSize: size(rows: 38))
        XCTAssertEqual(controller.actualVisibleRows, 38)
        XCTAssertEqual(controller.displayTop, controller.maxTopRow)
        XCTAssertEqual(controller.scrollGeometry.maxOffset, fullMax, accuracy: 0.001)
    }

    /// §1.5 e: rotation changes `cols`, so the latch resets and the grid
    /// follows the real width.
    func testRotationResetsLatch() throws {
        let (view, terminal) = try makeView(rows: 38, width: 393)
        let portraitRows = terminal.rows
        resize(view, rows: 21, width: 680)
        XCTAssertNotEqual(terminal.cols, 80, "the width changed")
        XCTAssertLessThan(terminal.rows, portraitRows, "the latch reset to the landscape height")
        XCTAssertEqual(terminal.rows, view.controller.actualVisibleRows)
    }

    /// The kill switch: `.resizeGrid` fits the grid to the visible rows and
    /// reports once after the 300 ms height-only interval, exactly as before.
    func testOcclusionPolicyResizeGridRestoresTodayBehaviour() throws {
        let (view, terminal) = try makeView(rows: 38, policy: .resizeGrid)
        XCTAssertEqual(terminal.rows, 38)
        var reports = 0
        view.onResize = { _, _ in reports += 1 }
        resize(view, rows: 21)
        XCTAssertEqual(terminal.rows, 21, "the kill switch fits the grid at once")
        RunLoop.main.run(until: Date().addingTimeInterval(0.40))
        XCTAssertEqual(reports, 1, "one 300 ms height-only report, as before")
    }

    /// `contentBottomRow` is only walked while the grid is taller than the
    /// view; at 38 x 200 (occluded) its per-feed cost must stay within the
    /// 0.5 ms p95 budget over 1 000 feeds (TF-239 §1.4.2 first-layout cost).
    func testContentBottomScanBudget() throws {
        let (view, terminal) = try makeView(rows: 38)
        resize(view, rows: 21)
        view.feed(Data((0 ..< 200).map { "line \($0)\r\n" }.joined().utf8))
        XCTAssertGreaterThan(terminal.scrollbackRows, 0, "38 x 200: the screen is full")

        var samples: [Double] = []
        samples.reserveCapacity(1000)
        for i in 0 ..< 1000 {
            view.feed(Data("line \(i)\r\n".utf8))
            // Measure the real per-feed `contentBottomRow` scan, not the cache
            // hit `feed` already left behind.
            view.controller.invalidateContentBottomCacheForTesting()
            let start = CACurrentMediaTime()
            _ = view.controller.windowTop
            samples.append(CACurrentMediaTime() - start)
        }
        samples.sort()
        let p95 = samples[Int(Double(samples.count) * 0.95)]
        XCTAssertLessThanOrEqual(p95, 0.0005,
                                 "contentBottomRow p95 \(String(format: "%.3f", p95 * 1000)) ms")
    }
}
#endif
