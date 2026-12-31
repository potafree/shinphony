import Foundation
import Metal
import TerminalCore
import TerminalRenderer
import XCTest
@testable import TerminalUI

/// NR-16c: with the in-row offset drawn into the drawable, every tick of a
/// fling captures and renders a frame. Per tick on a 3x phone grid
/// (13 pt, 52 px cells): scroll step + capture + renderer apply ("build")
/// and the GPU pass. Wall clock, gated (M114).
final class FlingFrameCostTests: XCTestCase {
    private func percentile(_ values: [Double], _ p: Double) -> Double {
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))]
    }

    func testFlingFrameBuildStaysUnderTheFrameBudget() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["SHINPHONY_PERF_BUDGET"] == "1" || environment["NR16C_FLING"] == "1",
                          "wall-clock measurement: set SHINPHONY_PERF_BUDGET=1 or NR16C_FLING=1 (M114)")
        let scale = 3.0
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: CGFloat(13 * scale))
        let renderer = try TerminalRenderer(fonts: fonts)
        let cw = fonts.metrics.cellWidth, ch = fonts.metrics.cellHeight
        let cols = 49, rows = 24
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: cw, cellHeight: ch, scrollbackLines: 5000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: cw, cellPixelHeight: ch, scale: scale)
        controller.overscanRows = 1
        try renderer.theme.apply(to: terminal)
        _ = controller.layout(viewSize: CGSize(width: Double(cols * cw) / scale, height: Double(rows * ch) / scale))
        controller.feed(Data((0 ..< 3000).map { n -> String in
            "\u{1B}[\(31 + n % 6)m\(n)\u{1B}[0m build step module_\(n % 17).swift 中文 😀 \(String(repeating: "x", count: n % 20))\r\n"
        }.joined().utf8))
        controller.contentLaidOut()
        let target = try OffscreenTarget(device: renderer.device, width: cols * cw, height: (rows + 1) * ch)

        let start = controller.scrollGeometry.offset(forTopRow: 2500)
        let curve = FlingCurve(velocity: -6000)
        var build: [Double] = []
        var gpu: [Double] = []
        var full = true
        var time = 0.0
        while !curve.isDone(at: time) {
            let began = DispatchTime.now().uptimeNanoseconds
            controller.applyScroll(offset: start + curve.offset(at: time))
            let snapshot = try controller.captureFrame(full: full)
            full = false
            renderer.apply(snapshot)
            let built = DispatchTime.now().uptimeNanoseconds
            let buffer = try XCTUnwrap(renderer.commandQueue.makeCommandBuffer())
            renderer.encode(commandBuffer: buffer, target: target.texture)
            buffer.commit()
            buffer.waitUntilCompleted()
            let done = DispatchTime.now().uptimeNanoseconds
            build.append(Double(built - began) / 1e6)
            gpu.append(Double(done - built) / 1e6)
            time += 1.0 / 120
        }
        let line = String(format: "NR16C fling frames=%d build_p50_ms=%.3f build_p95_ms=%.3f encode_gpu_p50_ms=%.3f encode_gpu_p95_ms=%.3f",
                          build.count, percentile(build, 0.5), percentile(build, 0.95), percentile(gpu, 0.5), percentile(gpu, 0.95))
        print(line)
        XCTAssertGreaterThan(build.count, 100)
        XCTAssertLessThan(percentile(build, 0.95), 1.5, line)
    }
}
