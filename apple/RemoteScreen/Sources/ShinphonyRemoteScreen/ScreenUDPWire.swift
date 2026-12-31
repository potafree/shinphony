import CryptoKit
import Foundation

// Engine C UDP media v1 datagrams (#939, PR-A2), byte-for-byte PR-H2's
// native/screen-host-core/include/screen_host/udp_wire.h. Every datagram is
// at most 1200 bytes:
//
//   20 B cleartext header, authenticated as AEAD associated data
//      u8  magic 0x53
//      u8  version (high nibble, 1) | packet type (low nibble)
//      u16 generation           (big-endian, as every field here)
//      u64 session id
//      u64 packet sequence      (per direction, from 1)
//   0..1164 B ChaCha20-Poly1305 ciphertext of the inner payload
//   16 B Poly1305 tag

public enum ScreenUDPWire {
  public static let magic: UInt8 = 0x53
  public static let version: UInt8 = 1
  public static let maxDatagram = 1200
  public static let outerHeaderSize = 20
  public static let overhead = outerHeaderSize + ScreenUDPCrypto.tagSize  // 36
  public static let maxInner = maxDatagram - overhead  // 1164
  public static let shardHeaderSize = 24
  public static let shardStride = maxInner - shardHeaderSize  // 1140
  public static let probeInnerSize = 64
  public static let maxNacks = 16
  /// The sender stops before its packet sequence could wrap.
  public static let lastPacketSeq = UInt64.max - 1

  /// Shard flags.
  public static let flagKeyframe: UInt8 = 0x01
  public static let flagRefine: UInt8 = 0x02
  public static let flagInlineMeta: UInt8 = 0x04

  public static func encodeOuterHeader(_ h: ScreenUDPOuterHeader) -> [UInt8] {
    var out: [UInt8] = [magic, version << 4 | (h.type.rawValue & 0x0F)]
    out.reserveCapacity(outerHeaderSize)
    out.be16(h.generation); out.be64(h.sessionId); out.be64(h.seq)
    return out
  }

  /// Magic, version, a known type and room for the tag; nothing is decrypted.
  public static func decodeOuterHeader(_ d: [UInt8]) -> ScreenUDPOuterHeader? {
    guard d.count >= overhead, d.count <= maxDatagram, d[0] == magic, d[1] >> 4 == version,
          let type = ScreenUDPPacketType(rawValue: d[1] & 0x0F) else { return nil }
    return ScreenUDPOuterHeader(type: type, generation: d.be16(at: 2), sessionId: d.be64(at: 4), seq: d.be64(at: 12))
  }

  /// The sealed datagram, or nil when inner is longer than `maxInner`.
  public static func sealDatagram(key: SymmetricKey, salt: [UInt8], header: ScreenUDPOuterHeader,
                                  inner: [UInt8]) -> [UInt8]? {
    guard inner.count <= maxInner else { return nil }
    let aad = encodeOuterHeader(header)
    guard let sealed = ScreenUDPCrypto.seal(key: key, nonce: ScreenUDPCrypto.nonce(salt: salt, seq: header.seq),
                                            aad: aad, plaintext: inner) else { return nil }
    return aad + sealed
  }

  /// Header and inner payload of an authentic datagram; nil for anything
  /// malformed or forged.
  public static func openDatagram(key: SymmetricKey, salt: [UInt8], datagram: [UInt8])
    -> (header: ScreenUDPOuterHeader, inner: [UInt8])? {
    guard let header = decodeOuterHeader(datagram),
          let inner = ScreenUDPCrypto.open(key: key, nonce: ScreenUDPCrypto.nonce(salt: salt, seq: header.seq),
                                           aad: Array(datagram[0..<outerHeaderSize]),
                                           sealed: datagram[outerHeaderSize...]) else { return nil }
    return (header, inner)
  }

  /// True when epoch a is newer than b in 16-bit serial arithmetic (RFC 1982).
  public static func epochNewer(_ a: UInt16, _ b: UInt16) -> Bool {
    let d = a &- b
    return d != 0 && d < 0x8000
  }
}

public enum ScreenUDPPacketType: UInt8, Sendable {
  case probeReq = 0x1       // client -> host
  case probeAck = 0x2       // host -> client
  case videoShard = 0x3     // host -> client
  case fecShard = 0x4       // host -> client
  case mediaFeedback = 0x5  // client -> host
  case heartbeat = 0x6      // both
}

public struct ScreenUDPOuterHeader: Equatable, Sendable {
  public var type: ScreenUDPPacketType
  public var generation: UInt16
  public var sessionId: UInt64
  public var seq: UInt64
  public init(type: ScreenUDPPacketType, generation: UInt16, sessionId: UInt64, seq: UInt64) {
    self.type = type; self.generation = generation; self.sessionId = sessionId; self.seq = seq
  }
}

/// One end of a session's datagram channel: seals with this side's key and
/// sequence, opens with the peer's key behind the replay window (the tag is
/// checked before the window moves). Not thread-safe: one queue owns it.
public final class ScreenUDPSecureChannel {
  public enum Side: Sendable { case host, client }
  public enum OpenResult: Equatable, Sendable { case ok, malformed, wrongSession, replayed, forged }
  public enum Opened {
    case ok(ScreenUDPOuterHeader, [UInt8])
    case failed(OpenResult)
    public var inner: [UInt8]? { if case let .ok(_, inner) = self { return inner }; return nil }
    public var result: OpenResult { if case let .failed(r) = self { return r }; return .ok }
  }

  private var sendKey: SymmetricKey
  private var sendSalt: [UInt8]
  private var recvKey: SymmetricKey
  private var recvSalt: [UInt8]
  public let sessionId: UInt64
  public var generation: UInt16 = 1
  public private(set) var nextSeq: UInt64 = 1
  public private(set) var isWiped = false
  private var replay = ScreenUDPReplayWindow()

  public init(keys: ScreenUDPSessionKeys, sessionId: UInt64, side: Side) {
    self.sessionId = sessionId
    let host = side == .host
    sendKey = host ? keys.h2c : keys.c2h
    sendSalt = host ? keys.saltH2c : keys.saltC2h
    recvKey = host ? keys.c2h : keys.h2c
    recvSalt = host ? keys.saltC2h : keys.saltH2c
  }

  public var highestReceived: UInt64 { replay.highest }

  /// nil when inner is too long, the sequence is used up or the keys are wiped.
  public func seal(_ type: ScreenUDPPacketType, inner: [UInt8]) -> [UInt8]? {
    guard !isWiped, nextSeq <= ScreenUDPWire.lastPacketSeq, inner.count <= ScreenUDPWire.maxInner else { return nil }
    let header = ScreenUDPOuterHeader(type: type, generation: generation, sessionId: sessionId, seq: nextSeq)
    guard let d = ScreenUDPWire.sealDatagram(key: sendKey, salt: sendSalt, header: header, inner: inner) else {
      return nil
    }
    nextSeq += 1
    return d
  }

  public func open(_ datagram: [UInt8]) -> OpenResult { openDetailed(datagram).result }

  public func openDetailed(_ datagram: [UInt8]) -> Opened {
    guard !isWiped, let header = ScreenUDPWire.decodeOuterHeader(datagram) else { return .failed(.malformed) }
    guard header.sessionId == sessionId else { return .failed(.wrongSession) }
    guard replay.check(header.seq) else { return .failed(.replayed) }
    guard let opened = ScreenUDPWire.openDatagram(key: recvKey, salt: recvSalt, datagram: datagram) else {
      return .failed(.forged)
    }
    replay.accept(header.seq)
    return .ok(opened.header, opened.inner)
  }

  /// Drops both keys (CryptoKit zeroes their storage) and zeroes the salts;
  /// seal and open fail afterwards.
  public func wipe() {
    let zero = SymmetricKey(data: [UInt8](repeating: 0, count: 32))
    sendKey = zero; recvKey = zero
    for i in sendSalt.indices { sendSalt[i] = 0 }
    for i in recvSalt.indices { recvSalt[i] = 0 }
    isWiped = true
  }
}

// MARK: Inner payloads

/// PROBE_REQ inner, zero-padded to 64 bytes.
public struct ScreenUDPProbeReq: Equatable, Sendable {
  public var probeNonce: UInt64
  public var clientMonoUs: UInt64
  public var maxUdpPayload: UInt16
  public init(probeNonce: UInt64, clientMonoUs: UInt64, maxUdpPayload: UInt16 = UInt16(ScreenUDPWire.maxDatagram)) {
    self.probeNonce = probeNonce; self.clientMonoUs = clientMonoUs; self.maxUdpPayload = maxUdpPayload
  }
  public init?(decoding d: [UInt8]) {
    guard d.count == ScreenUDPWire.probeInnerSize else { return nil }
    self.init(probeNonce: d.be64(at: 0), clientMonoUs: d.be64(at: 8), maxUdpPayload: d.be16(at: 16))
  }
  public func encoded() -> [UInt8] {
    var v: [UInt8] = []
    v.be64(probeNonce); v.be64(clientMonoUs); v.be16(maxUdpPayload)
    return v.padded(to: ScreenUDPWire.probeInnerSize)
  }
}

/// PROBE_ACK inner, zero-padded to 64 bytes.
public struct ScreenUDPProbeAck: Equatable, Sendable {
  public var probeNonce: UInt64
  public var clientMonoUs: UInt64
  public var hostMonoUs: UInt64
  public var pathToken: UInt32
  public init(probeNonce: UInt64, clientMonoUs: UInt64, hostMonoUs: UInt64, pathToken: UInt32) {
    self.probeNonce = probeNonce; self.clientMonoUs = clientMonoUs; self.hostMonoUs = hostMonoUs
    self.pathToken = pathToken
  }
  public init?(decoding d: [UInt8]) {
    guard d.count == ScreenUDPWire.probeInnerSize else { return nil }
    self.init(probeNonce: d.be64(at: 0), clientMonoUs: d.be64(at: 8), hostMonoUs: d.be64(at: 16),
              pathToken: d.be32(at: 24))
  }
  public func encoded() -> [UInt8] {
    var v: [UInt8] = []
    v.be64(probeNonce); v.be64(clientMonoUs); v.be64(hostMonoUs); v.be32(pathToken)
    return v.padded(to: ScreenUDPWire.probeInnerSize)
  }
}

public struct ScreenUDPHeartbeat: Equatable, Sendable {
  public var senderMonoUs: UInt64
  public var echoedPeerMonoUs: UInt64
  public init(senderMonoUs: UInt64, echoedPeerMonoUs: UInt64) {
    self.senderMonoUs = senderMonoUs; self.echoedPeerMonoUs = echoedPeerMonoUs
  }
  public init?(decoding d: [UInt8]) {
    guard d.count == 16 else { return nil }
    self.init(senderMonoUs: d.be64(at: 0), echoedPeerMonoUs: d.be64(at: 8))
  }
  public func encoded() -> [UInt8] {
    var v: [UInt8] = []
    v.be64(senderMonoUs); v.be64(echoedPeerMonoUs)
    return v
  }
}

/// The first 24 bytes of every VIDEO_SHARD and FEC_SHARD inner payload.
public struct ScreenUDPVideoShardHeader: Equatable, Sendable {
  public var frameSeq: UInt32          // shared by SSH and UDP, from 1
  public var frameTotalLen: UInt32     // frame envelope bytes, unpadded
  public var sendMicros: UInt32        // host steady clock (mod 2^32), stamped when sent
  public var captureDelta100us: UInt16 // send - capture, in 0.1 ms
  public var formatEpoch: UInt16       // VideoFormat generation, from 1
  public var regionEpoch: UInt16       // Region generation, from 0
  public var flags: UInt8
  public var totalBlocks: UInt8        // FEC blocks in the frame, 1..255
  public var blockIdx: UInt8
  public var shardIdx: UInt8           // data 0..k-1, parity k..k+m-1
  public var blockK: UInt8             // 1..32
  public var blockM: UInt8             // 0..12

  public init(frameSeq: UInt32 = 0, frameTotalLen: UInt32 = 0, sendMicros: UInt32 = 0, captureDelta100us: UInt16 = 0,
              formatEpoch: UInt16 = 0, regionEpoch: UInt16 = 0, flags: UInt8 = 0, totalBlocks: UInt8 = 0,
              blockIdx: UInt8 = 0, shardIdx: UInt8 = 0, blockK: UInt8 = 0, blockM: UInt8 = 0) {
    self.frameSeq = frameSeq; self.frameTotalLen = frameTotalLen; self.sendMicros = sendMicros
    self.captureDelta100us = captureDelta100us; self.formatEpoch = formatEpoch; self.regionEpoch = regionEpoch
    self.flags = flags; self.totalBlocks = totalBlocks; self.blockIdx = blockIdx; self.shardIdx = shardIdx
    self.blockK = blockK; self.blockM = blockM
  }

  /// The header at the front of an inner payload; nil when it is short or
  /// out of range (as PR-H2's DecodeShardHeader).
  public init?(decoding d: [UInt8]) {
    guard d.count >= ScreenUDPWire.shardHeaderSize else { return nil }
    self.init(frameSeq: d.be32(at: 0), frameTotalLen: d.be32(at: 4), sendMicros: d.be32(at: 8),
              captureDelta100us: d.be16(at: 12), formatEpoch: d.be16(at: 14), regionEpoch: d.be16(at: 16),
              flags: d[18], totalBlocks: d[19], blockIdx: d[20], shardIdx: d[21], blockK: d[22], blockM: d[23])
    guard totalBlocks != 0, blockIdx < totalBlocks, blockK != 0, blockK <= 32, blockM <= 12,
          Int(shardIdx) < Int(blockK) + Int(blockM), frameTotalLen != 0 else { return nil }
  }

  public func encoded() -> [UInt8] {
    var v: [UInt8] = []
    v.reserveCapacity(ScreenUDPWire.shardHeaderSize)
    v.be32(frameSeq); v.be32(frameTotalLen); v.be32(sendMicros)
    v.be16(captureDelta100us); v.be16(formatEpoch); v.be16(regionEpoch)
    v.append(contentsOf: [flags, totalBlocks, blockIdx, shardIdx, blockK, blockM])
    return v
  }

  /// Rewrites sendMicros inside an encoded shard (bytes 8..11).
  public static func stampSendMicros(_ shard: inout [UInt8], micros: UInt32) {
    guard shard.count >= 12 else { return }
    shard[8] = UInt8(micros >> 24); shard[9] = UInt8(truncatingIfNeeded: micros >> 16)
    shard[10] = UInt8(truncatingIfNeeded: micros >> 8); shard[11] = UInt8(truncatingIfNeeded: micros)
  }
}

/// Region and VideoFormat at the front of a keyframe's envelope (flag
/// HAS_INLINE_META), so a keyframe that overtakes the SSH copies of Region
/// (0x8B) and VideoFormat (0x82) still decodes with the right ones:
///   u16 region x, y, w, h; u8 codec; u8 ps_count; ps_count x (u16 len, bytes)
public struct ScreenUDPInlineMeta: Equatable, Sendable {
  public var regionX: UInt16, regionY: UInt16, regionW: UInt16, regionH: UInt16
  public var codec: UInt8
  public var parameterSets: [[UInt8]]

  public init(regionX: UInt16, regionY: UInt16, regionW: UInt16, regionH: UInt16, codec: UInt8,
              parameterSets: [[UInt8]]) {
    self.regionX = regionX; self.regionY = regionY; self.regionW = regionW; self.regionH = regionH
    self.codec = codec; self.parameterSets = parameterSets
  }

  public func encoded() -> [UInt8] {
    var v: [UInt8] = []
    v.be16(regionX); v.be16(regionY); v.be16(regionW); v.be16(regionH)
    v.append(codec)
    let sets = parameterSets.prefix(255)
    v.append(UInt8(sets.count))
    for ps in sets {
      let p = ps.prefix(0xFFFF)
      v.be16(UInt16(p.count)); v.append(contentsOf: p)
    }
    return v
  }

  /// One InlineMeta from the front of d and how many bytes it took.
  public static func decode(_ d: ArraySlice<UInt8>) -> (meta: ScreenUDPInlineMeta, consumed: Int)? {
    var r = ScreenUDPByteReader(d)
    guard let x = r.u16(), let y = r.u16(), let w = r.u16(), let h = r.u16(), let codec = r.u8(),
          let count = r.u8() else { return nil }
    var sets: [[UInt8]] = []
    for _ in 0..<count {
      guard let n = r.u16(), let p = r.bytes(Int(n)) else { return nil }
      sets.append(p)
    }
    return (ScreenUDPInlineMeta(regionX: x, regionY: y, regionW: w, regionH: h, codec: codec, parameterSets: sets),
            r.consumed)
  }
}

/// The bytes a frame's shards carry: the inline metadata (when given) and
/// the length-prefixed access unit.
public enum ScreenUDPEnvelope {
  public static func build(meta: ScreenUDPInlineMeta?, sample: [UInt8]) -> [UInt8] {
    (meta?.encoded() ?? []) + sample
  }

  public static func split(flags: UInt8, envelope: [UInt8]) -> (meta: ScreenUDPInlineMeta?, sample: [UInt8])? {
    guard flags & ScreenUDPWire.flagInlineMeta != 0 else { return (nil, envelope) }
    guard let (meta, used) = ScreenUDPInlineMeta.decode(envelope[...]) else { return nil }
    return (meta, Array(envelope[used...]))
  }
}

/// The client's current Region/VideoFormat generations. An offer returns
/// true once per new epoch, whichever channel brings it first; later copies
/// of the same or older epochs return false, so applying metadata is idempotent.
public struct ScreenUDPEpochTracker: Sendable {
  public private(set) var format: UInt16 = 0
  public private(set) var region: UInt16 = 0
  private var haveFormat = false, haveRegion = false
  public init() {}

  public mutating func offerFormat(_ epoch: UInt16) -> Bool {
    if haveFormat && !ScreenUDPWire.epochNewer(epoch, format) { return false }
    haveFormat = true; format = epoch
    return true
  }

  public mutating func offerRegion(_ epoch: UInt16) -> Bool {
    if haveRegion && !ScreenUDPWire.epochNewer(epoch, region) { return false }
    haveRegion = true; region = epoch
    return true
  }
}

public struct ScreenUDPNackEntry: Equatable, Hashable, Sendable {
  public var frameSeq: UInt32
  public var blockIdx: UInt8
  public var shardIdx: UInt8
  public init(frameSeq: UInt32, blockIdx: UInt8, shardIdx: UInt8) {
    self.frameSeq = frameSeq; self.blockIdx = blockIdx; self.shardIdx = shardIdx
  }
}

/// MEDIA_FEEDBACK inner (PR-H2 layout):
///   u32 last_decoded_frame_seq, u32 last_complete_frame_seq, u32 received_kbps,
///   i32 owd_us, u16 loss_q16, u16 ssh_rtt_ms, u32 ack_seq, u8 flags,
///   u8 nack_count (0..16), nack_count x (u32 frame_seq, u8 block, u8 shard)
/// owd_us is the raw one-way sample of the newest frame (arrival - its last
/// sendMicros, mod 2^32, clock offset included); loss_q16 the share lost
/// since the previous feedback (65535 = 100%); ack_seq the low 32 bits of the
/// highest packet sequence received; flags bit 0 asks for a keyframe.
public struct ScreenUDPMediaFeedback: Equatable, Sendable {
  public static let keyframeRequest: UInt8 = 0x01

  public var lastDecodedFrameSeq: UInt32 = 0
  public var lastCompleteFrameSeq: UInt32 = 0
  public var receivedKbps: UInt32 = 0
  public var owdUs: Int32 = 0
  public var lossQ16: UInt16 = 0
  public var sshRttMs: UInt16 = 0
  public var ackSeq: UInt32 = 0
  public var flags: UInt8 = 0
  public var nacks: [ScreenUDPNackEntry] = []

  public init(lastDecodedFrameSeq: UInt32 = 0, lastCompleteFrameSeq: UInt32 = 0, receivedKbps: UInt32 = 0,
              owdUs: Int32 = 0, lossQ16: UInt16 = 0, sshRttMs: UInt16 = 0, ackSeq: UInt32 = 0, flags: UInt8 = 0,
              nacks: [ScreenUDPNackEntry] = []) {
    self.lastDecodedFrameSeq = lastDecodedFrameSeq; self.lastCompleteFrameSeq = lastCompleteFrameSeq
    self.receivedKbps = receivedKbps; self.owdUs = owdUs; self.lossQ16 = lossQ16; self.sshRttMs = sshRttMs
    self.ackSeq = ackSeq; self.flags = flags; self.nacks = nacks
  }

  public init?(decoding d: [UInt8]) {
    var r = ScreenUDPByteReader(d[...])
    guard let a = r.u32(), let b = r.u32(), let c = r.u32(), let owd = r.u32(), let loss = r.u16(),
          let rtt = r.u16(), let ack = r.u32(), let flags = r.u8(), let n = r.u8(),
          Int(n) <= ScreenUDPWire.maxNacks else { return nil }
    var nacks: [ScreenUDPNackEntry] = []
    for _ in 0..<n {
      guard let seq = r.u32(), let block = r.u8(), let shard = r.u8() else { return nil }
      nacks.append(ScreenUDPNackEntry(frameSeq: seq, blockIdx: block, shardIdx: shard))
    }
    guard r.remaining == 0 else { return nil }
    self.init(lastDecodedFrameSeq: a, lastCompleteFrameSeq: b, receivedKbps: c, owdUs: Int32(bitPattern: owd),
              lossQ16: loss, sshRttMs: rtt, ackSeq: ack, flags: flags, nacks: nacks)
  }

  public func encoded() -> [UInt8] {
    var v: [UInt8] = []
    v.be32(lastDecodedFrameSeq); v.be32(lastCompleteFrameSeq); v.be32(receivedKbps)
    v.be32(UInt32(bitPattern: owdUs)); v.be16(lossQ16); v.be16(sshRttMs); v.be32(ackSeq)
    v.append(flags)
    let list = nacks.prefix(ScreenUDPWire.maxNacks)
    v.append(UInt8(list.count))
    for e in list { v.be32(e.frameSeq); v.append(e.blockIdx); v.append(e.shardIdx) }
    return v
  }
}

// MARK: Big-endian bytes

extension Array where Element == UInt8 {
  mutating func be16(_ v: UInt16) { append(UInt8(v >> 8)); append(UInt8(truncatingIfNeeded: v)) }
  mutating func be32(_ v: UInt32) {
    append(UInt8(v >> 24)); append(UInt8(truncatingIfNeeded: v >> 16))
    append(UInt8(truncatingIfNeeded: v >> 8)); append(UInt8(truncatingIfNeeded: v))
  }
  mutating func be64(_ v: UInt64) { be32(UInt32(v >> 32)); be32(UInt32(truncatingIfNeeded: v)) }
  func be16(at i: Int) -> UInt16 { UInt16(self[i]) << 8 | UInt16(self[i + 1]) }
  func be32(at i: Int) -> UInt32 {
    UInt32(self[i]) << 24 | UInt32(self[i + 1]) << 16 | UInt32(self[i + 2]) << 8 | UInt32(self[i + 3])
  }
  func be64(at i: Int) -> UInt64 { UInt64(be32(at: i)) << 32 | UInt64(be32(at: i + 4)) }
  func padded(to n: Int) -> [UInt8] { count >= n ? self : self + [UInt8](repeating: 0, count: n - count) }
}

/// Reads big-endian fields; any read past the end returns nil.
struct ScreenUDPByteReader {
  private let d: ArraySlice<UInt8>
  private var offset: Int
  init(_ d: ArraySlice<UInt8>) { self.d = d; offset = d.startIndex }
  var remaining: Int { d.endIndex - offset }
  var consumed: Int { offset - d.startIndex }
  mutating func bytes(_ n: Int) -> [UInt8]? {
    guard n >= 0, remaining >= n else { return nil }
    defer { offset += n }
    return Array(d[offset..<(offset + n)])
  }
  mutating func u8() -> UInt8? { bytes(1)?.first }
  mutating func u16() -> UInt16? { bytes(2).map { $0.be16(at: 0) } }
  mutating func u32() -> UInt32? { bytes(4).map { $0.be32(at: 0) } }
}
