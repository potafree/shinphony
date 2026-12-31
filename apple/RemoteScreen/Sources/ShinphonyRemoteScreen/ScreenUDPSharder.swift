import Foundation

// Frames to shards and back (#939, PR-A2), PR-H2's udp_sharder.h.
//
// Sender: a frame envelope is cut into 1140-byte data shards (the last one
// shorter), grouped into FEC blocks of at most k data shards, and each block
// gets m Cauchy RS parity shards. k and m follow the loss tier. (The client
// never sends video; packetize is here for the tests and parity checks.)
//
// Receiver: shards are collected per block; a block is rebuilt as soon as k
// of its shards arrived, a frame is complete when all of its blocks are. The
// NACK selector asks for just enough missing data shards to reach k (again,
// once, if the first request goes unanswered for 1.5 x RTT + 20 ms), and only
// when the round trip is at most 120 ms. The decoder reference tracker
// releases a non-keyframe only when it directly follows the last decoded frame.

public struct ScreenUDPFecParams: Equatable, Sendable {
  public var maxK: Int
  public var m: Int
  public init(maxK: Int = 16, m: Int = 1) { self.maxK = maxK; self.m = m }
}

public struct ScreenUDPFrameInfo: Equatable, Sendable {
  public var frameSeq: UInt32
  public var captureDelta100us: UInt16
  public var formatEpoch: UInt16
  public var regionEpoch: UInt16
  public var flags: UInt8
  public init(frameSeq: UInt32, captureDelta100us: UInt16 = 0, formatEpoch: UInt16 = 0, regionEpoch: UInt16 = 0,
              flags: UInt8 = 0) {
    self.frameSeq = frameSeq; self.captureDelta100us = captureDelta100us; self.formatEpoch = formatEpoch
    self.regionEpoch = regionEpoch; self.flags = flags
  }
}

/// One inner payload: the shard header (sendMicros 0 until stamped) and the shard bytes.
public struct ScreenUDPShardPacket: Equatable, Sendable {
  public var type: ScreenUDPPacketType
  public var header: ScreenUDPVideoShardHeader
  public var inner: [UInt8]
}

public enum ScreenUDPSharder {
  /// Loss tiers (loss as a fraction):
  ///   0  loss < 0.3%           P: k <= 16, m = 1   keyframe: k <= 16, m = 2
  ///   1  0.3% <= loss <= 2.5%  P: k <= 15, m = 3   keyframe: k <= 12, m = 4
  ///   2  loss > 2.5%           P: k <= 10, m = 4   keyframe: k <= 8,  m = 4
  public static func fecTier(loss: Double) -> Int {
    if loss < 0.003 { return 0 }
    if loss <= 0.025 { return 1 }
    return 2
  }

  public static func scheduleFec(loss: Double, keyframe: Bool) -> ScreenUDPFecParams {
    switch fecTier(loss: loss) {
    case 0: return keyframe ? ScreenUDPFecParams(maxK: 16, m: 2) : ScreenUDPFecParams(maxK: 16, m: 1)
    case 1: return keyframe ? ScreenUDPFecParams(maxK: 12, m: 4) : ScreenUDPFecParams(maxK: 15, m: 3)
    default: return keyframe ? ScreenUDPFecParams(maxK: 8, m: 4) : ScreenUDPFecParams(maxK: 10, m: 4)
    }
  }

  static func blockStart(_ n: Int, _ blocks: Int, _ b: Int) -> Int { b * (n / blocks) + min(b, n % blocks) }
  static func blockSize(_ n: Int, _ blocks: Int, _ b: Int) -> Int { n / blocks + (b < n % blocks ? 1 : 0) }
  static func dataShards(_ len: Int) -> Int { (len + ScreenUDPWire.shardStride - 1) / ScreenUDPWire.shardStride }

  /// Data shards per block, as even as possible; raises maxK (up to 32)
  /// when the frame would need more than 255 blocks.
  public static func planBlocks(dataShards n: Int, maxK: Int) -> [Int] {
    guard n > 0 else { return [] }
    var k = max(1, min(maxK, ScreenUDPFEC.maxDataShards))
    if (n + k - 1) / k > 255 { k = (n + 254) / 255 }
    guard k <= ScreenUDPFEC.maxDataShards else { return [] }
    let blocks = (n + k - 1) / k
    return (0..<blocks).map { blockSize(n, blocks, $0) }
  }

  /// All shards of a frame, block by block: k data shards then m parity shards.
  public static func packetize(frame: ScreenUDPFrameInfo, envelope: [UInt8],
                               fec: ScreenUDPFecParams) -> [ScreenUDPShardPacket] {
    guard !envelope.isEmpty, envelope.count <= Int(UInt32.max) else { return [] }
    let n = dataShards(envelope.count)
    let plan = planBlocks(dataShards: n, maxK: fec.maxK)
    guard !plan.isEmpty else { return [] }
    let blocks = plan.count
    let m = max(0, min(fec.m, ScreenUDPFEC.maxParityShards))
    let stride = ScreenUDPWire.shardStride
    var out: [ScreenUDPShardPacket] = []
    out.reserveCapacity(n + blocks * m)
    var h = ScreenUDPVideoShardHeader(frameSeq: frame.frameSeq, frameTotalLen: UInt32(envelope.count),
                                      captureDelta100us: frame.captureDelta100us, formatEpoch: frame.formatEpoch,
                                      regionEpoch: frame.regionEpoch, flags: frame.flags, totalBlocks: UInt8(blocks))
    for b in 0..<blocks {
      let k = plan[b]
      let start = blockStart(n, blocks, b)
      h.blockIdx = UInt8(b); h.blockK = UInt8(k); h.blockM = UInt8(m)
      var data: [[UInt8]] = []
      var shardLen = 0
      for i in 0..<k {
        let off = (start + i) * stride
        let chunk = Array(envelope[off..<min(envelope.count, off + stride)])
        shardLen = max(shardLen, chunk.count)
        h.shardIdx = UInt8(i)
        out.append(ScreenUDPShardPacket(type: .videoShard, header: h, inner: h.encoded() + chunk))
        data.append(chunk)
      }
      guard m > 0, let parity = ScreenUDPFEC.encode(k: k, m: m, data: data, length: shardLen) else { continue }
      for j in 0..<m {
        h.shardIdx = UInt8(k + j)
        out.append(ScreenUDPShardPacket(type: .fecShard, header: h, inner: h.encoded() + parity[j]))
      }
    }
    return out
  }
}

/// A reassembled frame.
public struct ScreenUDPCompletedFrame: Equatable, Sendable {
  public var frameSeq: UInt32
  public var flags: UInt8
  public var formatEpoch: UInt16
  public var regionEpoch: UInt16
  public var envelope: [UInt8]
  /// sendMicros of the newest shard received, and when it arrived.
  public var lastSendMicros: UInt32
  public var lastArrivalUs: Int64
  public var completedUs: Int64
  /// A data shard was rebuilt by FEC.
  public var usedParity: Bool

  public init(frameSeq: UInt32, flags: UInt8, formatEpoch: UInt16 = 0, regionEpoch: UInt16 = 0,
              envelope: [UInt8] = [], lastSendMicros: UInt32 = 0, lastArrivalUs: Int64 = 0, completedUs: Int64 = 0,
              usedParity: Bool = false) {
    self.frameSeq = frameSeq; self.flags = flags; self.formatEpoch = formatEpoch; self.regionEpoch = regionEpoch
    self.envelope = envelope; self.lastSendMicros = lastSendMicros; self.lastArrivalUs = lastArrivalUs
    self.completedUs = completedUs; self.usedParity = usedParity
  }

  public var isKeyframe: Bool { flags & ScreenUDPWire.flagKeyframe != 0 }
}

@inline(__always) private func serialAfter(_ a: UInt32, _ b: UInt32) -> Bool { Int32(bitPattern: a &- b) > 0 }

/// Shards to frames (PR-H2 `Reassembler`). Not thread-safe.
public final class ScreenUDPReassembler {
  private static let maxNacksPerShard: UInt8 = 2

  private struct Block {
    var k = 0, m = -1
    var shardLen = 0
    var shards: [[UInt8]?] = []  // k + 12 slots, nil = missing
    var nackCount: [UInt8] = []
    var lastNackUs: [Int64] = []
    var rounds = 0
    var extraAsked = false
    var received = 0
    var done = false
    var lastArrivalUs: Int64 = 0
  }

  private struct Frame {
    var first: ScreenUDPVideoShardHeader
    var blocks: [Block]
    var blocksDone = 0
    var firstArrivalUs: Int64
    var lastArrivalUs: Int64
    var lastSendMicros: UInt32 = 0
    var usedParity = false
  }

  private let maxSpan: UInt32
  private var frames: [UInt32: Frame] = [:]
  /// Recently completed (true) or expired (false) frames.
  private var finished: [UInt32: Bool] = [:]
  private var completed: [ScreenUDPCompletedFrame] = []
  public private(set) var newestFrame: UInt32 = 0
  private var newestPosFrame: UInt32 = 0
  private var newestPosBlock = -1
  public private(set) var fecRecoveredBlocks: UInt64 = 0

  /// Shards of frames more than maxSpan frames behind the newest are dropped.
  public init(maxSpan: UInt32 = 256) { self.maxSpan = maxSpan }

  /// Feeds one VIDEO_SHARD or FEC_SHARD inner payload. False when it is
  /// malformed or inconsistent with the frame's earlier shards.
  @discardableResult
  public func onShard(_ inner: [UInt8], nowUs: Int64) -> Bool {
    guard let h = ScreenUDPVideoShardHeader(decoding: inner) else { return false }
    let seq = h.frameSeq
    if newestFrame != 0 && Int32(bitPattern: newestFrame &- seq) > Int32(bitPattern: maxSpan) { return false }
    if finished[seq] != nil { return true }  // late duplicate or retransmission
    let total = Int(h.frameTotalLen)
    let n = ScreenUDPSharder.dataShards(total)
    let stride = ScreenUDPWire.shardStride
    if frames[seq] == nil {
      let blocks = Int(h.totalBlocks)
      guard n >= blocks else { return false }
      var f = Frame(first: h, blocks: [], firstArrivalUs: nowUs, lastArrivalUs: nowUs)
      for b in 0..<blocks {
        var blk = Block()
        blk.k = ScreenUDPSharder.blockSize(n, blocks, b)
        let start = ScreenUDPSharder.blockStart(n, blocks, b)
        for i in 0..<blk.k { blk.shardLen = max(blk.shardLen, min(stride, total - (start + i) * stride)) }
        blk.shards = Array(repeating: nil, count: blk.k + ScreenUDPFEC.maxParityShards)
        blk.nackCount = Array(repeating: 0, count: blk.k)
        blk.lastNackUs = Array(repeating: 0, count: blk.k)
        f.blocks.append(blk)
      }
      frames[seq] = f
      if newestFrame == 0 || serialAfter(seq, newestFrame) { newestFrame = seq }
    }
    // Out of the dictionary while it changes, so its arrays are not copied.
    guard var f = frames.removeValue(forKey: seq) else { return false }
    var finishedNow = false
    defer { if !finishedNow { frames[seq] = f } }
    guard h.frameTotalLen == f.first.frameTotalLen, h.totalBlocks == f.first.totalBlocks, h.flags == f.first.flags,
          h.formatEpoch == f.first.formatEpoch, h.regionEpoch == f.first.regionEpoch else { return false }
    let bi = Int(h.blockIdx)
    guard Int(h.blockK) == f.blocks[bi].k else { return false }
    if f.blocks[bi].m < 0 { f.blocks[bi].m = Int(h.blockM) }
    guard Int(h.blockM) == f.blocks[bi].m else { return false }
    if f.blocks[bi].done { return true }
    let payload = inner.count - ScreenUDPWire.shardHeaderSize
    let si = Int(h.shardIdx)
    if si >= f.blocks[bi].k {
      guard payload == f.blocks[bi].shardLen else { return false }
    } else {
      let start = ScreenUDPSharder.blockStart(n, Int(h.totalBlocks), bi)
      guard payload == min(stride, total - (start + si) * stride) else { return false }
    }
    if f.blocks[bi].shards[si] != nil { return true }  // duplicate
    var slot = Array(inner[ScreenUDPWire.shardHeaderSize...])
    if slot.count < f.blocks[bi].shardLen { slot += [UInt8](repeating: 0, count: f.blocks[bi].shardLen - slot.count) }
    f.blocks[bi].shards[si] = slot
    f.blocks[bi].received += 1
    f.blocks[bi].lastArrivalUs = nowUs
    f.lastArrivalUs = nowUs
    f.lastSendMicros = h.sendMicros
    // Shards leave block by block, so a later position means earlier blocks
    // have had all their shards sent.
    if serialAfter(seq, newestPosFrame) || (seq == newestPosFrame && bi > newestPosBlock) || newestPosBlock < 0 {
      newestPosFrame = seq
      newestPosBlock = bi
    }
    if f.blocks[bi].received >= f.blocks[bi].k {
      var blk = f.blocks[bi]
      if (0..<blk.k).contains(where: { blk.shards[$0] == nil }) {
        let count = blk.k + blk.m
        let present = (0..<count).map { blk.shards[$0] != nil }
        var buffers = (0..<count).map { blk.shards[$0] ?? [UInt8](repeating: 0, count: blk.shardLen) }
        guard ScreenUDPFEC.decode(k: blk.k, m: blk.m, shards: &buffers, present: present, length: blk.shardLen) else {
          return false
        }
        for i in 0..<blk.k { blk.shards[i] = buffers[i] }
        f.usedParity = true
        fecRecoveredBlocks += 1
      }
      blk.done = true
      f.blocks[bi] = blk
      f.blocksDone += 1
      if f.blocksDone == f.blocks.count {
        finish(seq, f, nowUs: nowUs)
        finishedNow = true
      }
    }
    return true
  }

  private func finish(_ seq: UInt32, _ f: Frame, nowUs: Int64) {
    let total = Int(f.first.frameTotalLen)
    let n = ScreenUDPSharder.dataShards(total)
    let stride = ScreenUDPWire.shardStride
    var envelope: [UInt8] = []
    envelope.reserveCapacity(total)
    for (b, blk) in f.blocks.enumerated() {
      let start = ScreenUDPSharder.blockStart(n, f.blocks.count, b)
      for i in 0..<blk.k {
        let want = min(stride, total - (start + i) * stride)
        envelope.append(contentsOf: (blk.shards[i] ?? []).prefix(want))
      }
    }
    completed.append(ScreenUDPCompletedFrame(
      frameSeq: seq, flags: f.first.flags, formatEpoch: f.first.formatEpoch, regionEpoch: f.first.regionEpoch,
      envelope: envelope, lastSendMicros: f.lastSendMicros, lastArrivalUs: f.lastArrivalUs, completedUs: nowUs,
      usedParity: f.usedParity))
    finished[seq] = true
    forgetOldFinished()
  }

  private func forgetOldFinished() {
    for key in finished.keys where Int32(bitPattern: newestFrame &- key) > Int32(bitPattern: maxSpan) {
      finished[key] = nil
    }
  }

  public func takeCompleted() -> [ScreenUDPCompletedFrame] {
    defer { completed.removeAll() }
    return completed
  }

  /// Missing data shards to request: for each block that can no longer reach
  /// k on its own (a later block or frame arrived, or nothing came for
  /// 12 ms), just enough to reach k. A shard is asked for again only when the
  /// first request went unanswered for 1.5 x RTT + 20 ms, and at most twice;
  /// that retry round asks for one spare shard. None when rttMs > 120.
  public func collectNacks(nowUs: Int64, rttMs: Int, max: Int = ScreenUDPWire.maxNacks) -> [ScreenUDPNackEntry] {
    var out: [ScreenUDPNackEntry] = []
    if rttMs > 120 { return out }
    let retryUs = 1_500 * Int64(rttMs) + 20_000
    for seq in frames.keys.sorted(by: { serialAfter($1, $0) }) {
      guard var f = frames.removeValue(forKey: seq) else { continue }
      for b in 0..<f.blocks.count where out.count < max {
        var blk = f.blocks[b]
        if blk.done { continue }
        let passed = serialAfter(newestPosFrame, seq) || (newestPosFrame == seq && newestPosBlock > b)
        let last = blk.received > 0 ? blk.lastArrivalUs : f.lastArrivalUs
        if !passed && nowUs - last < 12_000 { continue }
        var outstanding = 0
        for i in 0..<blk.k where blk.shards[i] == nil && blk.nackCount[i] > 0 && nowUs - blk.lastNackUs[i] < retryUs {
          outstanding += 1
        }
        var need = blk.k - blk.received - outstanding
        if need > 0 && blk.rounds > 0 && !blk.extraAsked {
          need += 1
          blk.extraAsked = true
        }
        if need > 0 { blk.rounds += 1 }
        var i = 0
        while i < blk.k && need > 0 && out.count < max {
          defer { i += 1 }
          if blk.shards[i] != nil || blk.nackCount[i] >= Self.maxNacksPerShard { continue }
          if blk.nackCount[i] > 0 && nowUs - blk.lastNackUs[i] < retryUs { continue }
          blk.nackCount[i] += 1
          blk.lastNackUs[i] = nowUs
          out.append(ScreenUDPNackEntry(frameSeq: seq, blockIdx: UInt8(b), shardIdx: UInt8(i)))
          need -= 1
        }
        f.blocks[b] = blk
      }
      frames[seq] = f
      if out.count >= max { break }
    }
    return out
  }

  /// True while the frame is incomplete and this data shard has not arrived.
  public func stillMissing(_ e: ScreenUDPNackEntry) -> Bool {
    guard let f = frames[e.frameSeq], Int(e.blockIdx) < f.blocks.count else { return false }
    let blk = f.blocks[Int(e.blockIdx)]
    return !blk.done && Int(e.shardIdx) < blk.k && blk.shards[Int(e.shardIdx)] == nil
  }

  /// Drops incomplete frames that received nothing for deadlineUs and
  /// returns their sequence numbers, oldest first.
  public func expire(nowUs: Int64, deadlineUs: Int64) -> [UInt32] {
    var out: [UInt32] = []
    for (seq, f) in frames where nowUs - f.lastArrivalUs >= deadlineUs { out.append(seq) }
    out.sort { serialAfter($1, $0) }
    for seq in out {
      frames[seq] = nil
      finished[seq] = false
    }
    return out
  }

  /// True while some but not all of a frame's shards have arrived.
  public func inProgress(_ frameSeq: UInt32) -> Bool { frames[frameSeq] != nil }
}

/// The decoder reference chain guard (PR-H2 `SequenceGate`): completed frames
/// go in; frames come out only in an order the decoder can use: a keyframe
/// newer than the last decoded frame, or the frame right after it
/// (`N == lastDecoded + 1`). Once a frame is lost it waits for a keyframe and
/// asks for one at most every max(250 ms, 2 x RTT), so total loss costs at
/// most 4 keyframe requests per second. Not thread-safe.
public final class ScreenUDPDecoderReferenceTracker {
  private static let maxPending = 256

  private struct Pending {
    var frame: ScreenUDPCompletedFrame
    var sinceUs: Int64
  }

  private var pending: [UInt32: Pending] = [:]
  private var lost: Set<UInt32> = []
  private var deadlineUs: Int64
  public private(set) var lastDecoded: UInt32 = 0
  private var started = false
  /// Nothing decoded yet: the first frame must be a keyframe.
  public private(set) var waitingForKeyframe = true
  private var lastRequestUs = Int64.min / 2
  public private(set) var decoded: UInt64 = 0
  public private(set) var discarded: UInt64 = 0
  public private(set) var keyframeRequests: UInt64 = 0

  /// Frames waiting longer than reorderDeadlineUs for their predecessor give it up.
  public init(reorderDeadlineUs: Int64 = 250_000) { deadlineUs = reorderDeadlineUs }

  public func setReorderDeadline(_ us: Int64) { deadlineUs = us }

  /// The handoff from SSH (spec §5.2): frame `lastDecoded` was decoded off the
  /// TCP stream, so the next UDP P-frame continues the chain with no keyframe.
  /// (A client-side addition; PR-H2's gate always starts waiting.)
  public func seed(lastDecoded seq: UInt32) {
    lastDecoded = seq
    started = true
    waitingForKeyframe = false
    for key in pending.keys where !serialAfter(key, seq) {
      pending[key] = nil
      discarded += 1
    }
    lost = lost.filter { serialAfter($0, seq) }
  }

  public func push(_ f: ScreenUDPCompletedFrame, nowUs: Int64) {
    let seq = f.frameSeq
    if started && !serialAfter(seq, lastDecoded) {
      discarded += 1
      return
    }
    if pending[seq] != nil { return }
    pending[seq] = Pending(frame: f, sinceUs: nowUs)
  }

  public func markLost(_ frameSeq: UInt32) {
    if !started || serialAfter(frameSeq, lastDecoded) { lost.insert(frameSeq) }
  }

  /// Frames to decode now, in order. inProgress says whether a missing frame
  /// is still being reassembled; such a frame is not given up on the reorder
  /// deadline (the reassembler expires it instead).
  public func drain(nowUs: Int64, inProgress: ((UInt32) -> Bool)? = nil) -> [ScreenUDPCompletedFrame] {
    var out: [ScreenUDPCompletedFrame] = []
    func ordered() -> [UInt32] { pending.keys.sorted { serialAfter($1, $0) } }
    func take(_ seq: UInt32) {
      for key in ordered() where serialAfter(seq, key) {
        pending[key] = nil
        discarded += 1
      }
      guard let p = pending.removeValue(forKey: seq) else { return }
      lastDecoded = seq
      started = true
      waitingForKeyframe = false
      decoded += 1
      out.append(p.frame)
      lost = lost.filter { serialAfter($0, lastDecoded) }
    }
    func firstKeyframe() -> UInt32? { ordered().first { pending[$0]?.frame.isKeyframe == true } }
    while true {
      if waitingForKeyframe {
        if let key = firstKeyframe() { take(key); continue }
        // Keep the frames: a keyframe still being reassembled may come before
        // them and make them decodable. Bound the backlog.
        let keys = ordered()
        if keys.count > Self.maxPending {
          for key in keys.prefix(keys.count - Self.maxPending) { pending[key] = nil; discarded += 1 }
        }
        break
      }
      let next = lastDecoded &+ 1
      if pending[next] != nil { take(next); continue }
      if let key = firstKeyframe() { take(key); continue }
      let oldest = ordered().first.flatMap { pending[$0]?.sinceUs }
      let stale = oldest.map { nowUs - $0 >= deadlineUs } == true && !(inProgress?(next) ?? false)
      if lost.contains(next) || stale {
        waitingForKeyframe = true
        continue
      }
      break
    }
    return out
  }

  /// True (once per interval) when a keyframe should be requested.
  public func keyframeRequestDue(nowUs: Int64, rttMs: Int) -> Bool {
    guard waitingForKeyframe else { return false }
    // Before the first keyframe: only once a frame was lost or had to be thrown away.
    if !started && discarded == 0 && lost.isEmpty { return false }
    let interval = max(250_000, 2_000 * Int64(rttMs))
    guard nowUs - lastRequestUs >= interval else { return false }
    lastRequestUs = nowUs
    keyframeRequests += 1
    return true
  }
}
