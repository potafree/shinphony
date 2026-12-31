import Foundation
import Metal
import TerminalCore
@testable import TerminalRenderer
import XCTest

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
                      "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

final class KittyEngineTests: XCTestCase {
    func testTheTerminalAnswersCSI14t16t18tWithTheCellSizeTheRendererDraws() throws {
        let stage = try ImageStage(cols: 40, rows: 10)
        let cell = stage.metrics
        stage.terminal.setSizeReport()
        stage.feed("\u{1B}[14t\u{1B}[16t\u{1B}[18t")
        XCTAssertEqual(stage.replies.joined(), "\u{1B}[4;\(10 * cell.cellHeight);\(40 * cell.cellWidth)t"
            + "\u{1B}[6;\(cell.cellHeight);\(cell.cellWidth)t" + "\u{1B}[8;10;40t")
    }

    func testACursorPositionReportGoesOutOnceAndIsOneBased() throws {
        let stage = try ImageStage(cols: 40, rows: 10)
        stage.feed("abc\r\ndef\u{1B}[6n")
        XCTAssertEqual(stage.replies, ["\u{1B}[2;4R"])
        stage.replies = []
        stage.feed("\u{1B}[2;6r\u{1B}[?6h\u{1B}[1;1H\u{1B}[6n")
        XCTAssertEqual(stage.replies, ["\u{1B}[1;1R"], "origin mode")
    }

    func testAQ2TransmissionSendsNoReply() throws {
        let stage = try ImageStage()
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 11))
        XCTAssertTrue(stage.replies.isEmpty)
        let loud = Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 12)
            .replacingOccurrences(of: ",q=2", with: "")
        stage.feed(loud)
        XCTAssertEqual(stage.replies.count, 1, "without q=2 the terminal answers")
    }

    func testAClosedTerminalIgnoresLateWritesAndFeedsNoImages() throws {
        let stage = try ImageStage()
        stage.feed(Kitty.apc(Kitty.quadrant(width: 4, height: 4), width: 4, height: 4, imageId: 13, columns: 4, rows: 2))
        stage.terminal.close()
        stage.feed("\u{1B}[18t")
        XCTAssertTrue(stage.replies.isEmpty)
        XCTAssertNil(stage.feed.collect(from: stage.terminal))
    }
}

final class KittyImageBudgetTests: XCTestCase {
    override func setUp() {
        super.setUp()
        installPngDecoder()
    }

    func testAOneMegabytePngParsesDecodesAndUploads() throws {
        let side = 500
        let png = Kitty.png(Kitty.noise(width: side, height: side, seed: 7), width: side, height: side)
        XCTAssertGreaterThan(png.count, 700 * 1024, "a real ~1 MB PNG")
        let stage = try ImageStage(cols: 60, rows: 30)
        stage.feed("\u{1B}[1;1H\u{1B}[2J")

        let parseStart = DispatchTime.now().uptimeNanoseconds
        stage.feed(kittyPngApc(png, imageId: 41, columns: 40, rows: 20))
        let parseMicros = (DispatchTime.now().uptimeNanoseconds - parseStart) / 1000
        let uploadStart = DispatchTime.now().uptimeNanoseconds
        let stats = try stage.frame()
        let uploadMicros = (DispatchTime.now().uptimeNanoseconds - uploadStart) / 1000
        print("PERF_BUDGET name=terminalrenderer-kitty-1mb-png png_bytes=\(png.count) parser_us=\(parseMicros) "
            + "capture_apply_us=\(uploadMicros) upload_bytes=\(stats.imageUploadBytes)")
        XCTAssertEqual(stats.imageUploads, 1)
        XCTAssertEqual(stats.imageUploadBytes, side * side * 4)
        XCTAssertEqual(stage.renderer.imageTextureBytes, side * side * 4)
        XCTAssertEqual(stage.renderer.drawnImages.count, 1)
    }

    func testFiveImagesOnScreenCostLessThanOneAndAHalfTimesNone() throws {
        try perfBudgetGate()
        func p50(withImages: Bool) throws -> Double {
            let stage = try ImageStage(cols: 80, rows: 24)
            stage.feed("\u{1B}[1;1H\u{1B}[2J")
            for line in 0 ..< 18 { stage.feed("line \(line) with a reasonable amount of terminal text\r\n") }
            if withImages {
                for index in 0 ..< 5 {
                    stage.feed("\u{1B}[\(1 + index * 4);\(40)H")
                    stage.feed(Kitty.apc(Kitty.gradient(width: 120, height: 80, seed: index), width: 120, height: 80,
                                         imageId: 50 + index, columns: 12, rows: 4, keys: [("C", "1")]))
                }
            }
            try stage.frame()
            XCTAssertEqual(stage.renderer.drawnImages.count, withImages ? 5 : 0)
            let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height).texture
            func once() -> Double {
                let commandBuffer = stage.renderer.commandQueue.makeCommandBuffer()!
                let start = DispatchTime.now().uptimeNanoseconds
                stage.renderer.encode(commandBuffer: commandBuffer, target: target)
                commandBuffer.commit()
                commandBuffer.waitUntilCompleted()
                return Double(DispatchTime.now().uptimeNanoseconds - start) / 1000
            }
            for _ in 0 ..< 20 { _ = once() }
            let samples = (0 ..< 60).map { _ in once() }.sorted()
            return samples[samples.count / 2]
        }
        let noneA = try p50(withImages: false)
        let fiveA = try p50(withImages: true)
        let fiveB = try p50(withImages: true)
        let noneB = try p50(withImages: false)
        let none = min(noneA, noneB)
        let five = min(fiveA, fiveB)
        print(String(format: "PERF_BUDGET name=terminalrenderer-kitty-five-images p50_none_us=%.1f p50_five_us=%.1f ratio=%.2f budget_ratio=1.50",
                     none, five, five / none))
        XCTAssertLessThan(five, none * 1.5)
    }

    func testImageTexturesStayWithin64MiBWithMoreThan100MBOfImagesOnScreen() throws {
        let side = 700
        let stage = try ImageStage(cols: 100, rows: 30, storage: 128 << 20)
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        var pixels = Kitty.noise(width: side, height: side, seed: 13)
        var peak = 0
        var uploaded = 0
        let start = DispatchTime.now().uptimeNanoseconds
        for index in 0 ..< 52 {
            pixels[0] = UInt8(index)
            stage.feed("\u{1B}[\(1 + (index / 10) * 2);\(1 + (index % 10) * 10)H")
            stage.feed(Kitty.apc(pixels, width: side, height: side, imageId: 100 + index, columns: 2, rows: 1,
                                 keys: [("C", "1")]))
            let stats = try stage.frame()
            uploaded += stats.imageUploadBytes
            peak = max(peak, stage.renderer.imageTextureBytes)
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        let placed = try XCTUnwrap(FrameSnapshot.capture(stage.terminal, images: KittyImageFeed()).images).placements.count
        print("PERF_BUDGET name=terminalrenderer-kitty-textures-64mib on_screen=\(placed) "
            + "on_screen_mb=\((placed * side * side * 4) >> 20) uploaded_mb=\(uploaded >> 20) "
            + "peak_texture_mb=\(String(format: "%.1f", Double(peak) / Double(1 << 20))) "
            + "textures=\(stage.renderer.imageTextureCount) drawn=\(stage.renderer.drawnImages.count) "
            + "budget_mb=64 seconds=\(String(format: "%.2f", seconds))")
        XCTAssertEqual(placed, 52)
        XCTAssertGreaterThan(placed * side * side * 4, 100_000_000, "more than 100 MB of images on screen")
        XCTAssertLessThanOrEqual(peak, 64 << 20)
        let fit = (64 << 20) / (side * side * 4)
        XCTAssertEqual(stage.renderer.imageTextureCount, fit)
        XCTAssertEqual(uploaded, fit * side * side * 4, "images without room wait: no re-send churn")
        XCTAssertEqual(Set(stage.renderer.drawnImages.map(\.imageId)), Set((0 ..< UInt32(fit)).map { 100 + $0 }))
    }

    func testSixtyFourMiBOfStorageEvictsAndTexturesFollow() throws {
        let side = 700
        let stage = try ImageStage(cols: 100, rows: 30, storage: 64 << 20)
        XCTAssertEqual(stage.renderer.imageTextureBudget, 64 << 20)
        stage.feed("\u{1B}[1;1H\u{1B}[2J")
        var peak = 0
        var uploaded = 0
        var pixels = Kitty.noise(width: side, height: side, seed: 11)
        for id in 1 ... 52 {
            pixels[0] = UInt8(id)
            stage.feed(Kitty.apc(pixels, width: side, height: side, imageId: id, columns: 20, rows: 10))
            let stats = try stage.frame()
            uploaded += stats.imageUploadBytes
            peak = max(peak, stage.renderer.imageTextureBytes)
            XCTAssertLessThanOrEqual(stage.renderer.imageTextureBytes, 64 << 20, "after image \(id)")
        }
        print("NR21_STORAGE uploaded_mb=\(uploaded >> 20) "
            + "peak_texture_mb=\(String(format: "%.1f", Double(peak) / Double(1 << 20))) "
            + "final_texture_mb=\(String(format: "%.1f", Double(stage.renderer.imageTextureBytes) / Double(1 << 20))) "
            + "textures=\(stage.renderer.imageTextureCount) budget_mb=64")
        XCTAssertGreaterThan(uploaded, 100_000_000, "100 MB of pixels went through the renderer")
        XCTAssertLessThanOrEqual(peak, 64 << 20)
        XCTAssertNotNil(stage.terminal.kittyImage(52), "the newest image")
        XCTAssertNil(stage.terminal.kittyImage(1), "the storage cap evicted the oldest")
        let retained = (1 ... 52).filter { stage.terminal.kittyImage($0) != nil }
        XCTAssertLessThanOrEqual(retained.count, 34)
        XCTAssertEqual(retained.last, 52)
    }

    func testFrameStatsReportImagesDrawnAndUploads() throws {
        let stage = try ImageStage()
        stage.feed(Kitty.apc(Kitty.gradient(width: 64, height: 64), width: 64, height: 64, imageId: 70, columns: 8, rows: 4))
        let first = try stage.frame()
        XCTAssertEqual(first.imagesDrawn, 1)
        XCTAssertEqual(first.imageUploads, 1)
        XCTAssertEqual(first.imageUploadBytes, 64 * 64 * 4)
        stage.feed("x")
        let second = try stage.frame()
        XCTAssertEqual(second.imagesDrawn, 1)
        XCTAssertEqual(second.imageUploads, 0)
    }
}
