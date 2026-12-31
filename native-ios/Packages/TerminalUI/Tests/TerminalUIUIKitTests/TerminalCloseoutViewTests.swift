#if canImport(UIKit)
import HostRender
import Metal
import ShinModels
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// NR-22 on the real `TerminalView`: cursor blink wiring and its frames,
/// re-entry at the bottom, and the text-input traits on every attach.
@MainActor
final class TerminalCloseoutViewTests: XCTestCase {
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

    private func makeRig() throws -> (TerminalView, ManualTicks, RenderLoop, OffscreenTarget) {
        let fonts = try FontSet.forAppearance(TerminalAppearance(), scale: scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: CGSize(width: 393, height: 500))
        view.layoutIfNeeded()
        let ticks = ManualTicks()
        view.frameClock.replaceSource(ticks)
        let drawable = view.metalView.metalLayer.drawableSize
        let target = try OffscreenTarget(device: renderer.device, width: max(1, Int(drawable.width)),
                                         height: max(1, Int(drawable.height)))
        let loop = RenderLoop(renderer: renderer, target: target, driver: view.frameClock.makeRenderDriver(),
                              presenter: view.makePresenter())
        view.renderLoop = loop
        return (view, ticks, loop, target)
    }

    private func frame(_ ticks: ManualTicks, _ loop: RenderLoop) {
        for _ in 0 ..< 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        for _ in 0 ..< 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
    }

    private func cursorPixel(_ view: TerminalView, _ image: RenderedImage) -> RenderedImage.Pixel {
        let metrics = view.renderer.fonts.metrics
        let x = view.terminal.cursorX * metrics.cellWidth + metrics.cellWidth / 2
        let y = (view.terminal.cursorScreenRow - view.terminal.scrollbar().offset) * metrics.cellHeight
            + metrics.cellHeight / 2
        return image.pixel(x: x, y: y)
    }

    private func isCursorColour(_ pixel: RenderedImage.Pixel, _ view: TerminalView) -> Bool {
        let cursor = view.renderer.theme.cursor
        return abs(Int(pixel.red) - Int((cursor >> 16) & 0xFF)) <= 2
            && abs(Int(pixel.green) - Int((cursor >> 8) & 0xFF)) <= 2
            && abs(Int(pixel.blue) - Int(cursor & 0xFF)) <= 2
    }

    func testTheViewBlinksOnlyOnScreenAndInTheForeground() throws {
        let (view, ticks, loop, target) = try makeRig()
        view.onScreenOverride = true
        view.screenPresenceDidChange()
        view.feed(Data("~/src ❯ ".utf8))
        frame(ticks, loop)
        let blinker = view.controller.blinker
        XCTAssertTrue(blinker.isRunning, "default appearance blinks")
        XCTAssertNotNil(view.cursorBlinkTimer)
        XCTAssertTrue(isCursorColour(cursorPixel(view, target.image()), view))

        let start = view.controller.clock()
        let rebuilt = view.renderer.rowsRebuiltTotal
        view.cursorBlinkTick(at: start + 0.6)
        frame(ticks, loop)
        XCTAssertFalse(isCursorColour(cursorPixel(view, target.image()), view), "off phase")
        XCTAssertEqual(view.renderer.rowsRebuiltTotal, rebuilt)
        view.cursorBlinkTick(at: start + 1.1)
        frame(ticks, loop)
        XCTAssertTrue(isCursorColour(cursorPixel(view, target.image()), view), "on phase")

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(blinker.isRunning)
        XCTAssertNil(view.cursorBlinkTimer)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertTrue(blinker.isRunning)
        XCTAssertNotNil(view.cursorBlinkTimer)

        view.onScreenOverride = false
        view.screenPresenceDidChange()
        XCTAssertFalse(blinker.isRunning)
        XCTAssertNil(view.cursorBlinkTimer)

        view.onScreenOverride = true
        view.screenPresenceDidChange()
        view.configuration.appearance.cursorBlink = false
        frame(ticks, loop)
        XCTAssertFalse(blinker.isRunning, "the Blink setting off gives a steady cursor")
        XCTAssertNil(view.cursorBlinkTimer)
    }

    /// RD-1 (#610, NI-P0-3): off screen or in the background the loop is
    /// hidden and commits nothing; output while away draws once on return.
    func testTheLoopDrawsNothingOffScreenOrInTheBackground() throws {
        let (view, ticks, loop, _) = try makeRig()
        view.onScreenOverride = true
        view.screenPresenceDidChange()
        XCTAssertTrue(loop.isVisible)
        view.feed(Data("first\r\n".utf8))
        frame(ticks, loop)
        let shown = loop.committedFrames
        XCTAssertGreaterThan(shown, 0)

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(loop.isVisible, "background hides the loop")
        view.feed(Data("while backgrounded\r\n".utf8))
        for _ in 0 ..< 3 { ticks.tick(); RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertEqual(loop.committedFrames, shown, "no frame committed in the background")
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertTrue(loop.isVisible)
        frame(ticks, loop)
        XCTAssertGreaterThan(loop.committedFrames, shown)

        let back = loop.committedFrames
        view.onScreenOverride = false
        view.screenPresenceDidChange()
        XCTAssertFalse(loop.isVisible, "off screen hides the loop")
        view.feed(Data("while away\r\n".utf8))
        for _ in 0 ..< 3 { ticks.tick(); RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertEqual(loop.committedFrames, back, "no frame committed off screen")
        view.onScreenOverride = true
        view.screenPresenceDidChange()
        frame(ticks, loop)
        XCTAssertGreaterThan(loop.committedFrames, back)
    }

    func testAReenteredViewLandsAtTheBottomAfterOutputWhileAway() throws {
        let (view, ticks, loop, _) = try makeRig()
        view.onScreenOverride = true
        view.screenPresenceDidChange()
        view.feed(Data((0 ..< 300).map { "history-\($0)\r\n" }.joined().utf8))
        frame(ticks, loop)
        let up = view.scrollView.contentOffset.y - 600
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset.y = up
        view.controller.follow.userBeganDragging()
        view.controller.follow.didScroll(offset: Double(up))
        view.controller.follow.userEndedDragging(offset: Double(up), willDecelerate: false, targetOffset: Double(up))
        XCTAssertFalse(view.isFollowingOutput)

        view.onScreenOverride = false
        view.screenPresenceDidChange()
        view.feed(Data("away\r\n".utf8))
        view.onScreenOverride = true
        view.screenPresenceDidChange()
        XCTAssertTrue(view.isFollowingOutput)
        XCTAssertEqual(Double(view.scrollView.contentOffset.y), view.controller.scrollGeometry.maxOffset, accuracy: 0.5)
        XCTAssertTrue(view.terminal.viewportAtBottom)
    }

    func testTerminalDisablesSmartPunctuationOnEveryInputAttachment() throws {
        let (view, _, _, _) = try makeRig()
        for _ in 0 ..< 2 {
            _ = view.becomeFirstResponder()
            view.reloadInputViews()
            view.smartQuotesType = .yes
            view.smartDashesType = .yes
            view.smartInsertDeleteType = .yes
            view.autocorrectionType = .yes
            XCTAssertEqual(view.smartQuotesType, .no)
            XCTAssertEqual(view.smartDashesType, .no)
            XCTAssertEqual(view.smartInsertDeleteType, .no)
            XCTAssertEqual(view.autocorrectionType, .no)
            XCTAssertEqual(view.spellCheckingType, .no)
            XCTAssertEqual(view.autocapitalizationType, .none)
            _ = view.resignFirstResponder()
        }
    }

    func testHostRendersCursorOnAndOffFrames() throws {
        let (view, ticks, loop, target) = try makeRig()
        view.onScreenOverride = true
        view.screenPresenceDidChange()
        view.feed(Data(("\u{1b}[34m~/src\u{1b}[0m \u{1b}[35m❯\u{1b}[0m git status\r\n" +
                        "On branch main  \u{1b}[32m✓ clean\u{1b}[0m\r\n" +
                        "\u{1b}[34m~/src\u{1b}[0m \u{1b}[35m❯\u{1b}[0m ").utf8))
        frame(ticks, loop)
        let start = view.controller.clock()
        var written = 0
        for (name, time) in [("on", start + 0.1), ("off", start + 0.6)] {
            view.cursorBlinkTick(at: time)
            frame(ticks, loop)
            let image = target.image()
            XCTAssertEqual(isCursorColour(cursorPixel(view, image), view), name == "on", name)
            let host = UIViewController()
            host.view.backgroundColor = view.backgroundColor
            let grid = UIImageView(image: UIImage(data: try image.pngData(), scale: scale))
            let metal = view.metalView
            grid.frame = CGRect(x: metal.frame.minX, y: 60, width: metal.bounds.width, height: metal.bounds.height)
            host.view.addSubview(grid)
            let data = try HostRender.png(of: host, size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertGreaterThan(data.count, 5000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "nr22-cursor-\(name)-iphone-dark", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
