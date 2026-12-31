import Foundation
import ShinModels

public enum VoicePhase: Equatable, Sendable {
    case idle, starting, recording, transcribing, polishing
}

public struct VoiceResult: Equatable, Sendable {
    public var original: String
    public var text: String
    public var style: VoiceStyle
    public var settings: VoiceSettings
    public var note: String

    public init(original: String, text: String, style: VoiceStyle, settings: VoiceSettings, note: String = "") {
        self.original = original
        self.text = text
        self.style = style
        self.settings = settings
        self.note = note
    }
}

/// One voice capture: record -> transcribe -> apply the default style.
/// Ported from Dart `VoiceInputController`; UI observes via `onChange`.
@MainActor
public final class VoiceInputController {
    private let recorder: any VoiceRecorder
    private let service: any VoiceCloudServing
    private let loadSettings: @Sendable () async -> VoiceSettings
    private let allowAdvanced: (@Sendable () -> Bool)?

    /// Pro: cloud engines and AI post-processing. Apple recognition is free.
    /// Nil means everything is allowed (tests, unrestricted builds).
    public var onChange: (() -> Void)?

    public private(set) var phase: VoicePhase = .idle
    public private(set) var settings = VoiceSettings()
    /// Recent input levels, newest last (drives the waveform).
    public private(set) var levels: [Double] = Array(repeating: 0, count: 36)
    public private(set) var partial = ""
    public private(set) var startedAt: Date?
    /// True while a hold has been dragged up far enough to cancel on release.
    public private(set) var cancelArmed = false
    /// True when recording was started by a tap (no hold): tap again to finish.
    public private(set) var toggled = false

    private var levelTask: Task<Void, Never>?
    private var partialTask: Task<Void, Never>?
    private var generation = 0

    public init(
        recorder: any VoiceRecorder,
        service: any VoiceCloudServing,
        loadSettings: @escaping @Sendable () async -> VoiceSettings,
        allowAdvanced: (@Sendable () -> Bool)? = nil
    ) {
        self.recorder = recorder
        self.service = service
        self.loadSettings = loadSettings
        self.allowAdvanced = allowAdvanced
    }

    public var busy: Bool { phase != .idle }
    public var recording: Bool { phase == .recording || phase == .starting }

    public func begin(hold: Bool) async throws {
        if busy { return }
        generation += 1
        let gen = generation
        phase = .starting
        toggled = !hold
        cancelArmed = false
        partial = ""
        levels = Array(repeating: 0, count: levels.count)
        notify()
        do {
            var loaded = await loadSettings()
            if gen != generation { return }
            if allowAdvanced?() == false {
                guard loaded.engine == .apple else {
                    throw VoiceServiceError("Cloud speech engines are part of Shinphony Pro. Choose the Apple engine in Voice input settings to dictate for free.")
                }
                loaded = loaded.copyWith(postEnabled: false)
            }
            guard loaded.engineConfigured else {
                throw VoiceServiceError("Add an API key in Voice input settings, or choose the Apple engine.")
            }
            settings = loaded
            let levelStream = recorder.levels
            let partialStream = recorder.partials
            levelTask = Task { [weak self] in
                for await value in levelStream {
                    guard let self, self.generation == gen else { return }
                    self.levels.removeFirst()
                    self.levels.append(value)
                    self.notify()
                }
            }
            partialTask = Task { [weak self] in
                for await text in partialStream {
                    guard let self, self.generation == gen else { return }
                    self.partial = text
                    self.notify()
                }
            }
            try await recorder.start(onDevice: settings.engine == .apple, language: settings.language)
            if gen != generation {
                try? await recorder.cancel()
                return
            }
            startedAt = Date()
            phase = .recording
            notify()
        } catch {
            if gen == generation { reset() }
            throw error
        }
    }

    public func armCancel(_ armed: Bool) {
        if cancelArmed == armed { return }
        cancelArmed = armed
        notify()
    }

    public func cancel() async {
        if !busy { return }
        generation += 1
        reset()
        try? await recorder.cancel()
    }

    /// Ends recording. Returns nil when there was nothing to transcribe or the
    /// capture was cancelled meanwhile.
    public func finish() async throws -> VoiceResult? {
        if phase == .starting {
            await cancel()
            return nil
        }
        guard phase == .recording else { return nil }
        let gen = generation
        phase = .transcribing
        notify()
        do {
            let recording = try await recorder.stop()
            stopStreamTasks()
            if gen != generation { return nil }
            var original = recording.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if settings.engine != .apple {
                guard let wav = recording.wav, wav.count > 44 + 3200 else {
                    reset()
                    return nil
                }
                original = try await service.transcribe(settings, wav: wav)
            }
            if gen != generation { return nil }
            guard !original.isEmpty else {
                reset()
                return nil
            }
            var style = settings.defaultStyle
            var text = original
            var note = ""
            if !style.isRaw {
                phase = .polishing
                notify()
                do {
                    let processed = try await service.postProcess(settings, style: style, transcript: original)
                    text = processed.text
                    if processed.timedOut {
                        note = "\(style.name) timed out; showing the original."
                        style = VoiceSettings.builtInStyles[0]
                    }
                } catch let error as VoiceServiceError {
                    note = "\(style.name) failed: \(error.message)"
                    style = VoiceSettings.builtInStyles[0]
                }
            }
            if gen != generation { return nil }
            reset()
            // What the recorder says about the transcript itself comes first: the text may be incomplete.
            if !recording.note.isEmpty { note = note.isEmpty ? recording.note : "\(recording.note) \(note)" }
            return VoiceResult(original: original, text: text, style: style, settings: settings, note: note)
        } catch {
            if gen == generation { reset() }
            throw error
        }
    }

    private func stopStreamTasks() {
        levelTask?.cancel(); levelTask = nil
        partialTask?.cancel(); partialTask = nil
    }

    private func reset() {
        stopStreamTasks()
        phase = .idle
        toggled = false
        cancelArmed = false
        startedAt = nil
        notify()
    }

    private func notify() { onChange?() }
}
