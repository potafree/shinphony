import Darwin
import Foundation

public enum LocalForwardError: Error, Equatable, Sendable {
    /// The local listener could not be bound (port taken, out of descriptors).
    case bindFailed(errno: Int32, message: String)
    /// A browser connection waited longer than `channelOpenTimeout` for its channel.
    case channelOpenTimedOut
}

/// The remote end of one forwarded connection (an `SSHChannel` in the app,
/// a fake in tests).
protocol ForwardRemote: AnyObject, Sendable {
    var incoming: AsyncThrowingStream<Data, Error> { get }
    func write(_ data: Data) async throws
    func sendEOF() async throws
    /// The consumer has taken `count` bytes of `incoming` (flow control).
    func acknowledge(_ count: Int)
    func close() async
}

extension SSHChannel: ForwardRemote {
    var incoming: AsyncThrowingStream<Data, Error> { stdout }
}

/// Opens the remote end of a new connection; `onRemoteClose` is called when
/// the peer closes it.
typealias ForwardOpener = @Sendable (_ onRemoteClose: @escaping @Sendable () -> Void) async throws -> ForwardRemote

/// A local port forward (NR-25): a listener on 127.0.0.1 whose every
/// accepted connection is piped, both ways and with half-close, to a new
/// remote channel. See `SSHSession.openLocalForward`.
///
/// `close()` is idempotent: it stops the listener, ends every live
/// connection, and closes a dedicated owner session. When the owner
/// session ends, the forward closes itself; an unexpected end is reported
/// on `errors` first.
public final class LocalForward: @unchecked Sendable {
    /// The bound port on 127.0.0.1.
    public let localPort: UInt16
    /// Failures worth showing: the owner session dropping, a live
    /// connection's channel failing to open. Ends when the forward closes.
    public let errors: AsyncStream<Error>

    private let errorsCont: AsyncStream<Error>.Continuation
    private let opener: ForwardOpener
    private let channelOpenTimeout: Duration?
    private let closeOwner: (@Sendable () async throws -> Void)?
    private let lock = NSLock()
    private var listener: LocalListener?
    private var state = State.open
    private var connections: [ObjectIdentifier: ForwardConnection] = [:]
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    private var stopWatching: (@Sendable () -> Void)?
    private var lateDestroyed = 0

    private enum State { case open, closing, closed }

    init(localPort: UInt16, opener: @escaping ForwardOpener, channelOpenTimeout: Duration?,
         closeOwner: (@Sendable () async throws -> Void)?) throws {
        self.opener = opener
        self.channelOpenTimeout = channelOpenTimeout
        self.closeOwner = closeOwner
        (errors, errorsCont) = AsyncStream.makeStream(of: Error.self, bufferingPolicy: .bufferingNewest(32))
        let box = WeakForward()
        let listener = try LocalListener(port: localPort) { fd in
            if let forward = box.forward { forward.accepted(fd) } else { Darwin.close(fd) }
        }
        self.listener = listener
        self.localPort = listener.port
        box.forward = self
    }

    deinit {
        guard state == .open else { return }
        stopWatching?()
        errorsCont.finish()
        for connection in connections.values { connection.abort() }
        Task { [listener, closeOwner] in
            await listener?.close()
            try? await closeOwner?()
        }
    }

    /// Starts watching the owner: `watch` calls back once when it ends and
    /// returns a function that stops watching.
    func watchOwner(_ watch: (@escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void) {
        let stop = watch { [weak self] error in self?.ownerEnded(error) }
        let closedAlready: Bool = lock.withLock {
            if state == .open {
                stopWatching = stop
                return false
            }
            return true
        }
        if closedAlready { stop() }
    }

    public var isClosed: Bool { lock.withLock { state == .closed } }

    /// Connections with a channel open or opening.
    var liveConnectionCount: Int { lock.withLock { connections.count } }

    /// Channels that finished opening after their connection was gone and were closed at once.
    var lateDestroyedCount: Int { lock.withLock { lateDestroyed } }

    /// Stops listening, ends every connection, closes a dedicated owner. Idempotent; a second
    /// caller waits for the first to finish.
    public func close() async {
        let first: Bool = lock.withLock {
            guard state == .open else { return false }
            state = .closing
            return true
        }
        guard first else {
            await waitUntilClosed()
            return
        }
        let (stop, listener, conns): ((@Sendable () -> Void)?, LocalListener?, [ForwardConnection]) = lock.withLock {
            defer { stopWatching = nil; self.listener = nil }
            return (stopWatching, self.listener, Array(connections.values))
        }
        stop?()
        await listener?.close()
        for c in conns { c.abort() }
        await withTaskGroup(of: Void.self) { group in
            for c in conns { group.addTask { await c.finished() } }
        }
        if let closeOwner { try? await closeOwner() }
        errorsCont.finish()
        let waiters: [CheckedContinuation<Void, Never>] = lock.withLock {
            state = .closed
            defer { closeWaiters = [] }
            return closeWaiters
        }
        for w in waiters { w.resume() }
    }

    /// Returns once the forward is closed (by `close()` or because its owner ended).
    public func waitUntilClosed() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let done: Bool = lock.withLock {
                if state == .closed { return true }
                closeWaiters.append(cont)
                return false
            }
            if done { cont.resume() }
        }
    }

    private func ownerEnded(_ error: Error?) {
        if let error, !Self.isOrderlyClose(error) { report(error) }
        Task { await self.close() }
    }

    private static func isOrderlyClose(_ error: Error) -> Bool {
        if case SSHError.closed = error { return true }
        return false
    }

    func report(_ error: Error) {
        let open = lock.withLock { state == .open }
        if open { errorsCont.yield(error) }
    }

    private func accepted(_ fd: Int32) {
        let conn = ForwardConnection(local: LocalSocket(fd: fd), forward: self)
        let ok: Bool = lock.withLock {
            guard state == .open else { return false }
            connections[ObjectIdentifier(conn)] = conn
            return true
        }
        guard ok else {
            conn.abort()
            return
        }
        conn.start(opener: opener, timeout: channelOpenTimeout)
    }

    fileprivate func connectionEnded(_ conn: ForwardConnection) {
        lock.withLock { _ = connections.removeValue(forKey: ObjectIdentifier(conn)) }
    }

    fileprivate func noteLateDestroyed() {
        lock.withLock { lateDestroyed += 1 }
    }
}

private final class WeakForward: @unchecked Sendable {
    weak var forward: LocalForward?
}

/// One accepted local connection and its remote channel.
///
/// Local → remote: one read in flight, written to the channel before the
/// next read (the channel's window is the limit). Remote → local: the
/// channel's flow limit, acknowledged after each local write. Either side's
/// end of file is passed on as a half-close; the connection ends once the
/// remote side is done and the local side is done or the peer closed.
private final class ForwardConnection: @unchecked Sendable {
    let local: LocalSocket
    weak var forward: LocalForward?
    private let lock = NSLock()
    private var remote: ForwardRemote?
    private var gateWaiters: [CheckedContinuation<ForwardRemote?, Never>] = []
    private var gateOpen = false
    private var opening = true
    private var openWaiter: CheckedContinuation<Result<ForwardRemote, Error>?, Never>?
    private var openResolved = false
    private var timedOut = false
    private var pendingOutcome: Result<ForwardRemote, Error>?
    private var aborted = false
    private var localEnded = false
    private var upDone = false
    private var downDone = false
    private var remoteClosed = false
    private var tornDown = false
    private var finishedFlag = false
    private var finishWaiters: [CheckedContinuation<Void, Never>] = []

    init(local: LocalSocket, forward: LocalForward) {
        self.local = local
        self.forward = forward
    }

    func start(opener: @escaping ForwardOpener, timeout: Duration?) {
        Task { await self.pumpUp() }
        Task { await self.open(opener: opener, timeout: timeout) }
    }

    /// The forward is closing: end now; a channel still opening is closed when it arrives.
    func abort() {
        let waiter: CheckedContinuation<Result<ForwardRemote, Error>?, Never>? = lock.withLock {
            aborted = true
            guard opening && !openResolved else { return nil }
            openResolved = true
            defer { openWaiter = nil }
            return openWaiter
        }
        waiter?.resume(returning: nil)
        Task { await self.teardown() }
    }

    func finished() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let done: Bool = lock.withLock {
                if finishedFlag { return true }
                finishWaiters.append(cont)
                return false
            }
            if done { cont.resume() }
        }
    }

    private func open(opener: @escaping ForwardOpener, timeout: Duration?) async {
        // The channel open runs to completion in its own task: cancelling an SSH call would close
        // the whole session. A result nobody waits for any more is closed on arrival.
        let onRemoteClose: @Sendable () -> Void = { [weak self] in self?.remoteDidClose() }
        Task {
            let result: Result<ForwardRemote, Error>
            do {
                result = .success(try await opener(onRemoteClose))
            } catch {
                result = .failure(error)
            }
            self.resolveOpen(result)
        }
        var timer: Task<Void, Never>?
        if let timeout {
            timer = Task {
                try? await Task.sleep(for: timeout)
                if !Task.isCancelled { self.resolveOpen(nil, timedOut: true) }
            }
        }
        let outcome: Result<ForwardRemote, Error>? = await withCheckedContinuation { cont in
            let early: Bool = lock.withLock {
                if openResolved { return true }
                openWaiter = cont
                return false
            }
            if early { cont.resume(returning: pendingOutcome) }
        }
        timer?.cancel()
        lock.withLock { opening = false }

        switch outcome {
        case let .success(r)?:
            let keep: Bool = lock.withLock {
                guard !aborted && !tornDown else { return false }
                remote = r
                return true
            }
            guard keep else {
                await r.close()
                forward?.noteLateDestroyed()
                openGate(nil)
                await teardown()
                return
            }
            openGate(r)
            await pumpDown(r)
        case let .failure(error)?:
            await reportUnlessGone(error)
            openGate(nil)
            await teardown()
        case nil:
            if lock.withLock({ timedOut }) { await reportUnlessGone(LocalForwardError.channelOpenTimedOut) }
            openGate(nil)
            await teardown()
        }
    }

    /// Called with the opener's result, or nil (+ `timedOut`) when the timer fires first.
    private func resolveOpen(_ result: Result<ForwardRemote, Error>?, timedOut: Bool = false) {
        let (waiter, late): (CheckedContinuation<Result<ForwardRemote, Error>?, Never>?, Bool) = lock.withLock {
            if openResolved { return (nil, result != nil) }
            openResolved = true
            if timedOut { self.timedOut = true }
            pendingOutcome = result
            defer { openWaiter = nil }
            return (openWaiter, false)
        }
        if late {
            if case let .success(r)? = result {
                Task {
                    await r.close()
                    self.forward?.noteLateDestroyed()
                }
            }
            return
        }
        waiter?.resume(returning: result)
    }

    /// Reports `error` unless the browser already left (then nobody is waiting for this channel).
    private func reportUnlessGone(_ error: Error) async {
        var gone = lock.withLock { aborted || localEnded }
        if !gone { gone = await local.peerGone() }
        if !gone { forward?.report(error) }
    }

    private func openGate(_ r: ForwardRemote?) {
        let waiters: [CheckedContinuation<ForwardRemote?, Never>] = lock.withLock {
            gateOpen = true
            defer { gateWaiters = [] }
            return gateWaiters
        }
        for w in waiters { w.resume(returning: r) }
    }

    private func waitForRemote() async -> ForwardRemote? {
        await withCheckedContinuation { cont in
            let ready: (Bool, ForwardRemote?) = lock.withLock {
                if gateOpen { return (true, remote) }
                gateWaiters.append(cont)
                return (false, nil)
            }
            if ready.0 { cont.resume(returning: ready.1) }
        }
    }

    private func pumpUp() async {
        do {
            while true {
                let data = try await local.read()
                if data == nil { lock.withLock { localEnded = true } }
                guard let r = await waitForRemote() else { return }
                guard let data else {
                    try await r.sendEOF()
                    break
                }
                try await r.write(data)
            }
        } catch {
            lock.withLock { localEnded = true }
            await teardown()
            return
        }
        lock.withLock { upDone = true }
        await teardownIfDone()
    }

    private func pumpDown(_ r: ForwardRemote) async {
        do {
            for try await chunk in r.incoming {
                try await local.write(chunk)
                r.acknowledge(chunk.count)
            }
            local.shutdownWrite()
        } catch {
            await teardown()
            return
        }
        lock.withLock { downDone = true }
        await teardownIfDone()
    }

    private func remoteDidClose() {
        lock.withLock { remoteClosed = true }
        Task { await self.teardownIfDone() }
    }

    private func teardownIfDone() async {
        let done = lock.withLock { downDone && (upDone || remoteClosed) }
        if done { await teardown() }
    }

    private func teardown() async {
        let r: ForwardRemote? = lock.withLock {
            guard !tornDown else { return nil }
            tornDown = true
            return remote ?? NoRemote.shared
        }
        guard let r else { return }
        local.close()
        openGate(nil)
        if !(r is NoRemote) { await r.close() }
        forward?.connectionEnded(self)
        let waiters: [CheckedContinuation<Void, Never>] = lock.withLock {
            finishedFlag = true
            defer { finishWaiters = [] }
            return finishWaiters
        }
        for w in waiters { w.resume() }
    }
}

/// Placeholder for "torn down before any channel existed".
private final class NoRemote: ForwardRemote, @unchecked Sendable {
    static let shared = NoRemote()
    var incoming: AsyncThrowingStream<Data, Error> { AsyncThrowingStream { $0.finish() } }
    func write(_ data: Data) async throws {}
    func sendEOF() async throws {}
    func acknowledge(_ count: Int) {}
    func close() async {}
}
