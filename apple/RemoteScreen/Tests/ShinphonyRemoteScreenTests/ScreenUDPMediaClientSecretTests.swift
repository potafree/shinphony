import Foundation
import XCTest
@testable import ShinphonyRemoteScreen

/// PR-A3 (#939): the master secret of a UdpOffer lives only in the derived keys; the client keeps the offer without it.
final class ScreenUDPMediaClientSecretTests: XCTestCase {
  private final class NullTransport: ScreenUDPTransport {
    func send(_ datagram: [UInt8]) -> Bool { true }
    func close() {}
  }

  func testClientDoesNotRetainTheOfferSecretAndStillProbes() throws {
    let secret = Data(repeating: 0x42, count: 32)
    let offer = ScreenUDPOffer(udpVersion: 1, udpPort: 47320, sessionId: 7, masterSecret: secret, maxUdpPayload: 1200,
                               flags: 0)
    let client = try XCTUnwrap(ScreenUDPMediaClient(
      offer: offer, peer: ScreenUDPEndpoint(address: [10, 0, 0, 2], port: 22), nowUs: { 1 },
      makeTransport: { _, _ in NullTransport() }, onFrames: { _ in }))
    XCTAssertTrue(client.offer.masterSecret.isEmpty, "secret kept after the keys were derived")
    XCTAssertEqual(client.offer.sessionId, 7)
    XCTAssertEqual(client.endpoint.port, 47320)
    try client.start()
    XCTAssertTrue(client.sendProbe(nonce: 1))
    client.close()
    XCTAssertTrue(client.isClosed)
  }
}
