import XCTest
@testable import ShinphonyRemoteScreen

/// PR-A2 (#939) L1-1 `test_udp_crypto_replay` (Swift side): 10,000 packets
/// out of order, replayed, bit-flipped and reflected. Every fresh packet
/// inside the 128-packet window is accepted; no replay, forgery or
/// cross-direction reflection ever is, and forgeries never move the window.
final class ScreenUDPCryptoReplayTests: XCTestCase {
  private let secret = [UInt8](repeating: 0x5A, count: 32)
  private let sessionId: UInt64 = 0x0123_4567_89AB_CDEF

  func testReplayWindowBasics() {
    var w = ScreenUDPReplayWindow()
    XCTAssertFalse(w.check(0), "sequence 0 is never valid")
    XCTAssertTrue(w.check(1))
    w.accept(1)
    XCTAssertFalse(w.check(1))
    w.accept(200)
    XCTAssertEqual(w.highest, 200)
    XCTAssertTrue(w.check(73), "200 - 73 = 127: still inside the window")
    XCTAssertFalse(w.check(72), "200 - 72 = 128: too old")
    w.accept(73)
    XCTAssertFalse(w.check(73))
    w.accept(264)  // shift 64
    XCTAssertFalse(w.check(200))
    XCTAssertTrue(w.check(199))
    w.accept(400)  // shift >= 128 clears
    XCTAssertTrue(w.check(399))
    XCTAssertFalse(w.check(272))
  }

  func testTenThousandPacketsOutOfOrderReplayedForgedAndReflected() throws {
    let keys = ScreenUDPSessionKeys(masterSecret: secret, sessionId: sessionId)
    let host = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId, side: .host)
    let client = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId, side: .client)

    let total = 10_000
    var sent: [[UInt8]] = []
    sent.reserveCapacity(total)
    for i in 0..<total {
      var inner = [UInt8](repeating: 0, count: 40)
      inner[0] = UInt8(truncatingIfNeeded: i); inner[1] = UInt8(truncatingIfNeeded: i >> 8)
      sent.append(try XCTUnwrap(host.seal(.videoShard, inner: inner)))
    }
    // Deterministic shuffle within windows of 64 packets (well inside 128).
    var rng = SplitMix64(seed: 42)
    var order = Array(0..<total)
    var start = 0
    while start < total {
      let end = min(total, start + 64)
      for i in stride(from: end - 1, to: start, by: -1) {
        let j = start + Int(rng.next() % UInt64(i - start + 1))
        order.swapAt(i, j)
      }
      start = end
    }

    var accepted = 0, replayAccepted = 0, forgedAccepted = 0, reflectedAccepted = 0
    var forgedRejected = 0
    for (n, idx) in order.enumerated() {
      let datagram = sent[idx]
      // A forgery first: it must not move the window, so the real one still opens.
      var forged = datagram
      forged[20 + Int(rng.next() % UInt64(forged.count - 20))] ^= UInt8(1 << (rng.next() % 8))
      let highestBefore = client.highestReceived
      if case .ok = client.open(forged) { forgedAccepted += 1 } else { forgedRejected += 1 }
      XCTAssertEqual(client.highestReceived, highestBefore, "a forgery moved the window")
      if case .ok = client.open(datagram) { accepted += 1 }
      // Replays: the same datagram again, and an older one.
      if case .ok = client.open(datagram) { replayAccepted += 1 }
      if n > 10, case .ok = client.open(sent[order[n - 10]]) { replayAccepted += 1 }
      // Reflection: a host->client datagram sent back to the host must fail
      // (different direction key and salt).
      if n % 7 == 0, case .ok = host.open(datagram) { reflectedAccepted += 1 }
    }
    // Header tampering (AAD) is caught too.
    var badHeader = try XCTUnwrap(host.seal(.heartbeat, inner: [UInt8](repeating: 1, count: 16)))
    badHeader[3] ^= 0x01  // generation
    if case .ok = client.open(badHeader) { forgedAccepted += 1 }
    // Another session id is told apart before decryption.
    let other = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId &+ 1, side: .client)
    XCTAssertEqual(other.open(sent[0]), .wrongSession)

    print("SCREEN_UDP_REPLAY packets=\(total) accepted=\(accepted) replayAccepted=\(replayAccepted) "
          + "forgedAccepted=\(forgedAccepted) forgedRejected=\(forgedRejected) reflectedAccepted=\(reflectedAccepted)")
    XCTAssertEqual(accepted, total, "100% of fresh in-window packets accepted")
    XCTAssertEqual(replayAccepted, 0)
    XCTAssertEqual(forgedAccepted, 0)
    XCTAssertEqual(forgedRejected, total)
    XCTAssertEqual(reflectedAccepted, 0)
    XCTAssertEqual(client.highestReceived, UInt64(total))
  }

  func testPacketsOlderThanWindowAreRejected() throws {
    let keys = ScreenUDPSessionKeys(masterSecret: secret, sessionId: sessionId)
    let host = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId, side: .host)
    let client = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId, side: .client)
    let first = try XCTUnwrap(host.seal(.heartbeat, inner: []))
    for _ in 0..<200 { _ = host.seal(.heartbeat, inner: []) }
    let last = try XCTUnwrap(host.seal(.heartbeat, inner: []))
    XCTAssertEqual(client.open(last), .ok)
    XCTAssertEqual(client.open(first), .replayed, "202 packets behind: outside the 128-packet window")
  }

  func testWipeZeroesKeysAndRefusesTraffic() throws {
    var keys = ScreenUDPSessionKeys(masterSecret: secret, sessionId: sessionId)
    let host = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId, side: .host)
    let client = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId, side: .client)
    let datagram = try XCTUnwrap(host.seal(.heartbeat, inner: [1, 2, 3]))
    client.wipe()
    XCTAssertNil(client.seal(.heartbeat, inner: []))
    XCTAssertEqual(client.open(datagram), .malformed)
    keys.wipe()
    XCTAssertEqual(keys.saltC2h, [0, 0, 0, 0])
    XCTAssertEqual(keys.saltH2c, [0, 0, 0, 0])
    XCTAssertTrue(keys.isWiped)
  }

  func testSealRefusesOversizedInner() {
    let keys = ScreenUDPSessionKeys(masterSecret: secret, sessionId: sessionId)
    let host = ScreenUDPSecureChannel(keys: keys, sessionId: sessionId, side: .host)
    XCTAssertNotNil(host.seal(.videoShard, inner: [UInt8](repeating: 0, count: ScreenUDPWire.maxInner)))
    XCTAssertNil(host.seal(.videoShard, inner: [UInt8](repeating: 0, count: ScreenUDPWire.maxInner + 1)))
    XCTAssertEqual(ScreenUDPWire.maxInner, 1164)
    XCTAssertEqual(ScreenUDPWire.shardStride, 1140)
  }
}

/// Deterministic PRNG for reproducible shuffles and loss patterns.
struct SplitMix64 {
  var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
  /// Uniform in [0, 1).
  mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
