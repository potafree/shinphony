import CoreGraphics
import Foundation
import TerminalCore
import TerminalRenderer
import XCTest
@testable import TerminalUI

/// NR-16b: every capture says which top row and in-row offset its rows were
/// read at, so the view can move the layer when that frame is presented.
final class FramePlacementCaptureTests: XCTestCase {
    func testCaptureCarriesTheTopRowAndInRowOffsetOfTheLastScroll() throws {
        let scale = 3.0
        let metrics = try FontSet.bundled(.jetBrainsMono, pixelSize: 39).metrics
        let terminal = try Terminal(cols: 40, rows: 20, cellWidth: metrics.cellWidth, cellHeight: metrics.cellHeight,
                                    scrollbackLines: 5000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: metrics.cellWidth,
                                                cellPixelHeight: metrics.cellHeight, scale: scale)
        controller.overscanRows = 1
        _ = controller.layout(viewSize: CGSize(width: Double(40 * metrics.cellWidth) / scale,
                                               height: Double(20 * metrics.cellHeight) / scale))
        controller.feed(Data((0 ..< 500).map { "line \($0)\r\n" }.joined().utf8))
        controller.contentLaidOut()
        let geometry = controller.scrollGeometry
        controller.applyScroll(offset: geometry.maxOffset)
        XCTAssertEqual(try controller.captureFrame().placement, FramePlacement(topRow: geometry.maxTopRow, inRowOffset: 0, scale: scale))

        let rowHeight = geometry.rowHeight
        for (row, pixel) in [(10, 0), (10, 7), (11, 1), (200, 30), (0, 5)] {
            let offset = (Double(row) * rowHeight * scale + Double(pixel)).rounded() / scale
            let inRow = controller.applyScroll(offset: offset)
            let placement = try XCTUnwrap(try controller.captureFrame(full: pixel == 7).placement)
            XCTAssertEqual(placement.topRow, row)
            XCTAssertEqual(placement.topRow, terminal.scrollbar().offset)
            XCTAssertEqual(placement.inRowOffset, inRow, accuracy: 1e-12)
            XCTAssertEqual(placement.inRowOffset * scale, Double(pixel), accuracy: 1e-6)
        }
    }
}
