import Foundation
import ShinKit

/// A byte stream carried by `ssh` running on the last jump host (`ssh -W`, `ssh -s sftp`, `nc -U`). The exec channel
/// on the jump host is the stream. When it ends before carrying a byte with a non-zero exit status, ssh's stderr is
/// classified into a `JumpTargetFailure`; stderr stays subscribed until it ends on its own, bounded by 200 ms after
/// the stream ended, because ssh's explanation can arrive after the channel is done (M67).
public actor JumpHostStream: ByteChannel {
    private enum Condition {
        case progressOrSettled
        case settled
        case stderrEnded
    }

    public nonisolated let output: AsyncThrowingStream<Data, any Error>
    public nonisolated let errors: AsyncThrowingStream<Data, any Error>
    private let outputContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let errorsContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let exec: any ByteChannel
    private let jumpIndex: Int
    private let clock: any AppClock
    private var received = 0
    private var stderr = Data()
    private var stderrEnded = false
    private var settled = false
    private var closed = false
    private var classified: JumpTargetFailure?
    private var pumps: [Task<Void, Never>] = []
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var cancelledWaiters: Set<Int> = []
    private var nextWaiter = 0

    private static let stderrLimit = 4096
    private static let stderrDrain: Duration = .milliseconds(200)

    /// Runs `command` on the jump host through `exec` and wraps its channel. With `settle`, waits up to that long for
    /// the first byte or the end of the channel, and throws the classified `ConnectFailure` (last jump host, session
    /// stage) when ssh gave up; a working TCP forward sends nothing by itself, so the bound passing is normal. Without
    /// `settle` (SFTP, whose server speaks only when asked), the caller asks `failure(settle:)` after a failed handshake.
    public static func open(
        command: String, jumpIndex: Int, clock: any AppClock, settle: Duration?,
        exec: (String) async throws -> any ByteChannel
    ) async throws -> JumpHostStream {
        let stream = JumpHostStream(exec: try await exec(command), jumpIndex: jumpIndex, clock: clock)
        await stream.start()
        guard let settle else { return stream }
        await stream.wait(until: .progressOrSettled, bound: settle)
        if let failure = await stream.classified {
            await stream.close()
            throw failure.connectFailure(jumpIndex: jumpIndex)
        }
        return stream
    }

    private init(exec: any ByteChannel, jumpIndex: Int, clock: any AppClock) {
        self.exec = exec
        self.jumpIndex = jumpIndex
        self.clock = clock
        (output, outputContinuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        (errors, errorsContinuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
    }

    /// Why the stream never worked, once the channel ended (waited for up to `settle`); nil when it carried bytes,
    /// exited 0, or is still open.
    public func failure(settle: Duration) async -> JumpTargetFailure? {
        await wait(until: .settled, bound: settle)
        return classified
    }

    public func write(_ data: Data) async throws {
        guard !closed else { throw ConnectFailure(hop: .jump(index: jumpIndex), stage: .channel, cause: .closed) }
        try await exec.write(data)
    }

    public func resize(columns: Int, rows: Int) async throws {
        try await exec.resize(columns: columns, rows: rows)
    }

    public func closeInput() async {
        await exec.closeInput()
    }

    public func exitStatus() async -> Int32? {
        await exec.exitStatus()
    }

    public func close() async {
        guard !closed else { return }
        closed = true
        pumps.forEach { $0.cancel() }
        await exec.close()
        outputContinuation.finish()
        errorsContinuation.finish()
        stderrEnded = true
        settled = true
        notify()
    }

    private func start() {
        pumps.append(Task { await self.pumpOutput() })
        pumps.append(Task { await self.pumpErrors() })
    }

    private func pumpOutput() async {
        var failed: (any Error)?
        do {
            for try await chunk in exec.output {
                received += chunk.count
                outputContinuation.yield(chunk)
                notify()
            }
        } catch {
            failed = error
        }
        let status = await exec.exitStatus()
        guard !closed else { return }
        if failed == nil, received == 0, let status, status != 0 {
            await wait(until: .stderrEnded, bound: Self.stderrDrain)
            classified = .classify(stderr: String(decoding: stderr, as: UTF8.self), exitCode: status)
        }
        settled = true
        notify()
        if let failed {
            outputContinuation.finish(throwing: failed)
        } else if let classified {
            outputContinuation.finish(throwing: classified.connectFailure(jumpIndex: jumpIndex))
        } else {
            outputContinuation.finish()
        }
    }

    private func pumpErrors() async {
        do {
            for try await chunk in exec.errors {
                if stderr.count < Self.stderrLimit { stderr.append(chunk.prefix(Self.stderrLimit - stderr.count)) }
                errorsContinuation.yield(chunk)
            }
        } catch {
            stderrEnded = true
        }
        stderrEnded = true
        errorsContinuation.finish()
        notify()
    }

    private func holds(_ condition: Condition) -> Bool {
        switch condition {
        case .progressOrSettled: received > 0 || settled
        case .settled: settled
        case .stderrEnded: stderrEnded
        }
    }

    private func wait(until condition: Condition, bound: Duration) async {
        guard !holds(condition) else { return }
        let clock = self.clock
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.waitUnbounded(until: condition) }
            group.addTask { try? await clock.sleep(for: bound) }
            _ = await group.next()
            group.cancelAll()
        }
    }

    private func waitUnbounded(until condition: Condition) async {
        while !holds(condition) && !Task.isCancelled {
            await nextChange()
        }
    }

    private func nextChange() async {
        let id = nextWaiter
        nextWaiter += 1
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if cancelledWaiters.remove(id) != nil {
                    continuation.resume()
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: Int) {
        if let waiter = waiters.removeValue(forKey: id) {
            waiter.resume()
        } else {
            cancelledWaiters.insert(id)
        }
    }

    private func notify() {
        let pending = waiters
        waiters.removeAll()
        pending.values.forEach { $0.resume() }
    }
}
