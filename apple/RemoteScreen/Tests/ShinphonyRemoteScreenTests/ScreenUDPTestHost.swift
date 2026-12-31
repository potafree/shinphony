import Foundation
@testable import ShinphonyRemoteScreen

/// A minimal UDP media v1 host for the client tests, after PR-H2's
/// `shs::udp::HostSession`: probe/ack with the path token, packetize with the
/// loss-tier FEC, a token-bucket pacer (1.25 x target, 1.5 x for keyframes,
/// 8-packet burst), a 256-shard retransmit ring and NACK answers that jump
/// the queue. Only the parts the client tests need; the real host is C++.
final class ScreenUDPTestHost {
  struct Queued {
    var type: ScreenUDPPacketType
    var inner: [UInt8]
    var keyframe: Bool
  }

  let channel: ScreenUDPSecureChannel
  let keys: ScreenUDPSessionKeys
  var targetBps: Double = 10_000_000
  private(set) var lossEwma = 0.0
  private var queue: [Queued] = []
  private var ring: [ScreenUDPShardPacket] = []
  private var ringNext = 0
  private var tokens = Double(8 * ScreenUDPWire.maxDatagram)
  private var packetTokens = 8.0
  private var lastUs: Int64?
  private(set) var keyframeAsked = false
  private(set) var retransmitted = 0
  private(set) var feedbacks: [ScreenUDPMediaFeedback] = []
  /// Shards per pacer pop, for the burst bound.
  private(set) var validatedProbe: (nonce: UInt64, token: UInt32)?

  init(masterSecret: [UInt8], sessionId: UInt64) {
    keys = ScreenUDPSessionKeys(masterSecret: masterSecret, sessionId: sessionId)
    channel = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId, side: .host)
  }

  /// PROBE_REQ in, PROBE_ACK out (same size: no amplification).
  func answerProbe(_ datagram: [UInt8], fromIP ip: [UInt8], port: UInt16, nowUs: Int64) -> [UInt8]? {
    guard case let .ok(header, inner) = channel.openDetailed(datagram), header.type == .probeReq,
          let req = ScreenUDPProbeReq(decoding: inner) else { return nil }
    let token = ScreenUDPCrypto.pathToken(tokenKey: keys.token, ip: ip, port: port, probeNonce: req.probeNonce)
    validatedProbe = (req.probeNonce, token)
    if header.generation != channel.generation { channel.generation = header.generation }
    let ack = ScreenUDPProbeAck(probeNonce: req.probeNonce, clientMonoUs: req.clientMonoUs,
                                hostMonoUs: UInt64(nowUs), pathToken: token)
    return channel.seal(.probeAck, inner: ack.encoded())
  }

  func submit(frameSeq: UInt32, keyframe: Bool, envelope: [UInt8], formatEpoch: UInt16 = 1, regionEpoch: UInt16 = 0,
              flags extra: UInt8 = 0) {
    let flags = (keyframe ? ScreenUDPWire.flagKeyframe : 0) | extra
    let info = ScreenUDPFrameInfo(frameSeq: frameSeq, captureDelta100us: 0, formatEpoch: formatEpoch,
                                  regionEpoch: regionEpoch, flags: flags)
    for p in ScreenUDPSharder.packetize(frame: info, envelope: envelope,
                                        fec: ScreenUDPSharder.scheduleFec(loss: lossEwma, keyframe: keyframe)) {
      if p.type == .videoShard { store(p) }
      queue.append(Queued(type: p.type, inner: p.inner, keyframe: keyframe))
    }
  }

  /// Every datagram the pacer lets out at nowUs, sealed and stamped.
  func poll(nowUs: Int64) -> [[UInt8]] {
    refill(nowUs)
    var out: [[UInt8]] = []
    while let head = queue.first {
      let size = Double(head.inner.count + ScreenUDPWire.overhead)
      guard tokens + 1e-9 >= size, packetTokens + 1e-9 >= 1 else { break }
      tokens -= size
      packetTokens -= 1
      var inner = head.inner
      queue.removeFirst()
      ScreenUDPVideoShardHeader.stampSendMicros(&inner, micros: UInt32(truncatingIfNeeded: nowUs))
      if let d = channel.seal(head.type, inner: inner) { out.append(d) }
    }
    return out
  }

  /// Sends everything queued at once (no pacing).
  func flush(nowUs: Int64) -> [[UInt8]] {
    let all = queue
    queue.removeAll()
    return all.compactMap { q in
      var inner = q.inner
      ScreenUDPVideoShardHeader.stampSendMicros(&inner, micros: UInt32(truncatingIfNeeded: nowUs))
      return channel.seal(q.type, inner: inner)
    }
  }

  func receive(_ datagram: [UInt8]) {
    guard case let .ok(header, inner) = channel.openDetailed(datagram), header.type == .mediaFeedback,
          let fb = ScreenUDPMediaFeedback(decoding: inner) else { return }
    feedbacks.append(fb)
    lossEwma = 0.1 * min(1, Double(fb.lossQ16) / 65535) + 0.9 * lossEwma
    if fb.flags & ScreenUDPMediaFeedback.keyframeRequest != 0 { keyframeAsked = true }
    for nack in fb.nacks.reversed() {
      guard let p = ring.first(where: {
        $0.header.frameSeq == nack.frameSeq && $0.header.blockIdx == nack.blockIdx && $0.header.shardIdx == nack.shardIdx
      }) else { continue }
      queue.insert(Queued(type: p.type, inner: p.inner, keyframe: false), at: 0)
      retransmitted += 1
    }
  }

  func takeKeyframeRequest() -> Bool {
    defer { keyframeAsked = false }
    return keyframeAsked
  }

  private func store(_ p: ScreenUDPShardPacket) {
    if ring.count < 256 { ring.append(p) } else { ring[ringNext] = p }
    ringNext = (ringNext + 1) % 256
  }

  private func refill(_ nowUs: Int64) {
    guard let last = lastUs, nowUs > last else { lastUs = lastUs ?? nowUs; return }
    let dt = Double(nowUs - last) / 1e6
    lastUs = nowUs
    let factor = (queue.first?.keyframe ?? false) ? 1.5 : 1.25
    let rate = factor * targetBps / 8
    tokens = min(Double(8 * ScreenUDPWire.maxDatagram), tokens + rate * dt)
    packetTokens = min(8, packetTokens + rate * dt / Double(ScreenUDPWire.maxDatagram))
  }
}

/// Frame content that depends only on the frame number, so a corrupted
/// rebuild is caught.
func screenUDPFrameBytes(_ seq: UInt32, _ count: Int) -> [UInt8] {
  var rng = SplitMix64(seed: 0xF00D_0000 &+ UInt64(seq))
  var out = [UInt8](repeating: 0, count: count)
  var i = 0
  while i < count {
    var v = rng.next()
    for _ in 0..<8 where i < count {
      out[i] = UInt8(truncatingIfNeeded: v)
      v >>= 8
      i += 1
    }
  }
  return out
}
