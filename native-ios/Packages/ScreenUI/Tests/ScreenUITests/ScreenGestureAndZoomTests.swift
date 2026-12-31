import CoreGraphics
import Foundation
import ScreenUI
import ShinphonyRemoteScreen
import XCTest

final class ScreenGestureAndZoomTests: XCTestCase {
    private func makeViewport() -> ScreenViewport {
        ScreenViewport(
            viewSize: CGSize(width: 400, height: 250),
            frameSize: CGSize(width: 1600, height: 1000)
        )
    }

    /// 1. Trackpad cursor starts centered, moves relatively with speed & gain, and clamps to framebuffer bounds.
    func testTrackpadCursorStartsCenteredMovesRelativelyAndClampsToBounds() {
        var cursor = ScreenTrackpadCursor(width: 1600, height: 1000, speed: 1.5)
        XCTAssertEqual(cursor.x, 800)
        XCTAssertEqual(cursor.y, 500)

        let moved = cursor.move(dx: 40, dy: -20, gain: 2.0)
        XCTAssertEqual(moved.x, 920)
        XCTAssertEqual(moved.y, 440)

        let clampedLow = cursor.move(dx: -5_000, dy: -5_000)
        XCTAssertEqual(clampedLow.x, 0)
        XCTAssertEqual(clampedLow.y, 0)

        let clampedHigh = cursor.moveTo(x: 9_999, y: 9_999)
        XCTAssertEqual(clampedHigh.x, 1599)
        XCTAssertEqual(clampedHigh.y, 999)

        cursor.resize(width: 800, height: 600)
        XCTAssertEqual(cursor.x, 799)
        XCTAssertEqual(cursor.y, 599)
    }

    /// 2. Trackpad natural scroll step accumulator preserves sub-step remainder and resets cleanly.
    func testTrackpadNaturalScrollStepAccumulationAndRemainder() {
        var cursor = ScreenTrackpadCursor(width: 1280, height: 800)
        XCTAssertNil(cursor.accumulateScroll(dx: 10, dy: -15, step: 24))

        let first = cursor.accumulateScroll(dx: 18, dy: -15, step: 24)
        XCTAssertEqual(first?.dx, -1)
        XCTAssertEqual(first?.dy, 1)

        XCTAssertNil(cursor.accumulateScroll(dx: 10, dy: -2, step: 24))
        cursor.resetScrollRemainder()
        XCTAssertNil(cursor.accumulateScroll(dx: 15, dy: -15, step: 24))
    }

    /// 3. Direct Touch 1-finger tap maps view point to exact framebuffer pixel and emits left click.
    func testDirectTouchOneFingerTapEmitsMappedLeftClickAndHaptic() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .directTouch)
        _ = engine.touchDown(id: 1, at: CGPoint(x: 100, y: 50), nowMicros: 1_000)
        let out = engine.touchUp(id: 1, at: CGPoint(x: 101, y: 51), nowMicros: 90_000)

        XCTAssertTrue(out.contains(.pointer(x: 404, y: 204, buttons: ScreenPointerButtons.left)))
        XCTAssertTrue(out.contains(.pointer(x: 404, y: 204, buttons: ScreenPointerButtons.none)))
        XCTAssertTrue(out.contains(.haptic(.light)))
    }

    /// 4. Trackpad 1-finger tap fires left click at virtual cursor when double-tap window expires.
    func testTrackpadOneFingerTapClicksAtVirtualCursorAfterDoubleTapWindow() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad)
        _ = engine.touchDown(id: 1, at: CGPoint(x: 50, y: 50), nowMicros: 10_000)
        let upOut = engine.touchUp(id: 1, at: CGPoint(x: 50, y: 50), nowMicros: 80_000)
        XCTAssertTrue(upOut.isEmpty, "waits for tap-drag / double-tap window")
        XCTAssertNotNil(engine.nextDeadlineMicros)

        let tickOut = engine.tick(nowMicros: 80_000 + ScreenGestureEngine.doubleTapWindowMicros)
        XCTAssertEqual(
            tickOut,
            [
                .pointer(x: 800, y: 500, buttons: ScreenPointerButtons.left),
                .pointer(x: 800, y: 500, buttons: ScreenPointerButtons.none),
                .haptic(.light)
            ]
        )
    }

    /// 5. Trackpad 1-finger double-tap emits two clicks immediately without waiting for second timeout.
    func testTrackpadDoubleTapEmitsTwoLeftClicksAtVirtualCursor() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad)
        _ = engine.touchDown(id: 1, at: CGPoint(x: 120, y: 120), nowMicros: 0)
        _ = engine.touchUp(id: 1, at: CGPoint(x: 120, y: 120), nowMicros: 60_000)
        _ = engine.touchDown(id: 2, at: CGPoint(x: 121, y: 120), nowMicros: 140_000)
        let out = engine.touchUp(id: 2, at: CGPoint(x: 121, y: 120), nowMicros: 200_000)

        let presses = out.filter { $0 == .pointer(x: 800, y: 500, buttons: ScreenPointerButtons.left) }
        let releases = out.filter { $0 == .pointer(x: 800, y: 500, buttons: ScreenPointerButtons.none) }
        XCTAssertEqual(presses.count, 2)
        XCTAssertEqual(releases.count, 2)
    }

    /// 6. Trackpad 1-finger move translates relative delta with velocity acceleration curve.
    func testTrackpadRelativeMoveAppliesSpeedAndVelocityAcceleration() {
        let slowEngine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad, trackpadSpeed: 1.0)
        _ = slowEngine.touchDown(id: 1, at: CGPoint(x: 100, y: 100), nowMicros: 0)
        _ = slowEngine.touchMove(id: 1, at: CGPoint(x: 120, y: 100), nowMicros: 400_000)
        let slowTravel = slowEngine.trackpad.x - 800

        let fastEngine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad, trackpadSpeed: 1.0)
        _ = fastEngine.touchDown(id: 1, at: CGPoint(x: 100, y: 100), nowMicros: 0)
        _ = fastEngine.touchMove(id: 1, at: CGPoint(x: 110, y: 100), nowMicros: 8_000)
        _ = fastEngine.touchMove(id: 1, at: CGPoint(x: 120, y: 100), nowMicros: 16_000)
        let fastTravel = fastEngine.trackpad.x - 800

        XCTAssertGreaterThan(slowTravel, 0)
        XCTAssertGreaterThan(fastTravel, slowTravel, "fast finger swipe accelerates cursor further than slow move")
    }

    /// 7. Direct Touch 2-finger tap emits right-click (`buttons: 4 -> 0`) at the two-finger centroid pixel.
    func testDirectTouchTwoFingerTapEmitsRightClickAtCentroid() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .directTouch)
        _ = engine.touchDown(id: 1, at: CGPoint(x: 80, y: 100), nowMicros: 0)
        _ = engine.touchDown(id: 2, at: CGPoint(x: 120, y: 100), nowMicros: 10_000)
        _ = engine.touchUp(id: 1, at: CGPoint(x: 80, y: 100), nowMicros: 80_000)
        let out = engine.touchUp(id: 2, at: CGPoint(x: 120, y: 100), nowMicros: 90_000)

        XCTAssertTrue(out.contains(.pointer(x: 400, y: 400, buttons: ScreenPointerButtons.right)))
        XCTAssertTrue(out.contains(.pointer(x: 400, y: 400, buttons: ScreenPointerButtons.none)))
        XCTAssertTrue(out.contains(.haptic(.medium)))
    }

    /// 8. Trackpad 2-finger tap emits right-click at virtual cursor when window elapses.
    func testTrackpadTwoFingerTapEmitsRightClickAtVirtualCursor() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad)
        _ = engine.touchDown(id: 1, at: CGPoint(x: 150, y: 120), nowMicros: 0)
        _ = engine.touchDown(id: 2, at: CGPoint(x: 210, y: 120), nowMicros: 5_000)
        _ = engine.touchUp(id: 1, at: CGPoint(x: 150, y: 120), nowMicros: 70_000)
        _ = engine.touchUp(id: 2, at: CGPoint(x: 210, y: 120), nowMicros: 75_000)

        let out = engine.tick(nowMicros: 75_000 + ScreenGestureEngine.doubleTapWindowMicros)
        XCTAssertTrue(out.contains(.pointer(x: 800, y: 500, buttons: ScreenPointerButtons.right)))
        XCTAssertTrue(out.contains(.pointer(x: 800, y: 500, buttons: ScreenPointerButtons.none)))
        XCTAssertTrue(out.contains(.haptic(.medium)))
    }

    /// 9. Two-finger parallel drag emits natural scroll deltas and flick momentum steps on tick.
    func testTwoFingerDragEmitsScrollDeltasAndMomentumOnFlick() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad)
        _ = engine.touchDown(id: 1, at: CGPoint(x: 160, y: 180), nowMicros: 0)
        _ = engine.touchDown(id: 2, at: CGPoint(x: 220, y: 180), nowMicros: 0)

        var dragOutputs: [ScreenGestureOutput] = []
        dragOutputs += engine.touchMove(id: 1, at: CGPoint(x: 160, y: 130), nowMicros: 20_000)
        dragOutputs += engine.touchMove(id: 2, at: CGPoint(x: 220, y: 130), nowMicros: 20_000)
        dragOutputs += engine.touchMove(id: 1, at: CGPoint(x: 160, y: 70), nowMicros: 40_000)
        dragOutputs += engine.touchMove(id: 2, at: CGPoint(x: 220, y: 70), nowMicros: 40_000)

        let scrollEvents = dragOutputs.compactMap { output -> Int? in
            if case let .scroll(_, _, _, dy) = output { return dy }
            return nil
        }
        XCTAssertFalse(scrollEvents.isEmpty)
        XCTAssertGreaterThan(scrollEvents.reduce(0, +), 0, "dragging fingers upward emits positive natural scroll dy")

        _ = engine.touchUp(id: 1, at: CGPoint(x: 160, y: 70), nowMicros: 45_000)
        _ = engine.touchUp(id: 2, at: CGPoint(x: 220, y: 70), nowMicros: 45_000)

        var momentumDy = 0
        for step in 1...8 {
            for item in engine.tick(nowMicros: 45_000 + Int64(step) * 16_000) {
                if case let .scroll(_, _, _, dy) = item {
                    momentumDy += dy
                }
            }
        }
        XCTAssertGreaterThan(momentumDy, 0, "fast two-finger flick continues scrolling with momentum")
    }

    /// 10. Long-press hold + move performs left-button drag (`buttons: 1`) and releases (`buttons: 0`) on lift.
    func testLongPressDragHoldsLeftButtonDuringMoveAndReleasesOnLift() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .directTouch)
        _ = engine.touchDown(id: 1, at: CGPoint(x: 100, y: 100), nowMicros: 0)
        let holdTick = engine.tick(nowMicros: ScreenGestureEngine.holdTimeMicros)
        XCTAssertEqual(holdTick, [.haptic(.medium)])

        let dragMove = engine.touchMove(id: 1, at: CGPoint(x: 150, y: 125), nowMicros: 400_000)
        XCTAssertTrue(dragMove.contains(.pointer(x: 400, y: 400, buttons: ScreenPointerButtons.left)))
        XCTAssertTrue(dragMove.contains(.pointer(x: 600, y: 500, buttons: ScreenPointerButtons.left)))

        let liftOut = engine.touchUp(id: 1, at: CGPoint(x: 150, y: 125), nowMicros: 450_000)
        XCTAssertTrue(liftOut.contains(.pointer(x: 600, y: 500, buttons: ScreenPointerButtons.none)))
    }

    /// 11. Long-press hold without moving emits right-click on lift, and reset drops in-flight drag cleanly.
    func testLongPressWithoutMoveRightClicksAndResetDropsActiveDrag() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad)
        _ = engine.touchDown(id: 1, at: CGPoint(x: 100, y: 100), nowMicros: 0)
        _ = engine.tick(nowMicros: ScreenGestureEngine.holdTimeMicros)
        let liftRightClick = engine.touchUp(id: 1, at: CGPoint(x: 100, y: 100), nowMicros: 380_000)
        XCTAssertTrue(liftRightClick.contains(.pointer(x: 800, y: 500, buttons: ScreenPointerButtons.right)))
        XCTAssertTrue(liftRightClick.contains(.pointer(x: 800, y: 500, buttons: ScreenPointerButtons.none)))

        _ = engine.touchDown(id: 2, at: CGPoint(x: 100, y: 100), nowMicros: 500_000)
        _ = engine.tick(nowMicros: 500_000 + ScreenGestureEngine.holdTimeMicros)
        _ = engine.touchMove(id: 2, at: CGPoint(x: 130, y: 120), nowMicros: 900_000)
        let resetOut = engine.reset(nowMicros: 910_000)
        XCTAssertTrue(
            resetOut.contains { output in
                if case let .pointer(_, _, buttons) = output { return buttons == ScreenPointerButtons.none }
                return false
            },
            "reset releases any held drag button"
        )
    }

    /// 12. Pinch zoom clamps between `1.0x` and `5.0x`, preserves focal frame anchor, and respects `isZoomLocked`.
    func testPinchZoomClampingFocalAnchorPreservationAndZoomLock() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad)
        let focal = CGPoint(x: 200, y: 125)
        let anchorBefore = engine.viewport.toFrame(focal)

        _ = engine.pinch(factor: 2.4, focal: focal)
        XCTAssertEqual(engine.viewport.zoom, 2.4, accuracy: 0.001)
        let anchorAfter = engine.viewport.toFrame(focal)
        XCTAssertEqual(anchorAfter.x, anchorBefore.x, accuracy: 0.05)
        XCTAssertEqual(anchorAfter.y, anchorBefore.y, accuracy: 0.05)

        _ = engine.pinch(factor: 10.0, focal: focal)
        XCTAssertEqual(engine.viewport.zoom, ScreenViewport.maxZoom, accuracy: 0.001)

        _ = engine.pinch(factor: 0.01, focal: focal)
        XCTAssertEqual(engine.viewport.zoom, 1.0, accuracy: 0.001)

        engine.isZoomLocked = true
        _ = engine.pinch(factor: 3.0, focal: focal)
        XCTAssertEqual(engine.viewport.zoom, 1.0, accuracy: 0.001, "zoom lock prevents pinch zoom")
    }

    /// 13. Direct Touch zoomed pan clamps origin within frame edges, and trackpad cursor move auto-follows edges.
    func testZoomedPanClampingAndTrackpadEdgeAutoFollow() {
        let directEngine = ScreenGestureEngine(viewport: makeViewport(), mode: .directTouch)
        _ = directEngine.pinch(factor: 2.0, focal: CGPoint(x: 200, y: 125))
        _ = directEngine.pan(CGPoint(x: 5_000, y: 5_000), elastic: false)
        XCTAssertEqual(directEngine.viewport.frameRect.minX, 0, accuracy: 0.01)
        XCTAssertEqual(directEngine.viewport.frameRect.minY, 0, accuracy: 0.01)

        _ = directEngine.pan(CGPoint(x: -5_000, y: -5_000), elastic: false)
        XCTAssertEqual(directEngine.viewport.frameRect.maxX, 400, accuracy: 0.01)
        XCTAssertEqual(directEngine.viewport.frameRect.maxY, 250, accuracy: 0.01)

        let trackpadEngine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad, trackpadSpeed: 1.5)
        _ = trackpadEngine.pinch(factor: 2.5, focal: CGPoint(x: 200, y: 125))
        let initialVisible = trackpadEngine.viewport.visibleFrameRect
        _ = trackpadEngine.touchDown(id: 1, at: CGPoint(x: 200, y: 125), nowMicros: 0)
        _ = trackpadEngine.touchMove(id: 1, at: CGPoint(x: 380, y: 125), nowMicros: 300_000)
        _ = trackpadEngine.touchMove(id: 1, at: CGPoint(x: 560, y: 125), nowMicros: 600_000)
        XCTAssertGreaterThan(trackpadEngine.viewport.visibleFrameRect.maxX, initialVisible.maxX)
    }

    /// 14. Pinch zoom > 1.5x emits even-aligned Region HD request, applies hysteresis on small pans, and clears on Fit.
    func testPinchZoomEmitsRegionHDRequestWithHysteresisAndClearsOnFitReset() {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad)
        let belowThreshold = engine.pinch(factor: 1.4, focal: CGPoint(x: 200, y: 125))
        XCTAssertNil(engine.requestedRegion)
        XCTAssertFalse(belowThreshold.contains { if case .regionRequest = $0 { return true } else { return false } })

        let zoomedOut = engine.pinch(factor: 2.0, focal: CGPoint(x: 200, y: 125))
        XCTAssertFalse(zoomedOut.contains { if case .regionRequest = $0 { return true } else { return false } },
                       "the request waits for the viewport to settle")
        _ = engine.tick(nowMicros: 0)
        let settledOut = engine.tick(nowMicros: ScreenGestureEngine.regionSettleMicros)
        let region = engine.requestedRegion
        XCTAssertNotNil(region)
        if let region {
            XCTAssertEqual(Int(region.origin.x) % 2, 0)
            XCTAssertEqual(Int(region.origin.y) % 2, 0)
            XCTAssertEqual(Int(region.size.width) % 2, 0)
            XCTAssertEqual(Int(region.size.height) % 2, 0)
            XCTAssertTrue(settledOut.contains(.regionRequest(region)))
        }

        let smallPanOut = engine.pan(CGPoint(x: -6, y: -4), elastic: false)
        XCTAssertEqual(engine.requestedRegion, region, "small pan within hysteresis margin keeps current HD region")
        XCTAssertFalse(smallPanOut.contains { if case .regionRequest = $0 { return true } else { return false } })

        let fitOut = engine.resetZoomToFit()
        XCTAssertEqual(engine.viewport.zoom, 1.0, accuracy: 0.001)
        XCTAssertNil(engine.requestedRegion)
        XCTAssertTrue(fitOut.contains(.regionRequest(nil)))
    }

    /// L1-B (iter-20261221-131): pinch + pan send 0 Region requests while moving and exactly 1 even-aligned
    /// request 400 ms after the last viewport change; hysteresis still holds afterwards.
    func testRegionRequestDebounces400msAfterPinchAndPanSettle() throws {
        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad)
        let focal = CGPoint(x: 200, y: 125)
        func regions(_ out: [ScreenGestureOutput]) -> [CGRect?] {
            out.compactMap { if case let .regionRequest(r) = $0 { return .some(r) } else { return nil } }
        }
        var duringMotion: [CGRect?] = []
        var now: Int64 = 1_000_000
        let step = CGFloat(pow(2.4, 1.0 / 30.0))
        for _ in 0..<30 {  // 1.0x → 2.4x over 500 ms
            now += 500_000 / 30
            duringMotion += regions(engine.pinch(factor: step, focal: focal, nowMicros: now))
            duringMotion += regions(engine.tick(nowMicros: now))
        }
        XCTAssertEqual(engine.viewport.zoom, 2.4, accuracy: 0.01)
        for _ in 0..<20 {  // 20 pan ticks over 300 ms
            now += 15_000
            duringMotion += regions(engine.pan(CGPoint(x: -6, y: -4), nowMicros: now))
            duringMotion += regions(engine.tick(nowMicros: now))
        }
        let last = now
        print("SCREEN_REGION_DEBOUNCE duringMotion=\(duringMotion.count)")
        XCTAssertEqual(duringMotion.count, 0, "0 RegionRequests while the viewport moves")
        XCTAssertNil(engine.requestedRegion)
        XCTAssertEqual(engine.nextDeadlineMicros, last + ScreenGestureEngine.regionSettleMicros,
                       "the view's tick timer is asked to wake at the settle deadline")

        XCTAssertEqual(regions(engine.tick(nowMicros: last + 399_999)).count, 0)
        let settled = regions(engine.tick(nowMicros: last + 400_000))
        print("SCREEN_REGION_DEBOUNCE settled=\(settled.count) at=+\(400_000)us")
        XCTAssertEqual(settled.count, 1, "exactly 1 RegionRequest at t_last + 400 ms")
        let region = try XCTUnwrap(settled.first ?? nil)
        for value in [region.minX, region.minY, region.width, region.height] {
            XCTAssertEqual(Int(value) % 2, 0, "even-aligned \(region)")
        }
        XCTAssertTrue(region.contains(engine.viewport.visibleFrameRect))
        XCTAssertEqual(engine.requestedRegion, region)
        XCTAssertNil(engine.nextDeadlineMicros)

        // Hysteresis: a small pan inside the margin settles without a new request.
        now = last + 1_000_000
        var later = regions(engine.pan(CGPoint(x: -6, y: -4), nowMicros: now))
        later += regions(engine.tick(nowMicros: now + 400_000))
        XCTAssertEqual(later.count, 0, "hysteresis keeps the current region")

        // Leaving the margin: one new request, again only after the settle time.
        now += 1_000_000
        var moved = regions(engine.pan(CGPoint(x: -300, y: 0), nowMicros: now))
        moved += regions(engine.tick(nowMicros: now + 399_999))
        XCTAssertEqual(moved.count, 0)
        moved += regions(engine.tick(nowMicros: now + 400_000))
        XCTAssertEqual(moved.count, 1)
    }

    /// 15. `ScreenSessionController` syncs Region HD requests over wire, deduplicates repeats, and sends 0x0 on reset.
    @MainActor
    func testSessionControllerSyncsAndDeduplicatesRegionHDRequestsOverWire() async throws {
        let transport = FakeByteTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        controller.connect()
        try await waitUntilMain { !transport.outboundMessages.isEmpty }
        transport.pushFromHost(.welcome(version: 1, width: 1600, height: 1000, codec: .hevc))
        try await waitUntilMain { controller.state == .connected }

        let targetRegion = CGRect(x: 400, y: 250, width: 800, height: 500)
        controller.requestRegion(targetRegion)
        controller.requestRegion(targetRegion)
        XCTAssertEqual(controller.lastRequestedRegion, targetRegion)

        let matchingRequests = transport.outboundMessages.filter {
            $0 == .regionRequest(x: 400, y: 250, width: 800, height: 500)
        }
        XCTAssertEqual(matchingRequests.count, 1, "identical region requests are deduplicated")

        controller.requestRegion(nil)
        XCTAssertNil(controller.lastRequestedRegion)
        XCTAssertTrue(transport.outboundMessages.contains(.regionRequest(x: 0, y: 0, width: 0, height: 0)))

        controller.close()
    }

    /// 16. `ScreenRegionMagnifier` zoom lens round-trips coordinates accurately and 3/4-finger gestures fire UI actions.
    func testRegionMagnifierCoordinateRoundTripAndMultiFingerOverlays() {
        let frameSize = CGSize(width: 1600, height: 1000)
        let viewSize = CGSize(width: 393, height: 852)
        var magnifier = ScreenRegionMagnifier(lensSize: CGSize(width: 200, height: 140))
        magnifier.activate(at: CGPoint(x: 720, y: 460), magnification: 2.5, frameSize: frameSize)

        XCTAssertTrue(magnifier.isActive)
        let lensRect = magnifier.lensRectInView(viewSize: viewSize, margin: 12)
        XCTAssertGreaterThanOrEqual(lensRect.minX, 12)
        XCTAssertLessThanOrEqual(lensRect.maxX, viewSize.width - 12)

        let source = magnifier.sourceRegionInFrame(frameSize: frameSize)
        XCTAssertGreaterThan(source.width, 0)
        XCTAssertEqual(Int(source.origin.x) % 2, 0)
        XCTAssertEqual(Int(source.size.width) % 2, 0)

        let sampleFramePoint = CGPoint(x: 736, y: 472)
        let inLens = magnifier.framePointToLens(sampleFramePoint, frameSize: frameSize)
        let roundTrip = magnifier.lensPointToFrame(inLens, frameSize: frameSize)
        XCTAssertEqual(roundTrip.x, sampleFramePoint.x, accuracy: 0.01)
        XCTAssertEqual(roundTrip.y, sampleFramePoint.y, accuracy: 0.01)

        let engine = ScreenGestureEngine(viewport: makeViewport(), mode: .trackpad)
        let magOutputs = engine.activateMagnifier(atViewPoint: CGPoint(x: 200, y: 125), magnification: 2.5)
        XCTAssertTrue(engine.magnifier.isActive)
        XCTAssertNotNil(engine.requestedRegion)
        XCTAssertTrue(magOutputs.contains { if case .regionRequest(.some) = $0 { return true } else { return false } })

        let clearOutputs = engine.deactivateMagnifier()
        XCTAssertFalse(engine.magnifier.isActive)
        XCTAssertTrue(clearOutputs.contains(.regionRequest(nil)))

        _ = engine.touchDown(id: 1, at: CGPoint(x: 100, y: 180), nowMicros: 1_000_000)
        _ = engine.touchDown(id: 2, at: CGPoint(x: 150, y: 180), nowMicros: 1_005_000)
        _ = engine.touchDown(id: 3, at: CGPoint(x: 200, y: 180), nowMicros: 1_010_000)
        _ = engine.touchMove(id: 1, at: CGPoint(x: 100, y: 120), nowMicros: 1_050_000)
        _ = engine.touchMove(id: 2, at: CGPoint(x: 150, y: 120), nowMicros: 1_050_000)
        let swipeOut = engine.touchMove(id: 3, at: CGPoint(x: 200, y: 120), nowMicros: 1_050_000)
        XCTAssertTrue(swipeOut.contains(.keyboardVisibility(show: true)))
        _ = engine.reset(nowMicros: 1_100_000)

        _ = engine.touchDown(id: 1, at: CGPoint(x: 80, y: 120), nowMicros: 2_000_000)
        _ = engine.touchDown(id: 2, at: CGPoint(x: 130, y: 120), nowMicros: 2_002_000)
        _ = engine.touchDown(id: 3, at: CGPoint(x: 180, y: 120), nowMicros: 2_004_000)
        _ = engine.touchDown(id: 4, at: CGPoint(x: 230, y: 120), nowMicros: 2_006_000)
        _ = engine.touchUp(id: 1, at: CGPoint(x: 80, y: 120), nowMicros: 2_080_000)
        _ = engine.touchUp(id: 2, at: CGPoint(x: 130, y: 120), nowMicros: 2_082_000)
        _ = engine.touchUp(id: 3, at: CGPoint(x: 180, y: 120), nowMicros: 2_084_000)
        let fourTapOut = engine.touchUp(id: 4, at: CGPoint(x: 230, y: 120), nowMicros: 2_086_000)
        XCTAssertTrue(fourTapOut.contains(.toggleControls))
    }
}
