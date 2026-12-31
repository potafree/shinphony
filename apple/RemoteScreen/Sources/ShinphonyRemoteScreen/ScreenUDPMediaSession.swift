import Foundation

/// Packets lost per feedback interval (PR-H2 `LossMeter`), from the gaps in
/// the authenticated packet sequence.
struct ScreenUDPLossMeter {
  private var highest: UInt64 = 0, intervalStart: UInt64 = 0, received: UInt64 = 0
  private var any = false

  mutating func onPacket(_ seq: UInt64) {
    if !any { any = true; intervalStart = seq &- 1; highest = seq }
    if seq > highest { highest = seq }
    received += 1
  }

  /// Loss since the previous call, 0...1; starts a new interval.
  mutating func take() -> Double {
    guard any else { return 0 }
    let expected = highest &- intervalStart
    var loss = 0.0
    if expected > 0 && received < expected { loss = 1 - Double(received) / Double(expected) }
    intervalStart = highest
    received = 0
    return loss
  }
}

/// The client end of one UDP media v1 session, without sockets (#939, PR-A2),
/// PR-H2's `shs::udp::ClientSession`: callers move datagrams and pass the
/// time (µs, any monotonic origin). Probe, receive shards, rebuild frames
/// (Cauchy RS + NACK), release them in decodable order, build MEDIA_FEEDBACK.
/// Not thread-safe: one queue owns it.
public final class ScreenUDPMediaSession {
  public enum Event: Equatable, Sendable { case dropped, probeAck, shard, heartbeat }

  private static let rxWindowUs: Int64 = 500_000
  /// Feedback is not acknowledged, so every NACK goes out a second time in a
  /// later feedback, at least 10 ms after the first, while still missing.
  private static let repeatNackUs: Int64 = 10_000

  private var keys: ScreenUDPSessionKeys
  private let channel: ScreenUDPSecureChannel
  public private(set) var probeAck: ScreenUDPProbeAck?
  public let reassembler = ScreenUDPReassembler()
  public let tracker = ScreenUDPDecoderReferenceTracker()
  private var loss = ScreenUDPLossMeter()
  private var pendingNacks: [ScreenUDPNackEntry] = []
  private var repeatNacks: [(ScreenUDPNackEntry, Int64)] = []
  public private(set) var rttMs = 100
  private var haveShard = false
  private var lastShardSendMicros: UInt32 = 0
  private var lastShardArrivalUs: Int64 = 0
  private var rxLog: [(Int64, Int)] = []
  private var rxLogHead = 0
  public private(set) var lostFrames: UInt64 = 0
  public private(set) var forged: UInt64 = 0
  public private(set) var lastComplete: UInt32 = 0
  public private(set) var isClosed = false
  /// Datagrams accepted (authentic, fresh) and their bytes.
  public private(set) var receivedDatagrams: UInt64 = 0
  public private(set) var receivedBytes: UInt64 = 0

  public let sessionId: UInt64

  public init<S: Collection>(masterSecret: S, sessionId: UInt64) where S.Element == UInt8 {
    self.sessionId = sessionId
    keys = ScreenUDPSessionKeys(masterSecret: masterSecret, sessionId: sessionId)
    channel = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId, side: .client)
    setRttMs(rttMs)
  }

  /// The path generation (incremented per roam / re-probe).
  public var generation: UInt16 {
    get { channel.generation }
    set { channel.generation = newValue }
  }

  /// Highest packet sequence received.
  public var highestReceived: UInt64 { channel.highestReceived }

  /// With NACKs: room for a request, one retry after 1.5 x RTT + 20 ms and
  /// its answer. Without: min(30 ms, RTT / 2 + 8 ms).
  private var expireUs: Int64 {
    if rttMs <= 120 { return 3_000 * Int64(rttMs) + 60_000 }
    return min(30_000, 500 * Int64(rttMs) + 8_000)
  }

  /// Round trip from SSH Ping/Pong; sets the NACK gate and the deadlines.
  public func setRttMs(_ ms: Int) {
    rttMs = max(1, ms)
    tracker.setReorderDeadline(expireUs)
  }

  /// The SSH stream decoded frame `seq`: UDP continues from it (no keyframe).
  public func seedDecoded(frameSeq: UInt32) { tracker.seed(lastDecoded: frameSeq) }

  public func makeProbe(nonce: UInt64, nowUs: Int64) -> [UInt8]? {
    guard !isClosed else { return nil }
    return channel.seal(.probeReq, inner: ScreenUDPProbeReq(probeNonce: nonce, clientMonoUs: UInt64(bitPattern: nowUs))
      .encoded())
  }

  public func makeHeartbeat(nowUs: Int64, echoedPeerMonoUs: UInt64 = 0) -> [UInt8]? {
    guard !isClosed else { return nil }
    return channel.seal(.heartbeat, inner: ScreenUDPHeartbeat(senderMonoUs: UInt64(bitPattern: nowUs),
                                                              echoedPeerMonoUs: echoedPeerMonoUs).encoded())
  }

  /// One datagram from the network. Forged, replayed or foreign datagrams
  /// are dropped silently (an off-path attacker cannot force a fallback).
  public func receive(_ datagram: [UInt8], nowUs: Int64) -> Event {
    guard !isClosed else { return .dropped }
    let opened = channel.openDetailed(datagram)
    guard case let .ok(header, inner) = opened else {
      if opened.result == .forged { forged += 1 }
      return .dropped
    }
    loss.onPacket(header.seq)
    rxLog.append((nowUs, datagram.count))
    receivedDatagrams += 1
    receivedBytes += UInt64(datagram.count)
    switch header.type {
    case .probeAck:
      guard let ack = ScreenUDPProbeAck(decoding: inner) else { return .dropped }
      probeAck = ack
      return .probeAck
    case .videoShard, .fecShard:
      guard let sh = ScreenUDPVideoShardHeader(decoding: inner), reassembler.onShard(inner, nowUs: nowUs) else {
        return .dropped
      }
      haveShard = true
      lastShardSendMicros = sh.sendMicros
      lastShardArrivalUs = nowUs
      return .shard
    case .heartbeat:
      return ScreenUDPHeartbeat(decoding: inner) != nil ? .heartbeat : .dropped
    default:
      return .dropped
    }
  }

  private func collect(nowUs: Int64) {
    for f in reassembler.takeCompleted() {
      if Int32(bitPattern: f.frameSeq &- lastComplete) > 0 { lastComplete = f.frameSeq }
      tracker.push(f, nowUs: nowUs)
    }
    for seq in reassembler.expire(nowUs: nowUs, deadlineUs: expireUs) {
      tracker.markLost(seq)
      lostFrames += 1
    }
  }

  /// Frames ready for the decoder, in an order it can use.
  public func takeDecodable(nowUs: Int64) -> [ScreenUDPCompletedFrame] {
    guard !isClosed else { return [] }
    collect(nowUs: nowUs)
    let reassembler = self.reassembler
    return tracker.drain(nowUs: nowUs) { reassembler.inProgress($0) }
  }

  /// Whether NACKs are waiting to go out right away.
  public func hasUrgentFeedback(nowUs: Int64) -> Bool {
    guard !isClosed else { return false }
    for (e, sent) in repeatNacks where nowUs - sent >= Self.repeatNackUs && reassembler.stillMissing(e) { return true }
    let room = ScreenUDPWire.maxNacks - min(ScreenUDPWire.maxNacks, pendingNacks.count)
    pendingNacks += reassembler.collectNacks(nowUs: nowUs, rttMs: rttMs, max: room)
    return !pendingNacks.isEmpty
  }

  /// The feedback fields (also mirrored over SSH as TcpMediaFeedback).
  public private(set) var lastFeedback: ScreenUDPMediaFeedback?

  /// A MEDIA_FEEDBACK datagram with the pending NACKs (and a keyframe
  /// request when the tracker wants one).
  public func makeFeedback(nowUs: Int64, sshRttMs: Int) -> [UInt8]? {
    guard !isClosed else { return nil }
    if sshRttMs > 0 { setRttMs(sshRttMs) }
    collect(nowUs: nowUs)
    _ = hasUrgentFeedback(nowUs: nowUs)
    var f = ScreenUDPMediaFeedback()
    f.lastDecodedFrameSeq = tracker.lastDecoded
    f.lastCompleteFrameSeq = lastComplete
    while rxLogHead < rxLog.count && rxLog[rxLogHead].0 < nowUs - Self.rxWindowUs { rxLogHead += 1 }
    if rxLogHead > 4096 { rxLog.removeFirst(rxLogHead); rxLogHead = 0 }
    let bytes = rxLog[rxLogHead...].reduce(0) { $0 + $1.1 }
    f.receivedKbps = UInt32(clamping: Int64(bytes) * 8 * 1_000_000 / Self.rxWindowUs / 1_000)
    f.owdUs = haveShard ? Int32(bitPattern: UInt32(truncatingIfNeeded: lastShardArrivalUs) &- lastShardSendMicros) : 0
    f.lossQ16 = UInt16(min(1, max(0, loss.take())) * 65535 + 0.5)
    f.sshRttMs = UInt16(clamping: max(0, sshRttMs))
    f.ackSeq = UInt32(truncatingIfNeeded: channel.highestReceived)
    if tracker.keyframeRequestDue(nowUs: nowUs, rttMs: rttMs) { f.flags |= ScreenUDPMediaFeedback.keyframeRequest }
    var keep: [(ScreenUDPNackEntry, Int64)] = []
    for (e, sent) in repeatNacks where reassembler.stillMissing(e) {
      if nowUs - sent >= Self.repeatNackUs && f.nacks.count < ScreenUDPWire.maxNacks {
        f.nacks.append(e)
      } else {
        keep.append((e, sent))
      }
    }
    repeatNacks = keep
    let n = min(ScreenUDPWire.maxNacks - f.nacks.count, pendingNacks.count)
    for e in pendingNacks.prefix(n) {
      f.nacks.append(e)
      repeatNacks.append((e, nowUs))
    }
    pendingNacks.removeFirst(n)
    lastFeedback = f
    return channel.seal(.mediaFeedback, inner: f.encoded())
  }

  /// Zeroes the keys; everything fails afterwards (pause, teardown, fallback).
  public func close() {
    guard !isClosed else { return }
    isClosed = true
    channel.wipe()
    keys.wipe()
    pendingNacks.removeAll()
    repeatNacks.removeAll()
  }

  deinit { close() }
}
