import Darwin
import XCTest
@testable import ShinphonyRemoteScreen

/// PR-A2 (#939): the non-blocking Darwin UDP socket (IPv4, IPv6, batch drain,
/// best-effort DSCP, clean close) and the media client over an injectable
/// transport.
final class ScreenUDPSocketTests: XCTestCase {
  /// A plain UDP socket on loopback that echoes what it gets, prefixed with 0xEE.
  private final class EchoServer {
    let fd: Int32
    let port: UInt16
    private var thread: Thread?
    private(set) var received = 0

    init?(family: Int32) {
      let sock = socket(family, SOCK_DGRAM, IPPROTO_UDP)
      guard sock >= 0 else { return nil }
      var timeout = timeval(tv_sec: 0, tv_usec: 200_000)
      setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
      var storage = sockaddr_storage()
      let len: socklen_t
      if family == AF_INET6 {
        var a = sockaddr_in6()
        a.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        a.sin6_family = sa_family_t(AF_INET6)
        a.sin6_addr = in6addr_loopback
        len = socklen_t(MemoryLayout<sockaddr_in6>.size)
        withUnsafeMutableBytes(of: &storage) { dst in withUnsafeBytes(of: a) { dst.copyMemory(from: $0) } }
      } else {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutableBytes(of: &storage) { dst in withUnsafeBytes(of: a) { dst.copyMemory(from: $0) } }
      }
      let bound = withUnsafePointer(to: &storage) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(sock, $0, len) }
      }
      guard bound == 0 else { Darwin.close(sock); return nil }
      var name = sockaddr_storage()
      var nameLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
      _ = withUnsafeMutablePointer(to: &name) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(sock, $0, &nameLen) }
      }
      // sin_port / sin6_port: network order, same offset.
      port = withUnsafeBytes(of: &name) { UInt16($0[2]) << 8 | UInt16($0[3]) }
      fd = sock
    }

    func run(count: Int) {
      let fd = self.fd
      let t = Thread { [weak self] in
        var buf = [UInt8](repeating: 0, count: 2048)
        var from = sockaddr_storage()
        var handled = 0
        while handled < count {
          var fromLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
          let n = withUnsafeMutablePointer(to: &from) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &fromLen) }
          }
          if n <= 0 { continue }
          handled += 1
          self?.received += 1
          var reply = [UInt8(0xEE)] + buf.prefix(n)
          _ = withUnsafePointer(to: &from) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, &reply, reply.count, 0, $0, fromLen) }
          }
        }
      }
      thread = t
      t.start()
    }

    deinit { Darwin.close(fd) }
  }

  private func roundTrip(family: Int32, address: [UInt8]) throws {
    let server = try XCTUnwrap(EchoServer(family: family), "loopback \(family) unavailable")
    let burst = 40
    server.run(count: burst)
    let lock = NSLock()
    var got: [[UInt8]] = []
    var batches = 0
    let socket = try ScreenUDPSocket(remote: ScreenUDPEndpoint(address: address, port: server.port),
                                     queue: DispatchQueue(label: "udp-test")) { datagrams in
      lock.lock(); got.append(contentsOf: datagrams); batches += 1; lock.unlock()
    }
    XCTAssertGreaterThan(socket.localPort, 0)
    XCTAssertEqual(socket.trafficClass, 0, "best effort (DSCP 0), never above SSH")
    for i in 0..<burst { XCTAssertTrue(socket.send([UInt8(i), 1, 2, 3])) }
    XCTAssertTrue(eventually(5) { lock.lock(); defer { lock.unlock() }; return got.count == burst })
    lock.lock()
    XCTAssertEqual(Set(got.map { $0[1] }), Set((0..<burst).map { UInt8($0) }))
    XCTAssertTrue(got.allSatisfy { $0.first == 0xEE && $0.count == 5 })
    print("SCREEN_UDP_SOCKET family=\(family == AF_INET6 ? "ipv6" : "ipv4") datagrams=\(got.count) batches=\(batches)")
    lock.unlock()
    socket.close()
    XCTAssertTrue(socket.isClosed)
    XCTAssertFalse(socket.send([1]), "nothing leaves a closed socket")
  }

  func testIPv4LoopbackRoundTripAndBatchDrain() throws {
    try roundTrip(family: AF_INET, address: [127, 0, 0, 1])
  }

  func testIPv6LoopbackRoundTrip() throws {
    try roundTrip(family: AF_INET6, address: [UInt8](repeating: 0, count: 15) + [1])
  }

  func testEndpointSockaddrKeepsIPv6ScopeID() throws {
    let link = ScreenUDPEndpoint(address: [0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [1], port: 47320, scopeID: 7)
    let (storage, len) = try XCTUnwrap(link.sockaddr())
    XCTAssertEqual(Int(len), MemoryLayout<sockaddr_in6>.size)
    let sin6 = withUnsafeBytes(of: storage) { $0.load(as: sockaddr_in6.self) }
    XCTAssertEqual(sin6.sin6_scope_id, 7)
    XCTAssertEqual(UInt16(bigEndian: sin6.sin6_port), 47320)
    XCTAssertNil(ScreenUDPEndpoint(address: [1, 2, 3], port: 1).sockaddr(), "neither IPv4 nor IPv6")
  }

  // MARK: Media client over a mock transport

  private final class MockTransport: ScreenUDPTransport {
    var sent: [[UInt8]] = []
    var closed = false
    func send(_ datagram: [UInt8]) -> Bool { guard !closed else { return false }; sent.append(datagram); return true }
    func close() { closed = true }
  }

  func testMediaClientProbesDeliversFramesAndWipesOnClose() throws {
    let secret = [UInt8](repeating: 0x11, count: 32)
    let offer = ScreenUDPOffer(udpVersion: 1, udpPort: 47320, sessionId: 42, masterSecret: Data(secret),
                               maxUdpPayload: 1200, flags: 0)
    var transports: [MockTransport] = []
    var deliver: (([[UInt8]]) -> Void)?
    var frames: [UInt32] = []
    var now: Int64 = 1_000
    let client = try XCTUnwrap(ScreenUDPMediaClient(
      offer: offer, peer: ScreenUDPEndpoint(address: [192, 0, 2, 10], port: 0), nowUs: { now },
      makeTransport: { endpoint, onDatagrams in
        XCTAssertEqual(endpoint.port, 47320, "the offered port on the SSH peer's address")
        XCTAssertEqual(endpoint.address, [192, 0, 2, 10])
        let t = MockTransport(); transports.append(t); deliver = onDatagrams; return t
      },
      onFrames: { frames.append(contentsOf: $0.map(\.frameSeq)) }))
    XCTAssertEqual(transports.count, 0, "no socket before start")
    try client.start()
    XCTAssertEqual(transports.count, 1)
    XCTAssertTrue(client.sendProbe(nonce: 77))
    XCTAssertEqual(transports[0].sent.last?.count, 100)

    let host = ScreenUDPTestHost(masterSecret: secret, sessionId: 42)
    let ack = try XCTUnwrap(host.answerProbe(try XCTUnwrap(transports[0].sent.last), fromIP: [198, 51, 100, 23],
                                             port: 50123, nowUs: 5))
    deliver?([ack])
    XCTAssertEqual(client.probeAck?.probeNonce, 77)
    client.seedDecoded(frameSeq: 3)
    host.submit(frameSeq: 4, keyframe: false, envelope: screenUDPFrameBytes(4, 3_000))
    now = 2_000
    deliver?(host.flush(nowUs: 2))
    XCTAssertEqual(frames, [4])
    now = 60_000
    client.tick(sshRttMs: 30)
    XCTAssertGreaterThanOrEqual(transports[0].sent.count, 2, "20 Hz feedback goes out")
    let fb = try XCTUnwrap(host.channel.openDetailed(try XCTUnwrap(transports[0].sent.last)).inner)
    XCTAssertEqual(ScreenUDPMediaFeedback(decoding: fb)?.lastDecodedFrameSeq, 4)

    client.close()
    XCTAssertTrue(transports[0].closed)
    XCTAssertFalse(client.sendProbe(nonce: 78))
    XCTAssertTrue(client.isClosed)
  }

  func testMediaClientRefusesUnknownVersionOrShortSecret() {
    let ok = ScreenUDPOffer(udpVersion: 1, udpPort: 1, sessionId: 1, masterSecret: Data(count: 32),
                            maxUdpPayload: 1200, flags: 0)
    var v2 = ok; v2.udpVersion = 2
    var noPort = ok; noPort.udpPort = 0
    for offer in [v2, noPort] {
      XCTAssertNil(ScreenUDPMediaClient(offer: offer, peer: ScreenUDPEndpoint(address: [192, 0, 2, 1], port: 0),
                                        nowUs: { 0 }, makeTransport: { _, _ in MockTransport() }, onFrames: { _ in }))
    }
  }
}
