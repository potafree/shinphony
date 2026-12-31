import Foundation
import ShinL10n

/// One persistent `hc connect` stdio JSON-RPC stream for the helpers viewer (#913 §3.1): `hello` once per stream,
/// then every poll and command as a request with a monotonic id, instead of one shell start per call.
///
/// - Confined to one serial queue: the opener's transport must deliver on it and every call must come from it.
/// - Fail-closed: a line over `HcProvider.maxResponseBytes` (even without its newline), an unparseable line, a reply
///   with an unknown id or a bad `hello` tears the stream down and fails everything pending with that error. The
///   next call opens a fresh stream; nothing is retried behind the caller's back.
/// - A stream that ends under idempotent calls (`terminal.list/read/label`) reconnects once for those calls.
///   `terminal.send/interrupt/kill/rm` are never replayed (a lost reply must not send twice): they fail `.truncated`.
public final class HcMultiplexClient {
    public enum Failure: Error, Equatable, Sendable {
        case responseTooLarge
        case invalidJSON
        case invalidResponse
        case unexpectedID(Int)
        case unsupportedMethod(String)
        /// The stream ended with this call unanswered.
        case truncated
        /// `close()` was called.
        case closed
        /// A JSON-RPC `error` for this call (`kind` = `error.data.kind`, e.g. `blocked`).
        case remote(message: String, kind: String?)
    }

    /// Opens a fresh `hc connect` stream (the app: `exec` on the pooled chain connection).
    public typealias Opener = (@escaping (Result<TerminalTransport, Error>) -> Void) -> Void
    public typealias Completion = (Result<[String: Any], Error>) -> Void

    private struct Entry {
        let method: String
        let params: [String: Any]
        let completion: Completion
        var retried: Bool
        var idempotent: Bool { Self.idempotentMethods.contains(method) }
        static let idempotentMethods: Set<String> = ["terminal.list", "terminal.read", "terminal.label"]
    }

    private enum State { case idle, opening, handshaking, ready, closed }

    private let opener: Opener
    private var state: State = .idle
    private var transport: TerminalTransport?
    /// Bumped per stream so a late callback of a dead stream is ignored.
    private var epoch = 0
    private var nextID = 1
    private var queued: [Entry] = []
    private var inFlight: [Int: Entry] = [:]
    private var buffer = Data()

    /// `core.id`, `methods` and raw `hello` dictionary from the current stream's `hello`.
    public private(set) var methods: Set<String> = []
    public private(set) var coreId: String?
    public private(set) var helloPayload: [String: Any]?
    /// How many streams were opened (tests, diagnostics).
    public private(set) var openCount = 0

    public init(opener: @escaping Opener) {
        self.opener = opener
    }

    public func call(_ method: String, params: [String: Any], completion: @escaping Completion) {
        let entry = Entry(method: method, params: params, completion: completion, retried: false)
        switch state {
        case .closed:
            completion(.failure(Failure.closed))
        case .idle:
            queued.append(entry)
            open()
        case .opening, .handshaking:
            queued.append(entry)
        case .ready:
            dispatch(entry)
        }
    }

    /// Drops the current stream (a call timed out): pending calls fail `.truncated`, the next call opens a new one.
    public func reset() {
        guard state != .closed, state != .idle else { return }
        failClosed(.truncated)
    }

    /// Closes the stream and fails what is pending with `.closed`; the client takes no further calls.
    public func close() {
        guard state != .closed else { return }
        let failed = teardown()
        state = .closed
        epoch += 1
        for entry in failed { entry.completion(.failure(Failure.closed)) }
    }

    // MARK: Stream

    private func open() {
        state = .opening
        epoch += 1
        let mine = epoch
        opener { [weak self] result in
            guard let self, self.epoch == mine, self.state == .opening else {
                if case let .success(transport) = result { transport.close() }
                return
            }
            switch result {
            case let .failure(error):
                self.failAll(error)
            case let .success(transport):
                self.attach(transport)
            }
        }
    }

    private func attach(_ transport: TerminalTransport) {
        self.transport = transport
        openCount += 1
        nextID = 1
        buffer = Data()
        helloPayload = nil
        state = .handshaking
        let mine = epoch
        transport.onReceive = { [weak self] data in
            guard let self, self.epoch == mine else { return }
            self.feed(data)
        }
        transport.onClose = { [weak self] _ in
            guard let self, self.epoch == mine else { return }
            self.streamEnded()
        }
        let hello = nextID
        nextID += 1
        write(id: hello, method: "hello", params: ["generation": 1])
    }

    private func dispatch(_ entry: Entry) {
        guard methods.contains(entry.method) else {
            entry.completion(.failure(Failure.unsupportedMethod(entry.method)))
            return
        }
        let id = nextID
        nextID += 1
        inFlight[id] = entry
        write(id: id, method: entry.method, params: entry.params)
    }

    private func write(id: Int, method: String, params: [String: Any]) {
        let request: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        guard let data = try? JSONSerialization.data(withJSONObject: request) else { return }
        transport?.send(data + Data("\n".utf8))
    }

    // MARK: Replies

    private func feed(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0a) {
            let line = Data(buffer[..<newline])
            buffer = Data(buffer[buffer.index(after: newline)...])
            if line.count > HcProvider.maxResponseBytes {
                failClosed(.responseTooLarge)
                return
            }
            let before = epoch
            handleLine(line)
            if epoch != before || state == .idle || state == .closed { return }
        }
        if buffer.count > HcProvider.maxResponseBytes { failClosed(.responseTooLarge) }
    }

    private func handleLine(_ lineData: Data) {
        let trimmed = lineData.last == 0x0d ? Data(lineData.dropLast()) : lineData
        guard let parsed = try? JSONSerialization.jsonObject(with: trimmed), let reply = JSONAny.dict(parsed),
              JSONAny.string(reply["jsonrpc"]) == "2.0", let id = JSONAny.int(reply["id"])
        else {
            failClosed(.invalidJSON)
            return
        }
        if state == .handshaking {
            guard id == 1, JSONAny.dict(reply["error"]) == nil, let result = JSONAny.dict(reply["result"]),
                  JSONAny.int(result["generation"]) == 1, let list = JSONAny.array(result["methods"])
            else {
                failClosed(id == 1 ? .unsupportedMethod("hello") : .unexpectedID(id))
                return
            }
            methods = Set(list.compactMap { JSONAny.string($0) })
            coreId = JSONAny.dict(result["core"]).flatMap { JSONAny.string($0["id"]) }
            helloPayload = result
            state = .ready
            let waiting = queued
            queued = []
            for entry in waiting { dispatch(entry) }
            return
        }
        guard let entry = inFlight.removeValue(forKey: id) else {
            failClosed(.unexpectedID(id))
            return
        }
        if let error = JSONAny.dict(reply["error"]) {
            let data = JSONAny.dict(error["data"])
            // JSON-RPC -32601 carries no `data.kind`: name it so callers can tell an older core from a refusal.
            let kind = data.flatMap { JSONAny.string($0["kind"]) }
                ?? (JSONAny.int(error["code"]) == -32601 ? "method_not_found" : nil)
            entry.completion(.failure(Failure.remote(message: JSONAny.string(error["message"]) ?? "", kind: kind)))
        } else if let result = JSONAny.dict(reply["result"]) {
            entry.completion(.success(result))
        } else {
            failClosed(.invalidResponse)
        }
    }

    // MARK: Teardown

    /// Drops the stream and returns every pending call (in-flight first, in id order).
    private func teardown() -> [Entry] {
        transport?.onReceive = nil
        transport?.onClose = nil
        transport?.close()
        transport = nil
        buffer = Data()
        let pending = inFlight.sorted { $0.key < $1.key }.map(\.value) + queued
        inFlight = [:]
        queued = []
        return pending
    }

    private func failClosed(_ failure: Failure) {
        let failed = teardown()
        state = .idle
        epoch += 1
        for entry in failed { entry.completion(.failure(failure)) }
    }

    private func failAll(_ error: Error) {
        let failed = teardown()
        state = .idle
        epoch += 1
        for entry in failed { entry.completion(.failure(error)) }
    }

    /// The remote end closed the stream: idempotent calls reconnect once, the rest fail.
    private func streamEnded() {
        let failed = teardown()
        state = .idle
        epoch += 1
        var retry: [Entry] = []
        for var entry in failed {
            if entry.idempotent, !entry.retried {
                entry.retried = true
                retry.append(entry)
            } else {
                entry.completion(.failure(Failure.truncated))
            }
        }
        guard !retry.isEmpty else { return }
        queued = retry
        open()
    }
}

/// What a helper command (`terminal.send/interrupt/kill/rm`) came to, as the viewer shows it.
public enum HerdrHelperCommandResult: Equatable, Sendable {
    /// Done; the string is the interrupt outcome (`stopped`, `exited`, `still_working`, `unknown`) when there is one.
    case ok(String?)
    /// herdr-core refused: the helper is waiting on a prompt (`error.data.kind == "blocked"`).
    case blocked
    case failed(String)

    /// `terminal.send`: a `blocked` refusal is its own case (offer Open Terminal / Send Anyway).
    public static func send(_ result: Result<[String: Any], Error>) -> Self {
        if case let .failure(error) = result, let multiplex = error as? HcMultiplexClient.Failure,
           case .remote(_, kind: "blocked") = multiplex {
            return .blocked
        }
        return plain(result)
    }

    /// `terminal.interrupt`: carries `InterruptResult.outcome`.
    public static func interrupt(_ result: Result<[String: Any], Error>) -> Self {
        if case let .success(value) = result { return .ok(HcProvider.interruptOutcome(value)) }
        return plain(result)
    }

    /// `terminal.kill`, `terminal.rm`.
    public static func plain(_ result: Result<[String: Any], Error>) -> Self {
        switch result {
        case .success: return .ok(nil)
        case let .failure(error): return .failed(message(for: error))
        }
    }

    public static func message(for error: Error) -> String {
        if let failure = error as? HcMultiplexClient.Failure {
            switch failure {
            case let .remote(message, _):
                let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? L10n.Logic.herdrCoreError : L10n.Logic.herdrCoreMessage(String(text.prefix(160)))
            case .unsupportedMethod: return L10n.Logic.herdrUnsupported
            case .closed: return L10n.Logic.helperViewerClosed
            case .truncated: return L10n.Logic.herdrConnectionLost
            case .responseTooLarge, .invalidJSON, .invalidResponse, .unexpectedID:
                return L10n.Logic.herdrUnreadableReply
            }
        }
        if let rpc = error as? HcRPCError, case let .remote(failure) = rpc { return failure.message }
        if error is HcProviderError { return L10n.Logic.helperAddressInvalid }
        return L10n.Logic.hostUnreachableTryAgain
    }
}
