import Foundation
import Metal
import XCTest
@testable import TerminalRenderer

/// NR-49a: `RenderLoop.updateRenderer` changes the renderer on the render
/// queue (never the caller's thread), before the next `apply`; updates that
/// arrive between two frames coalesce, the last one wins.
final class RendererUpdateTests: XCTestCase {
    final class ManualDriver: FrameDriver {
        private let lock = NSLock()
        private var resumed = 0
        var onTick: (() -> Void)?
        var resumes: Int { lock.lock(); defer { lock.unlock() }; return resumed }
        func resume() { lock.lock(); resumed += 1; lock.unlock() }
        func pause() {}
        func tick() { onTick?() }
    }

    final class Log {
        private let lock = NSLock()
        private var entries: [(String, Bool)] = []
        func add(_ name: String) { lock.lock(); entries.append((name, Thread.isMainThread)); lock.unlock() }
        var names: [String] { lock.lock(); defer { lock.unlock() }; return entries.map(\.0) }
        var onMain: Bool { lock.lock(); defer { lock.unlock() }; return entries.contains { $0.1 } }
    }

    func testUpdatesRunOnTheRenderQueueBeforeTheNextFrameAndTheLastOneWins() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
        let driver = ManualDriver()
        let loop = RenderLoop(renderer: stage.renderer, target: target, driver: driver)
        let log = Log()

        loop.updateRenderer { $0.setMarkedText("n", col: 1, row: 0); log.add("n") }
        loop.updateRenderer { $0.setMarkedText("ni", col: 1, row: 0); log.add("ni") }
        XCTAssertEqual(driver.resumes, 1, "an update wakes the driver")
        XCTAssertTrue(log.names.isEmpty, "nothing runs on the caller's thread")
        stage.feed("x")
        loop.submit(try FrameSnapshot.capture(stage.terminal))
        driver.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        XCTAssertEqual(log.names, ["ni"], "coalesced: the last update wins")
        XCTAssertFalse(log.onMain)
        XCTAssertEqual(loop.committedFrames, 1)
        let cell = stage.metrics
        XCTAssertEqual(stage.renderer.markedTextFrame,
                       CGRect(x: cell.cellWidth, y: 0, width: 2 * cell.cellWidth, height: cell.cellHeight))
    }

    func testAnUpdateWithoutACaptureStillRunsAndCountsAsBusy() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
        let driver = ManualDriver()
        let loop = RenderLoop(renderer: stage.renderer, target: target, driver: driver)
        let log = Log()
        loop.updateRenderer { $0.setMarkedText(nil, col: 0, row: 0); log.add("clear") }
        XCTAssertFalse(loop.waitUntilIdle(timeout: 0.05), "an update not yet run keeps the loop busy")
        driver.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        XCTAssertEqual(log.names, ["clear"])
        XCTAssertEqual(loop.committedFrames, 0, "no capture, no frame")
    }
}
