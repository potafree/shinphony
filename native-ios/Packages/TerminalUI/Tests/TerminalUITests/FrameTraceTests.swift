import Foundation
import TerminalCore
import TerminalRenderer
import XCTest
@testable import TerminalUI

/// NR-16c: an opt-in `frames` trace, one line per presented frame, so the
/// device run can be read without a debugger. Off by default.
final class FrameTraceTests: XCTestCase {
    final class Lines {
        private let lock = NSLock()
        private var stored: [String] = []
        var all: [String] {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        func append(_ line: String) {
            lock.lock()
            stored.append(line)
            lock.unlock()
        }
    }

    final class ManualDriver: FrameDriver {
        var onTick: (() -> Void)?
        func resume() {}
        func pause() {}
        func tick() { onTick?() }
    }

    private func run(trace enabled: Bool, frames: Int) throws -> (lines: [String], committed: Int, placements: [FramePlacement]) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 39)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 20, rows: 4, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 100)
        let target = try OffscreenTarget(device: renderer.device, width: 20 * fonts.metrics.cellWidth,
                                         height: 5 * fonts.metrics.cellHeight)
        let lines = Lines()
        let trace = FrameTrace(isEnabled: enabled, sink: lines.append)
        var placements: [FramePlacement] = []
        let presenter = DrawablePresenter(trace: trace) { placement, _ in
            if let placement { placements.append(placement) }
        }
        let driver = ManualDriver()
        let loop = RenderLoop(renderer: renderer, target: target, driver: driver, presenter: presenter)
        for frame in 0 ..< frames {
            terminal.writeString("frame \(frame)\r\n")
            var snapshot = try FrameSnapshot.capture(terminal)
            snapshot.placement = FramePlacement(topRow: frame, inRowOffset: Double(frame % 17) / 3, scale: 3)
            snapshot.stamp = FrameStamp(sequence: frame, linkTime: Double(frame) / 120, targetTime: Double(frame + 1) / 120,
                                        scrollOffset: Double(frame) * 17.5, layerOriginY: 0)
            loop.submit(snapshot)
            driver.tick()
            XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        }
        for _ in 0 ..< 5 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return (lines.all, loop.committedFrames, placements)
    }

    func testTraceIsOffByDefault() {
        let defaults = UserDefaults(suiteName: "nr16c-trace-\(UUID().uuidString)")!
        XCTAssertFalse(FrameTrace.isEnabled(in: defaults))
        defaults.set(true, forKey: FrameTrace.defaultsKey)
        XCTAssertTrue(FrameTrace.isEnabled(in: defaults))
        XCTAssertEqual(FrameTrace.defaultsKey, "ShinFrameTrace")
    }

    func testNoLinesWithoutTheFlag() throws {
        let result = try run(trace: false, frames: 6)
        XCTAssertEqual(result.committed, 6)
        XCTAssertEqual(result.lines.count, 0)
        XCTAssertEqual(result.placements.count, 6)
    }

    func testOneLinePerPresentedFrameWithEveryField() throws {
        let result = try run(trace: true, frames: 6)
        XCTAssertEqual(result.committed, 6)
        XCTAssertEqual(result.lines.count, 6)
        for (index, line) in result.lines.enumerated() {
            for field in ["seq=\(index)", "link=", "target=", "offset=", "top=\(index)", "inrow=", "drawn=",
                          "layer=", "presented="] {
                XCTAssertTrue(line.contains(field), "\(field) missing in \(line)")
            }
        }
        XCTAssertTrue(result.lines[5].contains("drawn=5"), result.lines[5])
    }
}
