import XCTest
@testable import ShinphonyRemoteScreen

/// PR-A2 (#939): the Engine C TCP control messages of UDP media v1 (spec §5.1)
/// and the `HAS_FRAME_SEQ` VideoFrame flag (§5.2), backward compatible with 1.3.1.
final class ScreenUDPControlWireTests: XCTestCase {
  private func roundTrip(_ m: ScreenHostMessage) throws -> ScreenHostMessage? {
    try ScreenHostReader().feed(m.encoded()).first
  }

  func testUdpOfferLayout() throws {
    let secret = Data((0..<32).map { UInt8($0) })
    let offer = ScreenHostMessage.udpOffer(ScreenUDPOffer(udpVersion: 1, udpPort: 0xC350, sessionId: 0x0102_0304_0506_0708,
                                                          masterSecret: secret, maxUdpPayload: 1200, flags: 0x01))
    let bytes = offer.encoded()
    XCTAssertEqual(bytes.prefix(5), Data([0x90, 0, 0, 0, 47]))
    var payload = Data([0, 1, 0xC3, 0x50, 1, 2, 3, 4, 5, 6, 7, 8])
    payload.append(secret)
    payload.append(contentsOf: [0x04, 0xB0, 0x01])
    XCTAssertEqual(bytes.dropFirst(5), payload)
    XCTAssertEqual(try roundTrip(offer), offer)
    // A short secret is malformed (never a truncated key).
    var bad = Data([0x90, 0, 0, 0, 46])
    bad.append(payload.prefix(46))
    XCTAssertThrowsError(try ScreenHostReader().feed(bad))
  }

  func testUdpActivateLayout() throws {
    let m = ScreenHostMessage.udpActivate(sessionId: 0x1122_3344_5566_7788, generation: 3,
                                          probeNonce: 0x0102_0304_0506_0708, pathToken: 0xF643_E795)
    XCTAssertEqual(m.encoded(), Data([0x28, 0, 0, 0, 22,
                                      0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88,
                                      0, 3,
                                      1, 2, 3, 4, 5, 6, 7, 8,
                                      0xF6, 0x43, 0xE7, 0x95]))
    XCTAssertEqual(try roundTrip(m), m)
  }

  func testUdpDeactivateBothDirections() throws {
    let c2h = ScreenHostMessage.udpDeactivate(sessionId: 9, lastDecodedFrameSeq: 418,
                                              reason: ScreenUDPDeactivateReason.timeout.rawValue)
    XCTAssertEqual(c2h.encoded(), Data([0x29, 0, 0, 0, 13, 0, 0, 0, 0, 0, 0, 0, 9, 0, 0, 0x01, 0xA2, 1]))
    XCTAssertEqual(try roundTrip(c2h), c2h)
    let h2c = ScreenHostMessage.hostUdpDeactivate(sessionId: 9, lastDecodedFrameSeq: 418,
                                                  reason: ScreenUDPDeactivateReason.pathChange.rawValue)
    XCTAssertEqual(h2c.encoded(), Data([0x91, 0, 0, 0, 13, 0, 0, 0, 0, 0, 0, 0, 9, 0, 0, 0x01, 0xA2, 3]))
    XCTAssertEqual(try roundTrip(h2c), h2c)
    XCTAssertEqual(ScreenUDPDeactivateReason.lossThreshold.rawValue, 2)
    XCTAssertEqual(ScreenUDPDeactivateReason.userSSHOnly.rawValue, 4)
  }

  func testTcpMediaFeedbackIs20Bytes() throws {
    let m = ScreenHostMessage.tcpMediaFeedback(lastDecodedFrameSeq: 1000, ackedVideoBytes: 0x0000_0001_0000_0002,
                                               receivedKbps: 4500, owdGradientUs: -2)
    let bytes = m.encoded()
    XCTAssertEqual(bytes.prefix(5), Data([0x2A, 0, 0, 0, 20]))
    XCTAssertEqual(bytes.dropFirst(5), Data([0, 0, 0x03, 0xE8, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0x11, 0x94,
                                             0xFF, 0xFF, 0xFF, 0xFE]))
    XCTAssertEqual(try roundTrip(m), m)
  }

  func testVideoFrameWithoutFrameSeqIsByteIdenticalTo131() throws {
    // 1.3.1 layout: u64 capture_micros, u8 flags (bit 0 keyframe), access unit.
    let legacy = Data([0x83, 0, 0, 0, 14, 0, 0, 0, 0, 0, 0, 0, 77, 1, 0, 0, 0, 1, 9])
    let m = ScreenHostMessage.videoFrame(captureMicros: 77, keyframe: true, data: Data([0, 0, 0, 1, 9]))
    XCTAssertEqual(m.encoded(), legacy)
    XCTAssertEqual(try ScreenHostReader().feed(legacy), [m])
    guard case let .videoFrame(_, _, frameSeq, _) = m else { return XCTFail() }
    XCTAssertNil(frameSeq)
  }

  func testVideoFrameHasFrameSeqFlag() throws {
    let m = ScreenHostMessage.videoFrame(captureMicros: 5, keyframe: false, frameSeq: 0x0102_0304, data: Data([7, 7]))
    XCTAssertEqual(m.encoded(), Data([0x83, 0, 0, 0, 15, 0, 0, 0, 0, 0, 0, 0, 5, 0x02, 1, 2, 3, 4, 7, 7]))
    XCTAssertEqual(try roundTrip(m), m)
    let key = ScreenHostMessage.videoFrame(captureMicros: 5, keyframe: true, frameSeq: 9, data: Data([1]))
    XCTAssertEqual(key.encoded()[13], 0x03)
    XCTAssertEqual(try roundTrip(key), key)
    // HAS_FRAME_SEQ with no room for the u32 is malformed.
    XCTAssertThrowsError(try ScreenHostReader().feed(Data([0x83, 0, 0, 0, 11, 0, 0, 0, 0, 0, 0, 0, 5, 0x02, 1, 2])))
  }

  func testOldClientsSkipNewHostMessagesAndOldHostsSkipNewClientMessages() throws {
    // Unknown types are skipped by length: a 1.3.2 host's UdpOffer between
    // two known messages costs a 1.3.1 reader nothing (simulated with an
    // unassigned type of the same shape).
    var stream = ScreenHostMessage.pong(1).encoded()
    var unknown = ScreenHostMessage.udpOffer(ScreenUDPOffer(udpVersion: 1, udpPort: 1, sessionId: 1,
                                                            masterSecret: Data(count: 32), maxUdpPayload: 1200,
                                                            flags: 0)).encoded()
    unknown[0] = 0x9F
    stream.append(unknown)
    stream.append(ScreenHostMessage.pong(2).encoded())
    XCTAssertEqual(try ScreenHostReader().feed(stream), [.pong(1), .pong(2)])
  }
}
