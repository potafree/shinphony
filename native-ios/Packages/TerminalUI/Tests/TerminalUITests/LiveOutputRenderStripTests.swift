import CoreGraphics
import Foundation
import TerminalCore
import TerminalRenderer
import XCTest
@testable import TerminalUI

/// FU-JITTER (#466) host render: six consecutive frames of streaming output
/// on a 3x phone in Dark, composited the way the view shows them (the Metal
/// drawable moved up by the in-row offset, cropped to the grid). A line that
/// is on screen in two consecutive frames must be pixel-identical at its new
/// row: it moved by whole rows only, never by a fraction or a bounce.
///
/// The view moves the Metal layer at once but the new drawable arrives a
/// display frame later, so for one frame the old drawable shows at the new
/// in-row offset. That transition frame must equal the previous frame; a
/// jump of the in-row offset (the FU-JITTER bug: 0 -> one full row -> 0)
/// shows as the whole screen bouncing a row.
///
/// Set FU_JITTER_RENDER_DIR to also write the frames and a strip as PNG.
final class LiveOutputRenderStripTests: XCTestCase {
    private let scale = 3.0
    private let linesPerChunk = 7

    private func chunk(_ index: Int) -> Data {
        var out = ""
        for line in 0 ..< linesPerChunk {
            let n = index * linesPerChunk + line
            let colour = 31 + n % 6
            let tail = n % 3 == 0 ? "中文输出 ✓" : (n % 3 == 1 ? "emoji 😀 ok" : "plain ascii")
            out += "line \(n): \u{1B}[\(colour)mbuild step\u{1B}[0m module_\(n % 17).swift \(tail)\r\n"
        }
        return Data(out.utf8)
    }

    private func crop(_ image: RenderedImage, top: Int, height: Int) -> RenderedImage {
        let stride = image.width * 4
        let start = top * stride
        return RenderedImage(width: image.width, height: height, bgra: Array(image.bgra[start ..< start + height * stride]))
    }

    private func changedPixels(_ a: RenderedImage, rowsFrom aTop: Int, _ b: RenderedImage, rowsFrom bTop: Int,
                               height: Int) -> Int {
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

    func testSixStreamingFramesMoveByWholeRowsOnly() throws {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: CGFloat(13 * scale))
        let renderer = try TerminalRenderer(fonts: fonts, theme: .shinphonyDark)
        let cw = fonts.metrics.cellWidth, ch = fonts.metrics.cellHeight
        let cols = (Int(393 * scale) - Int(16 * scale)) / cw
        let rows = 24
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: cw, cellHeight: ch, scrollbackLines: 1000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: cw, cellPixelHeight: ch, scale: scale)
        controller.overscanRows = 1
        try renderer.theme.apply(to: terminal)
        _ = controller.layout(viewSize: CGSize(width: Double(cols * cw) / scale, height: Double(rows * ch) / scale))

        controller.feed(Data((0 ..< 43).map { "banner \($0)\r\n" }.joined().utf8))
        var full = true
        var frames: [RenderedImage] = []
        var drawables: [RenderedImage] = []
        var inRows: [Double] = []
        for index in 1 ... 6 {
            controller.feed(chunk(index))
            controller.contentLaidOut()
            let inRowPixels = controller.applyScroll(offset: controller.contentOffsetForCurrentViewport()) * scale
            inRows.append(inRowPixels)
            let snapshot = try controller.captureFrame(full: full)
            full = false
            renderer.apply(snapshot)
            let drawable = try renderer.renderOffscreen(width: cols * cw, height: (rows + 1) * ch)
            drawables.append(drawable)
            frames.append(crop(drawable, top: Int(inRowPixels.rounded()), height: rows * ch))
        }
        XCTAssertEqual(inRows, [Double](repeating: 0, count: 6), "in-row offsets (px) while following")
        var transitions: [Int] = []
        for index in 1 ..< frames.count {
            let shown = crop(drawables[index - 1], top: Int(inRows[index].rounded()), height: rows * ch)
            transitions.append(changedPixels(shown, rowsFrom: 0, frames[index - 1], rowsFrom: 0, height: rows * ch))
        }
        XCTAssertEqual(transitions, [0, 0, 0, 0, 0], "changed pixels when the layer moves before the new drawable")

        var diffs: [Int] = []
        for index in 0 ..< frames.count - 1 {
            let before = (rows - 2) * ch
            let after = (rows - 2 - linesPerChunk) * ch
            diffs.append(changedPixels(frames[index], rowsFrom: before, frames[index + 1], rowsFrom: after, height: ch))
        }
        XCTAssertEqual(diffs, [0, 0, 0, 0, 0], "changed pixels of one line between consecutive frames")
        let background = renderer.theme.background & 0xFF_FFFF
        var ink = 0
        for y in (rows - 2) * ch ..< (rows - 1) * ch {
            for x in 0 ..< frames[0].width where frames[0].pixel(x: x, y: y).rgb != background { ink += 1 }
        }
        XCTAssertGreaterThan(ink, 500)

        if let dir = ProcessInfo.processInfo.environment["FU_JITTER_RENDER_DIR"] {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            for (index, frame) in frames.enumerated() {
                try frame.writePNG(to: url.appendingPathComponent("frame-\(index + 1)-dark-3x.png"))
            }
            try strip(frames, gap: 12).writePNG(to: url.appendingPathComponent("strip-6-frames-dark-3x.png"))
            let report = "in-row px per frame: \(inRows)\ntracked-line changed pixels f->f+1: \(diffs)\n"
                + "transition-frame changed pixels: \(transitions)\ncell \(cw)x\(ch) px, grid \(cols)x\(rows)\n"
            try Data(report.utf8).write(to: url.appendingPathComponent("frame-diff.txt"))
        }
    }
}
