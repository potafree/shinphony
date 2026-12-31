import CoreGraphics
import CoreText
import Foundation
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import XCTest

final class KittyImageWiringTests: XCTestCase {
    private func repoRoot() -> URL {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0 ..< 10 {
            let candidate = dir.appendingPathComponent("fixtures/ghostty_vt/kitty_icat.bin")
            if FileManager.default.fileExists(atPath: candidate.path) { return dir }
            dir.deleteLastPathComponent()
        }
        return URL(fileURLWithPath: #filePath)
    }

    private func kittyIcatData() throws -> Data {
        let url = repoRoot().appendingPathComponent("fixtures/ghostty_vt/kitty_icat.bin")
        return try Data(contentsOf: url)
    }

    private func makeFonts() -> FontSet {
        FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
    }

    func testCaptureFramePopulatesKittyPlacementsAndPixelsForKittyIcat() throws {
        let fonts = makeFonts()
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        let controller = try TerminalController(
            terminal: terminal,
            cellPixelWidth: fonts.metrics.cellWidth,
            cellPixelHeight: fonts.metrics.cellHeight,
            scale: 2)
        controller.feed(try kittyIcatData())

        let snapshot = try controller.captureFrame(full: true)
        let imageFrame = try XCTUnwrap(snapshot.images, "captureFrame must populate Kitty ImageFrame")
        XCTAssertFalse(imageFrame.placements.isEmpty, "kitty_icat.bin must produce at least one placement")
        let placement = try XCTUnwrap(imageFrame.placements.first)
        XCTAssertEqual(placement.imageId, 31)
        let pixels = try XCTUnwrap(imageFrame.pixels[placement.imageId], "pixels for image 31 must be sent")
        XCTAssertGreaterThan(pixels.width, 0)
        XCTAssertGreaterThan(pixels.height, 0)

        let renderer = try TerminalRenderer(fonts: fonts, theme: .shinphonyDark)
        let stats = renderer.apply(snapshot)
        XCTAssertEqual(stats.imagesDrawn, 1)
        XCTAssertEqual(stats.imageUploads, 1)
        XCTAssertEqual(renderer.drawnImages.count, 1)
        XCTAssertEqual(renderer.imageTextureCount, 1)

        let rendered = try renderer.renderOffscreen(
            width: terminal.cols * fonts.metrics.cellWidth,
            height: terminal.rows * fonts.metrics.cellHeight)
        let drawn = try XCTUnwrap(renderer.drawnImages.first)
        let background = TerminalTheme.shinphonyDark.background & 0xFF_FFFF
        var nonBackground = 0
        let minX = max(0, Int(drawn.quad.x))
        let maxX = min(rendered.width, Int(drawn.quad.x + drawn.quad.width))
        let minY = max(0, Int(drawn.quad.y))
        let maxY = min(rendered.height, Int(drawn.quad.y + drawn.quad.height))
        for y in minY ..< maxY {
            for x in minX ..< maxX {
                if rendered.pixel(x: x, y: y).rgb != background { nonBackground += 1 }
            }
        }
        XCTAssertGreaterThan(nonBackground, 100, "rendered Kitty image must draw pixels inside its quad")
    }

    func testIncrementalCaptureFrameReusesTexturesWithoutReuploading() throws {
        let fonts = makeFonts()
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        let controller = try TerminalController(
            terminal: terminal,
            cellPixelWidth: fonts.metrics.cellWidth,
            cellPixelHeight: fonts.metrics.cellHeight,
            scale: 2)
        let renderer = try TerminalRenderer(fonts: fonts, theme: .shinphonyDark)
        controller.feed(try kittyIcatData())

        let first = try controller.captureFrame(full: true)
        let firstStats = renderer.apply(first)
        XCTAssertEqual(firstStats.imagesDrawn, 1)
        XCTAssertEqual(firstStats.imageUploads, 1)

        controller.feed(Data("echo done\r\n".utf8))
        let second = try controller.captureFrame()
        let secondStats = renderer.apply(second)
        XCTAssertEqual(secondStats.imagesDrawn, 1)
        XCTAssertEqual(secondStats.imageUploads, 0)
    }

    func testFullCaptureFrameOnWarmRendererSkipsRedundantReupload() throws {
        let fonts = makeFonts()
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        let controller = try TerminalController(
            terminal: terminal,
            cellPixelWidth: fonts.metrics.cellWidth,
            cellPixelHeight: fonts.metrics.cellHeight,
            scale: 2)
        let renderer = try TerminalRenderer(fonts: fonts, theme: .shinphonyDark)
        controller.feed(try kittyIcatData())

        let firstStats = renderer.apply(try controller.captureFrame(full: true))
        XCTAssertEqual(firstStats.imageUploads, 1)

        let secondStats = renderer.apply(try controller.captureFrame(full: true))
        XCTAssertEqual(secondStats.imagesDrawn, 1)
        XCTAssertEqual(secondStats.imageUploads, 0)
    }
}
