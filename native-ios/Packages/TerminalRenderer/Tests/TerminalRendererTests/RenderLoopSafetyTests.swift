import Foundation
import Metal
import TerminalCore
@testable import TerminalRenderer
import XCTest

/// RD-1 (#610, audit NI-P0-3 / NI-P1-3): the loop must not spin the frame
/// driver when no drawable can be had, must not draw while hidden, must
/// keep `perform` bodies balanced after the loop is gone, and the atlas
/// must not overwrite texels a frame in flight may still sample.
final class RenderLoopSafetyTests: XCTestCase {
    final class CountingDriver: FrameDriver {
        private let lock = NSLock()
        private var live = false
        var onTick: (() -> Void)?
        var running: Bool { lock.lock(); defer { lock.unlock() }; return live }
        func resume() { lock.lock(); live = true; lock.unlock() }
        func pause() { lock.lock(); live = false; lock.unlock() }
        /// Ticks like a display link: only while running.
        func tick() { if running { onTick?() } }
    }

    final class SwitchableTarget: FrameTarget {
        private let lock = NSLock()
        private let inner: OffscreenTarget
        private var available = false
        private(set) var acquires = 0

        init(_ inner: OffscreenTarget) { self.inner = inner }

        func setAvailable(_ value: Bool) { lock.lock(); available = value; lock.unlock() }

        func acquire() -> AcquiredFrame? {
            lock.lock()
            defer { lock.unlock() }
            acquires += 1
            return available ? inner.acquire() : nil
        }
    }

    /// Waits until the render queue has run everything queued before now.
    private func drain(_ loop: RenderLoop) {
        let done = expectation(description: "render queue drained")
        loop.perform { _ in done.fulfill() }
        wait(for: [done], timeout: 10)
    }

    private func rig() throws -> (Stage, SwitchableTarget, CountingDriver, RenderLoop) {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        let target = SwitchableTarget(try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height))
        let driver = CountingDriver()
        let loop = RenderLoop(renderer: stage.renderer, target: target, driver: driver)
        return (stage, target, driver, loop)
    }

    func testNoDrawableStopsTheDriverWithinTwoTicksAndKeepsTheFrame() throws {
        let (stage, target, driver, loop) = try rig()
        stage.feed("hello")
        loop.submit(try FrameSnapshot.capture(stage.terminal))
        XCTAssertTrue(driver.running)
        var ticks = 0
        while driver.running && ticks < 10 {
            driver.tick()
            drain(loop)
            ticks += 1
        }
        XCTAssertLessThanOrEqual(ticks, 2, "driver still running after \(ticks) ticks with no drawable")
        XCTAssertFalse(driver.running)
        XCTAssertEqual(loop.committedFrames, 0)

        // The drawable comes back (layout gave the layer a size): the kept frame is drawn.
        target.setAvailable(true)
        loop.targetDidChange()
        XCTAssertTrue(driver.running, "a target change resumes the driver for the kept frame")
        driver.tick()
        drain(loop)
        XCTAssertEqual(loop.committedFrames, 1)
        XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        XCTAssertFalse(driver.running)
    }

    func testPerformAfterReleaseStillRunsTheBody() throws {
        for _ in 0 ..< 100 {
            let stage = try Stage(cols: 4, rows: 2, fonts: Support.fonts(pixelSize: 18))
            let group = DispatchGroup()
            let gate = DispatchSemaphore(value: 0)
            do {
                let target = try OffscreenTarget(device: stage.renderer.device, width: 8, height: 8)
                let loop = RenderLoop(renderer: stage.renderer, target: target, driver: CountingDriver())
                loop.perform { _ in gate.wait() }
                group.enter()
                loop.perform { _ in group.leave() }
            }
            gate.signal()
            guard group.wait(timeout: .now() + 5) == .success else {
                // Balance the group so its release does not crash the runner.
                group.leave()
                return XCTFail("perform body skipped after release")
            }
        }
    }

    func testAtlasStartOverDoesNotOverwriteATextureInFlight() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw XCTSkip("no Metal device")
        }
        let atlas = try GlyphAtlas(device: device, queue: queue,
                                   limits: AtlasLimits(initialGray: 64, initialColor: 64, maxDimension: 64))
        func bitmap() -> GlyphRasterizer.Bitmap {
            var bitmap = GlyphRasterizer.Bitmap()
            bitmap.width = 32
            bitmap.height = 32
            bitmap.bytesPerRow = 32
            return bitmap
        }
        let first = [UInt8](repeating: 0xAB, count: 32 * 32)
        let firstEntry = first.withUnsafeBytes { atlas.insert(bitmap(), pixels: $0.baseAddress!) }
        XCTAssertEqual(firstEntry.u, 0)
        XCTAssertEqual(firstEntry.v, 0)
        let inFlight = atlas.gray
        for _ in 0 ..< 3 { _ = first.withUnsafeBytes { atlas.insert(bitmap(), pixels: $0.baseAddress!) } }
        XCTAssertEqual(atlas.generation, 0)
        let second = [UInt8](repeating: 0x11, count: 32 * 32)
        let reset = second.withUnsafeBytes { atlas.insert(bitmap(), pixels: $0.baseAddress!) }
        XCTAssertEqual(atlas.generation, 1, "a full 64x64 atlas starts over")
        XCTAssertEqual(reset.u, 0)
        XCTAssertEqual(reset.v, 0)

        var texels = [UInt8](repeating: 0, count: 32 * 32)
        texels.withUnsafeMutableBytes { raw in
            inFlight.getBytes(raw.baseAddress!, bytesPerRow: 32, from: MTLRegionMake2D(0, 0, 32, 32), mipmapLevel: 0)
        }
        XCTAssertEqual(Set(texels), [0xAB], "the texture a frame in flight samples was overwritten")
        XCTAssertFalse(atlas.gray === inFlight, "start over uses a fresh texture")
        texels.withUnsafeMutableBytes { raw in
            atlas.gray.getBytes(raw.baseAddress!, bytesPerRow: 32, from: MTLRegionMake2D(0, 0, 32, 32), mipmapLevel: 0)
        }
        XCTAssertEqual(Set(texels), [0x11])
    }
}

extension RenderLoopSafetyTests {
    func testHiddenDrawsNothingAndResumesWhenVisible() throws {
        let (stage, target, driver, loop) = try rig()
        // Acquire nil, then the view is hidden: the driver stops within 2 ticks.
        stage.feed("one")
        loop.submit(try FrameSnapshot.capture(stage.terminal))
        driver.tick()
        drain(loop)
        loop.setVisible(false)
        driver.tick()
        drain(loop)
        XCTAssertFalse(driver.running, "hidden: the driver is paused")

        // Captures while hidden merge and wake nothing.
        target.setAvailable(true)
        stage.feed(" two")
        loop.submit(try FrameSnapshot.capture(stage.terminal))
        loop.setCursorBlink(on: false)
        loop.targetDidChange()
        XCTAssertFalse(driver.running, "nothing wakes the driver while hidden")
        XCTAssertEqual(loop.committedFrames, 0)

        loop.setVisible(true)
        XCTAssertTrue(driver.running, "visible again: the kept frame resumes the driver")
        driver.tick()
        drain(loop)
        XCTAssertEqual(loop.committedFrames, 1, "one frame for everything captured while hidden")
        XCTAssertTrue(loop.waitUntilIdle(timeout: 10))
        XCTAssertFalse(driver.running)
    }

    func testHiddenTickRacingSetVisibleEncodesNothing() throws {
        let (stage, target, driver, loop) = try rig()
        target.setAvailable(true)
        stage.feed("x")
        loop.submit(try FrameSnapshot.capture(stage.terminal))
        let onTick = driver.onTick
        loop.setVisible(false)
        onTick?() // a display-link tick already in flight when the view hid
        drain(loop)
        XCTAssertEqual(loop.committedFrames, 0)
        XCTAssertEqual(target.acquires, 0, "no drawable asked for while hidden")
        XCTAssertFalse(driver.running)
    }
}
