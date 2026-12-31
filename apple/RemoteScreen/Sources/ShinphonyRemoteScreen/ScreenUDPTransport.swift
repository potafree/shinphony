import Darwin
import Foundation

/// Where UDP media goes: the exact address the SSH socket is connected to
/// (`getpeername`, never a fresh DNS answer) and the port of the host's
/// UdpOffer. address is 4 (IPv4) or 16 (IPv6) bytes; scopeID keeps IPv6
/// link-local (`fe80::…%en0`) routable.
public struct ScreenUDPEndpoint: Equatable, Hashable, Sendable {
  public var address: [UInt8]
  public var port: UInt16
  public var scopeID: UInt32

  public init(address: [UInt8], port: UInt16, scopeID: UInt32 = 0) {
    self.address = address; self.port = port; self.scopeID = scopeID
  }

  public var isIPv6: Bool { address.count == 16 }

  /// The sockaddr for connect/sendto; nil unless 4 or 16 address bytes.
  public func sockaddr() -> (sockaddr_storage, socklen_t)? {
    var storage = sockaddr_storage()
    switch address.count {
    case 4:
      var a = sockaddr_in()
      a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      a.sin_family = sa_family_t(AF_INET)
      a.sin_port = port.bigEndian
      withUnsafeMutableBytes(of: &a.sin_addr) { $0.copyBytes(from: address) }
      withUnsafeMutableBytes(of: &storage) { dst in withUnsafeBytes(of: a) { dst.copyMemory(from: $0) } }
      return (storage, socklen_t(MemoryLayout<sockaddr_in>.size))
    case 16:
      var a = sockaddr_in6()
      a.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
      a.sin6_family = sa_family_t(AF_INET6)
      a.sin6_port = port.bigEndian
      a.sin6_scope_id = scopeID
      withUnsafeMutableBytes(of: &a.sin6_addr) { $0.copyBytes(from: address) }
      withUnsafeMutableBytes(of: &storage) { dst in withUnsafeBytes(of: a) { dst.copyMemory(from: $0) } }
      return (storage, socklen_t(MemoryLayout<sockaddr_in6>.size))
    default:
      return nil
    }
  }
}

/// The datagram seam: the real socket in the app, a mock in tests.
public protocol ScreenUDPTransport: AnyObject {
  /// False when the datagram did not leave (closed, would block, no route).
  @discardableResult func send(_ datagram: [UInt8]) -> Bool
  func close()
}

public enum ScreenUDPSocketError: Error, Equatable {
  case badAddress
  case socket(errno: Int32)
}

/// A non-blocking Darwin `SOCK_DGRAM` socket connected to one peer (the
/// kernel then drops datagrams from anyone else). Reads drain in batches on
/// a DispatchSourceRead; sends are best effort (DSCP 0, never above the SSH
/// socket: spec §5.3); no IP fragmentation.
public final class ScreenUDPSocket: ScreenUDPTransport {
  /// Datagrams read per batch at most.
  public static let batchLimit = 64

  private let fd: Int32
  private let source: DispatchSourceRead
  private let lock = NSLock()
  private var closed = false
  public let localPort: UInt16
  public let remote: ScreenUDPEndpoint

  /// onDatagrams runs on queue with every datagram read in one drain.
  public init(remote: ScreenUDPEndpoint, queue: DispatchQueue,
              onDatagrams: @escaping ([[UInt8]]) -> Void) throws {
    guard let (storage, length) = remote.sockaddr() else { throw ScreenUDPSocketError.badAddress }
    let family = remote.isIPv6 ? AF_INET6 : AF_INET
    let fd = Darwin.socket(family, SOCK_DGRAM, IPPROTO_UDP)
    guard fd >= 0 else { throw ScreenUDPSocketError.socket(errno: errno) }
    var ok = false
    defer { if !ok { Darwin.close(fd) } }
    let flags = fcntl(fd, F_GETFL, 0)
    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
      throw ScreenUDPSocketError.socket(errno: errno)
    }
    var one: Int32 = 1, zero: Int32 = 0
    let intSize = socklen_t(MemoryLayout<Int32>.size)
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, intSize)
    // Best effort: DSCP 0 (AC_BE), so interactive SSH input is never queued
    // behind video on Wi-Fi WMM; and no fragmentation (payloads are <= 1200 B).
    if family == AF_INET6 {
      _ = setsockopt(fd, IPPROTO_IPV6, IPV6_TCLASS, &zero, intSize)
      _ = setsockopt(fd, IPPROTO_IPV6, 62 /* IPV6_DONTFRAG, netinet6/in6.h; not imported */, &one, intSize)
    } else {
      _ = setsockopt(fd, IPPROTO_IP, IP_TOS, &zero, intSize)
      _ = setsockopt(fd, IPPROTO_IP, IP_DONTFRAG, &one, intSize)
    }
    var buffer: Int32 = 1 << 20
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &buffer, intSize)
    var addr = storage
    let rc = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, length) }
    }
    guard rc == 0 else { throw ScreenUDPSocketError.socket(errno: errno) }
    var bound = sockaddr_storage()
    var boundLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
    _ = withUnsafeMutablePointer(to: &bound) {
      $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) { getsockname(fd, $0, &boundLen) }
    }
    // sin_port and sin6_port share an offset (2) in network order.
    localPort = withUnsafeBytes(of: &bound) { UInt16($0[2]) << 8 | UInt16($0[3]) }
    self.fd = fd
    self.remote = remote
    source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
    source.setEventHandler {
      var batch: [[UInt8]] = []
      var buf = [UInt8](repeating: 0, count: 2048)
      while batch.count < Self.batchLimit {
        let n = buf.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress, $0.count, 0) }
        if n < 0 {
          // EAGAIN: drained. ECONNREFUSED (ICMP port unreachable) and the
          // rest: nothing to deliver; the media timeout decides on fallback.
          break
        }
        batch.append(Array(buf.prefix(n)))
      }
      if !batch.isEmpty { onDatagrams(batch) }
    }
    source.setCancelHandler { Darwin.close(fd) }
    ok = true
    source.resume()
  }

  public var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }

  /// The traffic class in use (0 = best effort).
  public var trafficClass: Int32 {
    var v: Int32 = -1
    var len = socklen_t(MemoryLayout<Int32>.size)
    if remote.isIPv6 {
      getsockopt(fd, IPPROTO_IPV6, IPV6_TCLASS, &v, &len)
    } else {
      getsockopt(fd, IPPROTO_IP, IP_TOS, &v, &len)
    }
    return v
  }

  @discardableResult
  public func send(_ datagram: [UInt8]) -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard !closed, datagram.count <= ScreenUDPWire.maxDatagram else { return false }
    let n = datagram.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
    return n == datagram.count
  }

  /// Stops reading and closes the socket (on the source's cancel handler).
  public func close() {
    lock.lock()
    let was = closed
    closed = true
    lock.unlock()
    if !was { source.cancel() }
  }

  deinit { close() }
}

/// One UDP media path for a session (#939, PR-A2): the socket (or a mock),
/// the keys and reassembly, probing and 20 Hz feedback. PR-A3's
/// ScreenSessionController drives the state machine (probe budget, fallback,
/// roaming) on top; this type only does what it is told. Not thread-safe:
/// call it on the queue the transport delivers on.
public final class ScreenUDPMediaClient {
  public typealias TransportFactory =
    (_ endpoint: ScreenUDPEndpoint, _ onDatagrams: @escaping ([[UInt8]]) -> Void) throws -> ScreenUDPTransport

  /// The offer without its secret (PR-A3): the keys are derived once in init and the master secret is not kept.
  public let offer: ScreenUDPOffer
  public let endpoint: ScreenUDPEndpoint
  private let session: ScreenUDPMediaSession
  private let makeTransport: TransportFactory
  private let nowUs: () -> Int64
  private let onFrames: ([ScreenUDPCompletedFrame]) -> Void
  private var transport: ScreenUDPTransport?
  private var nextFeedbackUs: Int64 = 0
  public static let feedbackIntervalUs: Int64 = 50_000

  /// nil for an offer this client cannot use (unknown version, no port,
  /// short secret, peer neither IPv4 nor IPv6). peer is the SSH peer
  /// (`getpeername`); its port is replaced with the offered one.
  public init?(offer: ScreenUDPOffer, peer: ScreenUDPEndpoint, nowUs: @escaping () -> Int64,
               makeTransport: @escaping TransportFactory, onFrames: @escaping ([ScreenUDPCompletedFrame]) -> Void) {
    guard offer.udpVersion == 1, offer.udpPort != 0, offer.masterSecret.count == 32,
          peer.address.count == 4 || peer.address.count == 16 else { return nil }
    var redacted = offer
    redacted.masterSecret = Data()
    self.offer = redacted
    endpoint = ScreenUDPEndpoint(address: peer.address, port: offer.udpPort, scopeID: peer.scopeID)
    session = ScreenUDPMediaSession(masterSecret: [UInt8](offer.masterSecret), sessionId: offer.sessionId)
    self.makeTransport = makeTransport
    self.nowUs = nowUs
    self.onFrames = onFrames
  }

  /// A client on a real socket whose reads arrive on queue.
  public convenience init?(offer: ScreenUDPOffer, peer: ScreenUDPEndpoint, queue: DispatchQueue,
                           nowUs: @escaping () -> Int64, onFrames: @escaping ([ScreenUDPCompletedFrame]) -> Void) {
    self.init(offer: offer, peer: peer, nowUs: nowUs, makeTransport: { endpoint, deliver in
      try ScreenUDPSocket(remote: endpoint, queue: queue, onDatagrams: deliver)
    }, onFrames: onFrames)
  }

  public var media: ScreenUDPMediaSession { session }
  public var probeAck: ScreenUDPProbeAck? { session.probeAck }
  public var isClosed: Bool { session.isClosed }

  /// Opens the socket.
  public func start() throws {
    guard transport == nil, !session.isClosed else { return }
    transport = try makeTransport(endpoint) { [weak self] in self?.handle($0) }
  }

  @discardableResult
  public func sendProbe(nonce: UInt64) -> Bool {
    guard let transport, let d = session.makeProbe(nonce: nonce, nowUs: nowUs()) else { return false }
    return transport.send(d)
  }

  public func seedDecoded(frameSeq: UInt32) { session.seedDecoded(frameSeq: frameSeq) }

  /// Datagrams in (the transport's queue).
  public func handle(_ datagrams: [[UInt8]]) {
    let now = nowUs()
    for d in datagrams { _ = session.receive(d, nowUs: now) }
    let frames = session.takeDecodable(nowUs: now)
    if !frames.isEmpty { onFrames(frames) }
    if session.hasUrgentFeedback(nowUs: now) { sendFeedback(now: now, sshRttMs: session.rttMs) }
  }

  /// Call every few ms (or at least at 20 Hz): expiry, NACKs, feedback.
  public func tick(sshRttMs: Int) {
    let now = nowUs()
    let frames = session.takeDecodable(nowUs: now)
    if !frames.isEmpty { onFrames(frames) }
    if now >= nextFeedbackUs || session.hasUrgentFeedback(nowUs: now) {
      sendFeedback(now: now, sshRttMs: sshRttMs)
      if now >= nextFeedbackUs { nextFeedbackUs = now + Self.feedbackIntervalUs }
    }
  }

  private func sendFeedback(now: Int64, sshRttMs: Int) {
    guard let transport, let d = session.makeFeedback(nowUs: now, sshRttMs: sshRttMs) else { return }
    transport.send(d)
  }

  /// Closes the socket and zeroes the keys (pause, fallback, teardown).
  public func close() {
    transport?.close()
    transport = nil
    session.close()
  }

  deinit { close() }
}
