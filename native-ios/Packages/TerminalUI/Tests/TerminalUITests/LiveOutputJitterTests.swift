import CoreGraphics
import Foundation
import TerminalCore
import TerminalRenderer
import XCTest
@testable import TerminalUI

/// FU-JITTER (#466): text bounced while output streamed in after connect.
///
/// A "frame" here is what the view shows after one chunk: the scroll view
/// holds the laid-out end (rounded to a device pixel, like `UIScrollView`),
/// `applyScroll` turns it into the terminal's top row plus an in-row offset,
/// and the Metal layer moves up by that offset. While following, every row
/// must sit on the cell grid and the newest line on the last row, so no
/// glyph baseline moves between frames.
final class LiveOutputJitterTests: XCTestCase {
    private let scale = 3.0

    private struct Frame {
        let inRowPixels: Double
        let topRow: Int
        let atBottom: Bool
        let newestRowText: String
    }

    private func controller(cols: Int, rows: Int, cellWidth: Int, cellHeight: Int) throws -> (TerminalController, Terminal) {
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: cellWidth, cellHeight: cellHeight,
                                    scrollbackLines: 1000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: cellWidth,
                                                cellPixelHeight: cellHeight, scale: scale)
        controller.overscanRows = 1
        _ = controller.layout(viewSize: viewSize(cols: cols, rows: rows, cellWidth: cellWidth, cellHeight: cellHeight))
        return (controller, terminal)
    }

    private func viewSize(cols: Int, rows: Int, cellWidth: Int, cellHeight: Int) -> CGSize {
        CGSize(width: Double(cols * cellWidth) / scale, height: Double(rows * cellHeight) / scale)
    }

    /// What `TerminalView` does after output or layout: lay out the content
    /// height, put the scroll view at the offset (pixel-rounded), apply it.
    private func present(_ controller: TerminalController, _ terminal: Terminal) throws -> Frame {
        controller.contentLaidOut()
        let offset = (controller.contentOffsetForCurrentViewport() * scale).rounded() / scale
        let inRow = controller.applyScroll(offset: offset)
        let top = terminal.scrollbar().offset
        return Frame(inRowPixels: inRow * scale, topRow: top, atBottom: terminal.viewportAtBottom,
                     newestRowText: try terminal.rowText(top + terminal.rows - 2).trimmingCharacters(in: .whitespaces))
    }

    private func chunk(_ index: Int, lines: Int = 10) -> Data {
        Data((0 ..< lines).map { "line \(index * lines + $0)\r\n" }.joined().utf8)
    }

    /// Cell heights from the bundled fonts at phone sizes plus a sweep, so a
    /// floating-point edge for any row height shows up.
    private func cellHeights() throws -> [(width: Int, height: Int)] {
        var cells: [(Int, Int)] = []
        for size in stride(from: 30.0, through: 48.0, by: 1.5) {
            let metrics = try FontSet.bundled(.jetBrainsMono, pixelSize: CGFloat(size)).metrics
            cells.append((metrics.cellWidth, metrics.cellHeight))
        }
        for height in 36 ... 60 { cells.append((24, height)) }
        return cells
    }

    func testLiveOutputKeepsRowsOnFixedPixelOrigins() throws {
        var failures: [String] = []
        for cell in try cellHeights() {
            let (controller, terminal) = try controller(cols: 40, rows: 24, cellWidth: cell.width, cellHeight: cell.height)
            let baseline = cell.height * 4 / 5
            var previousBaselines: [Double]?
            for index in 0 ..< 20 {
                controller.feed(chunk(index))
                let frame = try present(controller, terminal)
                let label = "cell \(cell.height) px, chunk \(index)"
                let origins = (0 ... terminal.rows).map { Double($0 * cell.height) - frame.inRowPixels }
                for origin in origins {
                    let cells = origin / Double(cell.height)
                    if abs(cells - cells.rounded()) > 1e-9 {
                        failures.append("\(label): row origin \(origin) px is off the grid (in-row \(frame.inRowPixels) px)")
                        break
                    }
                }
                if frame.inRowPixels != 0 { failures.append("\(label): in-row offset \(frame.inRowPixels) px while following") }
                if !frame.atBottom { failures.append("\(label): viewport left the bottom (top row \(frame.topRow))") }
                if index >= 3 && frame.newestRowText != "line \(index * 10 + 9)" {
                    failures.append("\(label): newest line not at the bottom (\(frame.newestRowText))")
                }
                let baselines = origins.prefix(terminal.rows).map { $0 + Double(baseline) }
                if let previous = previousBaselines {
                    let spread = zip(previous, baselines).map { abs($0 - $1) }.max() ?? 0
                    if spread > 0 { failures.append("\(label): baselines moved \(spread) px between frames") }
                }
                previousBaselines = baselines
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) bad frames, first: \(failures.prefix(6))")
    }

    func testFirstOutputThenResizeSettlesOnGridOriginsWithinOneFrame() throws {
        var failures: [String] = []
        for cell in try cellHeights() {
            let (controller, terminal) = try controller(cols: 80, rows: 24, cellWidth: cell.width, cellHeight: cell.height)
            let label = "cell \(cell.height) px"
            controller.feed(Data((0 ..< 30).map { "banner \($0)\r\n" }.joined().utf8 + Data("$ ".utf8)))
            var frame = try present(controller, terminal)
            if frame.inRowPixels != 0 || !frame.atBottom { failures.append("\(label): first output off grid \(frame)") }
            let resized = controller.layout(viewSize: viewSize(cols: 60, rows: 40, cellWidth: cell.width,
                                                               cellHeight: cell.height))
            XCTAssertTrue(resized)
            XCTAssertEqual(terminal.cols, 60)
            XCTAssertEqual(terminal.rows, 40)
            frame = try present(controller, terminal)
            if frame.inRowPixels != 0 || !frame.atBottom {
                failures.append("\(label): first frame after resize in-row \(frame.inRowPixels) px, bottom \(frame.atBottom)")
            }
            for index in 0 ..< 5 {
                controller.feed(chunk(index, lines: 9))
                frame = try present(controller, terminal)
                if frame.inRowPixels != 0 || !frame.atBottom {
                    failures.append("\(label): chunk \(index) after resize in-row \(frame.inRowPixels) px, bottom \(frame.atBottom)")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) bad frames, first: \(failures.prefix(6))")
    }

    /// User scrolling stays sub-row smooth: the in-row offset is the
    /// distance into the top row, on device pixels.
    func testScrolledOffsetsSplitIntoRowAndPixelOnTheGrid() throws {
        let (controller, terminal) = try controller(cols: 40, rows: 24, cellWidth: 24, cellHeight: 50)
        controller.feed(Data((0 ..< 200).map { "line \($0)\r\n" }.joined().utf8))
        controller.contentLaidOut()
        let rowHeight = 50.0 / scale
        for row in [0, 1, 7, 50, 100] {
            for pixel in 0 ..< 50 {
                let offset = (Double(row) * rowHeight * scale + Double(pixel)).rounded() / scale
                let inRow = controller.applyScroll(offset: offset)
                XCTAssertEqual(terminal.scrollbar().offset, row, "row \(row) pixel \(pixel)")
                XCTAssertEqual(inRow * scale, Double(pixel), accuracy: 1e-9, "row \(row) pixel \(pixel)")
            }
        }
    }
}
