#if canImport(UIKit)
import HostRender
import Metal
import ShinModels
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

@MainActor
final class CursorBlinkReduceMotionUIKitTests: XCTestCase {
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

    private func makeRig(appearance: TerminalAppearance = TerminalAppearance()) throws -> (TerminalView, ManualTicks, RenderLoop, OffscreenTarget) {
        let fonts = try FontSet.forAppearance(appearance, scale: scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 500)
        let view = try TerminalView(terminal: terminal, renderer: renderer,
                                    configuration: TerminalViewConfiguration(appearance: appearance), scale: scale)
        view.frame = CGRect(origin: .zero, size: CGSize(width: 393, height: 400))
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

    func testTerminalViewReduceMotionKeepsCursorSteadyAndCancelsTimer() throws {
        let (view, ticks, loop, target) = try makeRig()
        view.onScreenOverride = true
        view.reduceMotionOverride = false
        view.screenPresenceDidChange()
        view.feed(Data("$ ".utf8))
        frame(ticks, loop)
        XCTAssertTrue(view.controller.blinker.isRunning)
        XCTAssertNotNil(view.cursorBlinkTimer)

        let start = view.controller.clock()
        view.cursorBlinkTick(at: start + 0.6)
        frame(ticks, loop)
        XCTAssertFalse(isCursorColour(cursorPixel(view, target.image()), view))

        view.reduceMotionOverride = true
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        frame(ticks, loop)
        XCTAssertFalse(view.controller.blinker.isRunning)
        XCTAssertNil(view.cursorBlinkTimer)
        XCTAssertTrue(isCursorColour(cursorPixel(view, target.image()), view))
    }

    func testTerminalViewBlinkSettingOffIgnoresProgramBlinkingDECSCUSR() throws {
        var appearance = TerminalAppearance()
        appearance.cursorBlink = false
        let (view, ticks, loop, target) = try makeRig(appearance: appearance)
        view.onScreenOverride = true
        view.reduceMotionOverride = false
        view.screenPresenceDidChange()
        view.feed(Data("\u{1B}[1 q$ ".utf8))
        frame(ticks, loop)
        XCTAssertFalse(view.controller.blinker.isRunning)
        XCTAssertNil(view.cursorBlinkTimer)

        let start = view.controller.clock()
        view.cursorBlinkTick(at: start + 0.6)
        frame(ticks, loop)
        XCTAssertTrue(isCursorColour(cursorPixel(view, target.image()), view))
    }
}
#endif
