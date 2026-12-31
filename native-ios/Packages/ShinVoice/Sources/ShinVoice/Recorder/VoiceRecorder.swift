import Foundation

public struct VoiceRecording: Equatable, Sendable {
    /// Apple on-device transcript (empty for cloud engines).
    public var text: String
    /// 16 kHz mono PCM16 WAV, for cloud engines. Nil for Apple.
    public var wav: Data?
    public var duration: TimeInterval
    /// Why the transcript may be incomplete (recognition stopped while recording); empty when it is whole.
    public var note: String
    /// Numbers about the Apple recognition, for diagnostics.
    public var stats: VoiceRecognitionStats?

    public init(text: String, wav: Data?, duration: TimeInterval, note: String = "", stats: VoiceRecognitionStats? = nil) {
        self.text = text
        self.wav = wav
        self.duration = duration
        self.note = note
        self.stats = stats
    }
}

public struct VoiceRecorderError: Error, Equatable, Sendable, LocalizedError {
    public var code: String
    public var message: String
    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
    public var errorDescription: String? { message }
}

/// The microphone. The production conformance is `AppleSpeechRecorder`;
/// `FakeVoiceRecorder` drives tests (and NR-53b previews) without hardware.
public protocol VoiceRecorder: AnyObject, Sendable {
    /// 0...1 input level, about 30 times a second while recording.
    var levels: AsyncStream<Double> { get }
    /// Live partial transcript (Apple engine only).
    var partials: AsyncStream<String> { get }
    func start(onDevice: Bool, language: String) async throws
    func stop() async throws -> VoiceRecording
    func cancel() async throws
}

/// Thread-safe pair of broadcast-less continuations behind the stream getters.
/// Re-created lazily after `finish()` so a recorder serves successive takes.
final class VoiceStreamHub<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<Element>.Continuation?
    private var cached: AsyncStream<Element>?

    func stream() -> AsyncStream<Element> {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        var stored: AsyncStream<Element>.Continuation?
        let stream = AsyncStream<Element> { stored = $0 }
        continuation = stored
        cached = stream
        return stream
    }

    func yield(_ value: Element) {
        lock.lock(); let c = continuation; lock.unlock()
        c?.yield(value)
    }

    func finish() {
        lock.lock(); let c = continuation; continuation = nil; cached = nil; lock.unlock()
        c?.finish()
    }
}

/// Scriptable recorder for tests: preset the stop result, emit levels/partials.
public final class FakeVoiceRecorder: VoiceRecorder, @unchecked Sendable {
    public var next = VoiceRecording(text: "hello world", wav: nil, duration: 1)
    public var startError: VoiceRecorderError?
    private let lock = NSLock()
    private var _starts = 0, _stops = 0, _cancels = 0
    private var _lastOnDevice: Bool?
    private var _lastLanguage: String?
    private let levelHub = VoiceStreamHub<Double>()
    private let partialHub = VoiceStreamHub<String>()

    public init() {}

    public var levels: AsyncStream<Double> { levelHub.stream() }
    public var partials: AsyncStream<String> { partialHub.stream() }
    public var starts: Int { lock.lock(); defer { lock.unlock() }; return _starts }
    public var stops: Int { lock.lock(); defer { lock.unlock() }; return _stops }
    public var cancels: Int { lock.lock(); defer { lock.unlock() }; return _cancels }
    public var lastOnDevice: Bool? { lock.lock(); defer { lock.unlock() }; return _lastOnDevice }
    public var lastLanguage: String? { lock.lock(); defer { lock.unlock() }; return _lastLanguage }

    public func emitLevel(_ value: Double) { levelHub.yield(min(max(value, 0), 1)) }
    public func emitPartial(_ text: String) { partialHub.yield(text) }

    private func recordStart(onDevice: Bool, language: String) {
        lock.lock(); _starts += 1; _lastOnDevice = onDevice; _lastLanguage = language; lock.unlock()
    }
    private func recordStop() -> VoiceRecording {
        lock.lock(); _stops += 1; let result = next; lock.unlock(); return result
    }
    private func recordCancel() {
        lock.lock(); _cancels += 1; lock.unlock()
    }

    public func start(onDevice: Bool, language: String) async throws {
        recordStart(onDevice: onDevice, language: language)
        if let startError { throw startError }
    }

    public func stop() async throws -> VoiceRecording {
        let result = recordStop()
        levelHub.finish()
        partialHub.finish()
        return result
    }

    public func cancel() async throws {
        recordCancel()
        levelHub.finish()
        partialHub.finish()
    }
}
