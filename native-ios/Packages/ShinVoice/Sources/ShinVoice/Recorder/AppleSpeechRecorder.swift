import AVFoundation
import Foundation
import os
import QuartzCore
import Speech
import ShinShared

/// Microphone capture ported from `ios/Runner/VoiceInputPlugin.swift`:
/// emits 0...1 levels ~30x/s, feeds SFSpeechRecognizer for the Apple engine
/// (on-device when supported, punctuation on), and collects 16 kHz mono
/// PCM16 WAV for cloud engines. `testAudioPath` feeds a WAV file instead of
/// the microphone so simulators/CI get deterministic speech.
///
/// Recognition state (`fold`, `taskGeneration`, `stopping`, `endWaiters`) is touched on the main queue only;
/// `request` is also read on the audio thread, so the lock guards it (#740).
public final class AppleSpeechRecorder: NSObject, VoiceRecorder, @unchecked Sendable {
    private let testAudioPath: String?
    private let levelHub = VoiceStreamHub<Double>()
    private let partialHub = VoiceStreamHub<String>()

    private let audioEngine = AVAudioEngine()
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var converter: AVAudioConverter?
    private var pcm = Data()
    private var recognizer: SFSpeechRecognizer?
    /// Every callback of the dictation folded into one transcript (#740).
    private var fold = SpeechFold()
    /// Callbacks of an earlier task are ignored.
    private var taskGeneration = 0
    /// `stop` was called: a task that ends now is the end, not a reason to start another.
    private var stopping = false
    private var recognitionOver = false
    private var endWaiters: [CheckedContinuation<Void, Never>] = []
    private static let log = Logger(subsystem: "net.potafree.shinphony", category: "voice")
    private var startedAt: Date?
    private var recording = false
    private var usingMicrophone = false
    private var testFile: AVAudioFile?
    private var testTimer: Timer?
    private var lastLevelAt: CFTimeInterval = 0

    private static let maxBytes = 16_000 * 2 * 180
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    public init(testAudioPath: String? = nil) {
        self.testAudioPath = testAudioPath
        super.init()
    }

    public var levels: AsyncStream<Double> { levelHub.stream() }
    public var partials: AsyncStream<String> { partialHub.stream() }

    public func start(onDevice: Bool, language: String) async throws {
        if recording { teardown(cancelRecognition: true) }
        let micAllowed = await requestMicrophone(skip: testAudioPath != nil)
        guard micAllowed else {
            throw VoiceRecorderError(code: "microphone_denied", message: "Allow microphone access for Shinphony in Settings to use voice input.")
        }
        let speechAllowed = await requestSpeech(needed: onDevice)
        guard speechAllowed else {
            throw VoiceRecorderError(code: "speech_denied", message: "Allow speech recognition for Shinphony in Settings, or choose a cloud engine.")
        }
        do {
            try await MainActor.run {
                try begin(recognize: onDevice, language: language)
            }
        } catch let error as VoiceRecorderError {
            teardown(cancelRecognition: true)
            throw error
        } catch {
            teardown(cancelRecognition: true)
            throw VoiceRecorderError(code: "start_failed", message: "Could not start the microphone.")
        }
    }

    private func begin(recognize: Bool, language: String) throws {
        lock.lock(); pcm = Data(); lock.unlock()
        fold = SpeechFold()
        taskGeneration += 1
        stopping = false
        recognitionOver = false
        let staleWaiters = endWaiters
        endWaiters = []
        staleWaiters.forEach { $0.resume() }
        if recognize {
            let locale = language == "auto" ? Self.deviceSpeechLocale() : Locale(identifier: language)
            guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
                throw VoiceRecorderError(code: "speech_unavailable", message: "Speech recognition is not available for this language right now.")
            }
            self.recognizer = recognizer
            startTask(recognizer)
        }
        if let testAudioPath {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: testAudioPath))
            converter = AVAudioConverter(from: file.processingFormat, to: target)
            testFile = file
            let frames = AVAudioFrameCount(max(file.processingFormat.sampleRate / 20, 1))
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.testTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
                    guard let self, let file = self.testFile,
                          let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { timer.invalidate(); return }
                    do { try file.read(into: buffer, frameCount: frames) } catch { buffer.frameLength = 0 }
                    if buffer.frameLength == 0 {
                        timer.invalidate()
                        self.levelHub.yield(0)
                        return
                    }
                    self.handle(buffer)
                }
            }
        } else {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            #endif
            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw VoiceRecorderError(code: "no_input", message: "No microphone is available.")
            }
            converter = AVAudioConverter(from: format, to: target)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                self?.handle(buffer)
            }
            audioEngine.prepare()
            try audioEngine.start()
            usingMicrophone = true
        }
        startedAt = Date()
        recording = true
    }

    /// One recognition task on the audio being captured. The first of a dictation, and another each time a task
    /// ends while the microphone is still on: the next words go to the new task.
    private func startTask(_ recognizer: SFSpeechRecognizer) {
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        if #available(iOS 16, macOS 13, *) { req.addsPunctuation = true }
        taskGeneration += 1
        let generation = taskGeneration
        setRequest(req)
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let heard = SpeechResult(
                text: result?.bestTranscription.formattedString,
                isFinal: result?.isFinal ?? false,
                // On-device recognition attaches metadata to the result that ends a segment.
                segmentEnded: result?.speechRecognitionMetadata != nil,
                error: error.map { ($0 as NSError).localizedDescription })
            let recorder = self
            DispatchQueue.main.async { recorder?.take(heard, generation: generation) }
        }
    }

    private func take(_ heard: SpeechResult, generation: Int) {
        guard generation == taskGeneration, !recognitionOver else { return }
        let action = fold.take(heard, recording: recording && !stopping)
        if heard.text?.isEmpty == false { partialHub.yield(fold.text) }
        switch action {
        case .none:
            break
        case .restart:
            if let recognizer, recognizer.isAvailable {
                startTask(recognizer)
            } else {
                // Capture goes on (levels, the pill); `stop` returns what was heard with the note.
                fold.restartFailed()
                endRecognition()
            }
        case .finished:
            endRecognition()
        }
    }

    private func endRecognition() {
        recognitionOver = true
        setRequest(nil)
        let waiters = endWaiters
        endWaiters = []
        waiters.forEach { $0.resume() }
    }

    private func setRequest(_ new: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock(); request = new; lock.unlock()
    }

    private func currentRequest() -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock(); defer { lock.unlock() }
        return request
    }

    private func handle(_ buffer: AVAudioPCMBuffer) {
        currentRequest()?.append(buffer)
        if let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += channel[i] * channel[i] }
            let rms = sqrt(sum / Float(buffer.frameLength))
            let now = CACurrentMediaTime()
            if now - lastLevelAt > 0.03 {
                lastLevelAt = now
                let level = VoiceAudio.level(rms: rms)
                DispatchQueue.main.async { [weak self] in self?.levelHub.yield(level) }
            }
        }
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        let consumed = OSAllocatedUnfairLock(initialState: false)
        var conversionError: NSError?
        converter.convert(to: out, error: &conversionError) { _, status in
            let shouldProvideBuffer = consumed.withLock { consumed in
                guard !consumed else { return false }
                consumed = true
                return true
            }
            guard shouldProvideBuffer else { status.pointee = .noDataNow; return nil }
            status.pointee = .haveData
            return buffer
        }
        guard conversionError == nil, out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }
        lock.lock()
        if pcm.count < Self.maxBytes {
            pcm.append(UnsafeBufferPointer(start: samples, count: Int(out.frameLength)))
        }
        lock.unlock()
    }

    public func stop() async throws -> VoiceRecording {
        guard recording else {
            throw VoiceRecorderError(code: "not_recording", message: "Recording already ended.")
        }
        let duration = Date().timeIntervalSince(startedAt ?? Date())
        let recognizing = recognizer != nil
        stopAudio()
        if recognizing { await endOfRecognition() }
        let audio = takePCM()
        let heard = await MainActor.run { fold }
        teardown(cancelRecognition: false)
        guard recognizing else {
            return VoiceRecording(text: "", wav: VoiceAudio.wav(audio), duration: duration)
        }
        let stats = heard.stats(seconds: duration)
        // Numbers only: never the words.
        Self.log.info("""
            voice done segments=\(stats.segments) resets=\(stats.resets) restarts=\(stats.restarts) \
            chars=\(stats.characters) seconds=\(stats.seconds)
            """)
        if heard.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let failure = heard.error {
            throw VoiceRecorderError(code: "recognition_failed", message: "Apple speech recognition failed: \(failure)")
        }
        return VoiceRecording(text: heard.text, wav: nil, duration: duration, note: heard.note, stats: stats)
    }

    /// Ends the audio and waits for the task's last result, 3 s at most.
    private func endOfRecognition() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { [self] in
                stopping = true
                if recognitionOver { cont.resume(); return }
                endWaiters.append(cont)
                currentRequest()?.endAudio()
                let generation = taskGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    // Not a later dictation's task.
                    guard let self, generation == self.taskGeneration, !self.recognitionOver else { return }
                    self.endRecognition()
                }
            }
        }
    }

    private func takePCM() -> Data {
        lock.lock(); let audio = pcm; pcm = Data(); lock.unlock(); return audio
    }

    public func cancel() async throws {
        teardown(cancelRecognition: true)
    }

    private func stopAudio() {
        testTimer?.invalidate()
        testTimer = nil
        testFile = nil
        if usingMicrophone {
            audioEngine.inputNode.removeTap(onBus: 0)
            audioEngine.stop()
            usingMicrophone = false
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            #endif
        }
    }

    private func teardown(cancelRecognition: Bool) {
        stopAudio()
        if cancelRecognition { task?.cancel() }
        task = nil
        recognizer = nil
        setRequest(nil)
        converter = nil
        recording = false
        lock.lock(); pcm = Data(); lock.unlock()
        DispatchQueue.main.async { [self] in
            recognitionOver = true
            let waiters = endWaiters
            endWaiters = []
            waiters.forEach { $0.resume() }
        }
        levelHub.finish()
        partialHub.finish()
    }

    private func requestMicrophone(skip: Bool) async -> Bool {
        if skip { return true }
        return await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { allowed in cont.resume(returning: allowed) }
        }
    }

    private func requestSpeech(needed: Bool) async -> Bool {
        guard needed else { return true }
        return await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in cont.resume(returning: status == .authorized) }
        }
    }
}

extension AppleSpeechRecorder {
    /// The device's language for "Automatic" dictation (#906 §1.3): the device-wide `AppleLanguages` list, not the
    /// process locale, which follows Shinphony's own UI language once the user picks one in Settings.
    public static func deviceSpeechLocale(deviceLanguages: [String]? = deviceLanguages()) -> Locale {
        guard let first = deviceLanguages?.first, !first.isEmpty else { return Locale.current }
        return Locale(identifier: first)
    }

    public static func deviceLanguages() -> [String]? {
        CFPreferencesCopyValue(
            "AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        ) as? [String]
    }
}
