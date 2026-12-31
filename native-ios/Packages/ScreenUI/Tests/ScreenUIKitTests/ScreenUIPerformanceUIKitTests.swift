#if canImport(UIKit)
import CoreGraphics
import CoreVideo
import Foundation
import HostRender
import ShinDesign
import ShinKit
import ShinKitTesting
import ShinphonyRemoteScreen
import UIKit
import XCTest
@testable import ScreenUI

/// `#855` ScreenUI UIKit (Tier A host) performance benchmarks: zero layout/toolbar churn during streaming
/// and drags, and an off-main-thread Metal render queue.
@MainActor
final class ScreenUIPerformanceUIKitTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func makeConnectedVC(
        width: Int = 1920,
        height: Int = 1080,
        inputMode: ScreenInputMode = .trackpad
    ) async throws -> (BenchUIKitTransport, ScreenSessionController, ScreenViewController) {
        let transport = BenchUIKitTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok-perf") }
        )
        let vc = ScreenViewController(
            controller: controller,
            theme: .appDark,
            glassEnvironment: opaqueGlass,
            initialInputMode: inputMode
        )
        controller.connect()
        try await waitUntil { !transport.sent.isEmpty }
        transport.push(.welcome(version: 1, width: UInt16(width), height: UInt16(height), codec: .hevc))
        try await waitUntil { controller.state == .connected }
        return (transport, controller, vc)
    }

    private func waitUntil(timeout: TimeInterval = 5.0, _ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for UIKit benchmark condition")
                return
            }
            try await Task.sleep(nanoseconds: 3_000_000)
        }
    }

    /// (a) 120 frames + 120 cursor moves must cause zero layout passes, zero toolbar reconfigures and zero cursor redraws.
    func testStreaming60fpsVideoAndCursorHasZeroLayoutAndZeroToolbarReconfigure() async throws {
        let (_, controller, vc) = try await makeConnectedVC(inputMode: .directTouch)
        let firstFrame = try XCTUnwrap(ScreenPixelFrame.makeSolidBGRA(width: 1920, height: 1080, argb: 0xFF203040))
        controller.presentSyntheticFrame(firstFrame, cursor: ScreenCursorState(x: 100, y: 100, isVisible: true))
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        // Drain any pending work scheduled before the measurement window begins.
        vc.view.layoutIfNeeded()
        vc.videoView.cursorOverlayView.layer.displayIfNeeded()
        vc.resetBenchmarkCounters()
        let cursorOriginBefore = vc.videoView.cursorOverlayView.frame.origin

        // The same 1920x1080 BGRA IOSurface frame is reused for all 120 deliveries: this test measures UI work
        // per frame, not pixel throughput, and allocating 120 distinct 2 MP buffers would dominate the runtime.
        let clock = ContinuousClock()
        let start = clock.now
        for i in 0..<120 {
            controller.presentSyntheticFrame(firstFrame, cursor: ScreenCursorState(x: i, y: i, isVisible: true))
        }
        for i in 0..<120 {
            controller.handleClientCursorPosition(x: 300 + i, y: 200 + i, visible: true)
        }
        let elapsed = clock.now - start
        let deliveryMicros = Int(elapsed.components.attoseconds / 1_000_000_000_000)

        vc.view.layoutIfNeeded()
        vc.videoView.cursorOverlayView.layer.displayIfNeeded()

        print("SCREENUI_STREAM layout=\(vc.viewDidLayoutCount) "
            + "toolbar=\(vc.controlsToolbarView.buttonConfigureCount) "
            + "cursorDraw=\(vc.videoView.cursorOverlayView.drawCount) "
            + "deliveryUs=\(deliveryMicros)")

        XCTAssertNotEqual(
            vc.videoView.cursorOverlayView.frame.origin,
            cursorOriginBefore,
            "the cursor overlay must actually track the 120 position updates"
        )
        XCTAssertEqual(vc.viewDidLayoutCount, 0, "frames/cursor must not schedule layout")
        XCTAssertEqual(vc.controlsToolbarView.buttonConfigureCount, 0, "frames must not reconfigure the toolbar")
        XCTAssertEqual(vc.videoView.cursorOverlayView.drawCount, 0, "position-only cursor moves must not redraw")
        XCTAssertLessThanOrEqual(deliveryMicros, 15_000, "120 frames must be delivered to the UI in <= 15 ms")
        controller.close()
    }

    /// (c) Live Metal encoding must run on the dedicated render queue, never on main, within a 1 ms/frame budget.
    func testLiveMetalEncodingRunsOffMainThreadWithin1msBudget() throws {
        let vc = ScreenViewController(controller: makeIdleController(), theme: .appDark, glassEnvironment: opaqueGlass)
        vc.loadViewIfNeeded()
        vc.view.frame = CGRect(origin: .zero, size: HostRender.Device.iPhone.size)
        vc.videoView.frame = vc.view.bounds
        vc.videoView.layoutIfNeeded()
        vc.videoView.resetBenchmarkCounters()

        let frame = try XCTUnwrap(ScreenPixelFrame.makeSolidBGRA(width: 1920, height: 1080, argb: 0xFF1D2A3A))
        for _ in 0..<60 {
            vc.videoView.present(frame: frame)
            vc.videoView.flushRenderForTesting()
        }

        let average = vc.videoView.renderMetrics.averageRenderMicros
        print("SCREENUI_METAL_OFFMAIN presented=\(vc.videoView.presentedRenderCount) "
            + "mainThreadDrawables=\(vc.videoView.mainThreadDrawableRequests) "
            + "renderQueueIsMain=\(vc.videoView.renderQueueIsMainThread) avgEncodeUs=\(average)")

        XCTAssertFalse(vc.videoView.renderQueueIsMainThread, "the render pass must run off the main thread")
        XCTAssertEqual(vc.videoView.mainThreadDrawableRequests, 0, "nextDrawable() must never run on main")
        XCTAssertGreaterThanOrEqual(vc.videoView.presentedRenderCount, 60, "each flush renders a pass")
        XCTAssertLessThanOrEqual(average, 1_000, "GPU encode must stay within a 1 ms/frame budget")
    }

    /// (e) A 120 Hz touch drag must not request drawables on main nor churn the toolbar.
    func test120HzTouchDragHasZeroMainThreadDrawableAndZeroToolbarChurn() async throws {
        let (_, controller, vc) = try await makeConnectedVC(width: 1440, height: 900)
        let frame = try XCTUnwrap(ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900))
        controller.presentSyntheticFrame(frame, cursor: ScreenCursorState(x: 720, y: 450, isVisible: true))
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        vc.videoView.cursorOverlayView.layer.displayIfNeeded()
        vc.resetBenchmarkCounters()

        vc.simulateTouchDown(id: 1, at: CGPoint(x: 100, y: 300), nowMicros: 0)
        for i in 1...120 {
            vc.simulateTouchMove(id: 1, at: CGPoint(x: 100 + CGFloat(i), y: 300 + CGFloat(i % 5)), nowMicros: Int64(i) * 8_333)
        }
        vc.simulateTouchUp(id: 1, at: CGPoint(x: 220, y: 300), nowMicros: 1_010_000)

        print("SCREENUI_DRAG toolbar=\(vc.controlsToolbarView.buttonConfigureCount) "
            + "mainThreadDrawables=\(vc.videoView.mainThreadDrawableRequests)")

        XCTAssertEqual(vc.videoView.mainThreadDrawableRequests, 0, "drags must never request a drawable on main")
        XCTAssertEqual(vc.controlsToolbarView.buttonConfigureCount, 0, "drags must not reconfigure the toolbar")
        controller.close()
    }

    /// `#855` Round 2 P1-1: a live `CADisplayLink` must not retain its `ScreenVideoView` target, so the view
    /// must deallocate as soon as the last external reference goes away (the proxy invalidates the link on the
    /// next tick when its owner is gone).
    func testVideoViewDeallocatesWhileDisplayLinkIsActive() async throws {
        weak var weakView: ScreenVideoView?
        do {
            let view = ScreenVideoView()
            view.frame = CGRect(x: 0, y: 0, width: 120, height: 80)
            view.startDisplayLinkForTesting()
            weakView = view
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(weakView, "ScreenVideoView leaked through CADisplayLink")
    }

    /// PW-F2: with a power source injected, Low Power Mode caps the display link at 30 Hz; nominal keeps 120.
    func testDisplayLinkRespectsLowPowerFrameBudget() async throws {
        let power = FakePowerStateSource(.nominal)
        let view = ScreenVideoView()
        view.frame = CGRect(x: 0, y: 0, width: 120, height: 80)
        view.powerStateSource = power
        view.startDisplayLinkForTesting()
        XCTAssertEqual(view.displayLinkFrameRateRangeForTesting?.maximum, 120, "nominal keeps the default range")
        power.set(PowerStateSnapshot(isLowPowerMode: true))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertLessThanOrEqual(view.displayLinkFrameRateRangeForTesting?.maximum ?? 999, 30, "Low Power Mode caps at 30 Hz")
        power.set(.nominal)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(view.displayLinkFrameRateRangeForTesting?.maximum, 120)
        view.stopDisplayLinkForTesting()
    }

    /// PW-F2: the gesture timer sleeps until the deadline, not in 16 ms steps (a 300 ms long-press hold = 1 wakeup).
    func testGestureTimerSleepsUntilTheDeadlineNotTheFrame() {
        XCTAssertEqual(ScreenViewController.gestureTimerDelayNanos(deadlineMicros: 1_300_000, nowMicros: 1_000_000),
                       300_000_000)
        XCTAssertEqual(ScreenViewController.gestureTimerDelayNanos(deadlineMicros: 900_000, nowMicros: 1_000_000), 0)
        XCTAssertEqual(ScreenViewController.gestureTimerDelayNanos(deadlineMicros: 1_016_000, nowMicros: 1_000_000),
                       16_000_000)
    }

    private func makeIdleController() -> ScreenSessionController {
        ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: BenchUIKitTransport(), token: "tok") }
        )
    }
}

private final class BenchUIKitTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String?) -> Void)?
    private var bytes: [Data] = []
    private var closed = false

    var sent: [Data] { lock.withLock { bytes } }

    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        lock.withLock {
            self.onReceive = onReceive
            self.onClose = onClose
        }
    }

    func send(_ data: Data) {
        lock.withLock { if !closed { bytes.append(data) } }
    }

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
            onClose = nil
        }
    }

    func push(_ message: ScreenHostMessage) {
        let callback = lock.withLock { closed ? nil : onReceive }
        callback?(message.encoded())
    }
}
#endif
