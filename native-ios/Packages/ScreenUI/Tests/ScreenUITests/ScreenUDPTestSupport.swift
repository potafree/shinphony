import Foundation
import ScreenUI
import ShinphonyRemoteScreen

/// Manual monotonic microseconds shared by the driver and the test (#939 PR-A3).
final class ManualMicros: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64

    init(_ start: Int64 = 1_000_000) { value = start }

    var now: Int64 { lock.withLock { value } }
    var nowMs: Int64 { now / 1_000 }

    func advance(ms: Int64) { lock.withLock { value += ms * 1_000 } }
    func set(_ us: Int64) { lock.withLock { value = us } }
}

/// One fake datagram socket the driver opened.
final class FakeUDPSocket: ScreenUDPTransport {
    let endpoint: ScreenUDPEndpoint
    let deliver: ([[UInt8]]) -> Void
    private(set) var sent: [[UInt8]] = []
    private(set) var isClosed = false

    init(endpoint: ScreenUDPEndpoint, deliver: @escaping ([[UInt8]]) -> Void) {
        self.endpoint = endpoint
        self.deliver = deliver
    }

    @discardableResult
    func send(_ datagram: [UInt8]) -> Bool {
        guard !isClosed else { return false }
        sent.append(datagram)
        return true
    }

    func close() { isClosed = true }
}

/// The fake network: every socket the driver opens, on the driver's queue.
final class FakeUDPNetwork: @unchecked Sendable {
    let queue = DispatchQueue(label: "test.screen.udp")
    private(set) var sockets: [FakeUDPSocket] = []
    var failOpen = false

    var factory: ScreenUDPMediaClient.TransportFactory {
        { [self] endpoint, deliver in
            if failOpen { throw ScreenUDPSocketError.socket(errno: 50) }
            let socket = FakeUDPSocket(endpoint: endpoint, deliver: deliver)
            sockets.append(socket)
            return socket
        }
    }

    var current: FakeUDPSocket? { queue.sync { sockets.last } }
    var openCount: Int { queue.sync { sockets.count } }
    var totalSent: Int { queue.sync { sockets.reduce(0) { $0 + $1.sent.count } } }

    /// Datagrams from the host into the newest open socket, on the driver's queue (as the real socket does).
    func deliver(_ datagrams: [[UInt8]]) {
        queue.sync {
            guard let socket = sockets.last, !socket.isClosed else { return }
            socket.deliver(datagrams)
        }
    }

    /// Takes what the newest socket sent since the last call.
    func drainSent() -> [[UInt8]] {
        queue.sync {
            guard let socket = sockets.last else { return [] }
            let out = socket.sent
            socket.clearSent()
            return out
        }
    }
}

extension FakeUDPSocket {
    fileprivate func clearSent() { sent.removeAll() }
}

/// The host end of UDP media v1, enough for the state machine tests: probe answers, shards, heartbeats.
final class MiniUDPHost {
    static let secret = [UInt8](repeating: 0x5A, count: 32)
    static let sessionId: UInt64 = 0x1122_3344_5566_7788

    let keys: ScreenUDPSessionKeys
    private(set) var channel: ScreenUDPSecureChannel
    private(set) var probesSeen = 0
    private(set) var feedbacks: [ScreenUDPMediaFeedback] = []

    init() {
        keys = ScreenUDPSessionKeys(masterSecret: Self.secret, sessionId: Self.sessionId)
        channel = ScreenUDPSecureChannel(keys: keys, sessionId: Self.sessionId, side: .host)
    }

    /// A fresh host session (the host sends a new UdpOffer after Resume: new replay windows).
    func restart() {
        channel = ScreenUDPSecureChannel(keys: keys, sessionId: Self.sessionId, side: .host)
    }

    static func offer(port: UInt16 = 47320) -> ScreenUDPOffer {
        ScreenUDPOffer(udpVersion: 1, udpPort: port, sessionId: sessionId, masterSecret: Data(secret),
                       maxUdpPayload: 1200, flags: 0)
    }

    /// PROBE_REQ → PROBE_ACK (the generation follows the probe's header).
    func answer(_ datagram: [UInt8], nowUs: Int64) -> [UInt8]? {
        guard case let .ok(header, inner) = channel.openDetailed(datagram) else { return nil }
        switch header.type {
        case .probeReq:
            guard let req = ScreenUDPProbeReq(decoding: inner) else { return nil }
            probesSeen += 1
            if header.generation != channel.generation { channel.generation = header.generation }
            let token = ScreenUDPCrypto.pathToken(tokenKey: keys.token, ip: [127, 0, 0, 1], port: 50_000,
                                                  probeNonce: req.probeNonce)
            let ack = ScreenUDPProbeAck(probeNonce: req.probeNonce, clientMonoUs: req.clientMonoUs,
                                        hostMonoUs: UInt64(nowUs), pathToken: token)
            return channel.seal(.probeAck, inner: ack.encoded())
        case .mediaFeedback:
            if let f = ScreenUDPMediaFeedback(decoding: inner) { feedbacks.append(f) }
            return nil
        default:
            return nil
        }
    }

    /// Every shard of one frame (data + parity), sealed.
    func frame(_ seq: UInt32, keyframe: Bool, bytes: Int = 600, fec: ScreenUDPFecParams? = nil,
               nowUs: Int64) -> [[UInt8]] {
        let info = ScreenUDPFrameInfo(frameSeq: seq, captureDelta100us: 0, formatEpoch: 0, regionEpoch: 0,
                                      flags: keyframe ? ScreenUDPWire.flagKeyframe : 0)
        let sample = [UInt8](repeating: UInt8(truncatingIfNeeded: seq), count: bytes)
        let packets = ScreenUDPSharder.packetize(frame: info, envelope: ScreenUDPEnvelope.build(meta: nil, sample: sample),
                                                 fec: fec ?? ScreenUDPFecParams(maxK: 16, m: 1))
        return packets.compactMap { packet in
            var inner = packet.inner
            ScreenUDPVideoShardHeader.stampSendMicros(&inner, micros: UInt32(truncatingIfNeeded: nowUs))
            return channel.seal(packet.type, inner: inner)
        }
    }

    func heartbeat(nowUs: Int64) -> [UInt8] {
        channel.seal(.heartbeat, inner: ScreenUDPHeartbeat(senderMonoUs: UInt64(nowUs), echoedPeerMonoUs: 0).encoded())!
    }
}

/// The SSH side as the driver sees it: what it sent on TCP and the frames it handed to the decoder.
final class FakeUDPControlChannel: ScreenUDPControlChannel, @unchecked Sendable {
    struct Activate: Equatable {
        var sessionId: UInt64, generation: UInt16, probeNonce: UInt64, pathToken: UInt32
    }
    struct Deactivate: Equatable {
        var sessionId: UInt64, lastDecodedFrameSeq: UInt32, reason: ScreenUDPDeactivateReason
    }
    enum Decoded: Equatable {
        case tcp(UInt32)
        case udp(UInt32)
    }

    private let lock = NSLock()
    private var _last: UInt32 = 0
    private var _activates: [Activate] = []
    private var _deactivates: [Deactivate] = []
    private var _feedbacks: [(UInt32, UInt64, UInt32)] = []
    private var _decoded: [Decoded] = []
    private var _duplicates = 0
    private var _gaps = 0
    weak var driver: ScreenUDPPathDriver?

    var lastDecodedFrameSeq: UInt32 { lock.withLock { _last } }
    var activates: [Activate] { lock.withLock { _activates } }
    var deactivates: [Deactivate] { lock.withLock { _deactivates } }
    var tcpFeedbackCount: Int { lock.withLock { _feedbacks.count } }
    var tcpFeedbacks: [(UInt32, UInt64, UInt32)] { lock.withLock { _feedbacks } }
    var decoded: [Decoded] { lock.withLock { _decoded } }
    /// Frames that reached the decoder twice / that skipped a predecessor (a black or smeared frame).
    var duplicates: Int { lock.withLock { _duplicates } }
    var gaps: Int { lock.withLock { _gaps } }

    /// SSH decodes frame `seq` (TCP is reliable and in order).
    func decodeTCP(_ seq: UInt32) {
        lock.withLock { record(seq, keyframe: false, entry: .tcp(seq)) }
        driver?.noteFrameDecoded(frameSeq: seq)
    }

    func receiveUDPFrame(_ frame: ScreenUDPCompletedFrame) {
        lock.withLock { record(frame.frameSeq, keyframe: frame.isKeyframe, entry: .udp(frame.frameSeq)) }
        driver?.noteFrameDecoded(frameSeq: frame.frameSeq)
    }

    private func record(_ seq: UInt32, keyframe: Bool, entry: Decoded) {
        if _last != 0 && Int32(bitPattern: seq &- _last) <= 0 { _duplicates += 1; return }
        if _last != 0 && !keyframe && seq != _last &+ 1 { _gaps += 1 }
        _last = seq
        _decoded.append(entry)
    }

    func sendUDPActivate(sessionId: UInt64, generation: UInt16, probeNonce: UInt64, pathToken: UInt32) {
        lock.withLock { _activates.append(Activate(sessionId: sessionId, generation: generation, probeNonce: probeNonce,
                                                   pathToken: pathToken)) }
    }

    func sendUDPDeactivate(sessionId: UInt64, lastDecodedFrameSeq: UInt32, reason: ScreenUDPDeactivateReason) {
        lock.withLock { _deactivates.append(Deactivate(sessionId: sessionId, lastDecodedFrameSeq: lastDecodedFrameSeq,
                                                       reason: reason)) }
    }

    func sendTCPMediaFeedback(lastDecodedFrameSeq: UInt32, ackedVideoBytes: UInt64, receivedKbps: UInt32,
                              owdGradientUs: Int32) {
        lock.withLock { _feedbacks.append((lastDecodedFrameSeq, ackedVideoBytes, receivedKbps)) }
    }
}

/// A driver wired to the fakes, ticked by hand.
final class UDPDriverRig {
    let clock = ManualMicros()
    let net = FakeUDPNetwork()
    let host = MiniUDPHost()
    let channel = FakeUDPControlChannel()
    let driver: ScreenUDPPathDriver
    private let modesBox = ModeLog()

    final class ModeLog: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [ScreenTransportMode] = []
        func append(_ m: ScreenTransportMode) { lock.withLock { items.append(m) } }
        var all: [ScreenTransportMode] { lock.withLock { items } }
    }

    init(route: ScreenUDPRoute = ScreenUDPRoute(peerAddress: [127, 0, 0, 1]), userEnabled: Bool = true,
         tcpBytes: @escaping @Sendable () -> Int = { 0 }) {
        let clock = self.clock
        let counter = NonceCounter()
        let modes = modesBox
        driver = ScreenUDPPathDriver(
            route: route,
            userEnabled: userEnabled,
            environment: ScreenUDPEnvironment(
                nowUs: { clock.now },
                makeNonce: { counter.next() },
                makeTransport: net.factory,
                runsTimer: false
            ),
            queue: net.queue,
            tcpBytesIn: tcpBytes,
            onModeChange: { modes.append($0) }
        )
        channel.driver = driver
        driver.attach(channel)
    }

    var modes: [ScreenTransportMode] { modesBox.all }
    var mode: ScreenTransportMode { driver.snapshot().mode }

    /// Ticks every `step` ms for `ms` ms; after each tick the host answers what the client sent (when `answer`).
    func run(ms: Int64, step: Int64 = 10, answer: Bool = true, every: ((Int64) -> Void)? = nil) {
        var elapsed: Int64 = 0
        while elapsed < ms {
            clock.advance(ms: step)
            elapsed += step
            driver.tickForTesting()
            if answer { answerHost() }
            every?(elapsed)
            driver.flush()
        }
    }

    /// The host reads what the client sent and replies to probes.
    func answerHost() {
        let replies = net.drainSent().compactMap { host.answer($0, nowUs: clock.now) }
        if !replies.isEmpty { net.deliver(replies) }
        driver.flush()
    }

    /// Offer → first probe at 0 ms → its ack arrives after `ackAfterMs` → `udpActive`.
    func activate(lastTCPDecoded: UInt32 = 3, ackAfterMs: Int64 = 40) {
        if lastTCPDecoded > 0 { for seq in 1...lastTCPDecoded { channel.decodeTCP(seq) } }
        driver.flush()
        offerCapturingFirstProbe()
        clock.advance(ms: ackAfterMs)
        ackFirstProbe()
    }

    private var firstProbe: [UInt8]?

    /// Offer and capture the first probe without answering it.
    func offerCapturingFirstProbe() {
        driver.handleOffer(MiniUDPHost.offer())
        driver.flush()
        firstProbe = net.drainSent().first
    }

    /// Answers the captured first probe now.
    func ackFirstProbe() {
        if let probe = firstProbe, let ack = host.answer(probe, nowUs: clock.now) { net.deliver([ack]) }
        driver.flush()
    }

    /// Host video frame `seq` over UDP, all shards at once.
    func sendUDPFrame(_ seq: UInt32, keyframe: Bool = false, dropShards: Set<Int> = [], fec: ScreenUDPFecParams? = nil,
                      bytes: Int = 600) {
        let shards = host.frame(seq, keyframe: keyframe, bytes: bytes, fec: fec, nowUs: clock.now)
        let kept = shards.enumerated().filter { !dropShards.contains($0.offset) }.map(\.element)
        if !kept.isEmpty { net.deliver(kept) }
        driver.flush()
    }
}

final class NonceCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0xABC0
    func next() -> UInt64 { lock.withLock { value += 1; return value } }
}
