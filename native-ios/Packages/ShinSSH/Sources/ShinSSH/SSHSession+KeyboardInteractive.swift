import CLibssh2
import Foundation

extension SSHSession {
    /// keyboard-interactive authentication (RFC 4256). `responder` is called
    /// once per round and returns one answer per prompt. libssh2 needs the
    /// answers synchronously, so this session's queue waits while the
    /// responder runs (other sessions are not affected); cancelling the
    /// calling task or closing the session ends the wait and closes the
    /// session.
    ///
    /// A responder error throws `.responderFailed` (local); answers the
    /// server rejects throw `.authenticationFailed`.
    @discardableResult
    public func authenticate(
        username: String,
        keyboardInteractive responder: @escaping @Sendable (SSHKeyboardInteractiveChallenge) async throws -> [String]
    ) async throws -> SSHAuthResult {
        let core = self.core
        let user = CString(username)
        if try await acceptedNone(user) { return .acceptedNone }
        let state = KeyboardInteractiveState(responder: responder)
        core.setPendingPrompt(state)
        defer { core.setPendingPrompt(nil) }
        return try await withTaskCancellationHandler {
            try await core.run { () throws -> SSHAuthResult? in
                guard let s = core.session else { throw SSHError.closed }
                core.counter.keyboardInteractive = state
                defer { core.counter.keyboardInteractive = nil }
                let rc = libssh2_userauth_keyboard_interactive_ex(s, user.ptr, user.length32, shinKeyboardInteractive)
                if rc == LIBSSH2_ERROR_EAGAIN { return nil }
                if let failure = state.takeFailure() { throw failure }
                guard try core.check(rc, phase: .auth) else { return nil }
                return SSHAuthResult(method: .keyboardInteractive, signatureAlgorithm: nil, signatures: 0)
            }
        } onCancel: {
            state.cancel()
        }
    }
}

private let shinKeyboardInteractive: @convention(c) (
    UnsafePointer<CChar>?, Int32, UnsafePointer<CChar>?, Int32, Int32,
    UnsafePointer<LIBSSH2_USERAUTH_KBDINT_PROMPT>?, UnsafeMutablePointer<LIBSSH2_USERAUTH_KBDINT_RESPONSE>?,
    UnsafeMutablePointer<UnsafeMutableRawPointer?>?
) -> Void = { name, nameLen, instruction, instructionLen, count, prompts, responses, abstract in
    guard let raw = abstract?.pointee, let responses else { return }
    let counter = Unmanaged<TransportCounter>.fromOpaque(raw).takeUnretainedValue()
    guard let state = counter.keyboardInteractive else { return }
    func text(_ p: UnsafeRawPointer?, _ n: Int) -> String {
        guard let p, n > 0 else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: p, count: n), as: UTF8.self)
    }
    let challenge = SSHKeyboardInteractiveChallenge(
        name: text(name, Int(nameLen)),
        instruction: text(instruction, Int(instructionLen)),
        prompts: (0..<Int(max(count, 0))).map { i in
            let p = prompts![i]
            return SSHKeyboardInteractivePrompt(text: text(p.text, p.length), echo: p.echo != 0)
        })
    let answers = state.answer(challenge)
    for (i, answer) in answers.enumerated() {
        let bytes = Array(answer.utf8)
        guard let buffer = malloc(max(bytes.count, 1))?.assumingMemoryBound(to: CChar.self) else { continue }
        bytes.withUnsafeBufferPointer { b in
            for j in 0..<b.count { buffer[j] = CChar(bitPattern: b[j]) }
        }
        responses[i].text = buffer
        responses[i].length = UInt32(bytes.count)
    }
}

/// Bridges libssh2's synchronous response callback to the async responder.
final class KeyboardInteractiveState: @unchecked Sendable {
    private let responder: @Sendable (SSHKeyboardInteractiveChallenge) async throws -> [String]
    private let lock = NSLock()
    private var cancelled = false
    private var waiting: (task: Task<Void, Never>, done: DispatchSemaphore)?
    private var failure: Error?

    init(responder: @escaping @Sendable (SSHKeyboardInteractiveChallenge) async throws -> [String]) {
        self.responder = responder
    }

    /// Blocks the calling (session) queue until the responder answers or
    /// the attempt is cancelled. Always returns one answer per prompt.
    func answer(_ challenge: SSHKeyboardInteractiveChallenge) -> [String] {
        let blank = Array(repeating: "", count: challenge.prompts.count)
        let box = AnswerBox()
        let done = DispatchSemaphore(value: 0)
        let responder = self.responder
        let started: Bool = lock.withLock {
            guard !cancelled, failure == nil else { return false }
            let task = Task.detached {
                do { box.set(.success(try await responder(challenge))) } catch { box.set(.failure(error)) }
                done.signal()
            }
            waiting = (task, done)
            return true
        }
        guard started else { return blank }
        done.wait()
        return lock.withLock {
            waiting = nil
            if cancelled {
                failure = failure ?? CancellationError()
                return blank
            }
            switch box.get() {
            case let .success(answers) where answers.count == challenge.prompts.count:
                return answers
            case let .success(answers):
                failure = SSHError.responderFailed(
                    message: "\(answers.count) answers for \(challenge.prompts.count) prompts")
            case let .failure(error):
                failure = error is CancellationError
                    ? error : SSHError.responderFailed(message: "\(error)")
            case nil:
                failure = SSHError.responderFailed(message: "no answer")
            }
            return blank
        }
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            if let waiting {
                waiting.task.cancel()
                waiting.done.signal()
            }
        }
    }

    func takeFailure() -> Error? {
        lock.withLock {
            defer { failure = nil }
            return failure
        }
    }
}

private final class AnswerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<[String], Error>?
    func set(_ v: Result<[String], Error>) { lock.withLock { value = v } }
    func get() -> Result<[String], Error>? { lock.withLock { value } }
}
