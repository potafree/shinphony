#if canImport(UIKit)
import HostRender
import Metal
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// TF-234 feedback 3: the Home snapshot is a crisp 720 x 450 window of the
/// active terminal content, cropped on the render queue without stealing the
/// visible loop's dirty rows.
@MainActor
final class TerminalThumbnailCaptureTests: XCTestCase {
    private let scale: CGFloat = 3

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

    private func makeRig(_ size: CGSize) throws -> (TerminalView, ManualTicks, RenderLoop, Terminal) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let drawable = view.metalView.metalLayer.drawableSize
        let target = try OffscreenTarget(device: renderer.device, width: max(1, Int(drawable.width)),
                                         height: max(1, Int(drawable.height)))
        let ticks = ManualTicks()
        view.frameClock.replaceSource(ticks)
        let loop = RenderLoop(renderer: renderer, target: target, driver: view.frameClock.makeRenderDriver(),
                              presenter: view.makePresenter())
        view.renderLoop = loop
        view.scheduleFrame(full: true)
        ticks.tick()
        _ = loop.waitUntilIdle(timeout: 5)
        return (view, ticks, loop, terminal)
    }

    private func draw(_ view: TerminalView, _ ticks: ManualTicks, _ loop: RenderLoop) {
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
    }

    /// The pure geometry: a blank screen has no window; a half-filled screen
    /// keeps its text at the top instead of cropping to black.
    func testActiveContentUVRectAnchorsToTopTextAndIsNilWhenBlank() {
        XCTAssertNil(TerminalView.activeContentUVRect(rows: 39, cols: 46, cellWidth: 8, cellHeight: 17,
                                                      lastContentRow: nil, cursorRow: nil))
        let topOnly = TerminalView.activeContentUVRect(rows: 39, cols: 46, cellWidth: 8, cellHeight: 17,
                                                       lastContentRow: 5, cursorRow: 6)
        XCTAssertNotNil(topOnly)
        XCTAssertEqual(topOnly?.minY ?? -1, 0, accuracy: 1e-9, "a half-filled screen starts at the top")
        XCTAssertEqual(topOnly?.width ?? 0, 1, accuracy: 1e-9)
        let full = TerminalView.activeContentUVRect(rows: 39, cols: 46, cellWidth: 8, cellHeight: 17,
                                                    lastContentRow: 38, cursorRow: 38)
        XCTAssertGreaterThan(full?.minY ?? 0, 0, "a full screen shows the bottom window")
    }

    /// A 39-row screen with six rows of coloured text yields an exact
    /// 720 x 450 image whose top half is not blank.
    func testThumbnailOfTopTextIs720x450AndNotBlack() throws {
        let (view, ticks, loop, _) = try makeRig(CGSize(width: 393, height: 852))
        view.feed(Data("\u{1B}[H\u{1B}[2J\u{1B}[31mred top line\u{1B}[0m\r\n\u{1B}[32mgreen second\u{1B}[0m\r\nblue third\r\n".utf8))
        draw(view, ticks, loop)

        let done = expectation(description: "thumbnail")
        var image: UIImage?
        var jpeg: Data?
        view.captureThumbnail { captured, data in
            image = captured
            jpeg = data
            done.fulfill()
        }
        wait(for: [done], timeout: 10)

        XCTAssertEqual(image?.cgImage?.width, 720)
        XCTAssertEqual(image?.cgImage?.height, 450)
        XCTAssertNotNil(jpeg)
        if let image { XCTAssertTrue(Self.hasVisibleText(image), "the top text is not a black rectangle") }
    }

    /// An empty screen with the default visible cursor at row 0 is still
    /// blank: no cursor-only window, no black fake preview.
    func testBlankScreenWithDefaultVisibleCursorReturnsNilThumbnail() throws {
        XCTAssertNil(TerminalView.activeContentUVRect(rows: 39, cols: 46, cellWidth: 8, cellHeight: 17,
                                                      lastContentRow: nil, cursorRow: 0))
        let (view, _, _, _) = try makeRig(CGSize(width: 393, height: 852))
        let done = expectation(description: "blank with cursor")
        var image: UIImage?
        view.captureThumbnail { captured, _ in
            image = captured
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertNil(image)
    }

    /// The sync wrapper blocks on a semaphore, never re-entering the main run
    /// loop (which would fire UIKit timers from `sceneDidEnterBackground`).
    func testCaptureThumbnailSyncDoesNotPumpTheMainRunLoop() throws {
        let (view, ticks, loop, _) = try makeRig(CGSize(width: 393, height: 852))
        view.feed(Data("\u{1B}[H\u{1B}[2Jvisible".utf8))
        draw(view, ticks, loop)
        var mainRunLoopPumped = false
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            mainRunLoopPumped = true
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
        let captured = view.captureThumbnailSync(timeout: 2.0)
        XCTAssertNotNil(captured)
        XCTAssertFalse(mainRunLoopPumped, "captureThumbnailSync must not pump RunLoop.main")
    }

    /// An unhosted or zero-sized view has nothing to capture.
    func testZeroSizedViewReturnsNilThumbnail() throws {
        let (view, ticks, loop, _) = try makeRig(CGSize(width: 393, height: 852))
        view.feed(Data("\u{1B}[H\u{1B}[2Jvisible".utf8))
        draw(view, ticks, loop)
        view.frame = .zero
        view.layoutIfNeeded()
        let done = expectation(description: "zero size")
        var image: UIImage?
        view.captureThumbnail { captured, _ in
            image = captured
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertNil(image)
        XCTAssertNil(view.captureThumbnailSync(timeout: 1.0))
    }

    /// A blank screen is honestly reported as no preview.
    func testBlankScreenReturnsNilThumbnail() throws {
        let (view, ticks, loop, _) = try makeRig(CGSize(width: 393, height: 852))
        view.feed(Data("\u{1B}[2J\u{1B}[H\u{1B}[?25l".utf8))
        draw(view, ticks, loop)
        let done = expectation(description: "blank")
        var called = false
        var image: UIImage?
        view.captureThumbnail { captured, _ in
            image = captured
            called = true
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertTrue(called)
        XCTAssertNil(image)
    }

    /// Feeding while a capture is in flight loses no output rows and does not
    /// race the render loop.
    func testConcurrentFeedDuringCaptureKeepsEveryRow() throws {
        let (view, ticks, loop, terminal) = try makeRig(CGSize(width: 393, height: 852))
        for n in 0 ..< 100 { view.feed(Data("line \(n)\r\n".utf8)) }
        draw(view, ticks, loop)

        let done = expectation(description: "concurrent")
        var image: UIImage?
        view.captureThumbnail { captured, _ in
            image = captured
            done.fulfill()
        }
        for n in 100 ..< 200 { view.feed(Data("line \(n)\r\n".utf8)) }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(image?.cgImage?.width, 720)

        var text = ""
        for row in 0 ..< terminal.rows { text += (try? terminal.visibleRowText(row)) ?? "" }
        XCTAssertTrue(text.contains("line 199"), "every fed row is still in the terminal")
    }

    /// The bounded-time sync wrapper returns the same captured image.
    func testSyncThumbnailReturnsWithinTheTimeout() throws {
        let (view, ticks, loop, _) = try makeRig(CGSize(width: 393, height: 852))
        view.feed(Data("\u{1B}[H\u{1B}[2Jvisible".utf8))
        draw(view, ticks, loop)
        let captured = view.captureThumbnailSync()
        XCTAssertEqual(captured?.image.cgImage?.width, 720)
        XCTAssertNotNil(captured?.jpeg)
    }

    static func hasVisibleText(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        let width = cg.width, height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space, bitmapInfo: info) else { return false }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let first = Array(data[0 ..< 4])
        var differing = 0
        for index in stride(from: 0, to: data.count, by: 4) where Array(data[index ..< index + 4]) != first {
            differing += 1
        }
        return differing > 100
    }
}
#endif
