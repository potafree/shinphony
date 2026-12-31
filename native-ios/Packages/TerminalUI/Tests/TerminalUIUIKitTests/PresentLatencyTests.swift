#if canImport(UIKit)
import CoreText
import HostRender
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// Keystroke echo latency: a real `TerminalView` and its Metal layer target;
/// one byte of output goes from `feed` until the drawable is handed to Core
/// Animation. The test host has no application, so nothing reaches a
/// display and `presentedTime` is unavailable; the hand-over is the
/// comparable point.
///
/// - NR-16b path (rebuilt here): capture in a main-queue block after
///   `feed`, a second display link renders, the drawable is presented on
///   main in a transaction that moves the layer (`presentsWithTransaction`).
/// - NR-16c path (the view as shipped): the view's one frame clock captures
///   and renders on its next tick; the drawable is presented on the render
///   queue once scheduled, the layer never moves.
@MainActor
final class PresentLatencyTests: XCTestCase {
    final class Recorder {
        private let lock = NSLock()
        private var presentedTimes: [CFTimeInterval] = []
        private var mainTimes: [Double] = []

        func presented(_ time: CFTimeInterval) {
            lock.lock()
            presentedTimes.append(time)
            lock.unlock()
        }

        func main(_ seconds: Double) {
            lock.lock()
            mainTimes.append(seconds)
            lock.unlock()
        }

        var presentedCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return presentedTimes.count
        }

        var lastPresented: CFTimeInterval? {
            lock.lock()
            defer { lock.unlock() }
            return presentedTimes.last
        }

        var mainSamples: [Double] {
            lock.lock()
            defer { lock.unlock() }
            return mainTimes
        }
    }

    /// NR-16b's main-thread transaction present.
    final class TransactionPresenter: FramePresenter {
        weak var view: TerminalView?
        let recorder: Recorder

        init(_ view: TerminalView, _ recorder: Recorder) {
            self.view = view
            self.recorder = recorder
        }

        func present(_ drawable: MTLDrawable?, placement: FramePlacement?) {
            DispatchQueue.main.async { [weak view, recorder] in
                let start = CACurrentMediaTime()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if let view, let placement {
                    view.metalView.frame.origin.y = CGFloat(view.currentInsets.top) - CGFloat(placement.inRowOffset)
                }
                drawable?.present()
                CATransaction.commit()
                let end = CACurrentMediaTime()
                recorder.main(end - start)
                recorder.presented(end)
            }
        }
    }

    /// The view's own presenter, timed.
    final class TimedPresenter: FramePresenter {
        let inner: FramePresenter
        let recorder: Recorder

        init(_ inner: FramePresenter, _ recorder: Recorder) {
            self.inner = inner
            self.recorder = recorder
        }

        func present(_ drawable: MTLDrawable?, placement: FramePlacement?) {
            present(drawable, placement: placement, stamp: nil)
        }

        func present(_ drawable: MTLDrawable?, placement: FramePlacement?, stamp: FrameStamp?) {
            inner.present(drawable, placement: placement, stamp: stamp)
            recorder.presented(CACurrentMediaTime())
        }
    }

    final class IdleSource: FrameTickSource {
        var onTick: ((FrameTick) -> Void)?
        var isPaused = true
        var frameRateRange: FrameRateRange?
        func invalidate() {}
    }

    private var oldLoop: RenderLoop?

    /// NR-16b's `scheduleFrame`: capture in the next main-queue block.
    private func captureLikeNR16b(_ view: TerminalView, _ loop: RenderLoop, full: Bool) {
        DispatchQueue.main.async {
            if let snapshot = try? view.controller.captureFrame(full: full) { loop.submit(snapshot) }
        }
    }

    private func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return .nan }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))]
    }

    private func measure(singleClock: Bool, keystrokes: Int) throws -> (echo: [Double], main: [Double], feed: [Double]) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 26)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 1000)
        let view = try TerminalView(terminal: terminal, renderer: renderer)
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 700)
        view.layoutIfNeeded()
        view.feed(Data((0 ..< 30).map { "prompt line \($0)\r\n" }.joined().utf8))

        let recorder = Recorder()
        let target = MetalLayerTarget(device: renderer.device, layer: view.metalView.metalLayer)
        var oldDriver: DisplayLinkFrameDriver?
        defer { oldDriver?.invalidate() }
        if singleClock {
            view.renderLoop = RenderLoop(renderer: renderer, target: target, driver: view.frameClock.makeRenderDriver(),
                                         presenter: TimedPresenter(view.makePresenter(), recorder))
            view.scheduleFrame(full: true)
        } else {
            view.frameClock.replaceSource(IdleSource())
            let driver = DisplayLinkFrameDriver()
            oldDriver = driver
            view.metalView.metalLayer.presentsWithTransaction = true
            let loop = RenderLoop(renderer: renderer, target: target, driver: driver,
                                  presenter: TransactionPresenter(view, recorder))
            view.renderLoop = nil
            oldLoop = loop
            captureLikeNR16b(view, loop, full: true)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        var echo: [Double] = []
        var feedTimes: [Double] = []
        for index in 0 ..< keystrokes {
            let before = recorder.presentedCount
            let start = CACurrentMediaTime()
            view.feed(Data(String(UnicodeScalar(UInt8(97 + index % 26))).utf8))
            if !singleClock, let loop = oldLoop { captureLikeNR16b(view, loop, full: false) }
            feedTimes.append(CACurrentMediaTime() - start)
            let deadline = Date().addingTimeInterval(0.25)
            while recorder.presentedCount == before && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.0005))
            }
            if recorder.presentedCount > before, let shown = recorder.lastPresented {
                echo.append(shown - start)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.004 + Double(index % 7) * 0.002))
        }
        return (echo, recorder.mainSamples, feedTimes)
    }

    func testSingleClockEchoIsNoSlowerThanTheNR16bPath() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["SHINPHONY_PERF_BUDGET"] == "1" || environment["NR16B_LATENCY"] == "1",
                          "wall-clock measurement: set SHINPHONY_PERF_BUDGET=1 or NR16B_LATENCY=1 (M114)")
        let keystrokes = 150
        var report: [String] = []
        var results: [Bool: (echo: [Double], main: [Double], feed: [Double])] = [:]
        for singleClock in [false, true, false, true] {
            let run = try measure(singleClock: singleClock, keystrokes: keystrokes)
            let previous = results[singleClock]
            results[singleClock] = (echo: (previous?.echo ?? []) + run.echo, main: (previous?.main ?? []) + run.main,
                                    feed: (previous?.feed ?? []) + run.feed)
        }
        for singleClock in [false, true] {
            let run = results[singleClock]!
            let line = String(format: "NR16C latency mode=%@ handover_n=%d feed_to_handover_p50_ms=%.3f feed_to_handover_p95_ms=%.3f present_main_n=%d present_main_p95_ms=%.3f feed_p50_ms=%.3f feed_p95_ms=%.3f",
                              (singleClock ? "single-clock" : "nr16b") as NSString, run.echo.count,
                              percentile(run.echo, 0.5) * 1000, percentile(run.echo, 0.95) * 1000,
                              run.main.count, run.main.isEmpty ? 0 : percentile(run.main, 0.95) * 1000,
                              percentile(run.feed, 0.5) * 1000, percentile(run.feed, 0.95) * 1000)
            print(line)
            report.append(line)
        }
        let old = results[false]!, new = results[true]!
        XCTAssertGreaterThan(old.echo.count, keystrokes, "frames reach the hand-over: \(report)")
        XCTAssertGreaterThan(new.echo.count, keystrokes, "frames reach the hand-over: \(report)")
        XCTAssertLessThanOrEqual(percentile(new.echo, 0.95) - percentile(old.echo, 0.95), 0.001, "\(report)")
        XCTAssertLessThanOrEqual(percentile(new.echo, 0.5) - percentile(old.echo, 0.5), 0.001, "\(report)")
    }
}
#endif
