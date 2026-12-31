import Foundation
import ShinModels

public struct VoiceServiceError: Error, Equatable, Sendable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct VoicePostResult: Equatable, Sendable {
    public var text: String
    public var timedOut: Bool
    public init(text: String, timedOut: Bool) {
        self.text = text
        self.timedOut = timedOut
    }
}

public protocol VoiceHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionVoiceTransport: VoiceHTTPTransport {
    public var session: URLSession
    public init(session: URLSession = .shared) { self.session = session }
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw VoiceServiceError("The provider returned an unexpected response.")
        }
        return (data, http)
    }
}

/// One Soniox websocket. The real conformance wraps URLSessionWebSocketTask;
/// tests substitute a scripted fake.
public protocol SonioxSocket: AnyObject, Sendable {
    func sendText(_ text: String) async throws
    func sendData(_ data: Data) async throws
    func receive() async throws -> String?
    func close()
}

public final class URLSessionSonioxSocket: SonioxSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    public init(url: URL) {
        task = URLSession.shared.webSocketTask(with: url)
        task.resume()
    }
    public func sendText(_ text: String) async throws { try await task.send(.string(text)) }
    public func sendData(_ data: Data) async throws { try await task.send(.data(data)) }
    public func receive() async throws -> String? {
        switch try await task.receive() {
        case .string(let s): return s
        case .data(let d): return String(data: d, encoding: .utf8)
        @unknown default: return nil
        }
    }
    public func close() { task.cancel(with: .normalClosure, reason: nil) }
}

enum VoiceTimeoutError: Error { case timedOut }

private final class VoiceTimeoutState<T: Sendable>: @unchecked Sendable {
    private enum Phase {
        case waiting
        case installed(CheckedContinuation<T, Error>)
        case resolvedEarly(Result<T, Error>)
        case done
    }

    private let lock = NSLock()
    private var phase: Phase = .waiting
    private var operationTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?

    func begin(continuation: CheckedContinuation<T, Error>) -> Bool {
        let immediate: Result<T, Error>?
        lock.lock()
        switch phase {
        case .waiting:
            phase = .installed(continuation)
            immediate = nil
        case .resolvedEarly(let result):
            phase = .done
            immediate = result
        case .installed, .done:
            immediate = .failure(CancellationError())
        }
        lock.unlock()
        if let immediate {
            continuation.resume(with: immediate)
            return false
        }
        return true
    }

    func attach(operationTask: Task<Void, Never>, timerTask: Task<Void, Never>) {
        lock.lock()
        if case .installed = phase {
            self.operationTask = operationTask
            self.timerTask = timerTask
            lock.unlock()
            return
        }
        lock.unlock()
        operationTask.cancel()
        timerTask.cancel()
    }

    func resolve(with result: Result<T, Error>) {
        let continuation: CheckedContinuation<T, Error>?
        let opTask: Task<Void, Never>?
        let tTask: Task<Void, Never>?
        lock.lock()
        switch phase {
        case .waiting:
            phase = .resolvedEarly(result)
            continuation = nil
            opTask = nil
            tTask = nil
        case .installed(let installed):
            phase = .done
            continuation = installed
            opTask = operationTask
            tTask = timerTask
            operationTask = nil
            timerTask = nil
        case .resolvedEarly, .done:
            lock.unlock()
            return
        }
        lock.unlock()
        opTask?.cancel()
        tTask?.cancel()
        continuation?.resume(with: result)
    }
}

func withVoiceTimeout<T: Sendable>(
    _ timeout: Duration,
    _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try Task.checkCancellation()
    let state = VoiceTimeoutState<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            guard state.begin(continuation: continuation) else { return }
            let operationTask = Task {
                do {
                    let value = try await operation()
                    state.resolve(with: .success(value))
                } catch {
                    state.resolve(with: .failure(error))
                }
            }
            let timerTask = Task {
                do {
                    try await Task.sleep(for: timeout)
                    state.resolve(with: .failure(VoiceTimeoutError.timedOut))
                } catch {}
            }
            state.attach(operationTask: operationTask, timerTask: timerTask)
        }
    } onCancel: {
        state.resolve(with: .failure(CancellationError()))
    }
}

/// Cloud transcription + post-processing, ported from Dart `VoiceService`.
/// Audio/text go straight from the device to the provider in the user's
/// settings; every HTTP request carries an explicit Content-Length (R06):
/// chunked uploads are read as empty by some servers/gateways.
public final class VoiceCloudClient: VoiceCloudServing, @unchecked Sendable {
    private let transport: any VoiceHTTPTransport
    private let sonioxURL: String
    private let sonioxSocketFactory: @Sendable (URL) -> any SonioxSocket
    private let chunkDelay: Duration
    public let transcribeTimeout: Duration
    public let postTimeout: Duration

    public init(
        transport: any VoiceHTTPTransport = URLSessionVoiceTransport(),
        sonioxURL: String = "wss://stt-rt.soniox.com/transcribe-websocket",
        sonioxSocketFactory: (@Sendable (URL) -> any SonioxSocket)? = nil,
        chunkDelay: Duration = .milliseconds(20),
        transcribeTimeout: Duration = .seconds(45),
        postTimeout: Duration = .seconds(8)
    ) {
        self.transport = transport
        self.sonioxURL = sonioxURL
        self.sonioxSocketFactory = sonioxSocketFactory ?? { URLSessionSonioxSocket(url: $0) }
        self.chunkDelay = chunkDelay
        self.transcribeTimeout = transcribeTimeout
        self.postTimeout = postTimeout
    }

    public func transcribe(_ settings: VoiceSettings, wav: Data) async throws -> String {
        guard settings.engineConfigured else {
            throw VoiceServiceError("Add an API key in Voice input settings first.")
        }
        let text: String
        switch settings.engine {
        case .apple:
            throw VoiceServiceError("Apple recognition runs on the device")
        case .openAiCompatible:
            text = try await openAiTranscribe(settings, wav: wav)
        case .bailian:
            text = try await bailianTranscribe(settings, wav: wav)
        case .soniox:
            text = try await sonioxTranscribe(settings, wav: wav)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Applies a style. Returns the transcript unchanged for "Original", and
    /// falls back to it on timeout; other errors throw.
    public func postProcess(_ settings: VoiceSettings, style: VoiceStyle, transcript: String) async throws -> VoicePostResult {
        if style.isRaw || transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return VoicePostResult(text: transcript, timedOut: false)
        }
        guard settings.postConfigured else {
            throw VoiceServiceError("Set up post-processing in Voice input settings first.")
        }
        do {
            let decoded = try await postJSON(
                Self.endpoint(settings.postBaseUrl, "/chat/completions"),
                key: settings.postKey,
                body: [
                    "model": settings.postModel,
                    "messages": [
                        ["role": "system", "content": "\(style.prompt.trimmingCharacters(in: .whitespacesAndNewlines))\nReturn only the final text, without quotes or commentary."],
                        ["role": "user", "content": transcript]
                    ],
                    "temperature": 0
                ],
                timeout: postTimeout
            )
            let content = Self.chatContent(decoded)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return VoicePostResult(text: (content == nil || content!.isEmpty) ? transcript : content!, timedOut: false)
        } catch is VoiceTimeoutError {
            return VoicePostResult(text: transcript, timedOut: true)
        }
    }


    private func openAiTranscribe(_ s: VoiceSettings, wav: Data) async throws -> String {
        let body = Self.multipartBody(boundary: "shinphony-\(UUID().uuidString.lowercased())", model: s.openAiModel, language: Self.isoLanguage(s.language), wav: wav)
        let decoded = try await send(
            Self.endpoint(s.openAiBaseUrl, "/audio/transcriptions"),
            key: s.openAiKey,
            contentType: transportContentType(boundary: body.boundary),
            body: body.data,
            timeout: transcribeTimeout
        )
        guard let text = decoded["text"] as? String else {
            throw VoiceServiceError("The provider returned no transcript.")
        }
        return text
    }

    private func transportContentType(boundary: String) -> String {
        "multipart/form-data; boundary=\(boundary)"
    }

    static func multipartBody(boundary: String, model: String, language: String?, wav: Data) -> (boundary: String, data: Data) {
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model.trimmingCharacters(in: .whitespacesAndNewlines))
        field("response_format", "json")
        if let language { field("language", language) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return (boundary, body)
    }

    private func bailianTranscribe(_ s: VoiceSettings, wav: Data) async throws -> String {
        var asrOptions: [String: Any] = ["enable_itn": false]
        if let lang = Self.isoLanguage(s.language) { asrOptions["language"] = lang }
        let decoded = try await postJSON(
            Self.endpoint(s.bailianBaseUrl, "/chat/completions"),
            key: s.bailianKey,
            body: [
                "model": s.bailianModel.trimmingCharacters(in: .whitespacesAndNewlines),
                "messages": [
                    ["role": "user", "content": [
                        ["type": "input_audio", "input_audio": ["data": "data:audio/wav;base64,\(wav.base64EncodedString())"]]
                    ]]
                ],
                "stream": false,
                "asr_options": asrOptions
            ],
            timeout: transcribeTimeout
        )
        guard let text = Self.chatContent(decoded) else {
            throw VoiceServiceError("The provider returned no transcript.")
        }
        return text
    }

    private func sonioxTranscribe(_ s: VoiceSettings, wav: Data) async throws -> String {
        guard let url = URL(string: sonioxURL) else {
            throw VoiceServiceError("Could not reach Soniox. Check your network.")
        }
        let socket: any SonioxSocket
        do {
            socket = try await withVoiceTimeout(.seconds(10)) { self.sonioxSocketFactory(url) }
        } catch {
            throw VoiceServiceError("Could not reach Soniox. Check your network.")
        }
        let accumulator = SonioxAccumulator()
        let receiveTask = Task { await self.sonioxReceiveLoop(socket: socket, into: accumulator) }
        defer { receiveTask.cancel(); socket.close() }
        do {
            var config: [String: Any] = [
                "api_key": s.sonioxKey.trimmingCharacters(in: .whitespacesAndNewlines),
                "model": s.sonioxModel.trimmingCharacters(in: .whitespacesAndNewlines),
                "audio_format": "wav",
                "client_reference_id": "shinphony-voice"
            ]
            if let lang = Self.isoLanguage(s.language) { config["language_hints"] = [lang] }
            try await socket.sendText(String(data: try JSONSerialization.data(withJSONObject: config), encoding: .utf8)!)
            var offset = 0
            while offset < wav.count {
                let end = min(offset + 8192, wav.count)
                try await socket.sendData(wav.subdata(in: offset..<end))
                offset = end
                if chunkDelay != .zero { try await Task.sleep(for: chunkDelay) }
            }
            try await socket.sendText("")
            return try await withVoiceTimeout(transcribeTimeout) { try await accumulator.value() }
        } catch is VoiceTimeoutError {
            let partial = accumulator.current()
            if !partial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return partial }
            throw VoiceServiceError("Soniox did not answer in time.")
        }
    }

    private func sonioxReceiveLoop(socket: any SonioxSocket, into accumulator: SonioxAccumulator) async {
        do {
            while !Task.isCancelled, let message = try await socket.receive() {
                guard let data = message.data(using: .utf8),
                      let decoded = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let error = decoded["error_message"] as? String, !error.isEmpty {
                    if accumulator.current().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        accumulator.complete(with: .failure(VoiceServiceError(error)))
                    } else {
                        accumulator.complete(with: .success(accumulator.current()))
                    }
                    return
                }
                if let tokens = decoded["tokens"] as? [[String: Any]] {
                    var partial = ""
                    for token in tokens {
                        guard let text = token["text"] as? String else { continue }
                        partial += text
                        if token["is_final"] as? Bool == true { accumulator.appendFinal(text) }
                    }
                    if !partial.isEmpty { accumulator.setLatest(partial) }
                }
                if decoded["finished"] as? Bool == true {
                    accumulator.complete(with: .success(accumulator.current()))
                    return
                }
            }
            accumulator.complete(with: .success(accumulator.current()))
        } catch {
            accumulator.complete(with: .failure(VoiceServiceError("Soniox connection failed.")))
        }
    }


    private func postJSON(_ uri: URL, key: String, body: [String: Any], timeout: Duration) async throws -> [String: Any] {
        try await send(uri, key: key, contentType: "application/json", body: try JSONSerialization.data(withJSONObject: body), timeout: timeout)
    }

    private func send(_ uri: URL, key: String, contentType: String, body: Data, timeout: Duration) async throws -> [String: Any] {
        guard uri.scheme == "https" || (uri.scheme == "http" && Self.isLoopback(uri.host ?? "")) else {
            throw VoiceServiceError("Use an https:// Base URL.")
        }
        var request = URLRequest(url: uri)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.setValue("\(body.count)", forHTTPHeaderField: "Content-Length")
        let (data, response): (Data, HTTPURLResponse)
        do {
            let capturedRequest = request
            (data, response) = try await withVoiceTimeout(timeout) { try await self.transport.send(capturedRequest) }
        } catch is VoiceTimeoutError {
            throw VoiceTimeoutError.timedOut
        } catch let error as VoiceServiceError {
            throw error
        } catch is URLError {
            throw VoiceServiceError("Could not reach the provider. Check your network and Base URL.")
        }
        var decoded: Any?
        if !data.isEmpty { decoded = try? JSONSerialization.jsonObject(with: data) }
        guard (200..<300).contains(response.statusCode) else {
            var message = "HTTP \(response.statusCode)"
            if let dict = decoded as? [String: Any] {
                if let error = dict["error"] as? [String: Any], let m = error["message"] as? String {
                    message = m
                } else if let m = dict["error"] as? String {
                    message = m
                }
            }
            throw VoiceServiceError(Self.shortMessage(message, status: response.statusCode))
        }
        guard let dict = decoded as? [String: Any] else {
            throw VoiceServiceError("The provider returned an unexpected response.")
        }
        return dict
    }

    static func shortMessage(_ message: String, status: Int) -> String {
        let m = message.count > 160 ? String(message.prefix(160)) + "…" : message
        if status == 401 || status == 403 {
            return "The provider rejected the API key (\(m))."
        }
        return m
    }

    static func isLoopback(_ host: String) -> Bool {
        host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    static func endpoint(_ base: String, _ path: String) -> URL {
        var trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return URL(string: "\(trimmed)\(path)")!
    }

    static func chatContent(_ decoded: [String: Any]) -> String? {
        guard let choices = decoded["choices"] as? [[String: Any]], let first = choices.first,
              let message = first["message"] as? [String: Any] else { return nil }
        if let content = message["content"] as? String { return content }
        if let parts = message["content"] as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined()
        }
        return nil
    }

    /// `zh-CN` -> `zh`; `auto` -> nil (let the provider detect).
    static func isoLanguage(_ language: String) -> String? {
        language == "auto" ? nil : language.split(separator: "-").first.map(String.init)
    }
}

public protocol VoiceCloudServing: Sendable {
    func transcribe(_ settings: VoiceSettings, wav: Data) async throws -> String
    func postProcess(_ settings: VoiceSettings, style: VoiceStyle, transcript: String) async throws -> VoicePostResult
}

final class SonioxAccumulator: @unchecked Sendable {
    private enum WaitState {
        case idle
        case waiting(CheckedContinuation<String, Error>)
        case completed(Result<String, Error>)
    }

    private let lock = NSLock()
    private var finals = ""
    private var latest = ""
    private var waitState: WaitState = .idle

    func appendFinal(_ text: String) { lock.lock(); finals += text; lock.unlock() }
    func setLatest(_ text: String) { lock.lock(); latest = text; lock.unlock() }

    func current() -> String {
        lock.lock(); defer { lock.unlock() }
        return (finals.isEmpty ? latest : finals).replacingOccurrences(of: "<fin>", with: "").replacingOccurrences(of: "<end>", with: "")
    }

    func value() async throws -> String {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                if let immediate = installWaiter(cont) {
                    cont.resume(with: immediate)
                }
            }
        } onCancel: {
            self.cancelWait()
        }
    }

    func complete(with result: Result<String, Error>) {
        let cont = finishWait(with: result)
        cont?.resume(with: result)
    }

    private func installWaiter(_ cont: CheckedContinuation<String, Error>) -> Result<String, Error>? {
        lock.lock()
        defer { lock.unlock() }
        switch waitState {
        case .idle:
            waitState = .waiting(cont)
            return nil
        case .completed(let result):
            return result
        case .waiting:
            return .failure(CancellationError())
        }
    }

    private func finishWait(with result: Result<String, Error>) -> CheckedContinuation<String, Error>? {
        lock.lock()
        defer { lock.unlock() }
        switch waitState {
        case .idle:
            waitState = .completed(result)
            return nil
        case .waiting(let existing):
            waitState = .completed(result)
            return existing
        case .completed:
            return nil
        }
    }

    private func cancelWait() {
        let cont = finishWait(with: .failure(CancellationError()))
        cont?.resume(throwing: CancellationError())
    }
}
