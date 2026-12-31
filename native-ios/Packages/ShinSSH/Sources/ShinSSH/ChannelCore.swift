import CLibssh2
import Foundation

/// Engine side of one `SSHChannel`. Used only on the owning session's queue.
///
/// stdout and stderr end independently (M67): each stream finishes when its
/// own read reports end-of-file, so stderr that arrives after stdout is done
/// is still delivered. Only once both have ended does the channel close and
/// collect the exit status.
///
/// Forward channels (NR-25) opt into two more behaviours via
/// `ChannelOptions`: a flow limit (reading pauses while the consumer has not
/// acknowledged `flow.high` bytes, and resumes at `flow.low`) and keeping the
/// channel open after both read streams end, so the local side can still
/// send after the peer's EOF. Both are off by default.
final class ChannelCore: @unchecked Sendable {
    private(set) var ptr: OpaquePointer?
    let stdout: AsyncThrowingStream<Data, Error>
    let stderr: AsyncThrowingStream<Data, Error>
    private let stdoutCont: AsyncThrowingStream<Data, Error>.Continuation
    private let stderrCont: AsyncThrowingStream<Data, Error>.Continuation
    private var stdoutOpen = true
    private var stderrOpen = true
    private var closing = false
    private var finished: Result<Int32, Error>?
    private var exitWaiters: [(token: CancelToken, cont: CheckedContinuation<Int32, Error>)] = []
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: ChannelCore.chunk, alignment: 16)
    private let options: ChannelOptions
    private var buffered = 0
    private var paused = false
    private var remoteClosed = false
    private var readPasses = 0

    static let chunk = 32 * 1024

    init(ptr: OpaquePointer, options: ChannelOptions = ChannelOptions()) {
        self.ptr = ptr
        self.options = options
        (stdout, stdoutCont) = AsyncThrowingStream.makeStream(of: Data.self)
        (stderr, stderrCont) = AsyncThrowingStream.makeStream(of: Data.self)
    }

    deinit {
        buffer.deallocate()
    }

    /// Whether the pump should keep reading this channel.
    var readable: Bool {
        guard ptr != nil, !closing else { return false }
        if stdoutOpen || stderrOpen { return true }
        return options.keepOpenAfterReadEnd && !remoteClosed
    }

    var flowSnapshot: ChannelFlowSnapshot {
        ChannelFlowSnapshot(buffered: buffered, paused: paused, readPasses: readPasses, isOpen: isOpen,
                            remoteClosed: remoteClosed)
    }

    /// The consumer has taken `count` delivered bytes; resumes reading at the low-water mark.
    func acknowledge(_ count: Int, core: SessionCore) {
        guard let flow = options.flow else { return }
        buffered = max(0, buffered - count)
        if paused && buffered <= flow.low {
            paused = false
            if core.failure == nil { core.pump() }
        }
    }

    /// While paused the channel is not read (so its window stays shut), but the transport is still
    /// drained: `wait_eof` reads packets without growing any window. Once the peer's EOF or CLOSE
    /// is in, nothing more can arrive, so reading resumes to deliver the rest and the end.
    private func pumpPaused(_ ptr: OpaquePointer, core: SessionCore) -> (progress: Bool, blockedOutbound: Bool)? {
        let rc = libssh2_channel_wait_eof(ptr)
        if rc == 0 {
            paused = false
            return nil
        }
        if rc == LIBSSH2_ERROR_EAGAIN {
            if let s = core.session, libssh2_session_block_directions(s) & LIBSSH2_SESSION_BLOCK_OUTBOUND != 0 {
                return (false, true)
            }
            return (false, false)
        }
        fail(core.lastError(phase: .channel, code: rc), core: core)
        return (true, false)
    }

    /// Both read streams ended on a keep-open channel: watch for the peer's CLOSE.
    private func pumpAfterReadEnd(_ ptr: OpaquePointer, core: SessionCore) -> Bool {
        guard !remoteClosed else { return false }
        let rc = libssh2_channel_wait_closed(ptr)
        if rc == 0 {
            remoteClosed = true
            options.onRemoteClose?()
            return true
        }
        if rc == LIBSSH2_ERROR_EAGAIN { return false }
        fail(core.lastError(phase: .channel, code: rc), core: core)
        return true
    }

    var isOpen: Bool { ptr != nil && !closing && finished == nil }

    /// Reads whatever libssh2 has for both streams. Returns whether anything
    /// was delivered or ended, and whether libssh2 is blocked mid-send (the
    /// read can send a window adjust).
    func pumpReads(core: SessionCore) -> (progress: Bool, blockedOutbound: Bool) {
        guard let ptr, !closing else { return (false, false) }
        readPasses += 1
        if paused, let r = pumpPaused(ptr, core: core) { return r }
        var progress = false
        for stream: Int32 in [0, 1] {
            while (stream == 0 ? stdoutOpen : stderrOpen) && !paused {
                let n = libssh2_channel_read_ex(ptr, stream, buffer.assumingMemoryBound(to: CChar.self), ChannelCore.chunk)
                if n > 0 {
                    let data = Data(bytes: buffer, count: n)
                    if stream == 0 { stdoutCont.yield(data) } else { stderrCont.yield(data) }
                    progress = true
                    if let flow = options.flow {
                        buffered += n
                        if buffered >= flow.high { paused = true }
                    }
                } else if n == 0 {
                    // libssh2 returns 0 only at EOF/close with nothing left
                    // for this stream.
                    endStream(stream, error: nil)
                    progress = true
                } else if n == Int(LIBSSH2_ERROR_EAGAIN) {
                    if let s = core.session,
                       libssh2_session_block_directions(s) & LIBSSH2_SESSION_BLOCK_OUTBOUND != 0 {
                        return (progress, true)
                    }
                    break
                } else {
                    fail(core.lastError(phase: .channel, code: Int32(n)), core: core)
                    return (true, false)
                }
            }
        }
        if !stdoutOpen && !stderrOpen && !closing {
            if options.keepOpenAfterReadEnd {
                progress = pumpAfterReadEnd(ptr, core: core) || progress
            } else {
                beginClose(core: core)
                progress = true
            }
        }
        return (progress, false)
    }

    private func endStream(_ stream: Int32, error: Error?) {
        if stream == 0 {
            guard stdoutOpen else { return }
            stdoutOpen = false
            stdoutCont.finish(throwing: error)
        } else {
            guard stderrOpen else { return }
            stderrOpen = false
            stderrCont.finish(throwing: error)
        }
    }

    /// Sends our CLOSE, waits for the peer's, reads the exit status, frees
    /// the channel. Streams still open are finished normally.
    func beginClose(core: SessionCore) {
        guard !closing, ptr != nil else { return }
        closing = true
        var phase = 0
        core.enqueueInternal({ [self] in
            guard let p = ptr else { return .finished }
            do {
                if phase == 0 {
                    guard try core.check(libssh2_channel_close(p), phase: .channel) else { return .pending }
                    phase = 1
                }
                if phase == 1 {
                    guard try core.check(libssh2_channel_wait_closed(p), phase: .channel) else { return .pending }
                    phase = 2
                }
                let status = libssh2_channel_get_exit_status(p)
                guard try core.check(libssh2_channel_free(p), phase: .channel) else { return .pending }
                ptr = nil
                complete(.success(status), core: core)
            } catch {
                // The peer may have gone already; free what we hold.
                ptr = nil
                core.freeChannel(p)
                complete(.failure(error), core: core)
            }
            return .finished
        }, fail: { [self] error in
            complete(.failure(error), core: core)
        })
    }

    private func complete(_ result: Result<Int32, Error>, core: SessionCore) {
        guard finished == nil else { return }
        finished = result
        switch result {
        case .success:
            endStream(0, error: nil)
            endStream(1, error: nil)
        case let .failure(e):
            endStream(0, error: e)
            endStream(1, error: e)
        }
        let waiters = exitWaiters
        exitWaiters.removeAll()
        for w in waiters { w.cont.resume(with: result) }
        core.unregister(self)
    }

    func fail(_ error: Error, core: SessionCore) {
        if let p = ptr {
            ptr = nil
            core.freeChannel(p)
        }
        complete(.failure(error), core: core)
    }

    /// The session went away (closed, cancelled or failed). libssh2 frees
    /// the channel with the session, so only drop the pointer.
    func sessionEnded(_ error: Error) {
        ptr = nil
        guard finished == nil else { return }
        finished = .failure(error)
        endStream(0, error: error)
        endStream(1, error: error)
        let waiters = exitWaiters
        exitWaiters.removeAll()
        for w in waiters { w.cont.resume(throwing: error) }
    }

    func addExitWaiter(_ cont: CheckedContinuation<Int32, Error>, token: CancelToken) {
        if let finished {
            cont.resume(with: finished)
        } else if token.cancelled {
            cont.resume(throwing: CancellationError())
        } else {
            exitWaiters.append((token, cont))
        }
    }

    func cancelExitWaiter(_ token: CancelToken) {
        token.cancelled = true
        guard let i = exitWaiters.firstIndex(where: { $0.token === token }) else { return }
        exitWaiters.remove(at: i).cont.resume(throwing: CancellationError())
    }
}

/// Opt-in behaviour of a channel (NR-25 forward channels). The default value
/// is the behaviour of every shell, exec, subsystem and tunnel channel.
struct ChannelOptions: Sendable {
    /// Pause reading at `high` unacknowledged bytes; resume at `low`.
    var flow: ChannelFlow?
    /// Keep the channel open after both read streams end (half-close); the
    /// owner closes it. `onRemoteClose` runs on the session queue when the
    /// peer's CLOSE arrives.
    var keepOpenAfterReadEnd = false
    var onRemoteClose: (@Sendable () -> Void)?
}

struct ChannelFlow: Sendable {
    var high: Int
    var low: Int
}

struct ChannelFlowSnapshot: Equatable {
    var buffered: Int
    var paused: Bool
    var readPasses: Int
    var isOpen: Bool
    var remoteClosed: Bool
}
