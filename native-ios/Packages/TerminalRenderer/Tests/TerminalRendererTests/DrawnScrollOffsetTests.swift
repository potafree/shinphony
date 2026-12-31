import Foundation
import Metal
import TerminalCore
import XCTest
@testable import TerminalRenderer

/// NR-16c: the in-row scroll offset is drawn into the drawable (rows, cursor
/// and overlays move up by the placement's whole device pixels), so the
/// layer never moves and no screen refresh can pair rows with an origin
/// from another frame.
final class DrawnScrollOffsetTests: XCTestCase {
    private func render(_ stage: Stage, placement: FramePlacement?) throws -> RenderedImage {
        var snapshot = try FrameSnapshot.capture(stage.terminal)
        snapshot.dirty = .full
        snapshot.dirtyRows = stage.terminal.renderState.readRows().enumerated().map {
            DirtyRow(viewportRow: $0.offset, cells: $0.element)
        }
        snapshot.placement = placement
        stage.renderer.apply(snapshot)
        return try stage.renderer.renderOffscreen(width: stage.width, height: stage.height)
    }

    private func row(_ image: RenderedImage, _ y: Int) -> ArraySlice<UInt8> {
        image.bgra[(y * image.width * 4) ..< ((y + 1) * image.width * 4)]
    }

    func testPlacementInRowPixelsShiftTheWholeDrawableUp() throws {
        let stage = try Stage(cols: 30, rows: 6, fonts: Support.fonts(pixelSize: 39))
        stage.feed((0 ..< 6).map { "row \($0) 中文 😀 text" }.joined(separator: "\r\n"))
        let rowPixels = stage.metrics.cellHeight
        XCTAssertEqual(rowPixels, 52)
        let base = try render(stage, placement: FramePlacement(topRow: 0, inRowOffset: 0, scale: 3))
        XCTAssertEqual(stage.renderer.drawnOffsetPixels, 0)
        for pixels in [1, 7, 26, 51] {
            let shifted = try render(stage, placement: FramePlacement(topRow: 0, inRowOffset: Double(pixels) / 3, scale: 3))
            XCTAssertEqual(stage.renderer.drawnOffsetPixels, pixels)
            var differing = 0
            for y in 0 ..< (stage.height - pixels) where row(shifted, y) != row(base, y + pixels) { differing += 1 }
            XCTAssertEqual(differing, 0, "\(pixels) px: drawable row y shows base row y + \(pixels)")
            XCTAssertNotEqual(shifted, base)
        }
    }

    func testFrameWithoutPlacementKeepsTheLastDrawnOffset() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 39))
        stage.feed("a\r\nb")
        _ = try render(stage, placement: FramePlacement(topRow: 0, inRowOffset: 5, scale: 3))
        XCTAssertEqual(stage.renderer.drawnOffsetPixels, 15)
        _ = try render(stage, placement: nil)
        XCTAssertEqual(stage.renderer.drawnOffsetPixels, 15)
        _ = try render(stage, placement: FramePlacement(topRow: 0, inRowOffset: 0, scale: 3))
        XCTAssertEqual(stage.renderer.drawnOffsetPixels, 0)
    }

    func testPlacementRoundsToWholeDevicePixels() {
        XCTAssertEqual(FramePlacement(topRow: 3, inRowOffset: 17.333333333333332, scale: 3).inRowPixels, 52)
        XCTAssertEqual(FramePlacement(topRow: 3, inRowOffset: 2.5, scale: 2).inRowPixels, 5)
        XCTAssertEqual(FramePlacement(topRow: 3, inRowOffset: 4).inRowPixels, 4, "scale defaults to 1")
    }
}

final class FrameStampMergeTests: XCTestCase {
    func testMergedSnapshotsKeepTheNewestStamp() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        stage.feed("a")
        var merged = try FrameSnapshot.capture(stage.terminal)
        merged.stamp = FrameStamp(sequence: 1, linkTime: 1, targetTime: 1.008, scrollOffset: 10, layerOriginY: 0)
        stage.feed("b")
        var newer = try FrameSnapshot.capture(stage.terminal)
        merged.merge(newer)
        XCTAssertEqual(merged.stamp?.sequence, 1, "a capture without a stamp keeps the older one")
        newer.stamp = FrameStamp(sequence: 2, linkTime: 2, targetTime: 2.008, scrollOffset: 20, layerOriginY: 0)
        newer.dirty = .full
        merged.merge(newer)
        XCTAssertEqual(merged.stamp?.sequence, 2)
    }
}
