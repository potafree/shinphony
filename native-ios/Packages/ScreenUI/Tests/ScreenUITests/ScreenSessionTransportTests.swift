import CoreGraphics
import CoreVideo
import Foundation
import ScreenUI
import ShinKit
import ShinKitTesting
import ShinphonyRemoteScreen
import XCTest

/// L1-5 through `ScreenSessionController` with the real Engine C client and VideoToolbox (#939 PR-A3): frame 1 on
/// SSH is not delayed by the offer, a UDP blackhole falls back without a disconnect and the last picture stays,
/// the user switch sends `UdpDeactivate(user_ssh_only)`, and pause zeroes the keys.
@MainActor
final class ScreenSessionTransportTests: XCTestCase {
    private struct Rig {
        let controller: ScreenSessionController
        let transport: FakeByteTransport
        let net: FakeUDPNetwork
        let clock: ManualMicros
        let host: MiniUDPHost
    }

    private func makeRig(route: ScreenUDPRoute = ScreenUDPRoute(peerAddress: [127, 0, 0, 1])) -> Rig {
        let transport = FakeByteTransport()
        let net = FakeUDPNetwork()
        let clock = ManualMicros()
        let nonces = NonceCounter()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            autoReconnect: .disabled,
            networkMonitor: ManualScreenNetworkMonitor(),
            udpEnvironment: ScreenUDPEnvironment(
                nowUs: { clock.now },
                makeNonce: { nonces.next() },
                makeTransport: net.factory,
                runsTimer: false,
                queue: net.queue
            ),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok", udpRoute: route) }
        )
        return Rig(controller: controller, transport: transport, net: net, clock: clock, host: MiniUDPHost())
    }

    private func connectWithFirstFrame(_ rig: Rig, offerFirst: Bool) async throws -> Int64 {
        rig.controller.connect()
        try await waitUntilMain { !rig.transport.outboundMessages.isEmpty }
        rig.transport.pushFromHost(.welcome(version: 1, width: 64, height: 64, codec: .h264))
        try await waitUntilMain { rig.controller.state == .connected }
        let encoded = try makeEncodedH264Keyframe(width: 64, height: 64, argb: 0xFF33_6699)
        if offerFirst {
            rig.transport.pushFromHost(.udpOffer(MiniUDPHost.offer()))
            try await waitUntilMain { rig.controller.transportMode == .probingUDP }
        }
        let sentAt = rig.clock.nowMs
        rig.transport.pushFromHost(.videoFormat(codec: .h264, parameterSets: encoded.parameterSets))
        rig.transport.pushFromHost(.videoFrame(captureMicros: 1, keyframe: true, frameSeq: 1, data: encoded.frameData))
        try await waitUntilMain { rig.controller.framesDecoded >= 1 }
        return rig.clock.nowMs - sentAt
    }

    private func tick(_ rig: Rig, ms: Int64, step: Int64 = 10, answer: Bool) {
        var elapsed: Int64 = 0
        while elapsed < ms {
            rig.clock.advance(ms: step)
            elapsed += step
            rig.controller.udpDriverForTesting?.tickForTesting()
            if answer {
                let replies = rig.net.drainSent().compactMap { rig.host.answer($0, nowUs: rig.clock.now) }
                if !replies.isEmpty { rig.net.deliver(replies) }
            } else {
                _ = rig.net.drainSent()
            }
        }
        rig.controller.udpDriverForTesting?.flush()
    }

    func testFirstFrameDelayVsPureSSHIsZeroAndProbeRunsBesideIt() async throws {
        let pure = makeRig(route: .unavailable)
        let pureDelay = try await connectWithFirstFrame(pure, offerFirst: false)
        let udp = makeRig()
        let udpDelay = try await connectWithFirstFrame(udp, offerFirst: true)
        XCTAssertEqual(udpDelay - pureDelay, 0, "firstFrame delay vs pure SSH (ms)")
        XCTAssertEqual(udp.controller.transportMode, .probingUDP, "frame 1 decoded on SSH while the probe runs")
        XCTAssertEqual(udp.controller.state, .connected)
        print("SCREEN_UDP_STATE first_frame_delta_ms=\(udpDelay - pureDelay) pure=\(pureDelay) udp=\(udpDelay)")
        pure.controller.close()
        udp.controller.close()
    }

    func testBlackholeFallsBackWithoutDisconnectAndHoldsTheLastPicture() async throws {
        let rig = makeRig()
        _ = try await connectWithFirstFrame(rig, offerFirst: true)
        tick(rig, ms: 30, answer: true)
        try await waitUntilMain { rig.controller.transportMode.isUDPActive }
        XCTAssertTrue(rig.transport.outboundMessages.contains {
            if case let .udpActivate(sessionId, generation, _, _) = $0 {
                return sessionId == MiniUDPHost.sessionId && generation == 1
            }
            return false
        })
        let heldBuffer = rig.controller.currentFrame?.pixelBuffer
        XCTAssertNotNil(heldBuffer)
        let framesBefore = rig.controller.framesDecoded
        let blackholeAt = rig.clock.nowMs
        var fellBackAt: Int64?
        for _ in 0..<100 {
            tick(rig, ms: 10, answer: false)
            if fellBackAt == nil, rig.controller.udpDriverForTesting?.snapshot().mode == .fallbackSSH(reason: .timeout) {
                fellBackAt = rig.clock.nowMs
            }
        }
        try await waitUntilMain { rig.controller.transportMode == .fallbackSSH(reason: .timeout) }
        let latency = (fellBackAt ?? .max) - blackholeAt
        XCTAssertLessThanOrEqual(latency, 650)
        XCTAssertEqual(rig.controller.state, .connected, "0 disconnects")
        XCTAssertTrue(rig.controller.currentFrame?.pixelBuffer === heldBuffer, "last CVPixelBuffer held")
        XCTAssertEqual(rig.controller.framesDecoded, framesBefore, "0 black / blank frames delivered")
        XCTAssertTrue(rig.transport.outboundMessages.contains(
            .udpDeactivate(sessionId: MiniUDPHost.sessionId, lastDecodedFrameSeq: 1, reason: 1)))
        XCTAssertEqual(rig.controller.transportDisclosure?.text, "SSH tunnel")
        print("SCREEN_UDP_STATE controller_blackhole_fallback_ms=\(latency) state=connected held_buffer=true")
        rig.controller.close()
    }

    func testUserSwitchOffWhileActiveSendsUserSSHOnlyAndShowsSSH() async throws {
        let rig = makeRig()
        _ = try await connectWithFirstFrame(rig, offerFirst: true)
        tick(rig, ms: 30, answer: true)
        try await waitUntilMain { rig.controller.transportMode.isUDPActive }
        XCTAssertEqual(rig.controller.transportDisclosure?.text.hasPrefix("Direct (UDP) · "), true)
        rig.controller.setUDPAccelerationEnabled(false)
        rig.controller.udpDriverForTesting?.flush()
        try await waitUntilMain {
            rig.transport.outboundMessages.contains(
                .udpDeactivate(sessionId: MiniUDPHost.sessionId, lastDecodedFrameSeq: 1, reason: 4))
        }
        XCTAssertEqual(rig.controller.transportMode, .sshOnly)
        XCTAssertFalse(rig.controller.udpDriverForTesting?.snapshot().keysHeld ?? true)
        XCTAssertEqual(rig.controller.state, .connected)
        rig.controller.close()
    }

    func testSwitchOffBeforeTheOfferNeverOpensASocket() async throws {
        let rig = makeRig()
        rig.controller.setUDPAccelerationEnabled(false)
        _ = try await connectWithFirstFrame(rig, offerFirst: false)
        rig.transport.pushFromHost(.udpOffer(MiniUDPHost.offer()))
        try await Task.sleep(nanoseconds: 50_000_000)
        rig.controller.udpDriverForTesting?.flush()
        tick(rig, ms: 300, answer: true)
        XCTAssertEqual(rig.net.openCount, 0)
        XCTAssertEqual(rig.controller.transportMode, .sshOnly)
        rig.controller.close()
    }

    func testPauseZeroesUDPKeysAndKeepsTheSession() async throws {
        let rig = makeRig()
        _ = try await connectWithFirstFrame(rig, offerFirst: true)
        tick(rig, ms: 30, answer: true)
        try await waitUntilMain { rig.controller.transportMode.isUDPActive }
        rig.controller.applyLifecyclePhase(.background)
        rig.controller.udpDriverForTesting?.flush()
        XCTAssertEqual(rig.controller.state, .paused)
        XCTAssertFalse(rig.controller.udpDriverForTesting?.snapshot().keysHeld ?? true)
        XCTAssertTrue(rig.net.current?.isClosed == true)
        try await waitUntilMain { rig.controller.transportMode == .sshOnly }
        rig.controller.close()
    }

    func testTransportDisclosureTexts() {
        XCTAssertEqual(ScreenTransportDisclosure(mode: .udpActive(rttMs: 18), sshRttMs: 42).text, "Direct (UDP) · 18 ms")
        XCTAssertEqual(ScreenTransportDisclosure(mode: .probingUDP, sshRttMs: 42).text, "SSH · Checking UDP…")
        XCTAssertEqual(ScreenTransportDisclosure(mode: .roamingReprobe, sshRttMs: 42).text, "SSH · Checking UDP…")
        XCTAssertEqual(ScreenTransportDisclosure(mode: .sshOnly, sshRttMs: 42).text, "SSH tunnel · 42 ms")
        XCTAssertEqual(ScreenTransportDisclosure(mode: .fallbackSSH(reason: .timeout), sshRttMs: 42).text,
                       "SSH tunnel · 42 ms")
        XCTAssertEqual(ScreenTransportDisclosure(mode: .sshOnly, sshRttMs: 0).text, "SSH tunnel")
    }

    func testU24UDPAccelerationRoundTripsAndOldValuesStayByteIdentical() {
        let legacy = "trackpad:1.6:stats:auto:auto:auto:-:zoom:small"
        let parsed = ScreenControlSettings.decode(legacy)
        XCTAssertEqual(parsed?.udpAcceleration, true, "default on")
        XCTAssertEqual(parsed?.encode(), legacy)
        var off = ScreenControlSettings()
        off.udpAcceleration = false
        XCTAssertEqual(off.encode(), "trackpad:1.0:hidden:auto:auto:auto:-:zoom:small:sshonly")
        XCTAssertEqual(ScreenControlSettings.decode(off.encode())?.udpAcceleration, false)
        XCTAssertEqual(ScreenControlSettings.decode(off.encode()), off)
    }

    func testStoredSSHOnlyChoiceIsAppliedBeforeDial() {
        let rig = makeRig()
        var settings = ScreenControlSettings()
        settings.udpAcceleration = false
        settings.applyQuality(to: rig.controller)
        XCTAssertFalse(rig.controller.udpAccelerationEnabled)
    }
}
