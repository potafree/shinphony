import CoreGraphics
import Foundation
import TerminalCore
import TerminalRenderer
import XCTest
@testable import TerminalUI

/// NR-16b (#470) host render: six frames of a finger drag across a row
/// boundary on a 3x phone in Dark (13 pt JetBrains Mono, 52 px cells), each
/// shown the way the view shows it: since NR-16c the renderer draws the
/// placement's in-row offset into the drawable and the layer stays at the
/// grid origin, so the screen is the drawable cropped to the grid.
/// Consecutive frames must be the same picture moved by exactly the
/// finger's displacement.
///
/// Set NR16B_RENDER_DIR to write the frames, the strip and the old frame.
final class UserScrollRenderStripTests: XCTestCase {
    private let scale = 3.0

    private func crop(_ image: RenderedImage, top: Int, height: Int) -> RenderedImage {
        let stride = image.width * 4
        let start = top * stride
        return RenderedImage(width: image.width, height: height, bgra: Array(image.bgra[start ..< start + height * stride]))
    }

    private func changedPixels(_ a: RenderedImage, from aTop: Int, _ b: RenderedImage, from bTop: Int, height: Int) -> Int {
        var changed = 0
        for y in 0 ..< height {
            for x in 0 ..< a.width where a.pixel(x: x, y: aTop + y).rgb != b.pixel(x: x, y: bTop + y).rgb {
                changed += 1
            }
        }
        return changed
    }

    private func strip(_ frames: [RenderedImage], gap: Int) -> RenderedImage {
        let width = frames.count * frames[0].width + (frames.count - 1) * gap
        let height = frames[0].height
        var bgra = [UInt8](repeating: 0x80, count: width * height * 4)
        for (index, frame) in frames.enumerated() {
            let left = index * (frame.width + gap)
            for y in 0 ..< height {
                let source = y * frame.width * 4
                let target = (y * width + left) * 4
                bgra.replaceSubrange(target ..< target + frame.width * 4, with: frame.bgra[source ..< source + frame.width * 4])
            }
        }
        return RenderedImage(width: width, height: height, bgra: bgra)
    }

    func testSixDragFramesAcrossARowBoundaryMoveWithTheFinger() throws {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: CGFloat(13 * scale))
        let renderer = try TerminalRenderer(fonts: fonts, theme: .shinphonyDark)
        let cw = fonts.metrics.cellWidth, ch = fonts.metrics.cellHeight
        XCTAssertEqual(ch, 52)
        let cols = (Int(393 * scale) - Int(16 * scale)) / cw
        let rows = 24
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: cw, cellHeight: ch, scrollbackLines: 2000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: cw, cellPixelHeight: ch, scale: scale)
        controller.overscanRows = 1
        try renderer.theme.apply(to: terminal)
        _ = controller.layout(viewSize: CGSize(width: Double(cols * cw) / scale, height: Double(rows * ch) / scale))
        controller.feed(Data((0 ..< 400).map { n -> String in
            let tail = n % 3 == 0 ? "中文输出 ✓" : (n % 3 == 1 ? "emoji 😀 ok" : "plain ascii")
            return "line \(n): \u{1B}[\(31 + n % 6)mbuild step\u{1B}[0m module_\(n % 17).swift \(tail)\r\n"
        }.joined().utf8))
        controller.contentLaidOut()

        let startRow = 200
        let fingerPixels = (0 ..< 6).map { startRow * ch + 16 + $0 * 9 }
        var frames: [RenderedImage] = []
        var drawables: [RenderedImage] = []
        var placements: [FramePlacement] = []
        var full = true
        for pixels in fingerPixels {
            controller.applyScroll(offset: Double(pixels) / scale)
            let snapshot = try controller.captureFrame(full: full)
            full = false
            let placement = try XCTUnwrap(snapshot.placement)
            renderer.apply(snapshot)
            let drawable = try renderer.renderOffscreen(width: cols * cw, height: (rows + 1) * ch)
            let inRow = Int((placement.inRowOffset * scale).rounded())
            XCTAssertEqual(placement.topRow * ch + inRow, pixels, "placement depicts the finger position")
            drawables.append(drawable)
            placements.append(placement)
            XCTAssertEqual(renderer.drawnOffsetPixels, inRow)
            frames.append(crop(drawable, top: 0, height: rows * ch))
        }
        let topRows = placements.map(\.topRow)
        XCTAssertEqual(Set(topRows).count, 2, "the drag crosses one row boundary: \(topRows)")

        var diffs: [Int] = []
        for index in 0 ..< frames.count - 1 {
            let delta = fingerPixels[index + 1] - fingerPixels[index]
            diffs.append(changedPixels(frames[index], from: delta, frames[index + 1], from: 0, height: rows * ch - delta))
        }
        XCTAssertEqual(diffs, [0, 0, 0, 0, 0], "frame f+1 is frame f moved by the finger displacement")

        let background = renderer.theme.background & 0xFF_FFFF
        var ink = 0
        for y in 0 ..< ch {
            for x in 0 ..< frames[0].width where frames[0].pixel(x: x, y: ch + y).rgb != background { ink += 1 }
        }
        XCTAssertGreaterThan(ink, 500)

        if let dir = ProcessInfo.processInfo.environment["NR16B_RENDER_DIR"] {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            for (index, frame) in frames.enumerated() {
                try frame.writePNG(to: url.appendingPathComponent("frame-\(index + 1)-dark-3x.png"))
            }
            try strip(frames, gap: 12).writePNG(to: url.appendingPathComponent("strip-6-frames-dark-3x.png"))
            let report = "finger px: \(fingerPixels)\nplacements (top row, in-row px): "
                + "\(placements.map { "(\($0.topRow), \(Int(($0.inRowOffset * scale).rounded())))" })\n"
                + "changed pixels, frame f+1 vs frame f moved by the finger: \(diffs)\n"
                + "cell \(cw)x\(ch) px, grid \(cols)x\(rows)\n"
            try Data(report.utf8).write(to: url.appendingPathComponent("frame-diff.txt"))
        }
    }
}
