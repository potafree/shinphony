import Foundation
import Metal
import XCTest
@testable import TerminalRenderer

/// NR-22: a blink tick redraws the last frame with the cursor shown or
/// hidden; no row is rebuilt and the grid around the cursor is unchanged.
final class CursorBlinkRenderTests: XCTestCase {
    final class ManualDriver: FrameDriver {
        var onTick: (() -> Void)?
        func resume() {}
        func pause() {}
        func tick() { onTick?() }
    }

    private func draw(_ loop: RenderLoop, _ driver: ManualDriver) {
        driver.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
    }

    func testABlinkTickRebuildsNoRowsAndTogglesOnlyTheCursor() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
        let driver = ManualDriver()
        let loop = RenderLoop(renderer: stage.renderer, target: target, driver: driver)
        stage.feed("ab\r\ncd")
        loop.submit(try stage.fullSnapshot())
        draw(loop, driver)
        let shown = target.image()
        XCTAssertTrue(stage.isUniform(shown, col: 2, row: 1, colour: stage.theme.cursor), "block cursor drawn")
        let rebuilt = stage.renderer.rowsRebuiltTotal
        let committed = loop.committedFrames

        loop.setCursorBlink(on: false)
        draw(loop, driver)
        let hidden = target.image()
        XCTAssertEqual(loop.committedFrames, committed + 1, "the blink tick drew one frame")
        XCTAssertEqual(stage.renderer.rowsRebuiltTotal, rebuilt, "no row rebuilt on a blink tick")
        XCTAssertTrue(stage.isUniform(hidden, col: 2, row: 1, colour: stage.theme.background), "cursor cell is background")
        XCTAssertEqual(stage.pixels(hidden, col: 0, row: 0, span: 2), stage.pixels(shown, col: 0, row: 0, span: 2))
        XCTAssertEqual(stage.pixels(hidden, col: 0, row: 1, span: 2), stage.pixels(shown, col: 0, row: 1, span: 2))

        loop.setCursorBlink(on: false)
        draw(loop, driver)
        XCTAssertEqual(loop.committedFrames, committed + 1, "an unchanged blink phase draws nothing")

        loop.setCursorBlink(on: true)
        draw(loop, driver)
        XCTAssertEqual(loop.committedFrames, committed + 2)
        XCTAssertEqual(stage.renderer.rowsRebuiltTotal, rebuilt)
        XCTAssertEqual(target.image().bgra, shown.bgra, "the cursor is back, pixel for pixel")
    }

    func testTheCaptureCarriesTheProgramsBlinkSetting() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        for (sequence, blinking) in [("\u{1B}[2 q", false), ("\u{1B}[1 q", true), ("\u{1B}[6 q", false),
                                     ("\u{1B}[5 q", true)] {
            stage.feed(sequence)
            XCTAssertEqual(try FrameSnapshot.capture(stage.terminal).cursor?.blinking, blinking, sequence.debugDescription)
        }
    }
}
