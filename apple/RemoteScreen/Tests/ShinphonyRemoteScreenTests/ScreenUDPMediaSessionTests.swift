import XCTest
@testable import ShinphonyRemoteScreen

/// PR-A2 (#939): the client side of UDP media v1 (PR-H2 `ClientSession`):
/// probe/ack, reassembly with Cauchy RS FEC, bounded NACKs (RTT <= 120 ms,
/// each sent twice >= 10 ms apart), the decoder reference tracker
/// (`N == lastDecoded + 1` for P-frames) and the keyframe request cap.
final class ScreenUDPMediaSessionTests: XCTestCase {
  private let secret = [UInt8]((0..<32).map { UInt8($0 &* 7 &+ 3) })
  private let sessionId: UInt64 = 0xA1B2_C3D4_E5F6_0718
  private let clientIP: [UInt8] = [198, 51, 100, 23]
  private let clientPort: UInt16 = 50123

  private func pair() -> (ScreenUDPTestHost, ScreenUDPMediaSession) {
    (ScreenUDPTestHost(masterSecret: secret, sessionId: sessionId),
     ScreenUDPMediaSession(masterSecret: secret, sessionId: sessionId))
  }

  func testProbeAckRoundTripIsSameSizeAndCarriesPathToken() throws {
    let (host, client) = pair()
    let probe = try XCTUnwrap(client.makeProbe(nonce: 0xABCD_EF01_2345_6789, nowUs: 1_000))
    XCTAssertEqual(probe.count, 100, "64 B inner + 36 B overhead")
    let ack = try XCTUnwrap(host.answerProbe(probe, fromIP: clientIP, port: clientPort, nowUs: 5_000))
    XCTAssertEqual(ack.count, probe.count, "never more bytes back than came in")
    XCTAssertEqual(client.receive(ack, nowUs: 2_000), .probeAck)
    let got = try XCTUnwrap(client.probeAck)
    XCTAssertEqual(got.probeNonce, 0xABCD_EF01_2345_6789)
    XCTAssertEqual(got.clientMonoUs, 1_000)
    XCTAssertEqual(got.pathToken, host.validatedProbe?.token)
    // Replaying the ack is dropped by the window.
    XCTAssertEqual(client.receive(ack, nowUs: 2_100), .dropped)
  }

  func testCleanStreamDecodesEveryFrameInOrder() throws {
    let (host, client) = pair()
    var decoded: [UInt32] = []
    for seq in UInt32(1)...60 {
      let key = seq == 1
      host.submit(frameSeq: seq, keyframe: key, envelope: screenUDPFrameBytes(seq, key ? 40_000 : 6_000))
      let now = Int64(seq) * 33_333
      for d in host.flush(nowUs: now) { _ = client.receive(d, nowUs: now + 1_000) }
      for f in client.takeDecodable(nowUs: now + 1_000) {
        XCTAssertEqual(f.envelope, screenUDPFrameBytes(f.frameSeq, f.envelope.count))
        decoded.append(f.frameSeq)
      }
    }
    XCTAssertEqual(decoded, Array(1...60))
    XCTAssertEqual(client.tracker.keyframeRequests, 0)
  }

  func testNonKeyframeAfterAGapWaitsForKeyframe() {
    let tracker = ScreenUDPDecoderReferenceTracker(reorderDeadlineUs: 30_000)
    func frame(_ seq: UInt32, _ key: Bool) -> ScreenUDPCompletedFrame {
      ScreenUDPCompletedFrame(frameSeq: seq, flags: key ? ScreenUDPWire.flagKeyframe : 0)
    }
    tracker.push(frame(2, false), nowUs: 0)
    XCTAssertTrue(tracker.drain(nowUs: 0).isEmpty, "nothing before the first keyframe")
    tracker.push(frame(3, true), nowUs: 0)
    XCTAssertEqual(tracker.drain(nowUs: 0).map(\.frameSeq), [3])
    tracker.push(frame(5, false), nowUs: 1_000)
    XCTAssertTrue(tracker.drain(nowUs: 1_000).isEmpty, "4 missing: 5 is held")
    tracker.push(frame(4, false), nowUs: 2_000)
    XCTAssertEqual(tracker.drain(nowUs: 2_000).map(\.frameSeq), [4, 5])
    tracker.push(frame(7, false), nowUs: 3_000)
    XCTAssertTrue(tracker.drain(nowUs: 10_000).isEmpty)
    XCTAssertFalse(tracker.waitingForKeyframe)
    XCTAssertTrue(tracker.drain(nowUs: 40_000).isEmpty, "6 is lost: 7 can never decode")
    XCTAssertTrue(tracker.waitingForKeyframe)
    XCTAssertTrue(tracker.keyframeRequestDue(nowUs: 40_000, rttMs: 100))
    XCTAssertFalse(tracker.keyframeRequestDue(nowUs: 200_000, rttMs: 100))
    XCTAssertTrue(tracker.keyframeRequestDue(nowUs: 290_000, rttMs: 100))
    tracker.push(frame(8, false), nowUs: 300_000)
    XCTAssertTrue(tracker.drain(nowUs: 300_000).isEmpty)
    tracker.push(frame(9, true), nowUs: 300_000)
    XCTAssertEqual(tracker.drain(nowUs: 300_000).map(\.frameSeq), [9])
    XCTAssertFalse(tracker.keyframeRequestDue(nowUs: 900_000, rttMs: 100))
  }

  /// The cutover from SSH: frame #3 decoded over TCP, #4 (a P-frame) is the
  /// first over UDP and decodes with no extra keyframe.
  func testSeededTrackerReleasesTheFirstUDPPFrame() {
    let tracker = ScreenUDPDecoderReferenceTracker()
    tracker.seed(lastDecoded: 3)
    tracker.push(ScreenUDPCompletedFrame(frameSeq: 4, flags: 0), nowUs: 0)
    tracker.push(ScreenUDPCompletedFrame(frameSeq: 3, flags: 0), nowUs: 0)
    XCTAssertEqual(tracker.drain(nowUs: 0).map(\.frameSeq), [4])
    XCTAssertEqual(tracker.discarded, 1, "a duplicate of a TCP frame is dropped")
    XCTAssertEqual(tracker.keyframeRequests, 0)
  }

  func testNacksAskJustEnoughOnlyUnder120msAndTwice() throws {
    let r = ScreenUDPReassembler()
    let env = screenUDPFrameBytes(1, 10 * ScreenUDPWire.shardStride)
    let shards = ScreenUDPSharder.packetize(frame: ScreenUDPFrameInfo(frameSeq: 1), envelope: env,
                                            fec: ScreenUDPFecParams(maxK: 10, m: 2))
    XCTAssertEqual(shards.count, 12)
    for (i, s) in shards.enumerated() where !(1...4).contains(i) && i != 11 {
      XCTAssertTrue(r.onShard(s.inner, nowUs: 0))
    }
    XCTAssertTrue(r.collectNacks(nowUs: 5_000, rttMs: 100).isEmpty, "too early")
    XCTAssertTrue(r.collectNacks(nowUs: 20_000, rttMs: 150).isEmpty, "RTT above 120 ms: no NACK")
    XCTAssertEqual(r.collectNacks(nowUs: 20_000, rttMs: 100).map(\.shardIdx), [1, 2, 3])
    XCTAssertTrue(r.collectNacks(nowUs: 40_000, rttMs: 100).isEmpty, "not again before 1.5 x RTT + 20 ms")
    XCTAssertEqual(r.collectNacks(nowUs: 190_000, rttMs: 100).map(\.shardIdx), [1, 2, 3, 4], "retry + one spare")
    XCTAssertEqual(r.collectNacks(nowUs: 400_000, rttMs: 100).map(\.shardIdx), [4], "never a third time")
    for i in [2, 3, 1] { XCTAssertTrue(r.onShard(shards[i].inner, nowUs: 50_000)) }
    let done = r.takeCompleted()
    XCTAssertEqual(done.count, 1)
    XCTAssertEqual(done.first?.envelope, env)
    XCTAssertEqual(done.first?.usedParity, true)
    XCTAssertTrue(r.onShard(shards[4].inner, nowUs: 60_000), "late duplicate is fine")
    XCTAssertTrue(r.takeCompleted().isEmpty)
    var bad = shards[0].inner
    bad[4] ^= 1  // frame_total_len
    let r2 = ScreenUDPReassembler()
    XCTAssertTrue(r2.onShard(shards[0].inner, nowUs: 0))
    XCTAssertFalse(r2.onShard(bad, nowUs: 0))
  }

  func testEveryNackGoesOutTwiceAtLeast10msApart() throws {
    let (host, client) = pair()
    client.setRttMs(40)
    let env = screenUDPFrameBytes(1, 10 * ScreenUDPWire.shardStride)
    host.submit(frameSeq: 1, keyframe: true, envelope: env)
    let grams = host.flush(nowUs: 0)
    // Lose 4 data shards of the (k <= 16, m = 2) keyframe block: 2 short.
    for (i, d) in grams.enumerated() where !(0...3).contains(i) { _ = client.receive(d, nowUs: 1_000) }
    var sends: [(Int64, [ScreenUDPNackEntry])] = []
    var now: Int64 = 1_000
    while now < 60_000 {
      if client.hasUrgentFeedback(nowUs: now), let d = client.makeFeedback(nowUs: now, sshRttMs: 40) {
        let fb = try XCTUnwrap(ScreenUDPMediaFeedback(decoding: try XCTUnwrap(host.channel.openDetailed(d).inner)))
        if !fb.nacks.isEmpty { sends.append((now, fb.nacks)) }
      }
      now += 1_000
    }
    let first = try XCTUnwrap(sends.first)
    XCTAssertEqual(first.1.count, 2, "just enough to reach k")
    let repeatSend = try XCTUnwrap(sends.dropFirst().first(where: { $0.1 == first.1 }))
    print("SCREEN_UDP_NACK first=\(first.0)us repeat=\(repeatSend.0)us nacks=\(first.1.count)")
    XCTAssertGreaterThanOrEqual(repeatSend.0 - first.0, 10_000)
  }

  /// L1 IDR storm cap: under 100% loss after a lost frame, keyframe requests
  /// stay at <= 1 per max(250 ms, 2 x RTT), i.e. <= 4 per second.
  func testKeyframeRequestsCappedUnderTotalLoss() throws {
    for rtt in [20, 100, 300] {
      let (host, client) = pair()
      client.setRttMs(rtt)
      host.submit(frameSeq: 1, keyframe: true, envelope: screenUDPFrameBytes(1, 20_000))
      for d in host.flush(nowUs: 0) { _ = client.receive(d, nowUs: 1_000) }
      XCTAssertEqual(client.takeDecodable(nowUs: 1_000).map(\.frameSeq), [1])
      // Frame 2 loses everything but one shard; then the link goes dark.
      host.submit(frameSeq: 2, keyframe: false, envelope: screenUDPFrameBytes(2, 20_000))
      _ = client.receive(host.flush(nowUs: 33_000)[0], nowUs: 34_000)
      var requestTimes: [Int64] = []
      var now: Int64 = 34_000
      let end: Int64 = 34_000 + 3_000_000
      while now < end {
        _ = client.takeDecodable(nowUs: now)
        if now % 50_000 == 0 || client.hasUrgentFeedback(nowUs: now),
           let d = client.makeFeedback(nowUs: now, sshRttMs: rtt),
           let fb = host.channel.openDetailed(d).inner.flatMap(ScreenUDPMediaFeedback.init(decoding:)),
           fb.flags & ScreenUDPMediaFeedback.keyframeRequest != 0 {
          requestTimes.append(now)
        }
        now += 1_000
      }
      var maxPerSecond = 0
      for t in requestTimes { maxPerSecond = max(maxPerSecond, requestTimes.filter { $0 >= t && $0 < t + 1_000_000 }.count) }
      let gaps = zip(requestTimes.dropFirst(), requestTimes).map { $0 - $1 }
      print("SCREEN_UDP_IDR_CAP rtt=\(rtt)ms requests=\(requestTimes.count) in 3s maxPerSecond=\(maxPerSecond) "
            + "minGapUs=\(gaps.min() ?? 0)")
      XCTAssertGreaterThan(requestTimes.count, 0, "a lost frame asks for a keyframe")
      XCTAssertLessThanOrEqual(maxPerSecond, 4)
      XCTAssertGreaterThanOrEqual(gaps.min() ?? .max, Int64(max(250, 2 * rtt)) * 1_000)
    }
  }

  // MARK: Loss simulation (L1-3 shape, client side in Swift)

  private struct SimResult {
    var frames = 0, decoded = 0, recoveryKeyframes = 0, corrupted = 0, outOfSequence = 0
    var sent = 0, dropped = 0, retransmitted = 0
  }

  private func runLossSim(loss: Double, bursty: Bool, seed: UInt64) -> SimResult {
    let frames = 900
    let frameUs: Int64 = 1_000_000 / 30
    let oneWayUs: Int64 = 50_000
    let stepUs: Int64 = 250
    let (host, client) = pair()
    client.setRttMs(100)
    var r = SimResult()
    var rng = SplitMix64(seed: seed)
    var badDown = false, badUp = false
    func drop(_ bad: inout Bool) -> Bool {
      if !bursty { return rng.unit() < loss }
      bad = bad ? rng.unit() >= 0.5 : rng.unit() < loss * 0.5 / (1 - loss)
      return bad
    }
    var toClient: [(Int64, [UInt8])] = [], toHost: [(Int64, [UInt8])] = []
    var nextFrame = 1
    var forceKey = false
    var lastDecoded: UInt32 = 0
    var lastKeyRequestUs: Int64 = .min / 2
    var nextFeedback: Int64 = 0
    let end = Int64(frames) * frameUs + 1_000_000
    var now: Int64 = 0
    while now < end {
      if host.takeKeyframeRequest(), now - lastKeyRequestUs >= 250_000 { forceKey = true; lastKeyRequestUs = now }
      if nextFrame <= frames, now >= Int64(nextFrame - 1) * frameUs {
        let periodic = (nextFrame - 1) % 120 == 0
        let key = periodic || forceKey
        if key && !periodic { r.recoveryKeyframes += 1 }
        forceKey = false
        host.submit(frameSeq: UInt32(nextFrame), keyframe: key,
                    envelope: screenUDPFrameBytes(UInt32(nextFrame), key ? 140_000 : 15_000))
        nextFrame += 1
        r.frames += 1
      }
      for d in host.poll(nowUs: now) {
        r.sent += 1
        if drop(&badDown) { r.dropped += 1; continue }
        toClient.append((now + oneWayUs, d))
      }
      var i = 0
      while i < toClient.count, toClient[i].0 <= now { _ = client.receive(toClient[i].1, nowUs: now); i += 1 }
      toClient.removeFirst(i)
      for f in client.takeDecodable(nowUs: now) {
        let key = f.flags & ScreenUDPWire.flagKeyframe != 0
        if !key && f.frameSeq != lastDecoded &+ 1 { r.outOfSequence += 1 }
        if f.envelope != screenUDPFrameBytes(f.frameSeq, f.envelope.count) { r.corrupted += 1 }
        lastDecoded = f.frameSeq
      }
      let urgent = now % 1_000 == 0 && client.hasUrgentFeedback(nowUs: now)
      if now >= nextFeedback || urgent {
        if let d = client.makeFeedback(nowUs: now, sshRttMs: 100), !drop(&badUp) { toHost.append((now + oneWayUs, d)) }
        if now >= nextFeedback { nextFeedback = now + 50_000 }
      }
      i = 0
      while i < toHost.count, toHost[i].0 <= now { host.receive(toHost[i].1); i += 1 }
      toHost.removeFirst(i)
      now += stepUs
    }
    r.decoded = Int(client.tracker.decoded)
    r.retransmitted = host.retransmitted
    return r
  }

  func testLossSim2PercentUniformAndBursty() {
    for bursty in [false, true] {
      let r = runLossSim(loss: 0.02, bursty: bursty, seed: bursty ? 22 : 21)
      print("SCREEN_UDP_LOSS_SIM loss=2% bursty=\(bursty) decoded=\(r.decoded)/\(r.frames) "
            + "recoveryKeyframes=\(r.recoveryKeyframes) corrupted=\(r.corrupted) outOfSequence=\(r.outOfSequence) "
            + "sent=\(r.sent) dropped=\(r.dropped) retransmitted=\(r.retransmitted)")
      XCTAssertEqual(r.frames, 900)
      XCTAssertGreaterThanOrEqual(Double(r.decoded), 0.995 * Double(r.frames))
      XCTAssertLessThanOrEqual(r.recoveryKeyframes, 1)
      XCTAssertEqual(r.corrupted, 0)
      XCTAssertEqual(r.outOfSequence, 0)
      XCTAssertGreaterThan(r.dropped, 0)
    }
  }

  func testLossSim5PercentUniformAndBursty() {
    for bursty in [false, true] {
      let r = runLossSim(loss: 0.05, bursty: bursty, seed: bursty ? 52 : 51)
      print("SCREEN_UDP_LOSS_SIM loss=5% bursty=\(bursty) decoded=\(r.decoded)/\(r.frames) "
            + "recoveryKeyframes=\(r.recoveryKeyframes) corrupted=\(r.corrupted) outOfSequence=\(r.outOfSequence) "
            + "sent=\(r.sent) dropped=\(r.dropped) retransmitted=\(r.retransmitted)")
      XCTAssertEqual(r.frames, 900)
      XCTAssertGreaterThanOrEqual(Double(r.decoded), 0.98 * Double(r.frames))
      XCTAssertEqual(r.corrupted, 0)
      XCTAssertEqual(r.outOfSequence, 0)
    }
  }

  func testCloseWipesKeysAndDropsTraffic() throws {
    let (host, client) = pair()
    host.submit(frameSeq: 1, keyframe: true, envelope: screenUDPFrameBytes(1, 2_000))
    let grams = host.flush(nowUs: 0)
    client.close()
    XCTAssertEqual(client.receive(grams[0], nowUs: 1), .dropped)
    XCTAssertNil(client.makeProbe(nonce: 1, nowUs: 1))
    XCTAssertNil(client.makeFeedback(nowUs: 1, sshRttMs: 10))
    XCTAssertTrue(client.isClosed)
  }
}
