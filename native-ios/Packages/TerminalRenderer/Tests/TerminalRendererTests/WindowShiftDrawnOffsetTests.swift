import Foundation
import Metal
import TerminalCore
import XCTest
@testable import TerminalRenderer

/// TF-239 §1.4.4: a whole-row viewport-window shift is part of the drawable's
/// offset (`drawnOffsetPixels = windowShiftRows × cellHeight + inRowPixels`),
/// so the Metal layer never moves and no screen refresh can pair rows with the
/// layer's origin.
///
/// NOTE: the issue brief listed this under `DrawnScrollOffsetTests.swift`; that
/// file already existed, and the identity guard forbids editing existing test
/// files, so the new test lives here.
final class WindowShiftDrawnOffsetTests: XCTestCase {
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

    func testRendererDrawnOffsetIncludesWindowShiftRows() throws {
        let stage = try Stage(cols: 30, rows: 6, fonts: Support.fonts(pixelSize: 39))
        stage.feed((0 ..< 6).map { "row \($0) 中文 😀 text" }.joined(separator: "\r\n"))
        let cellHeightPixels = stage.metrics.cellHeight
        XCTAssertEqual(cellHeightPixels, 52)

        // Three shifted rows plus a 7 px in-row offset: the shift is whole
        // device pixels on top of the existing in-row offset.
        _ = try render(stage, placement: FramePlacement(topRow: 0, inRowOffset: 7.0 / 3, scale: 3, windowShiftRows: 3))
        XCTAssertEqual(stage.renderer.drawnOffsetPixels, 3 * cellHeightPixels + 7)

        let base = try render(stage, placement: FramePlacement(topRow: 0, inRowOffset: 0, scale: 3, windowShiftRows: 0))
        XCTAssertEqual(stage.renderer.drawnOffsetPixels, 0)
        let shift = 3 * cellHeightPixels
        let shifted = try render(stage, placement: FramePlacement(topRow: 0, inRowOffset: 0, scale: 3, windowShiftRows: 3))
        XCTAssertEqual(stage.renderer.drawnOffsetPixels, shift)
        var differing = 0
        for y in 0 ..< (stage.height - shift) where row(shifted, y) != row(base, y + shift) { differing += 1 }
        XCTAssertEqual(differing, 0, "shifted drawable row y shows base row y + 3 rows")
        XCTAssertNotEqual(shifted, base)
    }
}
