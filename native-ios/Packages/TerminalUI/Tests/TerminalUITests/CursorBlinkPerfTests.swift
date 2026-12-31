import Foundation
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
import XCTest
@testable import TerminalUI

/// NR-22 perf budget: one blink tick at 120x40 costs at most 0.2 ms of CPU
/// p95 (the main-thread phase update plus the render queue's re-encode of
/// the last frame) and rebuilds no row. Gated like the other wall-clock
/// budgets (SHINPHONY_PERF_BUDGET=1, run serially by 60-perf-budgets.sh).
final class CursorBlinkPerfTests: XCTestCase {
    func testBlinkTickAt120x40CostsAtMost200MicrosecondsAndRebuildsNoRows() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
                          "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 39)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 120, rows: 40, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 1000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: fonts.metrics.cellWidth,
                                                cellPixelHeight: fonts.metrics.cellHeight, scale: 3)
        controller.feed(Data("\u{1B}[1 q".utf8))
        controller.feed(Data((0 ..< 60).map { "\($0) the quick brown fox jumps over the lazy dog ~/src ❯ git status ✓ λ\r\n" }
            .joined().utf8))
        controller.blinker.setOnScreen(true, at: 0)
        renderer.apply(try controller.captureFrame(full: true))
        XCTAssertTrue(controller.blinker.isRunning)
        let target = try OffscreenTarget(device: renderer.device, width: 120 * fonts.metrics.cellWidth,
                                         height: 40 * fonts.metrics.cellHeight)
        for _ in 0 ..< 3 {
            let warm = try XCTUnwrap(renderer.commandQueue.makeCommandBuffer())
            renderer.encode(commandBuffer: warm, target: target.texture)
            warm.commit()
            warm.waitUntilCompleted()
        }
        let rebuilt = renderer.rowsRebuiltTotal
        let start = controller.blinker.nextFlip(after: 0) ?? 0
        var samples: [Double] = []
        for tick in 0 ..< 200 {
            let time = start + Double(tick) * CursorBlinker.interval
            let begin = CACurrentMediaTime()
            renderer.cursorBlinkOn = controller.blinker.isOn(at: time)
            _ = controller.blinker.nextFlip(after: time)
            let commandBuffer = try XCTUnwrap(renderer.commandQueue.makeCommandBuffer())
            renderer.encode(commandBuffer: commandBuffer, target: target.texture)
            samples.append((CACurrentMediaTime() - begin) * 1000)
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
        }
        let sorted = samples.sorted()
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        let rowsRebuilt = renderer.rowsRebuiltTotal - rebuilt
        print(String(format: "PERF_BUDGET nr22-cursor-blink-tick-120x40 p50=%.3fms p95=%.3fms max=%.3fms rows_rebuilt=%d",
                     sorted[sorted.count / 2], p95, sorted.last ?? 0, rowsRebuilt))
        XCTAssertEqual(rowsRebuilt, 0)
        XCTAssertLessThanOrEqual(p95, 0.2)
    }
}
