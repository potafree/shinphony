#if canImport(UIKit)
import CoreText
import HostRender
import Metal
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// NR-16b (#470): while the user scrolls, the screen shows the last
/// presented drawable at the Metal layer's current origin. A composite is
/// taken after every main-loop turn: once after the finger moved (before the
/// frame clock ticks) and once after the next drawable was presented.
/// Since NR-16c the view's own frame clock (a manual source here) captures
/// and renders, and the renderer draws the in-row offset.
///
/// - Mismatch: the layer left the grid origin, or the renderer did not draw
///   the in-row offset the shown drawable was captured at.
/// - Row-off: the scroll position the screen depicts (drawable top row plus
///   the layer's in-row offset) is not any position the finger gave (+-1 px),
///   e.g. the old rows shifted by the new in-row offset after a row boundary.
@MainActor
final class UserScrollPresentTests: XCTestCase {
    final class ManualDriver: FrameTickSource {
        var onTick: ((FrameTick) -> Void)?
        var isPaused = true
        var frameRateRange: FrameRateRange?
        private var now = 0.0
        func invalidate() {}
        func tick() {
            now += 1.0 / 120
            onTick?(FrameTick(timestamp: now, targetTimestamp: now + 1.0 / 120))
        }
    }

    struct Composite {
        let placement: FramePlacement
        let layerInRowPixels: Double
        let depictedPixels: Double
        let fingerPixels: Double
    }

    struct Run {
        var composites: [Composite] = []
        var fingers: [Double] = []
        var mismatches: [String] = []
        var rowOff: [String] = []
        var presented: [(depicted: Double, finger: Double)] = []
    }

    private let scale: CGFloat = 3

    private func makeView() throws -> (TerminalView, ManualDriver, RenderLoop) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        XCTAssertEqual(fonts.metrics.cellHeight, 52)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: HostRender.Device.iPhone.size)
        view.layoutIfNeeded()
        view.feed(Data((0 ..< 2000).map { "output line \($0)\r\n" }.joined().utf8))
        let driver = ManualDriver()
        view.frameClock.replaceSource(driver)
        let size = view.metalView.metalLayer.drawableSize
        let target = try OffscreenTarget(device: renderer.device, width: Int(size.width), height: Int(size.height))
        let loop = RenderLoop(renderer: renderer, target: target, driver: view.frameClock.makeRenderDriver(),
                              presenter: view.makePresenter())
        view.renderLoop = loop
        drainMain(view)
        view.scheduleFrame(full: true)
        present(view, driver, loop)
        return (view, driver, loop)
    }

    private func drainMain(_ view: TerminalView) {
        for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
    }

    private func present(_ view: TerminalView, _ driver: ManualDriver, _ loop: RenderLoop) {
        drainMain(view)
        driver.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        drainMain(view)
    }

    private func pixels(_ points: CGFloat) -> Double { (Double(points) * Double(scale)).rounded() }

    private func composite(_ view: TerminalView, _ run: inout Run, _ label: String) {
        guard let placement = view.presentedPlacement else { return }
        let rowPixels = Double(view.controller.cellSize.height) * Double(scale)
        let layerInRow = pixels(CGFloat(view.currentInsets.top) - view.metalView.frame.minY)
        let drawnInRow = Double(view.renderer.drawnOffsetPixels)
        let depicted = Double(placement.topRow) * rowPixels + drawnInRow + layerInRow
        let finger = pixels(view.scrollView.contentOffset.y)
        run.composites.append(Composite(placement: placement, layerInRowPixels: layerInRow,
                                        depictedPixels: depicted, fingerPixels: finger))
        if layerInRow != 0 || Int(drawnInRow) != placement.inRowPixels {
            run.mismatches.append("\(label): drawable row \(placement.topRow) in-row \(placement.inRowPixels) px, drawn \(drawnInRow) px, layer moved \(layerInRow) px")
        }
        if !run.fingers.contains(where: { abs($0 - depicted) <= 1 }) {
            run.rowOff.append("\(label): depicts \(depicted) px (row \(placement.topRow) + \(layerInRow) px), finger \(finger) px")
        }
    }

    /// Moves the finger through `offsets` (points); `ticksEvery` finger moves
    /// share one render tick (a fling outruns the renderer).
    private func scroll(_ view: TerminalView, _ driver: ManualDriver, _ loop: RenderLoop,
                        through offsets: [CGFloat], ticksEvery: (Int) -> Bool) -> Run {
        var run = Run()
        run.fingers.append(pixels(view.scrollView.contentOffset.y))
        for (index, offset) in offsets.enumerated() {
            view.scrollView.contentOffset = CGPoint(x: 0, y: offset)
            run.fingers.append(pixels(view.scrollView.contentOffset.y))
            drainMain(view)
            composite(view, &run, "step \(index) moved")
            guard ticksEvery(index) else { continue }
            present(view, driver, loop)
            composite(view, &run, "step \(index) presented")
            if let last = run.composites.last {
                run.presented.append((last.depictedPixels, last.fingerPixels))
            }
        }
        present(view, driver, loop)
        composite(view, &run, "settled")
        return run
    }

    private func boundariesCrossed(_ run: Run, rowPixels: Double) -> Int {
        let rows = run.fingers.map { Int(($0 / rowPixels).rounded(.down)) }
        return zip(rows, rows.dropFirst()).reduce(0) { $0 + abs($1.1 - $1.0) }
    }

    func testUserScrollNeverPairsOldDrawableWithNewOrigin() throws {
        let (view, driver, loop) = try makeView()
        let rowHeight = view.controller.cellSize.height
        let rowPixels = Double(rowHeight) * Double(scale)
        let start = CGFloat(view.controller.scrollGeometry.offset(forTopRow: 1000))
        // A real user scroll begins dragging; a bare programmatic offset
        // change is no longer treated as user scrolling (TF-236).
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset = CGPoint(x: 0, y: start)
        present(view, driver, loop)

        let down = (1 ... 40).map { start + CGFloat($0) * 5.5 }
        let up = (1 ... 40).map { down.last! - CGFloat($0) * 6.25 }
        let drag = scroll(view, driver, loop, through: down + up) { _ in true }

        let flingStart = view.scrollView.contentOffset.y
        let flingEnd = flingStart + 200 * rowHeight
        var flingOffsets: [CGFloat] = []
        var position = flingStart
        var velocity = 200 * rowHeight * (1 - 0.95)
        while position < flingEnd {
            position = min(position + max(velocity, 1), flingEnd)
            flingOffsets.append(position)
            velocity *= 0.95
        }
        let fling = scroll(view, driver, loop, through: flingOffsets) { $0 % 5 != 3 }

        let dragBoundaries = boundariesCrossed(drag, rowPixels: rowPixels)
        let flingRows = ((fling.fingers.last! - fling.fingers.first!) / rowPixels).rounded()
        print("NR16B drag boundaries=\(dragBoundaries) composites=\(drag.composites.count) mismatches=\(drag.mismatches.count) row_off=\(drag.rowOff.count)")
        print("NR16B fling rows=\(flingRows) steps=\(flingOffsets.count) composites=\(fling.composites.count) mismatches=\(fling.mismatches.count) row_off=\(fling.rowOff.count)")
        XCTAssertGreaterThanOrEqual(dragBoundaries, 10)
        XCTAssertEqual(flingRows, 200)
        XCTAssertEqual(drag.mismatches.count, 0, "drag: \(drag.mismatches.prefix(4))")
        XCTAssertEqual(drag.rowOff.count, 0, "drag: \(drag.rowOff.prefix(4))")
        XCTAssertEqual(fling.mismatches.count, 0, "fling: \(fling.mismatches.prefix(4))")
        XCTAssertEqual(fling.rowOff.count, 0, "fling: \(fling.rowOff.prefix(4))")
    }

    func testSubRowDragMovesContentWithTheFinger() throws {
        let (view, driver, loop) = try makeView()
        let start = CGFloat(view.controller.scrollGeometry.offset(forTopRow: 600))
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset = CGPoint(x: 0, y: start)
        present(view, driver, loop)
        var offsets: [CGFloat] = []
        var position = start
        for index in 1 ... 30 {
            position += CGFloat(1 + index % 4) / scale
            offsets.append(position)
        }
        let run = scroll(view, driver, loop, through: offsets) { _ in true }
        var worst = 0.0
        for (previous, next) in zip(run.presented, run.presented.dropFirst()) {
            let content = next.depicted - previous.depicted
            let finger = next.finger - previous.finger
            worst = max(worst, abs(content - finger))
        }
        let lag = run.presented.map { abs($0.depicted - $0.finger) }.max() ?? 0
        print("NR16B subrow frames=\(run.presented.count) worst_displacement_error_px=\(worst) worst_position_error_px=\(lag)")
        XCTAssertGreaterThanOrEqual(run.presented.count, 30)
        XCTAssertLessThanOrEqual(worst, 1)
        XCTAssertLessThanOrEqual(lag, 1)
    }
}
#endif
