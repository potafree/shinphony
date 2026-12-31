#if canImport(UIKit)
import HostRender
import Metal
import ShinModels
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// NR-69b: a changed `TerminalAppearance` reaches an open terminal on its
/// next frame: one FontSet rebuild, the grid refitted, one resize to the
/// source only when cols/rows change.
@MainActor
final class AppearanceApplyTests: XCTestCase {
    final class ManualTicks: FrameTickSource {
        var onTick: ((FrameTick) -> Void)?
        var isPaused = true
        var frameRateRange: FrameRateRange?
        private var now = 0.0
        func invalidate() {}
        func tick() {
            now += 1.0 / 120
            onTick?(FrameTick(timestamp: now, targetTimestamp: now + 1.0 / 120))
        }
    }

    private let scale: CGFloat = 2

    private func makeRig(size: CGSize = HostRender.Device.iPhone.size,
                         appearance: TerminalAppearance = TerminalAppearance()) throws -> (TerminalView, ManualTicks, RenderLoop, Counter) {
        let fonts = try FontSet.forAppearance(appearance, scale: scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer,
                                    configuration: TerminalViewConfiguration(appearance: appearance), scale: scale)
        let counter = Counter()
        view.onResize = { counter.resizes.append("\($0)x\($1)") }
        let build = view.fontSetBuilder
        view.fontSetBuilder = { appearance, scale in
            counter.builds += 1
            let start = CACurrentMediaTime()
            defer { counter.buildMs.append((CACurrentMediaTime() - start) * 1000) }
            return try build(appearance, scale)
        }
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        view.feed(Data("~/src ❯ git status\r\nOn branch main\r\n~/src ❯ ".utf8))
        let ticks = ManualTicks()
        view.frameClock.replaceSource(ticks)
        let drawable = view.metalView.metalLayer.drawableSize
        let target = try OffscreenTarget(device: renderer.device, width: max(1, Int(drawable.width)),
                                         height: max(1, Int(drawable.height)))
        let loop = RenderLoop(renderer: renderer, target: target, driver: view.frameClock.makeRenderDriver(),
                              presenter: view.makePresenter())
        view.renderLoop = loop
        frame(view, ticks, loop)
        counter.resizes.removeAll()
        return (view, ticks, loop, counter)
    }

    final class Counter {
        var resizes: [String] = []
        var builds = 0
        var buildMs: [Double] = []
    }

    private func frame(_ view: TerminalView, _ ticks: ManualTicks, _ loop: RenderLoop) {
        for _ in 0 ..< 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        // TF-234: later grid changes coalesce on a 60 ms trailing edge; a
        // test frame reports them now instead of waiting for the timer.
        view.controller.flushPendingResizeReport()
        for _ in 0 ..< 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
    }

    /// #721: a palette change recolours the renderer, the terminal's default colours and the view; no font rebuild.
    func testApplyThemeRecoloursWithoutRebuildingFonts() throws {
        let (view, ticks, loop, counter) = try makeRig()
        let nord = TerminalTheme.builtIn(.nord)
        XCTAssertNotEqual(view.theme, nord)
        view.applyTheme(nord)
        view.applyTheme(nord)
        frame(view, ticks, loop)
        XCTAssertEqual(view.theme, nord)
        XCTAssertEqual(view.renderer.theme, nord)
        XCTAssertEqual(view.backgroundColor, UIColor(argb: nord.background))
        let state = try RenderState()
        try state.update(view.terminal)
        XCTAssertEqual(state.defaultBackground, nord.background)
        XCTAssertEqual(counter.builds, 0)
        XCTAssertTrue(counter.resizes.isEmpty)
    }

    func testSizeChangeRebuildsFontSetOnceAndResizesOnce() throws {
        let (view, ticks, loop, counter) = try makeRig()
        let before = (view.terminal.cols, view.terminal.rows)
        view.configuration.appearance.fontSize = 18
        frame(view, ticks, loop)
        frame(view, ticks, loop)
        XCTAssertEqual(counter.builds, 1)
        XCTAssertEqual(counter.resizes.count, 1, "\(counter.resizes)")
        XCTAssertNotEqual(before.0, view.terminal.cols)
        XCTAssertEqual(counter.resizes.first, "\(view.terminal.cols)x\(view.terminal.rows)")
        XCTAssertEqual(view.renderer.fonts.pixelSize, 36)
        XCTAssertEqual(view.controller.cellPixelHeight, view.renderer.fonts.metrics.cellHeight)
    }

    func testChangeThatKeepsTheGridDoesNotResize() throws {
        let (view, ticks, loop, counter) = try makeRig()
        view.configuration.appearance.cursorStyle = .bar
        view.configuration.appearance.cursorBlink = false
        frame(view, ticks, loop)
        XCTAssertEqual(counter.builds, 0, "the cursor needs no new FontSet")
        XCTAssertTrue(counter.resizes.isEmpty)
        let state = try RenderState()
        try state.update(view.terminal)
        XCTAssertEqual(state.cursorStyle, .bar)
        XCTAssertFalse(state.cursorBlinking)
        view.configuration.appearance.fontSize = 13.2
        frame(view, ticks, loop)
        XCTAssertEqual(counter.builds, 0, "13.2 clamps to 13: nothing changed")
        XCTAssertTrue(counter.resizes.isEmpty)
    }

    func testSameGridFontChangeRebuildsWithoutResize() throws {
        let (view, ticks, loop, counter) = try makeRig()
        let grid = (view.terminal.cols, view.terminal.rows)
        let cell = (view.controller.cellPixelWidth, view.controller.cellPixelHeight)
        view.configuration.appearance.fontFamily = .hack
        frame(view, ticks, loop)
        XCTAssertEqual(counter.builds, 1)
        if (view.controller.cellPixelWidth, view.controller.cellPixelHeight) == cell {
            XCTAssertTrue(counter.resizes.isEmpty)
        } else {
            XCTAssertEqual(counter.resizes.count, (view.terminal.cols, view.terminal.rows) == grid ? 0 : 1)
        }
        view.configuration.appearance = view.configuration.appearance
        frame(view, ticks, loop)
        XCTAssertEqual(counter.builds, 1, "re-applying the same appearance is free")
    }

    func testAppearanceAppliesOnTheNextFrameTick() throws {
        let (view, ticks, loop, counter) = try makeRig()
        let committed = loop.committedFrames
        view.configuration.appearance.fontSize = 18
        XCTAssertEqual(counter.builds, 0, "nothing happens before the frame")
        XCTAssertEqual(view.controller.cellPixelHeight, view.renderer.fonts.metrics.cellHeight)
        XCTAssertNotEqual(view.renderer.fonts.pixelSize, 36)
        ticks.tick()
        XCTAssertEqual(counter.builds, 1, "applied on the tick")
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        XCTAssertEqual(view.renderer.fonts.pixelSize, 36)
        XCTAssertEqual(loop.committedFrames, committed + 1, "the same tick drew the frame")
    }

    func testPerfFontChangeAt120x40PresentsWithin16ms() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["SHINPHONY_PERF_BUDGET"] == "1" || environment["NR69B_APPLY"] == "1",
                          "wall-clock measurement: set SHINPHONY_PERF_BUDGET=1 or NR69B_APPLY=1 (M114)")
        let probe = try FontSet.forAppearance(TerminalAppearance(), scale: scale)
        let cellW = CGFloat(probe.metrics.cellWidth) / scale, cellH = CGFloat(probe.metrics.cellHeight) / scale
        let size = CGSize(width: ceil(120 * cellW) + 16, height: ceil(40 * cellH))
        let (view, ticks, loop, counter) = try makeRig(size: size)
        XCTAssertEqual(view.terminal.cols, 120)
        XCTAssertEqual(view.terminal.rows, 40)
        view.feed(Data((0 ..< 60).map { "\($0) the quick brown fox jumps over the lazy dog ~/src ❯ git status ✓ λ\r\n" }
            .joined().utf8))
        frame(view, ticks, loop)
        let fonts: [TerminalBundledFont] = [.hack, .jetBrainsMono, .firaCode, .mesloLGS]
        let prepareStart = CACurrentMediaTime()
        view.prepareAppearances(fonts.map { var next = view.configuration.appearance; next.fontFamily = $0; return next })
        let prepareCallMs = (CACurrentMediaTime() - prepareStart) * 1000
        XCTAssertEqual(view.fontPreparation.wait(timeout: .now() + 10), .success)
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        for _ in 0 ..< 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        let prepareMs = (CACurrentMediaTime() - prepareStart) * 1000
        print(String(format: "PERF_BUDGET nr22-font-prepare main_call=%.2fms render_queue_total=%.2fms",
                     prepareCallMs, prepareMs))
        var cold: [Double] = []
        var warm: [Double] = []
        for round in 0 ..< 3 {
            for font in fonts {
                view.configuration.appearance.fontFamily = font
                let start = CACurrentMediaTime()
                ticks.tick()
                XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
                let ms = (CACurrentMediaTime() - start) * 1000
                if round == 0 { cold.append(ms) } else { warm.append(ms) }
                for _ in 0 ..< 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
            }
        }
        let p50 = warm.sorted()[warm.count / 2]
        print(String(format: "PERF_BUDGET nr69b-font-apply-120x40 p50=%.2fms max=%.2fms cold_max=%.2fms",
                     p50, warm.max() ?? 0, cold.max() ?? 0))
        print("PERF_BUDGET nr69b-font-apply fontset_build_ms=\(counter.buildMs.map { String(format: "%.2f", $0) })")
        XCTAssertLessThanOrEqual(warm.max() ?? .infinity, 16, "warm \(warm) build \(counter.buildMs)")
        XCTAssertLessThanOrEqual(cold.max() ?? .infinity, 16, "cold \(cold) build \(counter.buildMs)")
    }

    func testPreparedFontsSwitchWithoutABuildOrANewGlyph() throws {
        let (view, ticks, loop, counter) = try makeRig()
        let others: [TerminalBundledFont] = [.hack, .firaCode, .mesloLGS]
        view.prepareAppearances((others + [.jetBrainsMono, .hack]).map {
            var next = view.configuration.appearance
            next.fontFamily = $0
            return next
        })
        XCTAssertEqual(view.fontPreparation.wait(timeout: .now() + 10), .success)
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        for _ in 0 ..< 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        XCTAssertEqual(counter.builds, 3, "each other font once; the current font and repeats are skipped")
        XCTAssertEqual(view.preparedFontSets.count, 3)
        for font in others {
            view.configuration.appearance.fontFamily = font
            frame(view, ticks, loop)
            XCTAssertEqual(view.renderer.lastStats.glyphsRasterized, 0, "\(font): every glyph was prewarmed")
        }
        XCTAssertEqual(counter.builds, 3, "the switch used the prepared font sets")
    }

    func testHostRendersTerminalAt13And18Points() throws {
        var written = 0
        for size in [13.0, 18.0] {
            let (view, ticks, loop, _) = try makeRig()
            view.feed(Data(("\u{1b}[H\u{1b}[2J\u{1b}[34m~/src\u{1b}[0m \u{1b}[35m❯\u{1b}[0m git status\r\n" +
                            "On branch main  \u{1b}[32m✓ clean\u{1b}[0m  \u{1b}[33mλ\u{1b}[0m\r\n" +
                            "\u{1b}[34m~/src\u{1b}[0m \u{1b}[35m❯\u{1b}[0m ").utf8))
            view.configuration.appearance.fontSize = size
            frame(view, ticks, loop)
            frame(view, ticks, loop)
            XCTAssertEqual(view.renderer.fonts.pixelSize, CGFloat(size) * scale)
            view.renderer.apply(try view.controller.captureFrame(full: true))
            let metal = view.metalView
            let image = try view.renderer.renderOffscreen(width: Int((metal.bounds.width * scale).rounded()),
                                                          height: Int((metal.bounds.height * scale).rounded()))
            let host = UIViewController()
            host.view.backgroundColor = view.backgroundColor
            let grid = UIImageView(image: UIImage(data: try image.pngData(), scale: scale))
            grid.frame = CGRect(x: metal.frame.minX, y: 60, width: metal.bounds.width, height: metal.bounds.height)
            host.view.addSubview(grid)
            let data = try HostRender.png(of: host, size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertGreaterThan(data.count, 5000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "nr69b-terminal-\(Int(size))pt-iphone-dark", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
