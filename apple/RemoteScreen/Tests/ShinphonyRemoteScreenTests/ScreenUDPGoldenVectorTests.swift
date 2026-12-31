import CryptoKit
import XCTest
@testable import ShinphonyRemoteScreen

/// PR-A2 (#939, L1-1 parity): the Swift UDP media v1 client is byte-for-byte
/// the C++20 reference in potafree/shinphony hook/native/screen-host-core
/// (PR-H2). Fixtures/udp_media_v1.json is a verbatim copy of its
/// test_vectors/udp_media_v1.json.
final class ScreenUDPGoldenVectorTests: XCTestCase {
  private var vectors: [String: Any] = [:]

  override func setUpWithError() throws {
    let url = try XCTUnwrap(Bundle.module.url(forResource: "udp_media_v1", withExtension: "json"))
    vectors = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    XCTAssertEqual(vectors["version"] as? Int, 1)
  }

  private func object(_ key: String) throws -> [String: Any] {
    try XCTUnwrap(vectors[key] as? [String: Any], key)
  }

  private func list(_ key: String) throws -> [[String: Any]] {
    try XCTUnwrap(vectors[key] as? [[String: Any]], key)
  }

  func testSessionKeysMatchGoldenHKDF() throws {
    let keys = try list("keys")
    XCTAssertEqual(keys.count, 2)
    for v in keys {
      let secret = try hex(v["master_secret"])
      let session = try u64(v["session_id"])
      let k = ScreenUDPSessionKeys(masterSecret: secret, sessionId: session)
      XCTAssertEqual(k.c2h.bytes, try hex(v["k_c2h"]), "k_c2h")
      XCTAssertEqual(k.h2c.bytes, try hex(v["k_h2c"]), "k_h2c")
      XCTAssertEqual(k.saltC2h, try hex(v["salt_c2h"]), "salt_c2h")
      XCTAssertEqual(k.saltH2c, try hex(v["salt_h2c"]), "salt_h2c")
      XCTAssertEqual(k.token.bytes, try hex(v["k_token"]), "k_token")
    }
  }

  func testPathTokensMatchGolden() throws {
    let tokens = try list("path_tokens")
    XCTAssertEqual(tokens.count, 3)
    for v in tokens {
      let key = SymmetricKey(data: try hex(v["k_token"]))
      let token = ScreenUDPCrypto.pathToken(tokenKey: key, ip: try hex(v["src_ip_bytes"]),
                                            port: UInt16(try int(v["src_port"])), probeNonce: try u64(v["probe_nonce"]))
      XCTAssertEqual(token, UInt32(try u64(v["path_token"])), "\(v["src_ip"] ?? "")")
    }
  }

  func testDatagramsSealAndOpenByteForByte() throws {
    let grams = try list("datagrams")
    XCTAssertEqual(grams.count, 5)
    for v in grams {
      let type = try XCTUnwrap(ScreenUDPPacketType(rawValue: UInt8(try int(v["type_code"]))))
      let header = ScreenUDPOuterHeader(type: type, generation: UInt16(try int(v["generation"])),
                                        sessionId: try u64(v["session_id"]), seq: try u64(v["packet_seq"]))
      let key = SymmetricKey(data: try hex(v["key"]))
      let salt = try hex(v["salt"])
      XCTAssertEqual(ScreenUDPCrypto.nonce(salt: salt, seq: header.seq), try hex(v["nonce"]))
      let inner = try hex(v["inner"])
      let sealed = try XCTUnwrap(ScreenUDPWire.sealDatagram(key: key, salt: salt, header: header, inner: inner))
      XCTAssertEqual(sealed, try hex(v["datagram"]), "\(v["type"] ?? "") \(v["direction"] ?? "")")
      XCTAssertLessThanOrEqual(sealed.count, ScreenUDPWire.maxDatagram)
      let opened = try XCTUnwrap(ScreenUDPWire.openDatagram(key: key, salt: salt, datagram: sealed))
      XCTAssertEqual(opened.header, header)
      XCTAssertEqual(opened.inner, inner)
      // One flipped bit anywhere (header = AAD, ciphertext or tag) is rejected.
      for i in [0, 3, 12, 19, 20, sealed.count - 1] where i < sealed.count {
        var bad = sealed
        bad[i] ^= 0x01
        XCTAssertNil(ScreenUDPWire.openDatagram(key: key, salt: salt, datagram: bad), "flip at \(i)")
      }
    }
  }

  func testProbeAckHeartbeatEncodings() throws {
    let req = try object("probe_req")
    let r = ScreenUDPProbeReq(probeNonce: try u64(req["probe_nonce"]), clientMonoUs: UInt64(try int(req["client_mono_us"])),
                              maxUdpPayload: UInt16(try int(req["max_udp_payload"])))
    XCTAssertEqual(r.encoded(), try hex(req["encoded"]))
    XCTAssertEqual(ScreenUDPProbeReq(decoding: try hex(req["encoded"])), r)

    let ack = try object("probe_ack")
    let a = ScreenUDPProbeAck(probeNonce: try u64(ack["probe_nonce"]), clientMonoUs: UInt64(try int(ack["client_mono_us"])),
                              hostMonoUs: UInt64(try int(ack["host_mono_us"])), pathToken: UInt32(try u64(ack["path_token"])))
    XCTAssertEqual(a.encoded(), try hex(ack["encoded"]))
    XCTAssertEqual(ScreenUDPProbeAck(decoding: try hex(ack["encoded"])), a)
    XCTAssertEqual(a.encoded().count, 64)

    let hb = try object("heartbeat")
    let h = ScreenUDPHeartbeat(senderMonoUs: UInt64(try int(hb["sender_mono_us"])),
                               echoedPeerMonoUs: UInt64(try int(hb["echoed_peer_mono_us"])))
    XCTAssertEqual(h.encoded(), try hex(hb["encoded"]))
    XCTAssertEqual(ScreenUDPHeartbeat(decoding: try hex(hb["encoded"])), h)
  }

  func testShardHeaderEncoding() throws {
    let v = try object("shard_header")
    let h = ScreenUDPVideoShardHeader(
      frameSeq: UInt32(try int(v["frame_seq"])), frameTotalLen: UInt32(try int(v["frame_total_len"])),
      sendMicros: UInt32(try int(v["send_micros"])), captureDelta100us: UInt16(try int(v["capture_delta_100us"])),
      formatEpoch: UInt16(try int(v["format_epoch"])), regionEpoch: UInt16(try int(v["region_epoch"])),
      flags: UInt8(try int(v["flags"])), totalBlocks: UInt8(try int(v["total_blocks"])),
      blockIdx: UInt8(try int(v["block_idx"])), shardIdx: UInt8(try int(v["shard_idx"])),
      blockK: UInt8(try int(v["block_k"])), blockM: UInt8(try int(v["block_m"])))
    XCTAssertEqual(h.encoded(), try hex(v["encoded"]))
    XCTAssertEqual(h.encoded().count, ScreenUDPWire.shardHeaderSize)
    XCTAssertEqual(ScreenUDPVideoShardHeader(decoding: try hex(v["encoded"])), h)
  }

  func testInlineMetaAndEnvelope() throws {
    let v = try object("inline_meta")
    let sets = try XCTUnwrap(v["parameter_sets"] as? [String]).map { try hex($0) }
    let meta = ScreenUDPInlineMeta(regionX: UInt16(try int(v["region_x"])), regionY: UInt16(try int(v["region_y"])),
                                   regionW: UInt16(try int(v["region_w"])), regionH: UInt16(try int(v["region_h"])),
                                   codec: UInt8(try int(v["codec"])), parameterSets: sets)
    XCTAssertEqual(meta.encoded(), try hex(v["encoded"]))
    let sample = try hex(v["sample"])
    let envelope = ScreenUDPEnvelope.build(meta: meta, sample: sample)
    XCTAssertEqual(envelope, try hex(v["envelope"]))
    let split = try XCTUnwrap(ScreenUDPEnvelope.split(flags: ScreenUDPWire.flagKeyframe | ScreenUDPWire.flagInlineMeta,
                                                      envelope: envelope))
    XCTAssertEqual(split.meta, meta)
    XCTAssertEqual(split.sample, sample)
    // Without HAS_INLINE_META the whole envelope is the access unit.
    XCTAssertEqual(ScreenUDPEnvelope.split(flags: ScreenUDPWire.flagKeyframe, envelope: sample)?.sample, sample)
  }

  func testMediaFeedbackEncoding() throws {
    let v = try object("media_feedback")
    let nacks = try XCTUnwrap(v["nacks"] as? [[Int]]).map {
      ScreenUDPNackEntry(frameSeq: UInt32($0[0]), blockIdx: UInt8($0[1]), shardIdx: UInt8($0[2]))
    }
    let f = ScreenUDPMediaFeedback(
      lastDecodedFrameSeq: UInt32(try int(v["last_decoded_frame_seq"])),
      lastCompleteFrameSeq: UInt32(try int(v["last_complete_frame_seq"])),
      receivedKbps: UInt32(try int(v["received_kbps"])), owdUs: Int32(try int(v["owd_us"])),
      lossQ16: UInt16(try int(v["loss_q16"])), sshRttMs: UInt16(try int(v["ssh_rtt_ms"])),
      ackSeq: UInt32(try int(v["ack_seq"])), flags: UInt8(try int(v["flags"])), nacks: nacks)
    XCTAssertEqual(f.encoded(), try hex(v["encoded"]))
    XCTAssertEqual(ScreenUDPMediaFeedback(decoding: try hex(v["encoded"])), f)
    // More than 16 NACKs never go on the wire.
    var many = f
    many.nacks = Array(repeating: ScreenUDPNackEntry(frameSeq: 1, blockIdx: 0, shardIdx: 0), count: 20)
    XCTAssertEqual(ScreenUDPMediaFeedback(decoding: many.encoded())?.nacks.count, 16)
  }

  func testCauchyFecMatchesGoldenParityAndRecoversErasures() throws {
    let cases = try list("fec")
    XCTAssertEqual(cases.count, 5)
    for v in cases {
      let k = try int(v["k"]), m = try int(v["m"]), len = try int(v["shard_len"])
      let data = try XCTUnwrap(v["data"] as? [String]).map { try hex($0) }
      let parity = try XCTUnwrap(v["parity"] as? [String]).map { try hex($0) }
      XCTAssertEqual(data.count, k)
      XCTAssertEqual(try XCTUnwrap(ScreenUDPFEC.encode(k: k, m: m, data: data, length: len)), parity, "k=\(k) m=\(m)")
      let erased = try XCTUnwrap(v["erased_data_shards"] as? [Int])
      var shards = data.map { $0 + [UInt8](repeating: 0, count: len - $0.count) } + parity
      var present = [Bool](repeating: true, count: k + m)
      for e in erased { present[e] = false; shards[e] = [UInt8](repeating: 0xEE, count: len) }
      XCTAssertTrue(ScreenUDPFEC.decode(k: k, m: m, shards: &shards, present: present, length: len))
      for i in 0..<k {
        XCTAssertEqual(Array(shards[i].prefix(data[i].count)), data[i], "k=\(k) m=\(m) shard \(i)")
      }
      // One erasure more than the parity count cannot be rebuilt.
      if erased.count == m, let extra = (0..<k).first(where: { !erased.contains($0) }) {
        var fewer = present
        fewer[extra] = false
        XCTAssertFalse(ScreenUDPFEC.decode(k: k, m: m, shards: &shards, present: fewer, length: len))
      }
    }
  }

  func testPacketizeMatchesGoldenInners() throws {
    let v = try object("packetize")
    let frame = ScreenUDPFrameInfo(frameSeq: UInt32(try int(v["frame_seq"])),
                                   captureDelta100us: UInt16(try int(v["capture_delta_100us"])),
                                   formatEpoch: UInt16(try int(v["format_epoch"])),
                                   regionEpoch: UInt16(try int(v["region_epoch"])), flags: UInt8(try int(v["flags"])))
    let envelope = try hex(v["envelope"])
    let fec = ScreenUDPFecParams(maxK: try int(v["max_k"]), m: try int(v["m"]))
    let inners = try XCTUnwrap(v["inners"] as? [String]).map { try hex($0) }
    let packets = ScreenUDPSharder.packetize(frame: frame, envelope: envelope, fec: fec)
    XCTAssertEqual(packets.map(\.inner), inners)
    XCTAssertTrue(packets.allSatisfy { $0.inner.count <= ScreenUDPWire.maxInner })

    // And the reassembler rebuilds the envelope with any one shard per block lost.
    let reassembler = ScreenUDPReassembler()
    for (i, p) in packets.enumerated() where i % 3 != 1 {
      XCTAssertTrue(reassembler.onShard(p.inner, nowUs: 1_000))
    }
    let done = reassembler.takeCompleted()
    XCTAssertEqual(done.count, 1)
    XCTAssertEqual(done.first?.envelope, envelope)
    XCTAssertEqual(done.first?.usedParity, true)
  }

  // MARK: Helpers

  private func hex(_ any: Any?) throws -> [UInt8] {
    let s = try XCTUnwrap(any as? String, "hex string")
    var out: [UInt8] = []
    out.reserveCapacity(s.count / 2)
    var it = s.utf8.makeIterator()
    while let hi = it.next(), let lo = it.next() {
      out.append(UInt8(try nibble(hi)) << 4 | UInt8(try nibble(lo)))
    }
    return out
  }

  private func nibble(_ c: UInt8) throws -> Int {
    switch c {
    case 0x30...0x39: return Int(c - 0x30)
    case 0x61...0x66: return Int(c - 0x61 + 10)
    default: throw XCTSkip("bad hex digit \(c)")
    }
  }

  private func u64(_ any: Any?) throws -> UInt64 {
    try hex(any).reduce(0) { $0 << 8 | UInt64($1) }
  }

  private func int(_ any: Any?) throws -> Int {
    try XCTUnwrap(any as? Int)
  }
}

extension SymmetricKey {
  var bytes: [UInt8] { withUnsafeBytes { Array($0) } }
}
