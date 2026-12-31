import Foundation

/// One long-lived shell per server running commands serially (port of
/// Dart `PersistentSshCommandRunner`, `lib/src/ssh_service.dart`).
///
/// - Each command is framed with a fresh random end marker carrying its
///   exit status; only a whole-line exact match ends the wait.
/// - A timeout, EOF, write failure or output overflow retires the channel;
///   the *next* command reopens it transparently (one reopen). A channel
///   found dead before writing is reopened in the same call; if that
///   reopen fails the caller gets a typed `.openFailed`.
/// - Concurrent callers queue FIFO. A cancelled caller is never sent
///   (queued) or has its channel retired (running), so the next result
///   stays correct.
public final class PersistentCommandRunner: @unchecked Sendable {
    public typealias Opener = @Sendable () async throws -> any PersistentShellChannel

    private let opener: Opener
    public let defaultTimeout: Double
    private let maxOutputBytes: Int
    private let tokenGenerator: @Sendable () -> String

    private let lock = NSLock()
    private var channel: (any PersistentShellChannel)?
    private var generation = 0
    private var deadReason: String?
    private var stdoutBytes: [UInt8] = []
    private var stderrBytes: [UInt8] = []
    private var queue: [Job] = []
    private var current: Job?
    private var pumping = false
    private var isClosed = false

    public init(open: @escaping Opener,
                defaultTimeout: Double = 8.0,
                maxOutputBytes: Int = 1024 * 1024,
                tokenGenerator: @escaping @Sendable () -> String = {
                    UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                }) {
        self.opener = open
        self.defaultTimeout = defaultTimeout
        self.maxOutputBytes = maxOutputBytes
        self.tokenGenerator = tokenGenerator
    }

    public func run(_ command: String, timeout: Double? = nil) async throws -> SidebandCommandResult {
        let job = Job(command: command, timeout: timeout ?? defaultTimeout)
        lock.lock()
        if isClosed {
            lock.unlock()
            throw SidebandError.closed
        }
        queue.append(job)
        let startPump = !pumping
        if startPump { pumping = true }
        lock.unlock()
        if startPump { Task { await self.pump() } }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(job.timeout, 0) * 1_000_000_000))
            self?.expireQueued(job)
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<SidebandCommandResult, Error>) in
                job.setCallerContinuation(cont)
                let cancelled = self.lock.withLock { job.cancelled }
                if !job.deliverPending(), cancelled {
                    job.finish(.failure(CancellationError()))
                }
            }
        } onCancel: {
            self.cancel(job)
        }
    }

    public func close() async {
        var queued: [Job] = []
        var toClose: (any PersistentShellChannel)?
        var waiter: CheckedContinuation<Void, Error>?
        lock.lock()
        if isClosed { lock.unlock(); return }
        isClosed = true
        queued = queue
        queue.removeAll()
        toClose = channel
        channel = nil
        generation += 1
        stdoutBytes.removeAll()
        stderrBytes.removeAll()
        if let current, !current.isFinished {
            current.waitError = SidebandError.closed
            waiter = current.takeWaiter()
        }
        lock.unlock()
        toClose?.close()
        waiter?.resume(throwing: SidebandError.closed)
        for job in queued where !job.isFinished {
            job.finish(.failure(SidebandError.closed))
        }
    }

    private func pump() async {
        while true {
            let job: Job? = lock.withLock {
                guard !isClosed, !queue.isEmpty else {
                    pumping = false
                    return nil
                }
                return queue.removeFirst()
            }
            guard let job else { return }
            await process(job)
            lock.lock()
            if current === job { current = nil }
            lock.unlock()
            job.finish(job.outcome ?? .failure(SidebandError.channelDied("unfinished")))
        }
    }

    private func process(_ job: Job) async {
        if lock.withLock({ job.cancelled }) {
            job.outcome = .failure(CancellationError())
            return
        }
        let deadline = job.enqueuedAt.addingTimeInterval(job.timeout)
        if Date() >= deadline {
            job.outcome = .failure(SidebandError.timeout)
            return
        }
        let shell: any PersistentShellChannel
        do {
            shell = try await ensureChannel(deadline: deadline)
        } catch let error as SidebandError {
            job.outcome = .failure(error)
            return
        } catch {
            job.outcome = .failure(SidebandError.openFailed("\(error)"))
            return
        }

        let token = tokenGenerator()
        let framed = SidebandMarker.framed(command: job.command, token: token)
        lock.lock()
        job.running = true
        job.token = token
        job.stdoutStart = stdoutBytes.count
        job.stderrStart = stderrBytes.count
        current = job
        let gen = generation
        let alreadyDead = deadReason
        lock.unlock()

        if let alreadyDead {
            finish(job, outcome: .failure(SidebandError.channelDied(alreadyDead)), generation: gen)
            return
        }

        do {
            try shell.send(Data(framed.utf8))
        } catch {
            invalidateChannel(generation: gen)
            lock.lock()
            if current === job { current = nil }
            lock.unlock()
            job.outcome = .failure(SidebandError.writeFailed("\(error)"))
            return
        }

        let early: JobOutcome? = lock.withLock {
            if let parsed = job.parsed { return .parsed(parsed) }
            if let error = job.waitError { return .failure(error) }
            return nil
        }
        if let early {
            finish(job, outcome: early, generation: gen)
            return
        }

        let remaining = max(deadline.timeIntervalSinceNow, 0)
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            self?.timeoutJob(job)
        }
        defer { timer.cancel() }
        do {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                var immediate: Error?
                self.lock.lock()
                if let parsed = job.parsed {
                    cont.resume()
                    self.lock.unlock()
                    return
                }
                if let error = job.waitError { immediate = error }
                else if let dead = self.deadReason, self.generation == gen { immediate = SidebandError.channelDied(dead) }
                else if job.cancelled { immediate = CancellationError() }
                else { job.waiter = cont }
                self.lock.unlock()
                if let immediate { cont.resume(throwing: immediate) }
            }
            let outcome: JobOutcome = lock.withLock {
                if let parsed = job.parsed { return .parsed(parsed) }
                return .failure(job.waitError ?? SidebandError.channelDied("wait ended"))
            }
            finish(job, outcome: outcome, generation: gen)
        } catch {
            finish(job, outcome: .failure(error), generation: gen)
        }
    }

    private func finish(_ job: Job, outcome: JobOutcome, generation gen: Int) {
        switch outcome {
        case .success:
            job.outcome = outcome
        case .parsed(let parsed):
            lock.lock()
            // close() or a channel reset may have cleared the buffer after the
            // marker was parsed (TT-1, #607): never slice a buffer that is no
            // longer this job's.
            guard gen == generation, !isClosed,
                  job.stdoutStart <= parsed.lineStart, parsed.lineStart <= stdoutBytes.count,
                  job.stderrStart <= stderrBytes.count else {
                let error: SidebandError = isClosed ? .closed : .channelDied("output reset")
                if current === job { current = nil }
                lock.unlock()
                job.outcome = .failure(error)
                return
            }
            var outputBytes = Array(stdoutBytes[job.stdoutStart..<parsed.lineStart])
            if outputBytes.last == 0x0a { outputBytes.removeLast() }
            let output = String(decoding: outputBytes, as: UTF8.self)
            let stderr = String(decoding: stderrBytes[job.stderrStart...], as: UTF8.self)
            stdoutBytes.removeAll()
            stderrBytes.removeAll()
            if current === job { current = nil }
            lock.unlock()
            if parsed.status != 0 {
                job.outcome = .failure(SidebandError.commandFailed(status: parsed.status, output: output, stderr: stderr))
            } else {
                job.outcome = .success(SidebandCommandResult(output: output, status: parsed.status, stderr: stderr))
            }
        case .failure(let error):
            invalidateChannel(generation: gen)
            lock.lock()
            if current === job { current = nil }
            lock.unlock()
            job.outcome = .failure(error)
        }
    }


    private func ensureChannel(deadline: Date) async throws -> any PersistentShellChannel {
        var reopenUsed = false
        while true {
            var stale: (any PersistentShellChannel)?
            let existing: (any PersistentShellChannel)? = lock.withLock {
                if isClosed { return nil }
                if let channel, deadReason == nil { return channel }
                stale = channel
                return nil
            }
            if lock.withLock({ isClosed }) { throw SidebandError.closed }
            if let existing { return existing }
            if let stale {
                invalidateChannel(generation: lock.withLock { generation })
                if reopenUsed { throw SidebandError.channelDied(deadReason ?? "ended") }
                reopenUsed = true
                _ = stale
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw SidebandError.timeout }
            let opened: any PersistentShellChannel
            do {
                opened = try await Self.openWithTimeout(opener: opener, timeout: remaining)
            } catch let error as SidebandError {
                if error == .timeout { throw error }
                throw SidebandError.openFailed("\(error)")
            } catch {
                if reopenUsed { throw SidebandError.openFailed("\(error)") }
                throw SidebandError.openFailed("\(error)")
            }
            let gen: Int = lock.withLock {
                generation += 1
                deadReason = nil
                channel = opened
                return generation
            }
            opened.installHandlers(
                onData: { [weak self] data in self?.handleData(data, generation: gen) },
                onStderr: { [weak self] data in self?.handleStderr(data, generation: gen) },
                onClose: { [weak self] close in self?.handleClose(close, generation: gen) })
            let died: String? = lock.withLock { generation == gen ? deadReason : "ended" }
            if let died {
                invalidateChannel(generation: gen)
                if reopenUsed { throw SidebandError.channelDied(died) }
                reopenUsed = true
                continue
            }
            if lock.withLock({ isClosed }) {
                invalidateChannel(generation: gen)
                throw SidebandError.closed
            }
            return opened
        }
    }

    /// Race the opener against the deadline. A late open is closed as soon
    /// as it arrives, never installed (port of the Dart late-shell case).
    private static func openWithTimeout(opener: @escaping Opener, timeout: Double) async throws -> any PersistentShellChannel {
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var continuation: CheckedContinuation<any PersistentShellChannel, Error>?
            var done = false
            var timer: Task<Void, Never>?
        }
        let box = Box()
        let shell = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<any PersistentShellChannel, Error>) in
            box.lock.lock()
            box.continuation = cont
            box.lock.unlock()
            let timer = Task {
                try? await Task.sleep(nanoseconds: UInt64(max(timeout, 0) * 1_000_000_000))
                box.lock.lock()
                let pending = !box.done
                if pending {
                    box.done = true
                    let c = box.continuation
                    box.continuation = nil
                    box.lock.unlock()
                    c?.resume(throwing: SidebandError.timeout)
                } else {
                    box.lock.unlock()
                }
            }
            box.lock.lock()
            box.timer = timer
            box.lock.unlock()
            Task {
                do {
                    let shell = try await opener()
                    box.lock.lock()
                    if box.done {
                        box.lock.unlock()
                        shell.close()
                        return
                    }
                    box.done = true
                    let c = box.continuation
                    box.continuation = nil
                    let t = box.timer
                    box.lock.unlock()
                    t?.cancel()
                    c?.resume(returning: shell)
                } catch {
                    box.lock.lock()
                    if box.done {
                        box.lock.unlock()
                        return
                    }
                    box.done = true
                    let c = box.continuation
                    box.continuation = nil
                    let t = box.timer
                    box.lock.unlock()
                    t?.cancel()
                    c?.resume(throwing: error)
                }
            }
        }
        // Pair with the opener task's unlock so the channel it built is
        // published to this task through the box lock as well as the
        // continuation (TT-1: TSan flagged the hand-off when the continuation
        // was resumed before this task suspended).
        box.lock.withLock {}
        return shell
    }

    private func handleData(_ data: Data, generation gen: Int) {
        var waiterToResume: CheckedContinuation<Void, Error>?
        lock.lock()
        guard gen == generation, !isClosed else { lock.unlock(); return }
        stdoutBytes.append(contentsOf: data)
        if let job = current, job.running, !job.isFinished {
            if stdoutBytes.count - job.stdoutStart > maxOutputBytes {
                if job.waitError == nil { job.waitError = SidebandError.outputTooLarge(limit: maxOutputBytes) }
                waiterToResume = job.takeWaiter()
            } else if job.parsed == nil,
                      let parsed = SidebandMarker.parse(bytes: stdoutBytes, token: job.token, from: job.stdoutStart) {
                job.parsed = parsed
                waiterToResume = job.takeWaiter()
            }
        }
        lock.unlock()
        waiterToResume?.resume()
    }

    private func handleStderr(_ data: Data, generation gen: Int) {
        lock.lock()
        guard gen == generation else { lock.unlock(); return }
        stderrBytes.append(contentsOf: data)
        lock.unlock()
    }

    private func handleClose(_ close: SidebandChannelClose, generation gen: Int) {
        var waiterToResume: CheckedContinuation<Void, Error>?
        lock.lock()
        guard gen == generation else { lock.unlock(); return }
        deadReason = close.describe
        if let job = current, job.running, !job.isFinished, job.parsed == nil {
            if job.waitError == nil { job.waitError = SidebandError.channelDied(close.describe) }
            waiterToResume = job.takeWaiter()
        }
        lock.unlock()
        if let waiterToResume {
            waiterToResume.resume(throwing: SidebandError.channelDied(close.describe))
        }
    }

    private func timeoutJob(_ job: Job) {
        var waiter: CheckedContinuation<Void, Error>?
        lock.lock()
        if current === job, !job.isFinished, job.parsed == nil {
            if job.waitError == nil { job.waitError = SidebandError.timeout }
            waiter = job.takeWaiter()
        }
        lock.unlock()
        waiter?.resume(throwing: SidebandError.timeout)
    }

    private func expireQueued(_ job: Job) {
        let removed: Bool = lock.withLock {
            guard let index = queue.firstIndex(where: { $0 === job }) else { return false }
            queue.remove(at: index)
            return true
        }
        if removed { job.finish(.failure(SidebandError.timeout)) }
    }

    private func cancel(_ job: Job) {
        var waiter: CheckedContinuation<Void, Error>?
        var queued = false
        lock.lock()
        job.cancelled = true
        if let index = queue.firstIndex(where: { $0 === job }) {
            queue.remove(at: index)
            queued = true
        } else if current === job, job.running {
            waiter = job.takeWaiter()
        }
        lock.unlock()
        if queued {
            job.finish(.failure(CancellationError()))
        } else if let waiter {
            waiter.resume(throwing: CancellationError())
        }
    }

    private func invalidateChannel(generation gen: Int) {
        var toClose: (any PersistentShellChannel)?
        lock.lock()
        guard gen == generation else { lock.unlock(); return }
        generation += 1
        deadReason = nil
        toClose = channel
        channel = nil
        stdoutBytes.removeAll()
        stderrBytes.removeAll()
        lock.unlock()
        toClose?.close()
    }

    private enum JobOutcome {
        case success(SidebandCommandResult)
        case parsed(SidebandMarker.Parsed)
        case failure(Error)
    }

    private final class Job: @unchecked Sendable {
        let command: String
        let timeout: Double
        let enqueuedAt = Date()

        /// Guarded by `finishLock` (never by the runner lock).
        private var callerContinuation: CheckedContinuation<SidebandCommandResult, Error>?
        var waiter: CheckedContinuation<Void, Error>?
        var cancelled = false
        var running = false
        var token = ""
        var stdoutStart = 0
        var stderrStart = 0
        var parsed: SidebandMarker.Parsed?
        var waitError: Error?

        var outcome: JobOutcome?
        private var finished = false
        private var pendingOutcome: JobOutcome?
        private let finishLock = NSLock()

        init(command: String, timeout: Double) {
            self.command = command
            self.timeout = timeout
        }

        var isFinished: Bool { finishLock.withLock { finished } }

        func setCallerContinuation(_ cont: CheckedContinuation<SidebandCommandResult, Error>) {
            finishLock.withLock { callerContinuation = cont }
        }

        func takeWaiter() -> CheckedContinuation<Void, Error>? {
            let w = waiter
            waiter = nil
            return w
        }

        func finish(_ outcome: JobOutcome) {
            finishLock.lock()
            guard !finished else { finishLock.unlock(); return }
            finished = true
            pendingOutcome = outcome
            finishLock.unlock()
            deliverPending()
        }

        @discardableResult
        func deliverPending() -> Bool {
            finishLock.lock()
            guard let pendingOutcome, let cont = callerContinuation else {
                finishLock.unlock()
                return false
            }
            self.pendingOutcome = nil
            callerContinuation = nil
            finishLock.unlock()
            switch pendingOutcome {
            case .success(let result): cont.resume(returning: result)
            case .failure(let error): cont.resume(throwing: error)
            case .parsed: cont.resume(throwing: SidebandError.channelDied("unfinished"))
            }
            return true
        }
    }
}
