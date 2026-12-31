import CoreGraphics
import Foundation
import TerminalCore
import TerminalRenderer
import XCTest
@testable import TerminalUI

final class OverscanRenderTests: XCTestCase {
    private func r6Scrollback(_ count: Int = 10_000) -> Data {
        var out = ""
        for i in 0 ..< count {
            let colour = 31 + (i % 7)
            let cjk = i % 3 == 0 ? "中文行" : "mixed content"
            out += "scrollback \(i) \u{1B}[\(colour)mcoloured\u{1B}[0m \(cjk) detail-\(i % 97)\r\n"
        }
        return Data(out.utf8)
    }

    private struct Stage {
        let controller: TerminalController
        let renderer: TerminalRenderer
        let cellWidth: Int
        let cellHeight: Int
        let inRowPixels: Int
    }

    private func stage(overscan: Int) throws -> Stage {
        let fonts = try FontSet.systemMonospace(pixelSize: 26)
        let renderer = try TerminalRenderer(fonts: fonts, theme: .shinphonyDark)
        let cw = fonts.metrics.cellWidth, ch = fonts.metrics.cellHeight
        let terminal = try Terminal(cols: 40, rows: 8, cellWidth: cw, cellHeight: ch, scrollbackLines: 20_000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: cw, cellPixelHeight: ch, scale: 2)
        controller.overscanRows = overscan
        try renderer.theme.apply(to: terminal)
        _ = controller.layout(viewSize: CGSize(width: Double(40 * cw) / 2, height: Double(8 * ch) / 2))
        controller.feed(r6Scrollback())
        controller.contentLaidOut()
        let geometry = controller.scrollGeometry
        let halfRow = geometry.rowHeight / 2
        let inRow = controller.applyScroll(offset: geometry.offset(forTopRow: geometry.maxTopRow / 2) + halfRow)
        XCTAssertEqual(inRow, halfRow, accuracy: 1e-9)
        return Stage(controller: controller, renderer: renderer, cellWidth: cw, cellHeight: ch,
                     inRowPixels: Int((inRow * 2).rounded()))
    }

    private func foregroundPixels(in image: RenderedImage, rows: Range<Int>, background: UInt32) -> Int {
        var count = 0
        for y in rows {
            for x in 0 ..< image.width where image.pixel(x: x, y: y).rgb != background & 0xFF_FFFF {
                count += 1
            }
        }
        return count
    }

    private func render(_ s: Stage) throws -> (RenderedImage, FrameSnapshot) {
        let frame = try s.controller.captureFrame(full: true)
        s.renderer.apply(frame)
        let rows = s.controller.terminal.rows
        let image = try s.renderer.renderOffscreen(width: 40 * s.cellWidth, height: (rows + 1) * s.cellHeight)
        return (image, frame)
    }

    func testAHalfRowOffsetShowsNoBackgroundOnlyStripInTheBottomCellRow() throws {
        let s = try stage(overscan: 1)
        let (image, frame) = try render(s)
        let rows = s.controller.terminal.rows
        XCTAssertEqual(frame.rows, rows + 1)
        XCTAssertTrue(frame.dirtyRows.contains { $0.viewportRow == rows && !$0.cells.isEmpty })
        let windowBottom = s.inRowPixels + rows * s.cellHeight
        let strip = (rows * s.cellHeight) ..< windowBottom
        XCTAssertFalse(strip.isEmpty)
        let background = s.renderer.theme.background
        XCTAssertGreaterThan(foregroundPixels(in: image, rows: strip, background: background), 0)
        let bottomCellRow = (windowBottom - s.cellHeight) ..< windowBottom
        XCTAssertGreaterThan(foregroundPixels(in: image, rows: bottomCellRow, background: background), 0)
    }

    func testWithoutOverscanTheSameOffsetLeavesABackgroundStrip() throws {
        let s = try stage(overscan: 0)
        let (image, frame) = try render(s)
        let rows = s.controller.terminal.rows
        XCTAssertEqual(frame.rows, rows)
        let strip = (rows * s.cellHeight) ..< (s.inRowPixels + rows * s.cellHeight)
        XCTAssertEqual(foregroundPixels(in: image, rows: strip, background: s.renderer.theme.background), 0)
    }

    func testAtTheBottomTheOverscanRowIsBlank() throws {
        let s = try stage(overscan: 1)
        _ = try render(s)
        s.controller.scrollToBottom()
        let frame = try s.controller.captureFrame(full: true)
        let rows = s.controller.terminal.rows
        let extra = try XCTUnwrap(frame.dirtyRows.first { $0.viewportRow == rows })
        XCTAssertTrue(extra.cells.allSatisfy { $0.graphemes.isEmpty || $0.graphemes == " " })
    }
}
