import Foundation
import ScreenUI
import ShinphonyRemoteScreen
import XCTest

/// L1-5 `test_seamless_handoff_and_blackhole` and the rest of the PR-A3 state machine (#939, spec §3.5, §5.1, §5.2),
/// on the real `ScreenUDPMediaClient` (crypto, reassembly, reference tracker) with a fake socket and a manual clock.
final class ScreenUDPHandoffTests: XCTestCase {
    // MARK: Pre-flight (L1-7)

    func testPreflightSkipsOpenZeroSocketsAndSendZeroDatagrams() {
        let cases: [(String, ScreenUDPRoute, Bool, ScreenUDPSkipReason)] = [
            ("user SSH only", ScreenUDPRoute(peerAddress: [10, 0, 0, 2]), false, .userDisabled),
            ("ProxyJump", ScreenUDPRoute(skip: .proxyJump), true, .proxyJump),
            ("loopback tunnel", ScreenUDPRoute(skip: .loopback), true, .loopback),
            ("no peer", .unavailable, true, .noPeerAddress)
        ]
        for (name, route, enabled, reason) in cases {
            let rig = UDPDriverRig(route: route, userEnabled: enabled)
            rig.driver.handleOffer(MiniUDPHost.offer())
            rig.run(ms: 400)
            let snap = rig.driver.snapshot()
            XCTAssertEqual(snap.mode, .sshOnly, name)
            XCTAssertEqual(rig.net.openCount, 0, "\(name): UDP sockets opened")
            XCTAssertEqual(rig.net.totalSent, 0, "\(name): UDP datagrams sent")
            XCTAssertEqual(snap.lastSkip, reason, name)
            XCTAssertFalse(snap.keysHeld, name)
            print("SCREEN_UDP_STATE preflight case=\(name) sockets=\(rig.net.openCount) datagrams=\(rig.net.totalSent)")
        }
    }

    func testUnusableOfferStaysOnSSH() {
        let rig = UDPDriverRig()
        var offer = MiniUDPHost.offer()
        offer.udpVersion = 2
        rig.driver.handleOffer(offer)
        rig.run(ms: 300)
        XCTAssertEqual(rig.mode, .sshOnly)
        XCTAssertEqual(rig.net.openCount, 0)
        XCTAssertEqual(rig.driver.snapshot().lastSkip, .unusableOffer)
    }

    // MARK: Probe (spec §5.1)

    func testProbesArePacedAt0_80_160msAndAnUnansweredRoundStaysSSHQuietly() {
        let rig = UDPDriverRig()
        var sentAt: [Int64] = []
        rig.driver.handleOffer(MiniUDPHost.offer())
        rig.driver.flush()
        let start = rig.clock.nowMs
        if !rig.net.drainSent().isEmpty { sentAt.append(0) }
        XCTAssertEqual(rig.mode, .probingUDP)
        rig.run(ms: 300, answer: false) { _ in
            let n = rig.net.drainSent().count
            for _ in 0..<n { sentAt.append(rig.clock.nowMs - start) }
        }
        XCTAssertEqual(sentAt, [0, 80, 160], "probe schedule (ms)")
        let snap = rig.driver.snapshot()
        XCTAssertEqual(snap.mode, .sshOnly)
        XCTAssertEqual(snap.probesSent, 3)
        XCTAssertFalse(snap.keysHeld, "keys zeroed after the unanswered round")
        XCTAssertTrue(rig.net.current?.isClosed == true, "socket closed")
        XCTAssertEqual(rig.channel.deactivates.count, 0, "nothing to deactivate")
        XCTAssertEqual(rig.channel.activates.count, 0)
        XCTAssertEqual(rig.modes, [.probingUDP, .sshOnly])
        print("SCREEN_UDP_STATE probe_schedule_ms=\(sentAt) timeout_mode=\(snap.mode)")
    }

    func testAckWithin250msActivatesWithProbeNonceTokenAndSeedsTracker() {
        let rig = UDPDriverRig()
        rig.activate(lastTCPDecoded: 3, ackAfterMs: 40)
        let snap = rig.driver.snapshot()
        XCTAssertEqual(snap.mode, .udpActive(rttMs: 40))
        XCTAssertEqual(rig.channel.activates.count, 1)
        let activate = rig.channel.activates.first
        XCTAssertEqual(activate?.sessionId, MiniUDPHost.sessionId)
        XCTAssertEqual(activate?.generation, 1)
        XCTAssertEqual(activate?.probeNonce, snap.lastActivationProbeNonce)
        XCTAssertNotEqual(activate?.pathToken, 0)
        XCTAssertEqual(rig.net.openCount, 1)
        let seeded = rig.driver.withMediaForTesting { $0?.tracker.lastDecoded }
        XCTAssertEqual(seeded, 3, "UDP continues from the frame SSH decoded")
    }

    func testAckAfter250msIsIgnored() {
        let rig = UDPDriverRig()
        rig.offerCapturingFirstProbe()
        rig.run(ms: 260, answer: false)
        rig.ackFirstProbe()
        XCTAssertEqual(rig.mode, .sshOnly)
        XCTAssertEqual(rig.channel.activates.count, 0)
    }

    // MARK: L1-5 handoff

    /// L1-5: `firstFrame` is never delayed by the probe: the host's frame 1 decodes on SSH at t = 0 even while the
    /// offer is being probed, and the probe itself never touches the SSH frames.
    func testFirstFrameDelayIsZeroWhileProbing() {
        let rig = UDPDriverRig()
        rig.driver.handleOffer(MiniUDPHost.offer())
        rig.driver.flush()
        let offerAt = rig.clock.nowMs
        XCTAssertEqual(rig.mode, .probingUDP)
        rig.channel.decodeTCP(1)
        let firstFrameDelay = rig.clock.nowMs - offerAt
        XCTAssertEqual(firstFrameDelay, 0)
        XCTAssertEqual(rig.channel.decoded, [.tcp(1)])
        print("SCREEN_UDP_STATE first_frame_delay_ms=\(firstFrameDelay)")
    }

    /// L1-5 / spec §5.2: UDP #4 completes before SSH has decoded #3. The slot holds #4 (≤ 40 ms) until #3 decodes,
    /// then #3 → #4 back to back: 0 duplicate decodes, 0 skipped frames, 0 keyframe requests.
    func testCutoverSlotHoldsEarlyUDPFrameUntilTCPPredecessorDecodes() {
        let rig = UDPDriverRig()
        rig.activate(lastTCPDecoded: 2, ackAfterMs: 30)
        XCTAssertTrue(rig.mode.isUDPActive)
        rig.sendUDPFrame(4)
        XCTAssertEqual(rig.channel.decoded, [.tcp(1), .tcp(2)], "#4 waits in the slot")
        XCTAssertEqual(rig.driver.snapshot().cutoverHolds, 1)
        rig.clock.advance(ms: 10)
        rig.driver.tickForTesting()
        rig.channel.decodeTCP(3)
        rig.driver.flush()
        rig.sendUDPFrame(5)
        rig.sendUDPFrame(6)
        XCTAssertEqual(rig.channel.decoded, [.tcp(1), .tcp(2), .tcp(3), .udp(4), .udp(5), .udp(6)])
        XCTAssertEqual(rig.channel.duplicates, 0, "duplicate decodes")
        XCTAssertEqual(rig.channel.gaps, 0, "frames decoded without their predecessor")
        let requests = rig.driver.withMediaForTesting { $0?.tracker.keyframeRequests }
        XCTAssertEqual(requests, 0, "extra keyframe requests")
        XCTAssertEqual(rig.driver.snapshot().cutoverGiveUps, 0)
        print("SCREEN_UDP_STATE cutover order=\(rig.channel.decoded) duplicates=\(rig.channel.duplicates) gaps=\(rig.channel.gaps) idr_requests=\(requests ?? 0)")
    }

    func testCutoverSlotGivesUpAfter40msWithoutDecodingAHole() {
        let rig = UDPDriverRig()
        rig.activate(lastTCPDecoded: 2, ackAfterMs: 30)
        rig.sendUDPFrame(4)
        rig.run(ms: 40, answer: false)
        XCTAssertEqual(rig.driver.snapshot().cutoverGiveUps, 0, "still inside the 40 ms slot")
        rig.run(ms: 10, answer: false)
        XCTAssertEqual(rig.driver.snapshot().cutoverGiveUps, 1)
        XCTAssertEqual(rig.channel.decoded, [.tcp(1), .tcp(2)], "#4 never decodes without #3")
        XCTAssertEqual(rig.channel.gaps, 0)
        rig.sendUDPFrame(9, keyframe: true)
        XCTAssertEqual(rig.channel.decoded.last, .udp(9), "the recovery keyframe restarts the chain")
    }

    /// L1-5: a hard UDP blackhole while active → `fallbackSSH` within 650 ms of the last datagram, `UdpDeactivate`
    /// with the last decoded frame, the socket closed, and no disconnect (the SSH side is never touched).
    func testBlackholeFallsBackToSSHWithin650ms() {
        let rig = UDPDriverRig()
        rig.activate(lastTCPDecoded: 3, ackAfterMs: 20)
        // 5 s of healthy UDP video (30 fps).
        var seq: UInt32 = 4
        var lastDatagramAt: Int64 = 0
        rig.run(ms: 5_000, answer: true) { elapsed in
            if elapsed % 30 == 0 { rig.sendUDPFrame(seq); seq += 1; lastDatagramAt = rig.clock.nowMs }
        }
        XCTAssertTrue(rig.mode.isUDPActive)
        let lastDecoded = rig.channel.lastDecodedFrameSeq
        let blackholeAt = lastDatagramAt
        var fellBackAt: Int64?
        rig.run(ms: 1_000, answer: false) { _ in
            if fellBackAt == nil, case .fallbackSSH = rig.mode { fellBackAt = rig.clock.nowMs }
        }
        let gap = (fellBackAt ?? .max) - blackholeAt
        XCTAssertLessThanOrEqual(gap, 650, "fallback latency (ms)")
        XCTAssertGreaterThanOrEqual(gap, 600)
        XCTAssertEqual(rig.mode, .fallbackSSH(reason: .timeout))
        XCTAssertEqual(rig.channel.deactivates, [
            .init(sessionId: MiniUDPHost.sessionId, lastDecodedFrameSeq: lastDecoded, reason: .timeout)
        ])
        XCTAssertTrue(rig.net.current?.isClosed == true)
        XCTAssertEqual(rig.channel.duplicates, 0)
        XCTAssertEqual(rig.channel.gaps, 0)
        print("SCREEN_UDP_STATE blackhole_fallback_ms=\(gap) last_decoded=\(lastDecoded) frames_udp=\(rig.driver.snapshot().udpFramesForwarded)")
    }

    func testHeartbeatsKeepAnIdleDesktopOnUDP() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        rig.run(ms: 3_000, answer: true) { elapsed in
            if elapsed % 200 == 0 { rig.net.deliver([rig.host.heartbeat(nowUs: rig.clock.now)]) }
        }
        XCTAssertTrue(rig.mode.isUDPActive)
    }

    func testForgedDatagramsDoNotKeepADeadPathAlive() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        let forged = [UInt8](repeating: 0x53, count: 120)
        var fellBack = false
        rig.run(ms: 700, answer: false) { _ in
            rig.net.deliver([forged])
            if case .fallbackSSH = rig.mode { fellBack = true }
        }
        XCTAssertTrue(fellBack)
    }

    func testPausedOrLockedDesktopIsNotABlackhole() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        rig.driver.setDesktopActive(false)
        rig.run(ms: 1_500, answer: false)
        XCTAssertTrue(rig.mode.isUDPActive, "a locked host sends no video on purpose")
    }

    /// Spec §3.5 rule 2: > 20 % post-FEC frame loss over 3 s while SSH RTT < 250 ms → fallback (loss_threshold).
    func testSustainedPostFECLossAbove20PercentFallsBack() {
        let rig = UDPDriverRig()
        rig.driver.setSSHRtt(40)
        rig.activate(lastTCPDecoded: 3, ackAfterMs: 20)
        var seq: UInt32 = 4
        var fellBackAt: Int64?
        let start = rig.clock.nowMs
        // Two-shard frames without parity; every third frame loses a shard (33 % frame loss after FEC).
        let noParity = ScreenUDPFecParams(maxK: 16, m: 0)
        rig.run(ms: 6_000, answer: true) { elapsed in
            if elapsed % 30 == 0 {
                let lose = seq % 3 == 0
                rig.sendUDPFrame(seq, keyframe: true, dropShards: lose ? [1] : [], fec: noParity, bytes: 1_800)
                seq += 1
            }
            if fellBackAt == nil, case .fallbackSSH = rig.mode { fellBackAt = rig.clock.nowMs }
        }
        XCTAssertEqual(rig.mode, .fallbackSSH(reason: .lossThreshold))
        let after = (fellBackAt ?? .max) - start
        XCTAssertGreaterThanOrEqual(after, 3_000)
        XCTAssertEqual(rig.channel.deactivates.last?.reason, .lossThreshold)
        print("SCREEN_UDP_STATE loss33_fallback_after_ms=\(after)")
    }

    func testModerateLossStaysOnUDP() {
        let rig = UDPDriverRig()
        rig.driver.setSSHRtt(40)
        rig.activate(lastTCPDecoded: 3, ackAfterMs: 20)
        var seq: UInt32 = 4
        let noParity = ScreenUDPFecParams(maxK: 16, m: 0)
        rig.run(ms: 6_000, answer: true) { elapsed in
            if elapsed % 30 == 0 {
                let lose = seq % 20 == 0  // 5 %
                rig.sendUDPFrame(seq, keyframe: true, dropShards: lose ? [1] : [], fec: noParity, bytes: 1_800)
                seq += 1
            }
        }
        XCTAssertTrue(rig.mode.isUDPActive, "5 % frame loss is FEC/keyframe territory, not a fallback")
    }

    func testHostDeactivateFallsBackWithoutEchoing() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        rig.driver.handleHostDeactivate(lastDecodedFrameSeq: 3)
        rig.driver.flush()
        XCTAssertEqual(rig.mode, .fallbackSSH(reason: .hostDeactivated))
        XCTAssertEqual(rig.channel.deactivates.count, 0)
        XCTAssertTrue(rig.net.current?.isClosed == true)
    }

    // MARK: Cooldown re-probe

    func testCooldownReprobesAfter15_30_60sThenGivesUpAndWipesKeys() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        var fallbackAt: Int64 = 0
        rig.run(ms: 700, answer: false) { _ in  // blackhole → fallback
            if fallbackAt == 0, case .fallbackSSH = rig.mode { fallbackAt = rig.clock.nowMs }
        }
        XCTAssertEqual(rig.mode, .fallbackSSH(reason: .timeout))
        XCTAssertTrue(rig.driver.snapshot().keysHeld, "keys kept for the scheduled re-probe")
        var reprobeStarts: [Int64] = []
        var wasProbing = false
        rig.run(ms: 120_000, step: 10, answer: false) { _ in
            let probing = rig.mode == .probingUDP
            if probing && !wasProbing { reprobeStarts.append(rig.clock.nowMs - fallbackAt) }
            wasProbing = probing
        }
        XCTAssertEqual(reprobeStarts.count, 3)
        let gaps = zip(reprobeStarts, [0] + reprobeStarts.dropLast().map { $0 + 250 }).map { $0 - $1 }
        print("SCREEN_UDP_STATE cooldown_reprobe_starts_ms=\(reprobeStarts) gaps_ms=\(gaps)")
        XCTAssertEqual(reprobeStarts.first.map { abs($0 - 15_000) <= 20 }, true)
        XCTAssertEqual(rig.driver.snapshot().reprobes, 3)
        XCTAssertFalse(rig.driver.snapshot().keysHeld, "budget spent: keys zeroed")
        XCTAssertEqual(rig.mode, .fallbackSSH(reason: .timeout))
    }

    func testCooldownReprobeThatGetsAnAnswerReturnsToUDP() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        rig.run(ms: 700, answer: false)
        rig.run(ms: 15_300, answer: true)
        XCTAssertTrue(rig.mode.isUDPActive)
        XCTAssertEqual(rig.channel.activates.count, 2)
    }

    // MARK: Roaming (spec §5.2 case A)

    func testRoamingReprobeIncrementsGenerationRebindsAndReactivates() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        XCTAssertEqual(rig.driver.snapshot().generation, 1)
        rig.driver.handlePathChange()
        rig.driver.flush()
        XCTAssertEqual(rig.mode, .roamingReprobe)
        XCTAssertEqual(rig.net.openCount, 2, "a fresh socket on the new route")
        XCTAssertTrue(rig.net.queue.sync { rig.net.sockets[0].isClosed })
        XCTAssertEqual(rig.driver.snapshot().generation, 2)
        rig.answerHost()
        XCTAssertTrue(rig.mode.isUDPActive)
        XCTAssertEqual(rig.channel.activates.map(\.generation), [1, 2])
        XCTAssertEqual(rig.channel.deactivates.count, 0, "a successful roam never touches SSH")
        print("SCREEN_UDP_STATE roam generations=\(rig.channel.activates.map(\.generation)) sockets=\(rig.net.openCount)")
    }

    func testRoamingWithoutAnswerFallsBackWithPathChange() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        rig.driver.handlePathChange()
        rig.driver.flush()
        rig.run(ms: 300, answer: false)
        XCTAssertEqual(rig.mode, .fallbackSSH(reason: .pathChange))
        XCTAssertEqual(rig.channel.deactivates.last?.reason, .pathChange)
    }

    func testNewPathDuringFallbackReprobesAtOnce() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        rig.run(ms: 700, answer: false)
        XCTAssertEqual(rig.mode, .fallbackSSH(reason: .timeout))
        rig.driver.handlePathChange()
        rig.driver.flush()
        rig.answerHost()
        XCTAssertTrue(rig.mode.isUDPActive)
    }

    // MARK: User toggle, pause, teardown

    func testUserToggleOffWhileActiveSendsDeactivateUserSSHOnly() {
        let rig = UDPDriverRig()
        rig.activate(lastTCPDecoded: 3, ackAfterMs: 20)
        rig.driver.setUserEnabled(false)
        rig.driver.flush()
        XCTAssertEqual(rig.channel.deactivates, [
            .init(sessionId: MiniUDPHost.sessionId, lastDecodedFrameSeq: 3, reason: .userSSHOnly)
        ])
        let snap = rig.driver.snapshot()
        XCTAssertEqual(snap.mode, .sshOnly)
        XCTAssertFalse(snap.keysHeld)
        XCTAssertTrue(rig.net.current?.isClosed == true)
        let sentBefore = rig.net.totalSent
        rig.run(ms: 60_000, step: 50, answer: false)
        XCTAssertEqual(rig.net.totalSent, sentBefore, "0 datagrams after the user chose SSH only")
        print("SCREEN_UDP_STATE user_off deactivate=0x29 reason=\(ScreenUDPDeactivateReason.userSSHOnly.rawValue)")
    }

    func testPauseClosesSocketAndZeroesKeysAndResumeWaitsForAFreshOffer() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        rig.driver.pause()
        rig.driver.flush()
        var snap = rig.driver.snapshot()
        XCTAssertFalse(snap.keysHeld)
        XCTAssertTrue(rig.net.current?.isClosed == true)
        XCTAssertEqual(snap.mode, .sshOnly)
        rig.driver.resume()
        rig.run(ms: 500)
        snap = rig.driver.snapshot()
        XCTAssertEqual(snap.mode, .sshOnly, "no probe without a fresh UdpOffer")
        XCTAssertEqual(rig.net.openCount, 1)
        rig.host.restart()
        rig.driver.handleOffer(MiniUDPHost.offer())
        rig.driver.flush()
        rig.answerHost()
        XCTAssertTrue(rig.mode.isUDPActive)
        XCTAssertEqual(rig.net.openCount, 2)
    }

    func testCloseZeroesKeysAndStopsEverything() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        rig.driver.close()
        rig.driver.flush()
        XCTAssertFalse(rig.driver.snapshot().keysHeld)
        XCTAssertTrue(rig.net.current?.isClosed == true)
    }

    // MARK: TcpMediaFeedback (0x2A)

    func testTCPMediaFeedbackEvery250msWhileSSHCarriesVideoOnly() {
        let bytes = ByteCounter()
        let rig = UDPDriverRig(route: ScreenUDPRoute(skip: .proxyJump), tcpBytes: { bytes.value })
        rig.run(ms: 1_000)
        XCTAssertEqual(rig.channel.tcpFeedbackCount, 0, "a 1.3.1 host (no UdpOffer) gets no 0x2A")
        rig.channel.decodeTCP(1)
        rig.driver.handleOffer(MiniUDPHost.offer())
        rig.driver.flush()
        rig.run(ms: 1_000) { _ in bytes.add(1_000) }
        XCTAssertEqual(rig.channel.tcpFeedbackCount, 4, "1 s of SSH video / 250 ms")
        XCTAssertEqual(rig.channel.tcpFeedbacks.last?.0, 1)
        XCTAssertGreaterThan(rig.channel.tcpFeedbacks.last?.2 ?? 0, 0, "received kbps")
    }

    /// PW-F2: a static screen sends one trailing caught-up `0x2A` when the delta goes `> 0 → 0`, then nothing.
    func testStaticScreenSendsOneTrailingTcpFeedbackThenZero() {
        let bytes = ByteCounter()
        let rig = UDPDriverRig(route: ScreenUDPRoute(skip: .proxyJump), tcpBytes: { bytes.value })
        rig.channel.decodeTCP(1)
        rig.driver.handleOffer(MiniUDPHost.offer())
        rig.driver.flush()
        rig.run(ms: 1_000) { _ in bytes.add(1_000) }
        let busy = rig.channel.tcpFeedbackCount
        XCTAssertGreaterThanOrEqual(busy, 4)
        rig.run(ms: 5_000)
        let settled = rig.channel.tcpFeedbackCount
        XCTAssertLessThanOrEqual(settled - busy, 2, "at most the last busy period and the trailing caught-up 0x2A")
        let last = rig.channel.tcpFeedbacks.last
        XCTAssertEqual(last?.1, UInt64(bytes.value), "the trailing 0x2A is caught up")
        XCTAssertEqual(last?.2, 0, "0 kbps in flight")
        rig.run(ms: 20_000)
        XCTAssertEqual(rig.channel.tcpFeedbackCount, settled, "0 Hz while the screen is static")
        // New video bytes wake it again.
        rig.run(ms: 500) { _ in bytes.add(1_000) }
        XCTAssertGreaterThan(rig.channel.tcpFeedbackCount, settled)
        print("SCREEN_UDP_STATE tcp_feedback busy=\(busy) settled=\(settled) static_20s_extra=0")
    }

    /// Virtual-time wakeups: jump to the driver's next deadline until `ms` have passed.
    private func wakeups(_ rig: UDPDriverRig, ms: Int64, answer: Bool = false) -> Int {
        let end = rig.clock.now + ms * 1_000
        var count = 0
        while rig.clock.now < end {
            guard let due = rig.driver.nextDeadlineUsForTesting(), due < end else { rig.clock.set(end); break }
            rig.clock.set(max(due, rig.clock.now + 1))
            rig.driver.tickForTesting()
            if answer { rig.answerHost() }
            count += 1
        }
        return count
    }

    /// PW-F2: an SSH-only static screen wakes the driver only for re-probes (was 20 Hz = 1200 per minute).
    func testSSHOnlyStaticScreenWakesOnlyForReprobe() {
        let blocked = UDPDriverRig()
        blocked.driver.handleOffer(MiniUDPHost.offer())
        blocked.run(ms: 1_000, answer: false)  // first probe unanswered: UDP blocked, SSH as before
        XCTAssertEqual(blocked.mode, .sshOnly)
        let sshOnly = wakeups(blocked, ms: 60_000)
        XCTAssertEqual(sshOnly, 0, "0 wakeups in 60 s with nothing to re-probe")

        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        rig.run(ms: 700, answer: false)
        XCTAssertEqual(rig.mode, .fallbackSSH(reason: .timeout))
        rig.run(ms: 1_000, answer: false)
        let before = rig.driver.snapshot().reprobes
        let count = wakeups(rig, ms: 60_000)
        let reprobes = rig.driver.snapshot().reprobes - before
        print("SCREEN_UDP_STATE static_60s wakeups=\(count) reprobes=\(reprobes) ssh_only_wakeups=\(sshOnly)")
        XCTAssertGreaterThanOrEqual(reprobes, 1)
        XCTAssertLessThanOrEqual(count, 4 * reprobes, "<= 4 wakeups (3 probes + timeout) per re-probe, was 1200")
    }

    func testNoTCPMediaFeedbackWhileUDPCarriesVideo() {
        let rig = UDPDriverRig()
        rig.activate(ackAfterMs: 20)
        let before = rig.channel.tcpFeedbackCount
        rig.run(ms: 500) { elapsed in
            if elapsed % 100 == 0 { rig.net.deliver([rig.host.heartbeat(nowUs: rig.clock.now)]) }
        }
        XCTAssertEqual(rig.channel.tcpFeedbackCount, before)
    }
}

final class ByteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var total = 0
    var value: Int { lock.withLock { total } }
    func add(_ n: Int) { lock.withLock { total += n } }
}
