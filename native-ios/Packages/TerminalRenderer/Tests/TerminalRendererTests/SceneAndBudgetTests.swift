import Foundation
import Metal
import TerminalCore
@testable import TerminalRenderer
import XCTest

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

final class SceneTests: XCTestCase {
    private struct Scene {
        let id: String
        let fixture: String
        let fittedCols: Int?
        let fittedRows: Int
    }

    private static let phoneWidth = 393 * 3
    private static let phoneHeight = 852 * 3

    func testScenesR1toR4MatchCoreTextReference() throws {
        let scenes = [
            Scene(id: "R1-agent", fixture: "agent_stream.bin", fittedCols: nil, fittedRows: 0),
            Scene(id: "R2-htop", fixture: "htop_10s.bin", fittedCols: 100, fittedRows: 40),
            Scene(id: "R3-vim", fixture: "vim_edit.bin", fittedCols: nil, fittedRows: 30),
            Scene(id: "R4-cjk", fixture: "cjk_emoji.bin", fittedCols: nil, fittedRows: 0),
        ]
        for scene in scenes {
            let fonts = try scene.fittedCols.map { try Support.fontsFitting(cols: $0, width: SceneTests.phoneWidth) }
                ?? Support.fonts()
            let cols = scene.fittedCols ?? SceneTests.phoneWidth / fonts.metrics.cellWidth
            let rows = scene.fittedRows > 0 ? scene.fittedRows : SceneTests.phoneHeight / fonts.metrics.cellHeight
            let stage = try Stage(
                cols: cols, rows: rows, fonts: fonts, width: SceneTests.phoneWidth, height: SceneTests.phoneHeight)
            stage.feed(Support.onlcr(try Support.fixture(scene.fixture)))
            let snapshot = try FrameSnapshot.capture(stage.terminal)
            stage.renderer.apply(snapshot)
            let image = try stage.image()
            XCTAssertEqual(image.width, 1179)
            XCTAssertEqual(image.height, 2556)

            let gridRows = try stage.allRows()
            let textRows = gridRows.filter { row in row.contains { $0.hasText && $0.graphemes != " " } }
            let startingAtColumnZero = textRows.filter { $0[0].hasText && $0[0].graphemes != " " }.count
            let reference = ReferenceRenderer(fonts: fonts, theme: stage.theme).render(
                rows: gridRows, cursor: snapshot.cursor, width: stage.width, height: stage.height,
                defaultBackground: snapshot.defaultBackground)
            let png = Support.renderDirectory.appendingPathComponent("\(scene.id).png")
            try image.writePNG(to: png)
            try reference.writePNG(to: Support.renderDirectory.appendingPathComponent("\(scene.id).reference.png"))

            let difference = SceneDifference.compare(image, reference, rows: gridRows, metrics: fonts.metrics)
            print(String(
                format: "SP03 scene %@ grid=%dx%d cell=%dx%d ink=%d mismatched=%d ratio=%.4f%% cellsOver1%%=%d/%d worstCell=%.2f%% rowsStartingAtCol0=%d/%d png=%@",
                scene.id, cols, rows, fonts.metrics.cellWidth, fonts.metrics.cellHeight,
                difference.inkPixels, difference.mismatchedPixels, difference.ratio * 100,
                difference.cellsOverLimit, difference.inkedCells, difference.worstCellRatio * 100,
                startingAtColumnZero, textRows.count, png.path))
            XCTAssertGreaterThan(difference.inkPixels, 20000, "\(scene.id) rendered almost nothing")
            XCTAssertLessThanOrEqual(difference.ratio, 0.01, "\(scene.id) foreground pixel difference")
        }
    }
}

final class SceneFeedTests: XCTestCase {
    func testOnlcrFeedTranslatesBareLF() throws {
        XCTAssertEqual(Support.onlcr(Array("a\nb".utf8)), Array("a\r\nb".utf8))
        XCTAssertEqual(Support.onlcr(Array("a\r\nb".utf8)), Array("a\r\nb".utf8))
        XCTAssertEqual(Support.onlcr(Array("\n\n".utf8)), Array("\r\n\r\n".utf8))
        XCTAssertEqual(Support.onlcr(Array("a\rb\n".utf8)), Array("a\rb\r\n".utf8))
        XCTAssertEqual(Support.onlcr([]), [])

        let staircase = try Stage(cols: 20, rows: 3, fonts: Support.fonts(pixelSize: 18))
        staircase.feed(Array("one\ntwo".utf8))
        XCTAssertEqual(staircase.terminal.cursorX, 6)
        let translated = try Stage(cols: 20, rows: 3, fonts: Support.fonts(pixelSize: 18))
        translated.feed(Support.onlcr(Array("one\ntwo".utf8)))
        XCTAssertEqual(translated.terminal.cursorX, 3)
        XCTAssertEqual(try translated.terminal.rowText(1), "two")

        let agent = try Support.fixture("agent_stream.bin")
        let fed = Support.onlcr(agent)
        let bareLineFeeds = agent.indices.filter { agent[$0] == 0x0A && ($0 == 0 || agent[$0 - 1] != 0x0D) }.count
        XCTAssertGreaterThan(bareLineFeeds, 0)
        XCTAssertEqual(fed.count, agent.count + bareLineFeeds)
        XCTAssertEqual(Support.onlcr(fed), fed)
    }
}

final class DirtyRowTests: XCTestCase {
    func testCaptureReportsEveryRowWhenFullAndOnlyTouchedRowsAfter() throws {
        let stage = try Stage(cols: 40, rows: 10, fonts: Support.fonts(pixelSize: 18))
        stage.feed("one\r\ntwo\r\nthree")
        let first = try FrameSnapshot.capture(stage.terminal)
        XCTAssertEqual(first.dirty, .full)
        XCTAssertEqual(first.dirtyRows.count, 10)
        XCTAssertEqual(stage.renderer.apply(first).rowsRebuilt, 10)

        let idle = try FrameSnapshot.capture(stage.terminal)
        XCTAssertEqual(idle.dirty, .none)
        XCTAssertEqual(stage.renderer.apply(idle).rowsRebuilt, 0)

        stage.feed("\u{1B}[2;1Hchanged")
        let edit = try FrameSnapshot.capture(stage.terminal)
        XCTAssertEqual(edit.dirty, .partial)
        XCTAssertLessThanOrEqual(edit.dirtyRows.count, 3)
        XCTAssertTrue(edit.dirtyRows.contains { $0.viewportRow == 1 })
        let stats = stage.renderer.apply(edit)
        XCTAssertGreaterThanOrEqual(stats.rowsRebuilt, 1)
        XCTAssertLessThanOrEqual(stats.rowsRebuilt, edit.dirtyRows.count + 2)
    }

    func testVimReplayRebuildsOnlyDirtyRows() throws {
        let fonts = try Support.fonts(pixelSize: 18)
        let stage = try Stage(cols: 100, rows: 40, fonts: fonts)
        let bytes = try Support.fixture("vim_edit.bin")
        var frames = 0
        var partialFrames = 0
        var worstExcess = Int.min
        var totalRebuilt = 0
        var totalReported = 0
        for start in stride(from: 0, to: bytes.count, by: 256) {
            stage.feed(Array(bytes[start ..< min(bytes.count, start + 256)]))
            let snapshot = try FrameSnapshot.capture(stage.terminal)
            let stats = stage.renderer.apply(snapshot)
            frames += 1
            totalRebuilt += stats.rowsRebuilt
            totalReported += snapshot.dirtyRows.count
            worstExcess = max(worstExcess, stats.rowsRebuilt - snapshot.dirtyRows.count)
            if snapshot.dirty == .partial { partialFrames += 1 }
            XCTAssertLessThanOrEqual(stats.rowsRebuilt, snapshot.dirtyRows.count + 2, "frame \(frames)")
        }
        print("SP03 dirty vim frames=\(frames) partial=\(partialFrames) rebuilt=\(totalRebuilt) "
            + "reported=\(totalReported) worst(rebuilt-reported)=\(worstExcess) fullScreenWouldBe=\(frames * 40)")
        XCTAssertGreaterThan(partialFrames, frames / 2)
        XCTAssertLessThan(totalRebuilt, frames * 40 / 2)

        let incremental = try stage.image()
        let fresh = try TerminalRenderer(fonts: fonts, theme: stage.theme)
        fresh.apply(try stage.fullSnapshot())
        XCTAssertTrue(incremental == (try fresh.renderOffscreen(width: stage.width, height: stage.height)),
                      "rebuilding only dirty rows must give the same pixels as a full rebuild")
        XCTAssertTrue(stage.pixels(incremental, col: 0, row: 0, span: 100).contains {
            Support.distance($0, stage.theme.background) > 24
        })
    }

    func testRowCacheServesRowsThatOnlyMoved() throws {
        let stage = try Stage(cols: 40, rows: 12, fonts: Support.fonts(pixelSize: 18))
        for index in 0 ..< 12 {
            stage.feed("line \(index) 中文 \u{1B}[3\(index % 7 + 1)mcolour\u{1B}[0m")
            if index < 11 { stage.feed("\r\n") }
        }
        try stage.frame()
        stage.feed("\r\nline 12 colour")
        let stats = try stage.frame()
        XCTAssertEqual(stats.rowsRebuilt, 12)
        XCTAssertGreaterThanOrEqual(stats.rowCacheHits, 10)
        XCTAssertEqual(stats.glyphsRasterized, 0, "every glyph of the new line is already in the atlas")
    }

    func testMergedSnapshotsKeepTheLatestRows() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        stage.feed("a\r\nb\r\nc\u{1B}[?25l")
        try stage.frame()
        stage.feed("\u{1B}[1;1Hfirst")
        var merged = try FrameSnapshot.capture(stage.terminal)
        stage.feed("\u{1B}[3;1Hthird")
        merged.merge(try FrameSnapshot.capture(stage.terminal))
        stage.feed("\u{1B}[1;1Hagain")
        merged.merge(try FrameSnapshot.capture(stage.terminal))
        XCTAssertEqual(merged.dirtyRows.map(\.viewportRow), [0, 2])
        XCTAssertEqual(merged.dirtyRows[0].cells.prefix(5).map(\.graphemes).joined(), "again")
        stage.renderer.apply(merged)

        let fresh = try TerminalRenderer(fonts: stage.fonts, theme: stage.theme)
        fresh.apply(try stage.fullSnapshot())
        XCTAssertTrue(try stage.image() == (try fresh.renderOffscreen(width: stage.width, height: stage.height)))
    }
}

final class AtlasTests: XCTestCase {
    func testAtlasFirstFrameMemoryIsUnder10MiB() throws {
        for fixture in ["cjk_emoji.bin", "agent_stream.bin", "htop_10s.bin"] {
            let stage = try Stage(cols: 120, rows: 40)
            stage.feed(try Support.fixture(fixture))
            let stats = try stage.frame()
            _ = try stage.image()
            let mebibytes = Double(stage.renderer.atlasBytes) / 1_048_576
            print(String(format: "SP03 atlas first frame %@ bytes=%d (%.2f MiB) glyphs=%d",
                         fixture, stage.renderer.atlasBytes, mebibytes, stats.glyphsRasterized))
            XCTAssertGreaterThan(stats.glyphsRasterized, 10)
            XCTAssertGreaterThan(stage.renderer.atlasBytes, 0)
            XCTAssertLessThanOrEqual(stage.renderer.atlasBytes, 10 * 1_048_576, fixture)
        }
    }

    func testAtlasGrowthKeepsEarlierGlyphs() throws {
        let fonts = try Support.fonts()
        let limits = AtlasLimits(initialGray: 256, initialColor: 128, maxDimension: 4096)
        let stage = try Stage(cols: 40, rows: 10)
        let renderer = try TerminalRenderer(device: nil, fonts: fonts, theme: stage.theme, atlasLimits: limits)
        let initialBytes = renderer.atlasBytes
        stage.feed("\u{1B}[?25l")
        var scalar: UInt32 = 0x4E00
        for _ in 0 ..< 200 { stage.feed(String(UnicodeScalar(scalar)!)); scalar += 1 }
        stage.feed("😀😁😂🤣😃😄😅😆😉😊")
        renderer.apply(try stage.fullSnapshot())
        XCTAssertGreaterThan(renderer.atlasBytes, initialBytes)
        XCTAssertEqual(renderer.atlasGeneration, 0, "growth keeps the glyphs already placed")

        let reference = try TerminalRenderer(fonts: fonts, theme: stage.theme)
        reference.apply(try stage.fullSnapshot())
        XCTAssertTrue(try renderer.renderOffscreen(width: stage.width, height: stage.height)
            == (try reference.renderOffscreen(width: stage.width, height: stage.height)))
    }

    func testFullAtlasResetsAndRedrawsEveryRow() throws {
        let fonts = try Support.fonts()
        let limits = AtlasLimits(initialGray: 256, initialColor: 128, maxDimension: 512)
        let stage = try Stage(cols: 40, rows: 10)
        let renderer = try TerminalRenderer(device: nil, fonts: fonts, theme: stage.theme, atlasLimits: limits)
        stage.feed("\u{1B}[?25l")
        var scalar: UInt32 = 0x4E00
        for round in 0 ..< 6 {
            stage.feed("\u{1B}[2J\u{1B}[Hround \(round) ")
            for _ in 0 ..< 60 { stage.feed(String(UnicodeScalar(scalar)!)); scalar += 1 }
            renderer.apply(try FrameSnapshot.capture(stage.terminal))
        }
        XCTAssertGreaterThan(renderer.atlasGeneration, 0, "512x512 cannot hold 360 wide glyphs at 39 px, but holds the 60 of one frame")

        let reference = try TerminalRenderer(fonts: fonts, theme: stage.theme)
        reference.apply(try stage.fullSnapshot())
        XCTAssertTrue(try renderer.renderOffscreen(width: stage.width, height: stage.height)
            == (try reference.renderOffscreen(width: stage.width, height: stage.height)))
    }
}

final class BudgetTests: XCTestCase {
    #if DEBUG
    private static let budgetScale = 10.0
    private static let build = "debug (limits x10; the criterion is measured with -c release)"
    #else
    private static let budgetScale = 1.0
    private static let build = "release"
    #endif

    func testFrameBuildBudgetAt120x40() throws {
        try perfBudgetGate()
        let agent = try Support.fixture("agent_stream.bin")
        var lines: [[UInt8]] = []
        var current: [UInt8] = []
        for byte in agent {
            current.append(byte)
            if byte == 0x0A { lines.append(current); current = [] }
        }
        let agentFrames = (0 ..< 1800).map { lines[$0 % lines.count] }
        let htop = try Support.fixture("htop_10s.bin")
        let chunk = (htop.count + 624) / 625
        let htopFrames = stride(from: 0, to: htop.count, by: chunk).map { Array(htop[$0 ..< min(htop.count, $0 + chunk)]) }

        for (name, frames) in [("R1-agent", agentFrames), ("R2-htop", htopFrames)] {
            let stage = try Stage(cols: 120, rows: 40)
            let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
            var build: [Double] = []
            var capture: [Double] = []
            var rebuilt = 0
            for bytes in frames {
                stage.feed(bytes)
                let captureStart = DispatchTime.now().uptimeNanoseconds
                let snapshot = try FrameSnapshot.capture(stage.terminal)
                let start = DispatchTime.now().uptimeNanoseconds
                let stats = stage.renderer.apply(snapshot)
                let commandBuffer = try XCTUnwrap(stage.renderer.commandQueue.makeCommandBuffer())
                stage.renderer.encode(commandBuffer: commandBuffer, target: target.texture)
                commandBuffer.commit()
                let end = DispatchTime.now().uptimeNanoseconds
                capture.append(Double(start - captureStart) / 1e6)
                build.append(Double(end - start) / 1e6)
                rebuilt += stats.rowsRebuilt
            }
            build.sort()
            capture.sort()
            let p50 = Support.percentile(build, 0.5)
            let p95 = Support.percentile(build, 0.95)
            print(String(
                format: "SP03 budget %@ 120x40 %@ frames=%d build p50=%.3f ms p95=%.3f ms max=%.3f ms | capture p50=%.3f ms p95=%.3f ms | rows rebuilt/frame=%.1f",
                name, BudgetTests.build, build.count, p50, p95, build.last ?? 0,
                Support.percentile(capture, 0.5), Support.percentile(capture, 0.95),
                Double(rebuilt) / Double(build.count)))
            XCTAssertGreaterThan(rebuilt, build.count, "\(name) rebuilt no rows")
            print("PERF_BUDGET name=terminalrenderer-frame-120x40 scene=\(name) p50_ms=\(p50) p95_ms=\(p95) p50_budget_ms=\(0.5 * BudgetTests.budgetScale) p95_budget_ms=\(1.5 * BudgetTests.budgetScale)")
            XCTAssertLessThanOrEqual(p50, 0.5 * BudgetTests.budgetScale, "\(name) p50")
            XCTAssertLessThanOrEqual(p95, 1.5 * BudgetTests.budgetScale, "\(name) p95")
        }
    }
}

final class RenderLoopTests: XCTestCase {
    func testLoopEncodesOffTheMainThreadAndCoalescesBursts() throws {
        let stage = try Stage(cols: 40, rows: 10, fonts: Support.fonts(pixelSize: 18))
        let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
        let loop = RenderLoop(renderer: stage.renderer, target: target, driver: TimerFrameDriver(framesPerSecond: 60))
        XCTAssertTrue(Thread.isMainThread)
        stage.feed("\u{1B}[?25l")
        for index in 0 ..< 200 {
            stage.feed("burst \(index)\r\n")
            loop.submit(try FrameSnapshot.capture(stage.terminal))
        }
        XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        XCTAssertGreaterThanOrEqual(loop.committedFrames, 1)
        XCTAssertLessThan(loop.committedFrames, 200, "a 200-capture burst inside a few frames is merged")
        XCTAssertFalse(loop.encodedOnMainThread)

        let fresh = try TerminalRenderer(fonts: stage.fonts, theme: stage.theme)
        fresh.apply(try stage.fullSnapshot())
        XCTAssertTrue(target.image() == (try fresh.renderOffscreen(width: stage.width, height: stage.height)))
    }

    func testIdleLoopCommitsNoFramesFor60Seconds() throws {
        let stage = try Stage(cols: 120, rows: 40)
        let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
        let driver = TimerFrameDriver(framesPerSecond: 60)
        let loop = RenderLoop(renderer: stage.renderer, target: target, driver: driver)
        stage.feed(try Support.fixture("agent_stream.bin"))
        loop.submit(try FrameSnapshot.capture(stage.terminal))
        XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        XCTAssertEqual(loop.committedFrames, 1)

        let framesBefore = loop.committedFrames
        let ticksBefore = driver.tickCount
        Thread.sleep(forTimeInterval: 60)
        print("SP03 idle 60 s: committed frames=\(loop.committedFrames - framesBefore) driver ticks=\(driver.tickCount - ticksBefore)")
        XCTAssertEqual(loop.committedFrames - framesBefore, 0)
        XCTAssertEqual(driver.tickCount - ticksBefore, 0, "the frame driver is paused while nothing is dirty")

        stage.feed("wake")
        loop.submit(try FrameSnapshot.capture(stage.terminal))
        XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        XCTAssertEqual(loop.committedFrames - framesBefore, 1)
    }
}
