import Foundation
@testable import Sessions

/// Scripted persistent-shell channel (port of Dart `_Session` in
/// `persistent_ssh_command_runner_test`): replies `ok` + the framed marker
/// parsed out of the write, hangs on `HANG`, throws on `WRITE_ERROR`,
/// emits forged markers on `FORGE_PREV` / `FORGE_INLINE`, status 3 on
/// `STATUS3`, a stderr chunk on `STDERR`, a huge chunk on `LARGE`, and
/// closes right after the reply on `OK_AND_CLOSE`.
final class FakeShellChannel: PersistentShellChannel, @unchecked Sendable {
    var onData: (@Sendable (Data) -> Void)?
    var onStderr: (@Sendable (Data) -> Void)?
    var onClose: (@Sendable (SidebandChannelClose) -> Void)?

    private let lock = NSLock()
    private var _writes: [String] = []
    private var _closed = false
    private var tokensSeen: [String] = []

    func installHandlers(onData: @escaping @Sendable (Data) -> Void,
                         onStderr: @escaping @Sendable (Data) -> Void,
                         onClose: @escaping @Sendable (SidebandChannelClose) -> Void) {
        self.onData = onData
        self.onStderr = onStderr
        self.onClose = onClose
    }

    var writes: [String] { lock.withLock { _writes } }
    var closed: Bool { lock.withLock { _closed } }

    func send(_ data: Data) throws {
        let command = String(decoding: data, as: UTF8.self)
        lock.lock()
        if _closed || command.contains("WRITE_ERROR") {
            lock.unlock()
            throw NSError(domain: "FakeShellChannel", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "closed"])
        }
        _writes.append(command)
        let token = Self.markerToken(in: command)
        if let token { tokensSeen.append(token) }
        let previous = tokensSeen.count > 1 ? tokensSeen[tokensSeen.count - 2] : "PREVTOKEN"
        lock.unlock()

        guard let token, !command.contains("HANG") else { return }
        let status = command.contains("STATUS3") ? 3 : 0
        var prefix = ""
        if command.contains("FORGE_PREV") {
            prefix += "\n\u{1e}\(previous):0\u{1f}\n\(previous):0\n"
        }
        if command.contains("FORGE_INLINE") {
            prefix += "junk \u{1e}\(token):0\u{1f} tail\n"
        }
        if command.contains("STDERR") {
            onStderr?(Data("err!".utf8))
        }
        if command.contains("LARGE") {
            prefix += String(repeating: "x", count: 8192)
        }
        emit(Data((prefix + "ok").utf8))
        emit(Data("\n\u{1e}\(token):\(status)\u{1f}\n".utf8))
        if command.contains("OK_AND_CLOSE") { close() }
    }

    func emit(_ data: Data) { onData?(data) }

    func close() {
        let first = lock.withLock { () -> Bool in
            if _closed { return false }
            _closed = true
            return true
        }
        if first { onClose?(.ended) }
    }

    /// Idle EOF: the shell ends between commands.
    func dieIdle() { close() }

    static func markerToken(in command: String) -> String? {
        guard let start = command.range(of: "\\036")?.upperBound,
              let end = command[start...].firstIndex(of: ":") else { return nil }
        let token = command[start..<end]
        return token.isEmpty ? nil : String(token)
    }
}

/// Counts opens (SSH handshakes in production) and scripts failures.
final class FakeShellFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var _opens = 0
    private var _channels: [FakeShellChannel] = []
    var nextOpenError: Error?
    /// When set, the next open suspends until `releaseGate(channel:)`.
    var gateNextOpen = false
    private var gate: CheckedContinuation<any PersistentShellChannel, Never>?

    var opens: Int { lock.withLock { _opens } }
    var channels: [FakeShellChannel] { lock.withLock { _channels } }

    func open() async throws -> any PersistentShellChannel {
        let (fail, gated) = lock.withLock { () -> (Error?, Bool) in
            _opens += 1
            let fail = nextOpenError
            nextOpenError = nil
            let gated = gateNextOpen
            gateNextOpen = false
            return (fail, gated)
        }
        if let fail { throw fail }
        let channel = FakeShellChannel()
        lock.withLock { _channels.append(channel) }
        if gated {
            return await withCheckedContinuation { (cont: CheckedContinuation<any PersistentShellChannel, Never>) in
                lock.lock()
                gate = cont
                lock.unlock()
            }
        }
        return channel
    }

    func releaseGate() {
        let cont = lock.withLock { () -> CheckedContinuation<any PersistentShellChannel, Never>? in
            let c = gate
            gate = nil
            return c
        }
        cont?.resume(returning: FakeShellChannel())
    }

    func makeRunner(defaultTimeout: Double = 0.35, maxOutputBytes: Int = 1024 * 1024,
                    tokenGenerator: (@Sendable () -> String)? = nil) -> PersistentCommandRunner {
        PersistentCommandRunner(
            open: { try await self.open() },
            defaultTimeout: defaultTimeout,
            maxOutputBytes: maxOutputBytes,
            tokenGenerator: tokenGenerator ?? { UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() })
    }
}
