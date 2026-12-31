import Foundation
import Metal
import XCTest
@testable import TerminalRenderer

/// NR-16b: a frame carries where its first row sits (top row plus in-row
/// offset), and a presenter receives the finished drawable together with
/// that placement, so the owner can move the layer in the same transaction.
final class FramePresentationTests: XCTestCase {
    final class ManualDriver: FrameDriver {
        var onTick: (() -> Void)?
        func resume() {}
        func pause() {}
        func tick() { onTick?() }
    }

    final class RecordingPresenter: FramePresenter {
        private let lock = NSLock()
        private var recorded: [(drawable: Bool, placement: FramePlacement?, thread: Bool)] = []

        var presented: [(drawable: Bool, placement: FramePlacement?, thread: Bool)] {
            lock.lock()
            defer { lock.unlock() }
            return recorded
        }

        func present(_ drawable: MTLDrawable?, placement: FramePlacement?) {
            lock.lock()
            recorded.append((drawable != nil, placement, Thread.isMainThread))
            lock.unlock()
        }
    }

    func testMergedSnapshotsKeepTheNewestPlacement() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        stage.feed("a\r\nb\r\nc")
        var merged = try FrameSnapshot.capture(stage.terminal)
        XCTAssertNil(merged.placement)
        merged.placement = FramePlacement(topRow: 3, inRowOffset: 1.5)
        stage.feed("d")
        var plain = try FrameSnapshot.capture(stage.terminal)
        merged.merge(plain)
        XCTAssertEqual(merged.placement, FramePlacement(topRow: 3, inRowOffset: 1.5), "a capture without a placement keeps the older one")
        plain.placement = FramePlacement(topRow: 4, inRowOffset: 0)
        merged.merge(plain)
        XCTAssertEqual(merged.placement, FramePlacement(topRow: 4, inRowOffset: 0))

        var full = try FrameSnapshot.capture(stage.terminal)
        full.dirty = .full
        merged.merge(full)
        XCTAssertEqual(merged.placement, FramePlacement(topRow: 4, inRowOffset: 0), "a full capture without a placement keeps it too")
    }

    func testPresenterReceivesEveryFrameWithTheNewestPlacementOffTheMainThread() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
        let driver = ManualDriver()
        let presenter = RecordingPresenter()
        let loop = RenderLoop(renderer: stage.renderer, target: target, driver: driver, presenter: presenter)

        for frame in 0 ..< 5 {
            for step in 0 ..< 3 {
                stage.feed("f\(frame) s\(step)\r\n")
                var snapshot = try FrameSnapshot.capture(stage.terminal)
                snapshot.placement = FramePlacement(topRow: frame, inRowOffset: Double(step))
                loop.submit(snapshot)
            }
            driver.tick()
            XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        }
        XCTAssertEqual(loop.committedFrames, 5)
        let presented = presenter.presented
        XCTAssertEqual(presented.map(\.placement), (0 ..< 5).map { FramePlacement(topRow: $0, inRowOffset: 2) })
        XCTAssertFalse(presented.contains { $0.drawable }, "an offscreen target has no drawable")
        XCTAssertFalse(presented.contains { $0.thread }, "the presenter is called on the render queue")
    }

    func testLoopWithoutPresenterStillDraws() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
        let driver = ManualDriver()
        let loop = RenderLoop(renderer: stage.renderer, target: target, driver: driver)
        stage.feed("hello")
        loop.submit(try FrameSnapshot.capture(stage.terminal))
        driver.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        XCTAssertEqual(loop.committedFrames, 1)
    }
}
