import CoreGraphics
import Foundation
import Metal
import TerminalCore
@testable import TerminalRenderer
import XCTest

final class KittyImageGeometryTests: XCTestCase {
    func testPlacementBecomesAQuadAtItsCellOriginWithOffsetSizeAndCrop() throws {
        let placed = Kitty.placement(col: 3, row: 2, columns: 4, rows: 2, offsetX: 4, offsetY: 5,
                                     pixelWidth: 40, pixelHeight: 30, source: (2, 1, 6, 4))
        let quad = try XCTUnwrap(ImageGeometry.quad(
            for: placed, imageWidth: 8, imageHeight: 8, cellWidth: 10, cellHeight: 20,
            terminalCellWidth: 10, terminalCellHeight: 20))
        XCTAssertEqual(quad, ImageQuad(x: 34, y: 45, width: 40, height: 30, u0: 0.25, v0: 0.125, u1: 1, v1: 0.625))
    }

    func testQuadScalesWhenTheTerminalCellDiffersFromTheRendererCell() throws {
        let placed = Kitty.placement(col: 1, row: 1, offsetX: 2, offsetY: 3, pixelWidth: 5, pixelHeight: 10,
                                     source: (0, 0, 4, 4))
        let quad = try XCTUnwrap(ImageGeometry.quad(
            for: placed, imageWidth: 4, imageHeight: 4, cellWidth: 10, cellHeight: 20,
            terminalCellWidth: 5, terminalCellHeight: 10))
        XCTAssertEqual(quad, ImageQuad(x: 14, y: 26, width: 10, height: 20, u0: 0, v0: 0, u1: 1, v1: 1))
    }

    func testAPlacementAboveTheViewportGivesAQuadAboveTheTop() throws {
        let placed = Kitty.placement(col: 0, row: -2, columns: 8, rows: 4, pixelWidth: 80, pixelHeight: 80,
                                     source: (0, 0, 4, 4))
        let quad = try XCTUnwrap(ImageGeometry.quad(
            for: placed, imageWidth: 4, imageHeight: 4, cellWidth: 10, cellHeight: 20,
            terminalCellWidth: 10, terminalCellHeight: 20))
        XCTAssertEqual(quad.y, -40)
        XCTAssertEqual(quad.height, 80)
    }

    func testAnEmptySourceOrSizeDrawsNothing() {
        let empty = Kitty.placement(pixelWidth: 0, pixelHeight: 20, source: (0, 0, 4, 4))
        XCTAssertNil(ImageGeometry.quad(for: empty, imageWidth: 4, imageHeight: 4, cellWidth: 10, cellHeight: 20,
                                        terminalCellWidth: 10, terminalCellHeight: 20))
        let noSource = Kitty.placement(source: (0, 0, 0, 4))
        XCTAssertNil(ImageGeometry.quad(for: noSource, imageWidth: 4, imageHeight: 4, cellWidth: 10, cellHeight: 20,
                                        terminalCellWidth: 10, terminalCellHeight: 20))
    }

    func testDrawOrderIsLayerThenZThenArrival() {
        let placements = [
            Kitty.placement(imageId: 1, layer: 2, z: 5),
            Kitty.placement(imageId: 2, layer: 1, z: -1),
            Kitty.placement(imageId: 3, layer: 2, z: 0),
            Kitty.placement(imageId: 4, layer: 0, z: Int32.min),
            Kitty.placement(imageId: 5, layer: 2, z: 0),
            Kitty.placement(imageId: 6, layer: 1, z: -9),
        ]
        XCTAssertEqual(ImageGeometry.drawOrder(placements).map(\.imageId), [4, 6, 2, 3, 5, 1])
    }
}

final class KittyImageRenderTests: XCTestCase {
    override func setUp() {
        super.setUp()
        installPngDecoder()
    }

    func testTheImageLandsInItsCellsCornerByCorner() throws {
        let stage = try ImageStage()
        stage.feed("\u{1B}[1;1H\u{1B}[2Jimage follows\r\n")
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 21, columns: 10, rows: 5))
        let image = try stage.draw()
        stage.write(image, "image-corners")

        XCTAssertEqual(stage.renderer.lastStats.imagesDrawn, 1)
        let drawn = try XCTUnwrap(stage.renderer.drawnImages.first)
        XCTAssertEqual(stage.renderer.drawnImages.count, 1)
        let rect = stage.rect(drawn)
        XCTAssertEqual(rect, CGRect(x: 0, y: stage.metrics.cellHeight, width: 10 * stage.metrics.cellWidth,
                                    height: 5 * stage.metrics.cellHeight))
        XCTAssertTrue(Kitty.isRed(stage.pixel(image, in: rect, 0.2, 0.2)), "top-left quadrant is red")
        XCTAssertTrue(Kitty.isGreen(stage.pixel(image, in: rect, 0.8, 0.2)), "top-right quadrant is green")
        XCTAssertTrue(Kitty.isGreen(stage.pixel(image, in: rect, 0.2, 0.8)), "bottom-left quadrant is green")
        XCTAssertTrue(Kitty.isBlue(stage.pixel(image, in: rect, 0.8, 0.8)), "bottom-right quadrant is blue")
        let outside = image.pixel(x: Int(rect.maxX) + stage.metrics.cellWidth, y: Int(rect.minY) + 2)
        XCTAssertEqual(outside.rgb, stage.background, "nothing outside the cells")
        XCTAssertGreaterThan(stage.inkFraction(image, rect), 0.99, "the picture fills its cells")
    }

    func testTheImageMovesWithItsRowWhenTheTerminalScrolls() throws {
        let stage = try ImageStage(cols: 30, rows: 20)
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        for line in 0 ..< 40 { stage.feed("history \(line)\r\n") }
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 22, columns: 8, rows: 4))
        for line in 0 ..< 8 { stage.feed("below \(line)\r\n") }
        let atBottom = try stage.draw()
        stage.write(atBottom, "image-at-bottom")
        let before = stage.rect(try XCTUnwrap(stage.renderer.drawnImages.first))
        XCTAssertTrue(Kitty.isRed(stage.pixel(atBottom, in: before, 0.2, 0.2)), "on screen before scrolling")
        XCTAssertLessThanOrEqual(before.maxY, CGFloat(stage.height))

        stage.terminal.scrollDelta(-5)
        let scrolled = try stage.draw()
        stage.write(scrolled, "image-scrolled-5-rows")
        let after = stage.rect(try XCTUnwrap(stage.renderer.drawnImages.first))
        XCTAssertEqual(after.minY - before.minY, CGFloat(5 * stage.metrics.cellHeight), "the placement followed its row")
        XCTAssertTrue(Kitty.isRed(stage.pixel(scrolled, in: after, 0.2, 0.2)))
        XCTAssertTrue(Kitty.isBlue(stage.pixel(scrolled, in: after, 0.8, 0.8)))
        XCTAssertFalse(Kitty.isRed(stage.pixel(scrolled, in: before, 0.2, 0.2)), "the old cells show the text that scrolled in")
        XCTAssertEqual(stage.renderer.lastStats.imageUploads, 0, "scrolling re-uses the texture")
    }

    func testTheInRowScrollOffsetMovesImagesWithTheRows() throws {
        let stage = try ImageStage()
        stage.feed("\u{1B}[1;1H\u{1B}[2J\r\n\r\n")
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 26, columns: 6, rows: 3))
        let still = try stage.draw(placement: FramePlacement(topRow: 0, inRowOffset: 0))
        let rect = stage.rect(try XCTUnwrap(stage.renderer.drawnImages.first))
        let shift = 7
        let moved = try stage.draw(placement: FramePlacement(topRow: 0, inRowOffset: Double(shift)))
        XCTAssertEqual(stage.renderer.drawnOffsetPixels, shift)
        let x = Int(rect.minX) + 3
        for y in Int(rect.minY) ..< Int(rect.maxY) {
            XCTAssertEqual(moved.pixel(x: x, y: y - shift), still.pixel(x: x, y: y), "row \(y) moved up by \(shift) px")
        }
    }

    func testAnImageHalfAboveTheTopEdgeStillPaintsItsVisiblePart() throws {
        let stage = try ImageStage(cols: 30, rows: 12)
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        for line in 0 ..< 20 { stage.feed("history \(line)\r\n") }
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 25, columns: 8, rows: 4))
        try stage.frame()
        let placedRow = Int(try XCTUnwrap(stage.renderer.drawnImages.first).quad.y) / stage.metrics.cellHeight
        for line in 0 ..< placedRow + 2 { stage.feed("below \(line)\r\n") }
        let image = try stage.draw()
        stage.write(image, "image-half-above-top")

        let drawn = try XCTUnwrap(stage.renderer.drawnImages.first)
        XCTAssertEqual(Int(drawn.quad.y), -2 * stage.metrics.cellHeight, "two rows are above the viewport")
        let rect = stage.rect(drawn)
        XCTAssertTrue(Kitty.isGreen(stage.pixel(image, in: rect, 0.2, 0.8)), "the lower-left of the picture is painted")
        XCTAssertTrue(Kitty.isBlue(stage.pixel(image, in: rect, 0.8, 0.8)), "the lower-right of the picture is painted")
        let besideText = CGRect(x: rect.maxX, y: 0, width: CGFloat(4 * stage.metrics.cellWidth),
                                height: CGFloat(stage.metrics.cellHeight))
        XCTAssertEqual(stage.inkFraction(image, besideText), 0, "nothing bleeds right of the image")
    }

    func testAnImageAtNegativeZIsPaintedUnderTheTextAndAtZeroOverIt() throws {
        func render(z: Int) throws -> (RenderedImage, CGRect, ImageStage) {
            let stage = try ImageStage()
            stage.feed("\u{1B}[1;1H\u{1B}[2J")
            stage.feed(Kitty.apc(Kitty.rgba(width: 4, height: 4) { _, _ in Kitty.blue }, width: 4, height: 4,
                                 imageId: 23, columns: 10, rows: 5, keys: [("z", "\(z)")]))
            stage.feed("\u{1B}[1;1Hxxxxxxxxxx\r\nyyyyyyyyyy\r\n")
            let image = try stage.draw()
            return (image, stage.rect(try XCTUnwrap(stage.renderer.drawnImages.first)), stage)
        }
        let (below, rect, stage) = try render(z: -1)
        let (above, _, _) = try render(z: 0)
        stage.write(below, "image-z-below-text")
        stage.write(above, "image-z-above-text")
        let textBand = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: CGFloat(2 * stage.metrics.cellHeight))
        var glyphPixels = 0
        for y in Int(textBand.minY) ..< Int(textBand.maxY) {
            for x in Int(textBand.minX) ..< Int(textBand.maxX) {
                XCTAssertTrue(Kitty.isBlue(above.pixel(x: x, y: y)), "z >= 0 covers the glyphs at \(x),\(y)")
                if !Kitty.isBlue(below.pixel(x: x, y: y)) { glyphPixels += 1 }
            }
        }
        XCTAssertGreaterThan(glyphPixels, 50, "z < 0: the glyphs are drawn over the picture")
        XCTAssertEqual(stage.renderer.drawnImages.first?.layer, 1)
    }

    func testAnImageBelowTheBackgroundIsCoveredByCellBackgrounds() throws {
        func render(z: String) throws -> (RenderedImage, CGRect) {
            let stage = try ImageStage()
            stage.feed("\u{1B}[1;1H\u{1B}[2J")
            stage.feed(Kitty.apc(Kitty.rgba(width: 4, height: 4) { _, _ in Kitty.blue }, width: 4, height: 4,
                                 imageId: 27, columns: 10, rows: 5, keys: [("z", z)]))
            stage.feed("\u{1B}[1;1H\u{1B}[41m     \u{1B}[0m")
            let image = try stage.draw()
            return (image, stage.rect(try XCTUnwrap(stage.renderer.drawnImages.first)))
        }
        let (underBackground, rect) = try render(z: "-1073741825")
        let (overBackground, _) = try render(z: "-1")
        let colouredCell = CGRect(x: rect.minX, y: rect.minY, width: CGFloat(5 * 10), height: 4)
        let probe = (Int(colouredCell.minX) + 2, Int(colouredCell.minY) + 2)
        XCTAssertFalse(Kitty.isBlue(underBackground.pixel(x: probe.0, y: probe.1)), "the red cell background covers it")
        XCTAssertTrue(Kitty.isBlue(overBackground.pixel(x: probe.0, y: probe.1)), "below text, above the background")
        XCTAssertTrue(Kitty.isBlue(underBackground.pixel(x: Int(rect.maxX) - 3, y: Int(rect.maxY) - 3)),
                      "default-background cells show the picture")
    }

    // MARK: Lifecycle (ghostty_kitty_lifecycle_test.dart)

    func testDeleteClearAndResetDropTheTexture() throws {
        let stage = try ImageStage()
        let quadrant = Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 31, columns: 8, rows: 4)
        stage.feed("\u{1B}[1;1H\u{1B}[2Jlifecycle\r\n")
        stage.feed(quadrant)
        try stage.frame()
        XCTAssertEqual(stage.renderer.drawnImages.count, 1)
        XCTAssertEqual(stage.renderer.imageTextureCount, 1)

        stage.feed("\u{1B}_Ga=d,d=i,i=31;\u{1B}\\")
        try stage.frame()
        XCTAssertTrue(stage.renderer.drawnImages.isEmpty, "deleted by id")
        XCTAssertEqual(stage.renderer.imageTextureCount, 0, "the texture went with it")
        XCTAssertEqual(stage.renderer.imageTextureBytes, 0)

        stage.feed(quadrant)
        try stage.frame()
        XCTAssertEqual(stage.renderer.imageTextureCount, 1)
        stage.feed("\u{1B}[2J")
        try stage.frame()
        XCTAssertTrue(stage.renderer.drawnImages.isEmpty, "2J clears the placements")
        XCTAssertEqual(stage.renderer.imageTextureCount, 0)

        stage.feed(quadrant)
        try stage.frame()
        XCTAssertEqual(stage.renderer.imageTextureCount, 1)
        stage.feed("\u{1B}c")
        try stage.frame()
        XCTAssertTrue(stage.renderer.drawnImages.isEmpty, "RIS resets the screen")
        XCTAssertEqual(stage.renderer.imageTextureCount, 0)
        XCTAssertEqual(stage.terminal.kittyGeneration, 0)
    }

    func testDeleteAllDropsEveryTextureAndDeleteByIdOnlyItsOwn() throws {
        let stage = try ImageStage()
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 34, columns: 4, rows: 2))
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 35, columns: 4, rows: 2))
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 36, columns: 4, rows: 2))
        try stage.frame()
        XCTAssertEqual(Set(stage.renderer.drawnImages.map(\.imageId)), [34, 35, 36])

        stage.feed("\u{1B}_Ga=d,d=i,i=35;\u{1B}\\")
        try stage.frame()
        XCTAssertEqual(Set(stage.renderer.drawnImages.map(\.imageId)), [34, 36])
        XCTAssertEqual(stage.renderer.imageTextureCount, 2)

        stage.feed("\u{1B}_Ga=d;\u{1B}\\")
        try stage.frame()
        XCTAssertTrue(stage.renderer.drawnImages.isEmpty)
        XCTAssertEqual(stage.renderer.imageTextureCount, 0)
    }

    func testARetransmittedImageIsReuploadedAndRepainted() throws {
        let stage = try ImageStage()
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 32, columns: 8, rows: 4))
        let first = try stage.draw()
        stage.write(first, "lifecycle-replace-before")
        let rect = stage.rect(try XCTUnwrap(stage.renderer.drawnImages.first))
        XCTAssertTrue(Kitty.isRed(stage.pixel(first, in: rect, 0.2, 0.2)))
        let firstBytes = stage.renderer.imageTextureBytes

        stage.feed("\u{1B}[1;1H")
        stage.feed(Kitty.apc(Kitty.rgba(width: 4, height: 4) { _, _ in Kitty.yellow }, width: 4, height: 4,
                             imageId: 32, columns: 8, rows: 4))
        let second = try stage.draw()
        stage.write(second, "lifecycle-replace-after")
        let pixel = stage.pixel(second, in: rect, 0.2, 0.2)
        XCTAssertTrue(pixel.red > 150 && pixel.green > 150 && pixel.blue < 90, "now yellow: \(pixel)")
        XCTAssertEqual(stage.renderer.lastStats.imageUploads, 1, "the new generation was uploaded")
        XCTAssertEqual(stage.renderer.imageTextureCount, 1, "one texture, not two")
        XCTAssertEqual(stage.renderer.imageTextureBytes, firstBytes)
    }

    func testTheAlternateScreenDoesNotLeakThePrimaryPlacements() throws {
        let stage = try ImageStage()
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 33, columns: 8, rows: 4))
        try stage.frame()
        XCTAssertEqual(stage.renderer.drawnImages.count, 1)

        stage.feed("\u{1B}[?1049h")
        try stage.frame()
        XCTAssertTrue(stage.renderer.drawnImages.isEmpty, "the alt screen starts empty")
        XCTAssertEqual(stage.renderer.imageTextureCount, 0, "nothing on screen to keep")

        stage.feed("\u{1B}[?1049l")
        let frame = try stage.draw()
        stage.write(frame, "lifecycle-alt-exit")
        XCTAssertEqual(stage.renderer.drawnImages.count, 1, "the primary image is back")
        XCTAssertEqual(stage.renderer.imageTextureCount, 1, "and uploaded again for the primary screen")
        let rect = stage.rect(try XCTUnwrap(stage.renderer.drawnImages.first))
        XCTAssertTrue(Kitty.isRed(stage.pixel(frame, in: rect, 0.2, 0.2)))
    }

    func testRemovingAllImagesReleasesEveryTextureAndTheFeedSendsThemAgain() throws {
        let stage = try ImageStage()
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 24, columns: 8, rows: 4))
        try stage.frame()
        XCTAssertEqual(stage.renderer.imageTextureCount, 1)
        XCTAssertEqual(stage.renderer.imageTextureBytes, 4 * 4 * 4)

        stage.renderer.removeAllImages()
        XCTAssertEqual(stage.renderer.imageTextureCount, 0)
        XCTAssertEqual(stage.renderer.imageTextureBytes, 0)

        let stats = try stage.frame()
        XCTAssertEqual(stats.imageUploads, 1, "the feed resent what the renderer let go")
        XCTAssertEqual(stage.renderer.drawnImages.count, 1)
    }

    func testAnImageScrolledOutOfViewKeepsItsTextureForTheWayBack() throws {
        let stage = try ImageStage(cols: 30, rows: 8)
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 37, columns: 6, rows: 2))
        try stage.frame()
        for line in 0 ..< 20 { stage.feed("output \(line)\r\n") }
        try stage.frame()
        XCTAssertTrue(stage.renderer.drawnImages.isEmpty, "scrolled into the history")
        XCTAssertEqual(stage.renderer.imageTextureCount, 1, "kept while it is only out of view")

        stage.terminal.scrollToTop()
        let stats = try stage.frame()
        XCTAssertEqual(stage.renderer.drawnImages.count, 1)
        XCTAssertEqual(stats.imageUploads, 0, "drawn from the kept texture")
    }

    // MARK: Feed and snapshot

    func testTheFeedSendsPixelsOnlyForNewGenerations() throws {
        let stage = try ImageStage()
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 40, columns: 4, rows: 2))
        let first = try FrameSnapshot.capture(stage.terminal, images: stage.feed)
        XCTAssertEqual(first.images?.placements.count, 1)
        XCTAssertEqual(first.images?.pixels.keys.sorted(), [40])
        stage.feed("text\r\n")
        let second = try FrameSnapshot.capture(stage.terminal, images: stage.feed)
        XCTAssertTrue(second.images?.pixels.isEmpty ?? true, "already sent")
        stage.feed.reset()
        let third = try FrameSnapshot.capture(stage.terminal, images: stage.feed)
        XCTAssertEqual(third.images?.pixels.keys.sorted(), [40], "a reset feed sends everything again")
    }

    func testMergedSnapshotsKeepEveryImagesPixels() throws {
        let stage = try ImageStage()
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 41, columns: 4, rows: 2))
        var older = try FrameSnapshot.capture(stage.terminal, images: stage.feed)
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 42, columns: 4, rows: 2))
        var newer = try FrameSnapshot.capture(stage.terminal, images: stage.feed)
        newer.dirty = .full
        older.merge(newer)
        XCTAssertEqual(older.images?.pixels.keys.sorted(), [41, 42])
        XCTAssertEqual(older.images?.placements.map(\.imageId).sorted(), [41, 42])

        var kept = try FrameSnapshot.capture(stage.terminal, images: stage.feed)
        let placements = kept.images?.placements
        stage.feed("more\r\n")
        let unchanged = try FrameSnapshot.capture(stage.terminal, images: stage.feed)
        kept.merge(unchanged)
        XCTAssertEqual(kept.images?.placements, placements, "a capture without image news keeps the older list")
    }

    func testPixelsOfAnImageDeletedBeforeTheFrameAreNotUploaded() throws {
        let stage = try ImageStage()
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 43, columns: 4, rows: 2))
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 44, columns: 4, rows: 2))
        var pending = try FrameSnapshot.capture(stage.terminal, images: stage.feed)
        XCTAssertEqual(pending.images?.pixels.keys.sorted(), [43, 44])
        stage.feed("\u{1B}_Ga=d,d=i,i=43;\u{1B}\\")
        pending.merge(try FrameSnapshot.capture(stage.terminal, images: stage.feed))
        let stats = stage.renderer.apply(pending)
        XCTAssertEqual(stats.imageUploads, 1, "the deleted image's late pixels are not uploaded")
        XCTAssertEqual(stage.renderer.imageTextureCount, 1)
        XCTAssertEqual(stage.renderer.drawnImages.map(\.imageId), [44])

        stage.renderer.removeAllImages()
        XCTAssertEqual(stage.renderer.imageTextureBytes, 0)
        stage.feed("\u{1B}_Ga=d;\u{1B}\\")
        let late = try stage.frame()
        XCTAssertEqual(late.imageUploads, 0, "nothing placed, nothing uploaded")
        XCTAssertEqual(stage.renderer.imageTextureCount, 0)
    }

    // MARK: Texture budget

    func testTheTextureCacheEvictsTheLeastRecentlyUsedWithinItsBudget() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let side = 64
        let bytes = side * side * 4
        let cache = ImageTextureCache(device: device, budget: 3 * bytes)
        func pixels(_ seed: Int) -> KittyImagePixels {
            KittyImagePixels(width: UInt32(side), height: UInt32(side),
                             rgba: Kitty.gradient(width: side, height: side, seed: seed), generation: UInt64(seed))
        }
        XCTAssertEqual(cache.store(1, pixels(1), frame: 1), [])
        XCTAssertEqual(cache.store(2, pixels(2), frame: 2), [])
        XCTAssertEqual(cache.store(3, pixels(3), frame: 3), [])
        cache.touch(1, frame: 4)
        XCTAssertEqual(cache.store(4, pixels(4), frame: 5), [2], "2 is the least recently used")
        XCTAssertEqual(cache.ids, [1, 3, 4])
        XCTAssertEqual(cache.totalBytes, 3 * bytes)
        let huge = KittyImagePixels(width: 128, height: 128, rgba: [UInt8](repeating: 0, count: 128 * 128 * 4), generation: 9)
        XCTAssertEqual(cache.store(5, huge, frame: 6), [5], "an image larger than the whole budget is refused")
        XCTAssertEqual(cache.ids, [1, 3, 4])
        for id: UInt32 in [1, 3, 4] { cache.touch(id, frame: 7) }
        XCTAssertEqual(cache.store(6, pixels(6), frame: 7), [6], "no room without evicting a texture in use")
        XCTAssertEqual(cache.ids, [1, 3, 4])
        cache.remove(3)
        XCTAssertEqual(cache.totalBytes, 2 * bytes)
    }

    func testManyImagesOnScreenStayWithinTheTextureBudget() throws {
        let side = 64
        let budget = 6 * side * side * 4
        let stage = try ImageStage(cols: 40, rows: 12, imageBudget: budget)
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        for index in 0 ..< 10 {
            stage.feed("\u{1B}[\(1 + (index / 5) * 3);\(1 + (index % 5) * 8)H")
            stage.feed(Kitty.apc(Kitty.gradient(width: side, height: side, seed: index), width: side, height: side,
                                 imageId: 60 + index, columns: 6, rows: 2, keys: [("C", "1")]))
        }
        try stage.frame()
        XCTAssertLessThanOrEqual(stage.renderer.imageTextureBytes, budget)
        XCTAssertEqual(stage.renderer.imageTextureCount, 6)
        XCTAssertEqual(stage.renderer.drawnImages.count, 6, "only images with a texture are drawn")
        XCTAssertEqual(stage.renderer.drawnImages.map(\.imageId).sorted(), Array(60 ... 65),
                       "textures in use are not evicted for newer ones")

        stage.feed("\u{1B}[12;1Hstill here")
        let again = try stage.frame()
        XCTAssertEqual(again.imageUploads, 0, "images without room wait instead of being sent every capture")
        XCTAssertEqual(stage.renderer.imageTextureCount, 6)

        stage.feed("\u{1B}_Ga=d,d=i,i=65;\u{1B}\\")
        let afterDelete = try stage.frame()
        XCTAssertEqual(afterDelete.imageUploads, 0, "the frame that frees room sends nothing yet")
        let refill = try stage.frame()
        XCTAssertEqual(refill.imageUploads, 1, "a waiting image takes the freed room")
        XCTAssertEqual(stage.renderer.imageTextureCount, 6)
        XCTAssertLessThanOrEqual(stage.renderer.imageTextureBytes, budget)
    }
}

final class KittyImageGoldenTests: XCTestCase {
    override func setUp() {
        super.setUp()
        installPngDecoder()
    }

    private func scene(theme: TerminalTheme, animated: Bool, name: String) throws {
        let stage = try ImageStage(cols: 24, rows: 10, theme: theme)
        let metrics = stage.metrics
        let width = 8 * metrics.cellWidth
        let height = 4 * metrics.cellHeight
        let first = Kitty.gradient(width: width, height: height, seed: 0)
        let second = Kitty.gradient(width: width, height: height, seed: 101)
        stage.feed("\u{1B}[1;1H\u{1B}[2J\r\n")
        if animated {
            stage.feed(Kitty.apc(first, width: width, height: height, imageId: 5, columns: 8, rows: 4))
        } else {
            stage.feed(kittyPngApc(Kitty.png(first, width: width, height: height), imageId: 5, columns: 8, rows: 4))
        }
        stage.feed("\u{1B}[?25l\u{1B}[2;12Hkitty")
        var expected = first
        if animated {
            let initial = try stage.draw()
            stage.write(initial, "golden-\(name)-frame1")
            stage.feed(Kitty.apc(second, width: width, height: height, imageId: 5, action: "f"))
            stage.feed("\u{1B}_Ga=a,c=2,i=5,q=2;\u{1B}\\")
            expected = second
        }
        let image = try stage.draw()
        stage.write(image, "golden-\(name)")
        if animated { XCTAssertEqual(stage.renderer.lastStats.imageUploads, 1, "the new frame was uploaded") }
        XCTAssertEqual(stage.renderer.imageTextureCount, 1)

        let drawn = try XCTUnwrap(stage.renderer.drawnImages.first)
        let rect = stage.rect(drawn)
        XCTAssertEqual(rect, CGRect(x: 0, y: metrics.cellHeight, width: width, height: height))
        let threshold = 2
        var over = 0
        for y in 0 ..< height {
            for x in 0 ..< width {
                let source = (y * width + x) * 4
                let want = (UInt32(expected[source]) << 16) | (UInt32(expected[source + 1]) << 8) | UInt32(expected[source + 2])
                if Support.distance(image.pixel(x: x, y: y + metrics.cellHeight), want) > threshold { over += 1 }
            }
        }
        for y in metrics.cellHeight ..< metrics.cellHeight + height {
            for x in width ..< width + metrics.cellWidth where Support.distance(image.pixel(x: x, y: y), stage.background) > threshold {
                over += 1
            }
        }
        for x in 0 ..< width + metrics.cellWidth where Support.distance(
            image.pixel(x: x, y: metrics.cellHeight + height + 1), stage.background) > threshold {
            over += 1
        }
        print("NR21_GOLDEN scene=\(name) pixels=\(width * height) over_threshold=\(over) threshold=\(threshold)")
        XCTAssertEqual(over, 0, "\(name): pixels over the threshold against the golden")
    }

    func testPngSceneMatchesItsGoldenInDarkAndLight() throws {
        try scene(theme: .shinphonyDark, animated: false, name: "png-dark")
        try scene(theme: .preset(.light, dark: false), animated: false, name: "png-light")
    }

    func testAnimatedFrameSceneMatchesItsGoldenInDarkAndLight() throws {
        try scene(theme: .shinphonyDark, animated: true, name: "animated-dark")
        try scene(theme: .preset(.light, dark: false), animated: true, name: "animated-light")
    }
}
