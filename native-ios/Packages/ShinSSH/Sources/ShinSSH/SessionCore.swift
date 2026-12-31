import CLibssh2
import Darwin
import Foundation

/// libssh2 is initialised once per process (thread-safe lazy global).
let libssh2Ready: Bool = libssh2_init(0) == 0

/// Counts bytes our recv callback hands to libssh2, so the pump can tell
/// whether a pass pulled new packets off the socket (see `SessionCore.pump`),
/// and bytes libssh2 sends, so a keepalive probe knows whether it went out.
/// For a nested session it also carries the tunnel the callbacks use.
final class TransportCounter: @unchecked Sendable {
    var received = 0
    var sent = 0
    var keyboardInteractive: KeyboardInteractiveState?
    let tunnel: TunnelTransport?
    init(tunnel: TunnelTransport?) { self.tunnel = tunnel }
}

/// libssh2's recv hook (LIBSSH2_RECV_FUNC): recv(2), or the tunnel's
/// inbound buffer for a nested session, plus a byte count. Returns -errno
/// on failure, as libssh2's own `_libssh2_recv` does.
private let shinRecv: @convention(c) (
    libssh2_socket_t, UnsafeMutableRawPointer?, Int, Int32,
    UnsafeMutablePointer<UnsafeMutableRawPointer?>?
) -> Int = { sock, buffer, length, flags, abstract in
    guard let raw = abstract?.pointee else { return -Int(EINVAL) }
    let counter = Unmanaged<TransportCounter>.fromOpaque(raw).takeUnretainedValue()
    let n: Int
    if let tunnel = counter.tunnel {
        guard let buffer else { return -Int(EINVAL) }
        n = tunnel.recv(into: buffer, length: length)
        if n < 0 { return n }
    } else {
        n = Darwin.recv(sock, buffer, length, flags)
        if n < 0 { return -Int(errno) }
    }
    counter.received += n
    return n
}

/// libssh2's send hook (LIBSSH2_SEND_FUNC): send(2), or the tunnel channel
/// for a nested session (never blocks), plus a byte count. Returns -errno
/// on failure, as libssh2's own `_libssh2_send` does.
private let shinSend: @convention(c) (
    libssh2_socket_t, UnsafeRawPointer?, Int, Int32,
    UnsafeMutablePointer<UnsafeMutableRawPointer?>?
) -> Int = { sock, buffer, length, flags, abstract in
    guard let raw = abstract?.pointee, let buffer else { return -Int(EINVAL) }
    let counter = Unmanaged<TransportCounter>.fromOpaque(raw).takeUnretainedValue()
    let n: Int
    if let tunnel = counter.tunnel {
        n = tunnel.send(buffer, length: length)
        if n < 0 { return n }
    } else {
        n = Darwin.send(sock, buffer, length, flags)
        if n < 0 { return -Int(errno) }
    }
    counter.sent += n
    return n
}

/// Notified once when its session ends.
final class EndObserver: @unchecked Sendable {
    let onEnd: @Sendable (Error?) -> Void
    init(_ onEnd: @escaping @Sendable (Error?) -> Void) { self.onEnd = onEnd }
}

/// One step of a pending operation. `.pending` means libssh2 said EAGAIN.
enum StepResult { case pending, finished }

/// A queued operation. `step` is retried on socket readiness until it
/// finishes; `fail` resolves it when the session is torn down.
final class PendingOp: @unchecked Sendable {
    let step: () -> StepResult
    let fail: (Error) -> Void
    let token: CancelToken
    /// See `SessionCore.run(exclusive:_:)`.
    let exclusive: Bool
    init(token: CancelToken, exclusive: Bool = false,
         step: @escaping () -> StepResult, fail: @escaping (Error) -> Void) {
        self.token = token
        self.exclusive = exclusive
        self.step = step
        self.fail = fail
    }
}

/// Shared between an op and its task-cancellation handler. Touched only on
/// the session queue.
final class CancelToken: @unchecked Sendable {
    var cancelled = false
}

/// The engine behind `SSHSession`. Every member except the pending prompt is
/// used only on `queue` (a private serial queue per session); public types
/// hop onto it.
///
/// libssh2 runs non-blocking. Operations are closures retried until they
/// stop returning EAGAIN; a read source and (when libssh2 blocks outbound)
/// a write source on the socket drive retries, so no thread spins or blocks.
///
/// Partial-packet rule: when a libssh2 call returns EAGAIN while blocked
/// *outbound*, part of a packet is still in libssh2's send buffer, and any
/// other sending call would flush it and wrongly report its own packet as
/// sent. That call becomes `sendOwner`; nothing else is stepped until it
/// completes.
///
/// Reply rule: libssh2's `_libssh2_packet_requirev` fails (-1) when it reads
/// a reply of the type it waits for that belongs to another channel. So
/// operations that wait for a channel reply (open, pty-req, shell/exec) are
/// `exclusive`: only the oldest one is stepped; the rest wait their turn.
final class SessionCore: @unchecked Sendable {
    let queue: DispatchQueue
    let config: SSHConfiguration

    private(set) var session: OpaquePointer?
    private(set) var fd: Int32 = -1
    let counter: TransportCounter
    /// The methods the server listed in reply to `none`; set once asked.
    var offeredAuthMethods: [String]?
    /// Set for a session nested in another session's channel (SP-06 P4).
    let tunnel: TunnelTransport?
    private var ops: [PendingOp] = []
    private(set) var channels: [ChannelCore] = []
    private var sendOwner: AnyObject?
    private var connecting = false
    private(set) var failure: Error?

    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var readResumed = false
    private var writeResumed = false
    private var connectTimer: DispatchSourceTimer?
    private var keepaliveTimer: DispatchSourceTimer?
    /// libssh2's periodic keepalive interval; 0 = off.
    private var keepaliveSeconds = 0

    private var endObservers: [EndObserver] = []
    /// Edge-triggered (EV_CLEAR) kqueue watch on `fd` while the session is idle and observed, so a server close
    /// is seen with no channel open and without spinning on bytes nobody reads.
    private var idleWatch: DispatchSourceRead?
    private var idleKqueue: Int32 = -1
    private var idleWatchEnabled = false
    private(set) var idleWatchWakes = 0

    var endObserverCount: Int { endObservers.count }
    var idleWatchArmed: Bool { idleWatch != nil }
    var keepaliveTimerActive: Bool { keepaliveTimer != nil }

    /// The keyboard-interactive prompt the queue is waiting on, if any. The
    /// one member used off `queue` (under `promptLock`): closing must reach
    /// it while the queue is blocked.
    private let promptLock = NSLock()
    private var pendingPrompt: KeyboardInteractiveState?

    func setPendingPrompt(_ state: KeyboardInteractiveState?) {
        promptLock.withLock { pendingPrompt = state }
    }

    /// Ends a keyboard-interactive wait so work queued behind it (teardown) can run.
    func interruptPrompt() {
        promptLock.withLock { pendingPrompt }?.cancel()
    }

    /// Name resolution; runs on a global queue, never on `queue`. Tests replace it.
    var resolve: @Sendable (String, UInt16) throws -> [ResolvedAddress] = SessionCore.systemResolve
    private var resolution: Result<[ResolvedAddress], Error>?
    private var resolving = false
    private var addressIndex = 0
    private var attemptTimer: DispatchSourceTimer?
    private var attemptExpired = false
    private var lastConnectError: SSHError?

    init(config: SSHConfiguration, tunnel: TunnelTransport? = nil) {
        self.config = config
        self.tunnel = tunnel
        self.counter = TransportCounter(tunnel: tunnel)
        self.queue = DispatchQueue(label: "net.potafree.shinssh.session.\(config.host):\(config.port)")
    }

    func assertOnQueue() {
        dispatchPrecondition(condition: .onQueue(queue))
    }

    // MARK: - Running operations

    /// What cancelling the calling task does to a `run` op.
    enum CancelScope {
        /// Tears the whole session down: libssh2 cannot abandon a half-done exchange (connect, auth, channel
        /// open) and stay usable.
        case session
        /// Ends only this op: one that has not left half a packet in libssh2's send buffer is dropped at
        /// once; the `sendOwner` finishes its packet first (the body sees `token.cancelled`). For channel
        /// writes, resizes and EOF, whose state between packets is idle.
        case op
        /// Runs to completion; the caller checks cancellation between ops.
        case ignore
    }

    /// Runs `body` on the session queue until it returns non-nil. `body`
    /// returns nil for EAGAIN and throws on failure. `exclusive` ops run one
    /// at a time (see the reply rule in the type comment); `cancel` decides
    /// what cancelling the calling task does.
    func run<T>(exclusive: Bool = false, cancel scope: CancelScope = .session,
                _ body: @escaping () throws -> T?) async throws -> T {
        try await run(exclusive: exclusive, cancel: scope) { (_: CancelToken) in try body() }
    }

    func run<T>(exclusive: Bool = false, cancel scope: CancelScope = .session,
                _ body: @escaping (CancelToken) throws -> T?) async throws -> T {
        let token = CancelToken()
        let start = { (cont: CheckedContinuation<T, Error>) in
            self.queue.async {
                self.enqueue(token: token, exclusive: exclusive, body: { try body(token) }, cont: cont)
            }
        }
        if scope == .ignore { return try await withCheckedThrowingContinuation(start) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation(start)
        } onCancel: {
            self.queue.async {
                if scope == .op { self.abandon(token) } else { self.cancel(token) }
            }
        }
    }

    private func enqueue<T>(token: CancelToken, exclusive: Bool, body: @escaping () throws -> T?,
                            cont: CheckedContinuation<T, Error>) {
        assertOnQueue()
        if token.cancelled {
            cont.resume(throwing: CancellationError())
            return
        }
        if let failure {
            cont.resume(throwing: failure)
            return
        }
        var resolved = false
        let op = PendingOp(token: token, exclusive: exclusive, step: {
            do {
                guard let value = try body() else { return .pending }
                resolved = true
                cont.resume(returning: value)
            } catch {
                resolved = true
                cont.resume(throwing: error)
            }
            return .finished
        }, fail: { error in
            guard !resolved else { return }
            resolved = true
            cont.resume(throwing: error)
        })
        ops.append(op)
        pump()
    }

    private func cancel(_ token: CancelToken) {
        assertOnQueue()
        token.cancelled = true
        guard ops.contains(where: { $0.token === token }) else { return }
        teardown(CancellationError(), graceful: false, cancelledToken: token)
    }

    private func abandon(_ token: CancelToken) {
        assertOnQueue()
        token.cancelled = true
        guard let op = ops.first(where: { $0.token === token }), sendOwner !== op else { return }
        ops.removeAll { $0 === op }
        op.fail(CancellationError())
        updateInterest()
    }

    // MARK: - Pump

    func outboundBlocked() -> Bool {
        guard let session else { return false }
        return libssh2_session_block_directions(session) & LIBSSH2_SESSION_BLOCK_OUTBOUND != 0
    }

    /// Steps every op and channel reader until a full pass neither finishes
    /// anything nor pulls bytes off the socket. A pass that received bytes
    /// may have queued a packet an earlier op is waiting for, so it loops.
    func pump() {
        assertOnQueue()
        var passes = 0
        outer: while failure == nil {
            let receivedBefore = counter.received
            var progress = false

            if let owner = sendOwner {
                let stillBlocked: Bool
                if let op = owner as? PendingOp {
                    if op.step() == .finished {
                        ops.removeAll { $0 === op }
                        stillBlocked = false
                    } else {
                        stillBlocked = outboundBlocked()
                    }
                } else if let ch = owner as? ChannelCore {
                    stillBlocked = ch.pumpReads(core: self).blockedOutbound
                } else {
                    stillBlocked = false
                }
                if failure != nil { return }
                if stillBlocked { break outer }
                sendOwner = nil
                progress = true
            }

            var exclusiveBusy = false
            for op in ops where ops.contains(where: { $0 === op }) {
                if op.exclusive && exclusiveBusy { continue }
                if op.step() == .finished {
                    ops.removeAll { $0 === op }
                    progress = true
                    if sendOwner != nil { break outer }
                } else if outboundBlocked() {
                    sendOwner = op
                    break outer
                } else if op.exclusive {
                    exclusiveBusy = true
                }
                if failure != nil { return }
            }
            for ch in channels where ch.readable {
                let r = ch.pumpReads(core: self)
                if failure != nil { return }
                progress = progress || r.progress
                if r.blockedOutbound {
                    sendOwner = ch
                    break outer
                }
                if sendOwner != nil { break outer }
            }

            passes += 1
            if !(progress || counter.received != receivedBefore) { break }
            if passes >= 64 {
                // Long streams: yield the queue, then continue.
                queue.async { [weak self] in self?.pump() }
                break
            }
        }
        updateInterest()
    }

    private func updateInterest() {
        guard failure == nil else { return }
        let wantWrite = connecting || sendOwner != nil
        let wantRead = session != nil && sendOwner == nil && (!ops.isEmpty || !channels.isEmpty)
        if let w = writeSource, wantWrite != writeResumed {
            if wantWrite { w.resume() } else { w.suspend() }
            writeResumed = wantWrite
        }
        if let r = readSource, wantRead != readResumed {
            if wantRead { r.resume() } else { r.suspend() }
            readResumed = wantRead
        }
        refreshIdleWatch()
    }

    // MARK: - libssh2 errors

    func lastError(phase: SSHError.Phase, code: Int32? = nil) -> SSHError {
        guard let session else { return .closed }
        var msg: UnsafeMutablePointer<CChar>?
        var len: Int32 = 0
        let rc = libssh2_session_last_error(session, &msg, &len, 0)
        let text = msg.map { String(cString: $0) } ?? ""
        return SSHError.from(code: code ?? rc, message: text, phase: phase)
    }

    /// 0 → true, EAGAIN → false, other → throws.
    func check(_ rc: Int32, phase: SSHError.Phase) throws -> Bool {
        if rc == 0 { return true }
        if rc == LIBSSH2_ERROR_EAGAIN { return false }
        throw lastError(phase: phase, code: rc)
    }

    // MARK: - Connect

    /// Step for TCP connect: resolve the host off the session queue, then a
    /// non-blocking connect to each resolved address in order until one
    /// answers. The connect timer runs from the first step, so a slow
    /// resolver counts against `connectTimeout`. An attempt still pending
    /// after `fallbackDelay` is dropped when another address remains.
    func stepTCPConnect() throws -> Void? {
        assertOnQueue()
        if let tunnel {
            // No socket: the tunnel channel is already open. libssh2 still
            // wants a valid non-blocking fd for bookkeeping; the tunnel
            // gives it a placeholder it never reads.
            fd = try tunnel.start(core: self)
            startConnectTimer()
            return ()
        }
        guard libssh2Ready else { throw SSHError.libssh2(code: -1, message: "libssh2_init failed") }
        guard let resolution else {
            if !resolving { startResolving() }
            return nil
        }
        let addresses = try resolution.get()
        while true {
            if fd < 0 {
                guard addressIndex < addresses.count else {
                    throw lastConnectError ?? SSHError.resolveFailed(host: config.host, message: "no address")
                }
                if openSocket(addresses[addressIndex]) { return nil }
                addressIndex += 1
                continue
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard Darwin.poll(&pfd, 1, 0) > 0 else {
                guard attemptExpired, addressIndex + 1 < addresses.count else { return nil }
                lastConnectError = .connectFailed(errno: ETIMEDOUT, message: String(cString: strerror(ETIMEDOUT)))
                dropSocket()
                addressIndex += 1
                continue
            }
            var err: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
            if err != 0 {
                lastConnectError = .connectFailed(errno: err, message: String(cString: strerror(err)))
                dropSocket()
                addressIndex += 1
                continue
            }
            attemptTimer?.cancel()
            attemptTimer = nil
            connecting = false
            return ()
        }
    }

    /// How long one address may stay unanswered while another is left to try.
    static let fallbackDelay: DispatchTimeInterval = .seconds(2)

    private func startResolving() {
        resolving = true
        if connectTimer == nil { startConnectTimer() }
        let resolve = self.resolve
        let host = config.host
        let port = config.port
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { () throws -> [ResolvedAddress] in
                let found = try resolve(host, port)
                guard !found.isEmpty else { throw SSHError.resolveFailed(host: host, message: "no address") }
                return found
            }
            guard let self else { return }
            self.queue.async {
                guard self.failure == nil else { return }
                self.resolution = result
                self.pump()
            }
        }
    }

    /// Starts a non-blocking connect to `address`; false (with
    /// `lastConnectError` set) when it failed at once.
    private func openSocket(_ address: ResolvedAddress) -> Bool {
        let s = socket(address.family, SOCK_STREAM, IPPROTO_TCP)
        guard s >= 0 else {
            lastConnectError = .connectFailed(errno: errno, message: String(cString: strerror(errno)))
            return false
        }
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        // #860: OS-level TCP keepalive, so a half-open black hole (NAT drop, Wi-Fi→5G switch) is torn down in
        // ~30 s (15 s idle + 3 x 5 s probes) even in the foreground with nothing to read. libssh2's own
        // keepalive only fires when `config.keepaliveInterval` is set and still needs a write to notice.
        #if canImport(Darwin)
        setsockopt(s, SOL_SOCKET, SO_KEEPALIVE, &one, socklen_t(MemoryLayout<Int32>.size))
        var idle: Int32 = 15
        setsockopt(s, IPPROTO_TCP, TCP_KEEPALIVE, &idle, socklen_t(MemoryLayout<Int32>.size))
        var interval: Int32 = 5
        setsockopt(s, IPPROTO_TCP, TCP_KEEPINTVL, &interval, socklen_t(MemoryLayout<Int32>.size))
        var count: Int32 = 3
        setsockopt(s, IPPROTO_TCP, TCP_KEEPCNT, &count, socklen_t(MemoryLayout<Int32>.size))
        #endif
        _ = fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK)
        var storage = address.storage
        let rc = withUnsafePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, address.length) }
        }
        if rc != 0 && errno != EINPROGRESS {
            let e = errno
            Darwin.close(s)
            lastConnectError = .connectFailed(errno: e, message: String(cString: strerror(e)))
            return false
        }
        fd = s
        installSources()
        connecting = true
        attemptExpired = false
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + Self.fallbackDelay, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in
            guard let self, self.attemptTimer === t else { return }
            self.attemptExpired = true
            self.pump()
        }
        t.resume()
        attemptTimer?.cancel()
        attemptTimer = t
        return true
    }

    /// Abandons the socket of a failed or overdue attempt.
    private func dropSocket() {
        attemptTimer?.cancel()
        attemptTimer = nil
        cancelSources()
        fd = -1
        connecting = false
    }

    private func cancelSources() {
        // Sources must be running for their cancel handlers (which close
        // the socket) to fire.
        if let r = readSource {
            if !readResumed { r.resume() }
            r.cancel()
        }
        if let w = writeSource {
            if !writeResumed { w.resume() }
            w.cancel()
        }
        readSource = nil
        writeSource = nil
        readResumed = false
        writeResumed = false
    }

    /// getaddrinfo(3), every TCP address in the resolver's order.
    static func systemResolve(_ host: String, _ port: UInt16) throws -> [ResolvedAddress] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP
        var res: UnsafeMutablePointer<addrinfo>?
        let gai = getaddrinfo(host, String(port), &hints, &res)
        guard gai == 0 else {
            throw SSHError.resolveFailed(host: host, message: String(cString: gai_strerror(gai)))
        }
        defer { freeaddrinfo(res) }
        var out: [ResolvedAddress] = []
        var p = res
        while let ai = p {
            if let addr = ai.pointee.ai_addr, Int(ai.pointee.ai_addrlen) <= MemoryLayout<sockaddr_storage>.size {
                var storage = sockaddr_storage()
                withUnsafeMutableBytes(of: &storage) { dst in
                    dst.copyMemory(from: UnsafeRawBufferPointer(start: addr, count: Int(ai.pointee.ai_addrlen)))
                }
                out.append(ResolvedAddress(family: ai.pointee.ai_family, storage: storage, length: ai.pointee.ai_addrlen))
            }
            p = ai.pointee.ai_next
        }
        return out
    }

    private func installSources() {
        let fd = self.fd
        readResumed = false
        writeResumed = false
        let r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        let w = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        var pendingCancels = 2
        let closer = {
            pendingCancels -= 1
            if pendingCancels == 0 { Darwin.close(fd) }
        }
        r.setEventHandler { [weak self] in
            guard let self else { return }
            let before = self.counter.received
            self.pump()
            if self.counter.received == before { self.checkPeerClosed() }
        }
        w.setEventHandler { [weak self] in self?.pump() }
        r.setCancelHandler(handler: closer)
        w.setCancelHandler(handler: closer)
        readSource = r
        writeSource = w
    }

    private func startConnectTimer() {
        guard let limit = config.connectTimeout else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + limit.timeInterval, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in
            self?.teardown(SSHError.timedOut, graceful: false)
        }
        t.resume()
        connectTimer = t
    }

    func stepHandshake() throws -> Void? {
        assertOnQueue()
        if session == nil {
            let abstract = Unmanaged.passUnretained(counter).toOpaque()
            guard let s = libssh2_session_init_ex(nil, nil, nil, abstract) else {
                throw SSHError.libssh2(code: -6, message: "libssh2_session_init_ex failed")
            }
            session = s
            libssh2_session_callback_set2(s, LIBSSH2_CALLBACK_RECV,
                                          unsafeBitCast(shinRecv, to: (@convention(c) () -> Void).self))
            libssh2_session_callback_set2(s, LIBSSH2_CALLBACK_SEND,
                                          unsafeBitCast(shinSend, to: (@convention(c) () -> Void).self))
            libssh2_session_set_blocking(s, 0)
            // #728: ask for the host-key types already trusted first, as OpenSSH does; libssh2's own order puts
            // ECDSA first. Best effort: when libssh2 refuses the list its own order stays.
            if let preference = SSHConfiguration.hostKeyMethodPreference(
                preferring: config.hostKeyAlgorithms, supported: Self.hostKeyMethods(of: s)) {
                _ = libssh2_session_method_pref(s, LIBSSH2_METHOD_HOSTKEY, preference)
            }
        }
        return try check(libssh2_session_handshake(session, fd), phase: .handshake) ? () : nil
    }

    /// The host-key methods `session` supports, in libssh2's preference order.
    static func hostKeyMethods(of session: OpaquePointer) -> [String] {
        var algs: UnsafeMutablePointer<UnsafePointer<CChar>?>?
        let count = libssh2_session_supported_algs(session, LIBSSH2_METHOD_HOSTKEY, &algs)
        guard count > 0, let algs else { return [] }
        defer { libssh2_free(session, algs) }
        return (0..<Int(count)).compactMap { algs[$0].map { String(cString: $0) } }
    }

    func hostKey() throws -> SSHHostKey {
        assertOnQueue()
        guard let session else { throw SSHError.closed }
        var len = 0
        var type: Int32 = 0
        guard let p = libssh2_session_hostkey(session, &len, &type), len > 0 else {
            throw lastError(phase: .handshake)
        }
        return SSHHostKey(blob: Data(bytes: p, count: len))
    }

    /// Ends the connect phase: stops the connect timer, starts keepalive.
    func finishConnect() {
        assertOnQueue()
        connectTimer?.cancel()
        connectTimer = nil
        if let liveness = config.liveness {
            applyLiveness(liveness)
        } else if let interval = config.keepaliveInterval {
            configureKeepalive(seconds: max(1, Int(interval.timeInterval.rounded())))
        }
    }

    /// Retunes a connected session: TCP drop time and keepalive on a direct socket, then libssh2's keepalive.
    func applyLiveness(_ policy: SSHLivenessPolicy) {
        assertOnQueue()
        guard failure == nil, session != nil else { return }
        if tunnel == nil && fd >= 0 { Self.applySocketLiveness(fd, policy) }
        configureKeepalive(seconds: policy.keepaliveSeconds)
    }

    static func applySocketLiveness(_ fd: Int32, _ policy: SSHLivenessPolicy) {
        let size = socklen_t(MemoryLayout<Int32>.size)
        var drop = Int32(clamping: max(0, policy.tcpDropSeconds))
        setsockopt(fd, IPPROTO_TCP, TCP_RXT_CONNDROPTIME, &drop, size)
        let idle = policy.effectiveTCPKeepaliveIdleSeconds
        var on: Int32 = idle > 0 ? 1 : 0
        setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &on, size)
        guard idle > 0 else { return }
        var idleSeconds = Int32(clamping: idle)
        setsockopt(fd, IPPROTO_TCP, TCP_KEEPALIVE, &idleSeconds, size)
    }

    /// libssh2 keepalive every `seconds` (0 = off, and no timer runs).
    private func configureKeepalive(seconds: Int) {
        keepaliveTimer?.cancel()
        keepaliveTimer = nil
        keepaliveSeconds = max(0, seconds)
        guard let session else { return }
        // want_reply = 0: libssh2 would queue the server's replies forever.
        libssh2_keepalive_config(session, 0, UInt32(keepaliveSeconds))
        guard keepaliveSeconds > 0 else { return }
        // libssh2 counts in whole seconds and only sends once `interval`
        // has passed since the last packet; tick at half the interval so a
        // send is never skipped by rounding.
        let tickMs = keepaliveSeconds * 500
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(tickMs), repeating: .milliseconds(tickMs),
                   leeway: .milliseconds(max(1, tickMs / 10)))
        t.setEventHandler { [weak self] in self?.sendKeepalive() }
        t.resume()
        keepaliveTimer = t
    }

    /// One keepalive packet now, whatever the periodic interval: true once libssh2 handed it to the transport,
    /// nil while libssh2 holds it back (a keepalive went out under 2 s ago; a retry is scheduled). Throws on a
    /// transport error and tears the session down.
    func stepKeepaliveProbe(retry: @escaping () -> Void) throws -> Bool? {
        assertOnQueue()
        guard let session else { throw failure ?? SSHError.closed }
        let before = counter.sent
        libssh2_keepalive_config(session, 0, 2)
        var next: Int32 = 0
        let rc = libssh2_keepalive_send(session, &next)
        libssh2_keepalive_config(session, 0, UInt32(keepaliveSeconds))
        if rc < 0 && rc != LIBSSH2_ERROR_EAGAIN {
            let error = lastError(phase: .other, code: rc)
            queue.async { [weak self] in self?.teardown(error, graceful: false) }
            throw error
        }
        if counter.sent > before || outboundBlocked() { return true }
        queue.asyncAfter(deadline: .now() + .seconds(Int(max(1, min(2, next)))), execute: retry)
        return nil
    }

    // MARK: - End observers

    /// Calls `onEnd` once, on the session queue, when the session is torn down (at once when it already
    /// was). The returned function removes it.
    func addEndObserver(_ onEnd: @escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void {
        let observer = EndObserver(onEnd)
        queue.async { [self] in
            if let failure {
                onEnd(failure)
                return
            }
            endObservers.append(observer)
            refreshIdleWatch()
        }
        return { [weak self] in
            guard let self else { return }
            self.queue.async {
                self.endObservers.removeAll { $0 === observer }
                self.refreshIdleWatch()
            }
        }
    }

    /// For a watched direct connection, tears the session down when the server closed the socket. The FIN may
    /// sit behind bytes nobody reads (no channel open), so TCP's state is asked too.
    func checkPeerClosed() {
        assertOnQueue()
        guard failure == nil, !endObservers.isEmpty, tunnel == nil, fd >= 0, session != nil, !connecting else { return }
        var byte: UInt8 = 0
        let n = recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        let e = errno
        var info = tcp_connection_info()
        var len = socklen_t(MemoryLayout<tcp_connection_info>.size)
        let finReceived = getsockopt(fd, IPPROTO_TCP, TCP_CONNECTION_INFO, &info, &len) == 0
            && info.tcpi_state != Self.tcpStateEstablished
        guard n == 0 || finReceived || (n < 0 && e != EAGAIN && e != EWOULDBLOCK && e != EINTR) else { return }
        let reason = n < 0 ? String(cString: strerror(e)) : "connection closed by the server"
        teardown(SSHError.disconnected(code: -13, message: reason), graceful: false)
    }

    /// `TCPS_ESTABLISHED` from <netinet/tcp_fsm.h>, which the iOS SDK does not export to Swift.
    static let tcpStateEstablished: UInt8 = 4

    /// Keeps the idle watch armed exactly while the session is observed, direct and connected, and enabled
    /// only while the read source is suspended (the read source covers the rest).
    private func refreshIdleWatch() {
        let want = failure == nil && !endObservers.isEmpty && tunnel == nil && fd >= 0 && session != nil
            && !connecting
        guard want else {
            cancelIdleWatch()
            return
        }
        let enable = !readResumed
        if idleWatch == nil {
            installIdleWatch(enabled: enable)
            return
        }
        guard enable != idleWatchEnabled else { return }
        var ev = kevent(ident: UInt(fd), filter: Int16(EVFILT_READ),
                        flags: UInt16(enable ? EV_ENABLE : EV_DISABLE) | UInt16(EV_CLEAR),
                        fflags: 0, data: 0, udata: nil)
        _ = kevent(idleKqueue, &ev, 1, nil, 0, nil)
        idleWatchEnabled = enable
    }

    private func installIdleWatch(enabled: Bool) {
        let kq = kqueue()
        guard kq >= 0 else { return }
        var flags = UInt16(EV_ADD) | UInt16(EV_CLEAR)
        if !enabled { flags |= UInt16(EV_DISABLE) }
        var ev = kevent(ident: UInt(fd), filter: Int16(EVFILT_READ), flags: flags, fflags: 0, data: 0, udata: nil)
        guard kevent(kq, &ev, 1, nil, 0, nil) == 0 else {
            Darwin.close(kq)
            return
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: kq, queue: queue)
        source.setEventHandler { [weak self] in self?.idleWatchFired() }
        source.setCancelHandler { Darwin.close(kq) }
        source.resume()
        idleWatch = source
        idleKqueue = kq
        idleWatchEnabled = enabled
    }

    private func idleWatchFired() {
        idleWatchWakes += 1
        var out = kevent()
        var zero = timespec()
        while kevent(idleKqueue, nil, 0, &out, 1, &zero) > 0 {}
        checkPeerClosed()
    }

    private func cancelIdleWatch() {
        idleWatch?.cancel()
        idleWatch = nil
        idleKqueue = -1
        idleWatchEnabled = false
    }

    private var keepalivePending = false

    /// Queues the keepalive as an op, so a keepalive packet libssh2 could
    /// only partly send becomes the `sendOwner` (the partial-packet rule).
    private func sendKeepalive() {
        assertOnQueue()
        guard session != nil, failure == nil, !keepalivePending else { return }
        keepalivePending = true
        enqueueInternal({ [unowned self] in
            guard let session = self.session else { return .finished }
            var next: Int32 = 0
            let rc = libssh2_keepalive_send(session, &next)
            if rc == LIBSSH2_ERROR_EAGAIN { return .pending }
            self.keepalivePending = false
            // #860: a socket error (SOCKET_SEND/DISCONNECT, EPIPE after a NAT drop) used to be swallowed, so the
            // session read as connected forever while every operation failed. Tear it down so its channels fail
            // and the UI can reconnect.
            if rc < 0 { self.teardown(self.lastError(phase: .other, code: rc), graceful: false) }
            return .finished
        }, fail: { _ in })
        pump()
    }

    /// Frees a channel on an error path. libssh2 may first have to send
    /// CLOSE: on EAGAIN the free is retried as an op (and owns the send
    /// buffer while a partial CLOSE is in it) instead of leaking the channel.
    func freeChannel(_ ptr: OpaquePointer) {
        assertOnQueue()
        guard libssh2_channel_free(ptr) == LIBSSH2_ERROR_EAGAIN else { return }
        let op = PendingOp(token: CancelToken(), step: {
            libssh2_channel_free(ptr) == LIBSSH2_ERROR_EAGAIN ? .pending : .finished
        }, fail: { _ in })
        ops.append(op)
        if sendOwner == nil && outboundBlocked() { sendOwner = op }
    }

    // MARK: - Channels

    func register(_ ch: ChannelCore) {
        assertOnQueue()
        channels.append(ch)
        updateInterest()
    }

    func unregister(_ ch: ChannelCore) {
        assertOnQueue()
        channels.removeAll { $0 === ch }
        if sendOwner === ch { sendOwner = nil }
        updateInterest()
    }

    /// Adds an internal op (no caller task), e.g. a channel's close sequence.
    func enqueueInternal(_ step: @escaping () -> StepResult, fail: @escaping (Error) -> Void) {
        assertOnQueue()
        ops.append(PendingOp(token: CancelToken(), step: step, fail: fail))
    }

    // MARK: - Teardown

    /// Ends the session: fails every pending op (`cancelledToken`'s op gets
    /// `error`, the rest get `error` too), ends every channel, frees libssh2
    /// and closes the socket. Graceful sends SSH_MSG_DISCONNECT first
    /// (bounded to 1 s).
    func teardown(_ error: Error, graceful: Bool, cancelledToken: CancelToken? = nil) {
        assertOnQueue()
        guard failure == nil else { return }
        failure = error
        let pending = ops
        ops.removeAll()
        sendOwner = nil
        connectTimer?.cancel()
        connectTimer = nil
        keepaliveTimer?.cancel()
        keepaliveTimer = nil
        attemptTimer?.cancel()
        attemptTimer = nil

        for op in pending { op.fail(error) }
        let chans = channels
        channels.removeAll()
        for ch in chans { ch.sessionEnded(error) }

        if let session {
            if graceful {
                libssh2_session_set_blocking(session, 1)
                libssh2_session_set_timeout(session, 1000)
                _ = libssh2_session_disconnect_ex(session, SSH_DISCONNECT_BY_APPLICATION,
                                                  "closed by client", "")
            } else {
                if fd >= 0 && tunnel == nil { shutdown(fd, SHUT_RDWR) }
                libssh2_session_set_blocking(session, 1)
                libssh2_session_set_timeout(session, 200)
            }
            // A closed tunnel fails every further send/recv at once, so the
            // blocking frees below never wait on the placeholder fd.
            tunnel?.close()
            _ = libssh2_session_free(session)
            self.session = nil
        }
        cancelIdleWatch()
        cancelSources()
        tunnel?.close()
        fd = -1
        let observers = endObservers
        endObservers.removeAll()
        for o in observers { o.onEnd(error) }
    }
}

/// One resolved socket address.
struct ResolvedAddress: Sendable {
    var family: Int32
    var storage: sockaddr_storage
    var length: socklen_t
}

extension Duration {
    var timeInterval: TimeInterval {
        let c = components
        return TimeInterval(c.seconds) + TimeInterval(c.attoseconds) / 1e18
    }
}
