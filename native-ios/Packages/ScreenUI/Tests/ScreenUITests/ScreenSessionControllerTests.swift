import CoreGraphics
import Foundation
import ScreenUI
import ShinKit
import ShinKitTesting
import ShinphonyRemoteScreen
import XCTest

@MainActor
final class ScreenSessionControllerTests: XCTestCase {
    func testConnectHandshakeTransitionsDialingToWelcomeToConnectedAndForwardsInput() async throws {
        let gate = AsyncEndpointGate()
        let transport = FakeByteTransport()
        var observedStates: [ScreenSessionState] = []

        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            maxScreenSidePixels: 1600,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: {
                try await gate.wait()
                return ScreenDialEndpoint(transport: transport, token: "secret-token", maxWidth: 1600, maxHeight: 1600)
            }
        )
        let token = controller.addObserver { [weak controller] in
            if let state = controller?.state {
                observedStates.append(state)
            }
        }
        defer { token.cancel() }

        controller.connect()
        XCTAssertEqual(controller.state, .connecting(stage: .dialing))

        gate.open()
        try await waitUntilMain {
            controller.state == .connecting(stage: .welcome) && !transport.outboundMessages.isEmpty
        }
        XCTAssertTrue(
            transport.outboundMessages.contains(
                .hello(version: ScreenHostMessage.version, token: "secret-token", maxWidth: 1600, maxHeight: 1600)
            )
        )

        transport.pushFromHost(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntilMain { controller.state == .connected }
        XCTAssertEqual(controller.frameSize, CGSize(width: 1440, height: 900))
        XCTAssertTrue(observedStates.contains(.connecting(stage: .welcome)))
        XCTAssertTrue(observedStates.contains(.connected))

        controller.sendPointer(x: 320, y: 240, buttons: 1)
        controller.sendScroll(x: 320, y: 240, dx: -2, dy: 4)
        controller.sendKey(keysym: 0xFF0D, down: true)
        controller.sendText("hello")
        controller.sendClipboard("clip-out")
        controller.setCaretWatch(true)
        controller.requestRegion(CGRect(x: 200, y: 100, width: 600, height: 400))

        let sent = transport.outboundMessages
        XCTAssertTrue(sent.contains(.pointer(x: 320, y: 240, buttons: 1)))
        XCTAssertTrue(sent.contains(.scroll(x: 320, y: 240, dx: -2, dy: 4)))
        XCTAssertTrue(sent.contains(.key(keysym: 0xFF0D, down: true)))
        XCTAssertTrue(sent.contains(.text("hello")))
        XCTAssertTrue(sent.contains(.clipboard("clip-out")))
        XCTAssertTrue(sent.contains(.caretWatch(true)))
        XCTAssertTrue(sent.contains(.regionRequest(x: 200, y: 100, width: 600, height: 400)))
        XCTAssertGreaterThan(controller.bytesOut, 0)
        XCTAssertGreaterThan(controller.bytesIn, 0)

        controller.close()
    }

    func testPauseAndResumeSendWireMessagesReleaseHeldButtonsAndFollowLifecyclePhase() async throws {
        let transport = FakeByteTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        controller.connect()
        try await waitUntilMain { !transport.outboundMessages.isEmpty }
        transport.pushFromHost(.welcome(version: 1, width: 1280, height: 800, codec: .hevc))
        try await waitUntilMain { controller.state == .connected }

        controller.sendPointer(x: 400, y: 300, buttons: 1)

        controller.applyLifecyclePhase(.inactive, isVisible: true)
        XCTAssertEqual(controller.state, .connected, "transient .inactive must not pause or tear down the session")

        controller.applyLifecyclePhase(.background, isVisible: true)
        XCTAssertEqual(controller.state, .paused)
        let afterPause = transport.outboundMessages
        XCTAssertTrue(afterPause.contains(.pointer(x: 400, y: 300, buttons: 0)), "held buttons release on pause")
        XCTAssertTrue(afterPause.contains(.pause))

        controller.applyLifecyclePhase(.active, isVisible: false)
        XCTAssertEqual(controller.state, .paused, "stays paused while Screen tab is offstage")

        controller.applyLifecyclePhase(.active, isVisible: true)
        XCTAssertEqual(controller.state, .connected)
        XCTAssertTrue(transport.outboundMessages.contains(.resume))

        controller.close()
    }

    func testHostByeAndTransportDropTransitionToFailedAndReconnectOpensFreshSession() async throws {
        let box = TransportSequenceBox()
        let first = FakeByteTransport()
        let second = FakeByteTransport()
        box.enqueue(first)
        box.enqueue(second)

        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: {
                let next = box.dequeue()
                return ScreenDialEndpoint(transport: next, token: "tok-\(box.dialCount)")
            }
        )
        controller.connect()
        try await waitUntilMain { !first.outboundMessages.isEmpty }
        first.pushFromHost(.welcome(version: 1, width: 1280, height: 800, codec: .hevc))
        try await waitUntilMain { controller.state == .connected }

        first.pushFromHost(.bye(reason: .permissionMissing, detail: "screen capture did not start"))
        try await waitUntilMain {
            if case .failed = controller.state { return true }
            return false
        }
        XCTAssertEqual(
            controller.state,
            .failed(
                ScreenFailure(
                    reason: .disconnected,
                    message: "Confirm screen recording on the Mac, then connect again"
                )
            )
        )
        XCTAssertEqual(box.dialCount, 1, "must not auto-reconnect without user action")

        controller.reconnect()
        try await waitUntilMain { !second.outboundMessages.isEmpty }
        first.dropFromHost(reason: "stale callback from old transport")
        second.pushFromHost(.welcome(version: 1, width: 1920, height: 1080, codec: .hevc))
        try await waitUntilMain { controller.state == .connected }
        XCTAssertEqual(controller.frameSize, CGSize(width: 1920, height: 1080))
        XCTAssertEqual(box.dialCount, 2)

        controller.close()
    }

    func testConnectStallDeadlineFailsWithStageMessageUnlessDesktopIsLocked() async throws {
        let clock = ManualClock()
        let transport1 = FakeByteTransport()
        let controller1 = ScreenSessionController(
            serverName: "Studio Mac",
            connectDeadline: .seconds(30),
            clock: clock,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport1, token: "tok-1") }
        )
        controller1.connect()
        try await waitUntilMain { controller1.state == .connecting(stage: .welcome) }
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(30))
        try await waitUntilMain {
            controller1.state == .failed(ScreenFailure(reason: .stalled, message: "The Hook App did not answer."))
        }

        let clock2 = ManualClock()
        let transport2 = FakeByteTransport()
        let controller2 = ScreenSessionController(
            serverName: "Studio Mac",
            connectDeadline: .seconds(30),
            clock: clock2,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport2, token: "tok-2") }
        )
        controller2.connect()
        try await waitUntilMain { !transport2.outboundMessages.isEmpty }
        transport2.pushFromHost(.welcome(version: 1, width: 1280, height: 800, codec: .hevc))
        try await waitUntilMain { controller2.state == .connected }
        transport2.pushFromHost(.desktopState(.locked))
        try await waitUntilMain { controller2.desktopState == .locked }

        clock2.advance(by: .seconds(45))
        try await Task.sleep(nanoseconds: 15_000_000)
        XCTAssertEqual(controller2.state, .connected, "locked desktop suspends first-frame stall timeout")

        let sentBeforeTap = transport2.outboundMessages.count
        controller2.sendPointer(x: 100, y: 100, buttons: 1)
        XCTAssertEqual(transport2.outboundMessages.count, sentBeforeTap, "locked desktop blocks outgoing pointer input")

        controller2.close()
    }

    func testCloseTransitionsToClosedTearsDownTransportAndCancelsLateDial() async throws {
        let gate = AsyncEndpointGate()
        let lateTransport = FakeByteTransport()
        let network = ManualScreenNetworkMonitor()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: network,
            dialer: {
                try await gate.wait()
                return ScreenDialEndpoint(transport: lateTransport, token: "late")
            }
        )
        controller.connect()
        XCTAssertEqual(controller.state, .connecting(stage: .dialing))

        controller.close()
        XCTAssertEqual(controller.state, .closed)
        controller.close()
        XCTAssertEqual(controller.state, .closed)

        gate.open()
        try await Task.sleep(nanoseconds: 25_000_000)
        XCTAssertEqual(controller.state, .closed)
        XCTAssertTrue(lateTransport.isClosed)
    }

    func testCursorCaretDesktopInputBlockedStatsTimingAndClipboardEventsUpdateState() async throws {
        let transport = FakeByteTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        controller.connect()
        try await waitUntilMain { !transport.outboundMessages.isEmpty }
        transport.pushFromHost(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntilMain { controller.state == .connected }

        let png = Data([0x89, 0x50, 0x4E, 0x47])
        transport.pushFromHost(.cursorImage(id: 7, hotX: 4, hotY: 6, width: 24, height: 24, png: png))
        transport.pushFromHost(.cursor(x: 512, y: 384, visible: true))
        transport.pushFromHost(.caret(x: 120, y: 220, width: 2, height: 18, source: 1))
        transport.pushFromHost(.inputBlocked(true))
        transport.pushFromHost(.hostClipboard("copied text"))
        let expectedStats = ScreenHostStats(
            targetBitsPerSecond: 6_000_000,
            width: 1440,
            height: 900,
            refineMaxQP: 24,
            frames: 42,
            refines: 3,
            bytes: 98_304
        )
        transport.pushFromHost(.stats(expectedStats))
        transport.pushFromHost(
            .timing(
                captureToEncodedMicros: 2100,
                encodedToSentMicros: 450,
                rttMillis: 14,
                lowLatency: true,
                framesSent: 42,
                pictures: 19
            )
        )

        try await waitUntilMain {
            controller.cursor.isVisible
                && controller.cursor.shape != nil
                && controller.caret != nil
                && controller.isInputBlocked
                && controller.latestRemoteClipboard == "copied text"
                && controller.latestHostStats == expectedStats
                && controller.latestTiming?.rttMillis == 14
        }

        XCTAssertEqual(controller.cursor.x, 512)
        XCTAssertEqual(controller.cursor.y, 384)
        XCTAssertEqual(controller.cursor.shape?.hotX, 4)
        XCTAssertEqual(controller.caret, ScreenCaretState(rect: CGRect(x: 120, y: 220, width: 2, height: 18), source: 1))

        controller.close()
    }

    func testRealVideoToolboxFrameAndZoomedRegionPopulateCurrentAndBackdropBuffers() async throws {
        let transport = FakeByteTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        controller.connect()
        try await waitUntilMain { !transport.outboundMessages.isEmpty }
        transport.pushFromHost(.welcome(version: 1, width: 320, height: 200, codec: .h264))
        try await waitUntilMain { controller.state == .connected }

        let fullEncoded = try makeEncodedH264Keyframe(width: 320, height: 200, argb: 0xFF103090)
        transport.pushFromHost(.videoFormat(codec: .h264, parameterSets: fullEncoded.parameterSets))
        transport.pushFromHost(.videoFrame(captureMicros: 1_000, keyframe: true, data: fullEncoded.frameData))

        try await waitUntilMain { controller.framesDecoded == 1 && controller.currentFrame != nil }
        XCTAssertEqual(controller.currentFrame?.width, 320)
        XCTAssertEqual(controller.currentFrame?.height, 200)
        XCTAssertNil(controller.activeRegion)
        XCTAssertNil(controller.backdropFrame)

        let regionEncoded = try makeEncodedH264Keyframe(width: 160, height: 100, argb: 0xFFD04020)
        transport.pushFromHost(.region(x: 80, y: 50, width: 160, height: 100))
        transport.pushFromHost(.videoFormat(codec: .h264, parameterSets: regionEncoded.parameterSets))
        transport.pushFromHost(.videoFrame(captureMicros: 2_000, keyframe: true, data: regionEncoded.frameData))

        try await waitUntilMain { controller.framesDecoded == 2 }
        XCTAssertEqual(controller.activeRegion, CGRect(x: 80, y: 50, width: 160, height: 100))
        XCTAssertEqual(controller.currentFrame?.width, 160)
        XCTAssertEqual(controller.currentFrame?.height, 100)
        XCTAssertNotNil(controller.backdropFrame, "last whole frame is retained as backdrop behind zoomed region")
        XCTAssertEqual(controller.backdropFrame?.width, 320)
        XCTAssertNotNil(controller.snapshotPNG())

        controller.close()
    }

    // MARK: - L1-A (iter-20261221-131): resume watchdog and bounded auto-reconnect

    /// Connects `controller` over `transport` and delivers `frames` real H.264 frames.
    private func connectWithFrames(
        _ controller: ScreenSessionController,
        _ transport: FakeByteTransport,
        frames: Int
    ) async throws {
        try await waitUntilMain { !transport.outboundMessages.isEmpty }
        transport.pushFromHost(.welcome(version: 1, width: 320, height: 200, codec: .h264))
        try await waitUntilMain { controller.state == .connected }
        let encoded = try makeEncodedH264Keyframe(width: 320, height: 200, argb: 0xFF2060A0)
        let before = controller.decodedFrameArrivals
        transport.pushFromHost(.videoFormat(codec: .h264, parameterSets: encoded.parameterSets))
        for index in 0..<frames {
            transport.pushFromHost(
                .videoFrame(captureMicros: UInt64(index + 1) * 16_000, keyframe: true, data: encoded.frameData)
            )
        }
        try await waitUntilMain(timeout: 5) {
            controller.decodedFrameArrivals >= before + frames && controller.frameDeliveryCount > 0
        }
    }

    func testResumeAfterBackgroundArmsStallWatchdogEvenAfterFirstFrame() async throws {
        let clock = ManualClock()
        let first = FakeByteTransport()
        let second = FakeByteTransport()
        let dials = DialScript([.transport(first), .transport(second)])
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            connectDeadline: .seconds(30),
            clock: clock,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { try dials.next() }
        )
        var states: [ScreenSessionState] = []
        let token = controller.addObserver { [weak controller] in
            if let state = controller?.state, states.last != state { states.append(state) }
        }
        defer { token.cancel() }

        controller.connect()
        try await connectWithFrames(controller, first, frames: 10)
        try await waitUntilMain { clock.sleeperCount == 0 }  // the first frame cancelled the connect deadline

        controller.applyLifecyclePhase(.background)
        XCTAssertEqual(controller.state, .paused)
        // Locked > 30 s / Wi-Fi → 5G: the SSH socket is half-open now (no FIN, no bytes ever again).
        controller.applyLifecyclePhase(.active)
        XCTAssertEqual(controller.state, .connected)
        XCTAssertTrue(first.outboundMessages.contains(.resume))

        try await waitForSleepers(clock, 1)
        clock.advance(by: .milliseconds(4_900))
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(controller.state, .connected, "not before the 5 s resume deadline")

        clock.advance(by: .milliseconds(100))
        try await waitUntilMain { controller.state == .reconnecting(attempt: 1, stage: .dialing) }
        print("SCREEN_RESUME_WATCHDOG reconnectingAt=\(clock.uptime)")
        XCTAssertEqual(clock.uptime, .seconds(5))
        XCTAssertTrue(first.isClosed, "the frozen link is torn down")
        XCTAssertEqual(dials.dialCount, 1, "the retry waits for its backoff")

        try await waitForSleepers(clock, 2)  // connect deadline + 0.5 s backoff
        clock.advance(by: .milliseconds(500))
        let deliveredBefore = controller.frameDeliveryCount
        try await connectWithFrames(controller, second, frames: 1)
        XCTAssertEqual(controller.state, .connected)
        XCTAssertGreaterThan(controller.frameDeliveryCount, deliveredBefore, "a fresh frame after reconnect")
        XCTAssertEqual(dials.dialCount, 2, "reconnected on attempt 1")
        XCTAssertTrue(states.contains(.reconnecting(attempt: 1, stage: .dialing)))
        controller.close()
    }

    func testAutoReconnectBoundedPolicyAndNonRetryableByeReasons() async throws {
        let clock = ManualClock()
        let first = FakeByteTransport()
        let second = FakeByteTransport()
        let dials = DialScript([.transport(first), .transport(second), .fail("Connection refused")])
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            clock: clock,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { try dials.next() }
        )
        XCTAssertEqual(controller.autoReconnect, .standard)
        controller.connect()
        try await connectWithFrames(controller, first, frames: 1)

        first.dropFromHost(reason: "EOF")  // transient: the SSH channel closed
        try await waitUntilMain { controller.state == .reconnecting(attempt: 1, stage: .dialing) }
        try await waitForSleepers(clock, 2)
        clock.advance(by: .milliseconds(499))
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(dials.dialCount, 1, "retry 1 waits 0.5 s")
        clock.advance(by: .milliseconds(1))
        try await waitUntilMain { !second.outboundMessages.isEmpty }
        XCTAssertEqual(dials.dialCount, 2)

        second.dropFromHost(reason: "EOF")  // the retry's link closes before Welcome
        try await waitUntilMain {
            if case .reconnecting(attempt: 2, _) = controller.state { return true }
            return false
        }
        try await waitForSleepers(clock, 2)
        clock.advance(by: .milliseconds(1_499))
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(dials.dialCount, 2, "retry 2 waits 1.5 s")
        clock.advance(by: .milliseconds(1))
        try await waitUntilMain {
            if case .failed = controller.state { return true }
            return false
        }
        XCTAssertEqual(controller.state, .failed(ScreenFailure(reason: .transportError, message: "Connection refused")))

        clock.advance(by: .seconds(60))
        try await Task.sleep(nanoseconds: 30_000_000)
        print("SCREEN_AUTO_RECONNECT transientDials=\(dials.dialCount) retries=\(dials.dialCount - 1)")
        XCTAssertEqual(dials.dialCount, 3, "exactly 2 automatic retries, then it settles in .failed")

        for reason in [ScreenHostByeReason.auth, .busy, .permissionMissing] {
            let byeClock = ManualClock()
            let transport = FakeByteTransport()
            let byeDials = DialScript([.transport(transport), .transport(FakeByteTransport())])
            let byeController = ScreenSessionController(
                serverName: "Studio Mac",
                clock: byeClock,
                networkMonitor: ManualScreenNetworkMonitor(),
                dialer: { try byeDials.next() }
            )
            byeController.connect()
            try await connectWithFrames(byeController, transport, frames: 1)
            transport.pushFromHost(.bye(reason: reason, detail: ""))
            try await waitUntilMain {
                if case .failed = byeController.state { return true }
                return false
            }
            byeClock.advance(by: .seconds(30))
            try await Task.sleep(nanoseconds: 30_000_000)
            print("SCREEN_AUTO_RECONNECT bye=\(reason) retries=\(byeDials.dialCount - 1)")
            XCTAssertEqual(byeDials.dialCount, 1, "Bye(\(reason)) is never retried")
            if case let .failed(failure) = byeController.state {
                XCTAssertEqual(failure.reason, .disconnected)
                XCTAssertFalse(failure.message.isEmpty)
            }
            byeController.close()
        }
    }
}

private final class AsyncEndpointGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async throws {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock { () -> Bool in
                if isOpen { return true }
                waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    func open() {
        let pending = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            isOpen = true
            let copy = waiters
            waiters.removeAll()
            return copy
        }
        pending.forEach { $0.resume() }
    }
}

private final class TransportSequenceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [FakeByteTransport] = []
    private(set) var dialCount = 0

    func enqueue(_ transport: FakeByteTransport) {
        lock.withLock { queue.append(transport) }
    }

    func dequeue() -> FakeByteTransport {
        lock.withLock {
            dialCount += 1
            return queue.removeFirst()
        }
    }
}
