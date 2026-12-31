import Foundation

/// One transcript from the Apple recogniser's callbacks (#740).
///
/// A recognition task reports its best text so far on every callback. On-device recognition ends a segment at a
/// pause; after that, depending on the OS, the text is either only the new segment or still everything since the
/// task began. Keeping the latest text alone lost every earlier segment on the first kind. This type keeps the
/// segments, works out which kind the recogniser is from the first text after a segment ends, and never compares
/// against text from an earlier task (`seal`).
public struct TranscriptAccumulator: Equatable, Sendable {
    private enum Mode: Equatable, Sendable {
        /// No segment has ended in this task, or nothing came after one yet.
        case unknown
        /// Each segment's text starts from nothing.
        case segmented
        /// The text always holds everything since the task began.
        case cumulative
    }

    /// Text of earlier recognition tasks.
    private var sealed = ""
    /// Ended segments of the current task.
    private var segments: [String] = []
    /// The segment being spoken.
    private var current = ""
    private var mode = Mode.unknown

    private var endedSegments = 0
    /// Segments heard in every task: the ended ones and the one being spoken.
    public var segmentCount: Int { endedSegments + (current.isEmpty ? 0 : 1) }
    /// Times the text started over without the recogniser saying a segment ended.
    public private(set) var resets = 0

    public init() {}

    /// Everything recognised so far.
    public var text: String {
        (segments + [current]).reduce(sealed) { Self.join($0, $1) }
    }

    /// One callback: the recogniser's best text and whether it marked the end of a segment.
    public mutating func add(_ text: String, segmentEnded: Bool) {
        if !text.isEmpty { take(text) }
        if segmentEnded { endSegment() }
    }

    /// The recognition task ended and another continues the recording: its text is kept and left alone.
    public mutating func seal() {
        endSegment()
        sealed = segments.reduce(sealed) { Self.join($0, $1) }
        segments = []
        mode = .unknown
    }

    private mutating func take(_ text: String) {
        let new = Self.normalized(text)
        if mode == .unknown, current.isEmpty, !segments.isEmpty {
            // The first text after a segment ended shows the recogniser's kind. The same text again says nothing.
            let ended = Self.normalized(segments.reduce("") { Self.join($0, $1) })
            if new == ended { return }
            mode = new.count > ended.count && new.starts(with: ended) ? .cumulative : .segmented
        }
        switch mode {
        case .cumulative:
            segments = []
            current = text
        case .unknown, .segmented:
            if Self.startsOver(from: Self.normalized(current), to: new) {
                resets += 1
                endSegment()
            }
            current = text
        }
    }

    private mutating func endSegment() {
        guard !current.isEmpty else { return }
        segments.append(current)
        current = ""
        endedSegments += 1
    }

    /// A revision keeps most of its length or its beginning; text that starts over is short and shares neither.
    private static func startsOver(from old: [Character], to new: [Character]) -> Bool {
        guard !old.isEmpty, !new.isEmpty, new.count * 2 < old.count else { return false }
        return old.first != new.first
    }

    /// Letters and digits only, lowercased: recognisers change case and punctuation of text they already gave.
    private static func normalized(_ text: String) -> [Character] {
        Array(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// A space between segments, except where one side already has whitespace or is Chinese or Japanese text.
    static func join(_ left: String, _ right: String) -> String {
        guard let last = left.last, let first = right.first else { return left + right }
        if last.isWhitespace || first.isWhitespace || isUnspaced(last) || isUnspaced(first) { return left + right }
        return left + " " + right
    }

    private static func isUnspaced(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x2E80 ... 0x9FFF, // CJK radicals, kana, CJK symbols and punctuation, Han
                 0xF900 ... 0xFAFF, // compatibility ideographs
                 0xFF00 ... 0xFFEF, // full-width forms
                 0x20000 ... 0x3FFFF: // Han extensions
                true
            default:
                false
            }
        }
    }
}

/// What one recognition callback said, without the Speech framework's types.
public struct SpeechResult: Equatable, Sendable {
    public var text: String?
    /// The task's last result.
    public var isFinal: Bool
    /// The recogniser marked the end of a segment (the result carries metadata).
    public var segmentEnded: Bool
    public var error: String?

    public init(text: String?, isFinal: Bool, segmentEnded: Bool, error: String?) {
        self.text = text
        self.isFinal = isFinal
        self.segmentEnded = segmentEnded
        self.error = error
    }
}

/// Numbers about one dictation, for diagnostics. Never the text.
public struct VoiceRecognitionStats: Equatable, Sendable {
    public var segments: Int
    public var resets: Int
    public var restarts: Int
    public var characters: Int
    public var seconds: Int

    public init(segments: Int, resets: Int, restarts: Int, characters: Int, seconds: Int) {
        self.segments = segments
        self.resets = resets
        self.restarts = restarts
        self.characters = characters
        self.seconds = seconds
    }
}

/// The recorder's decisions for each recognition callback (#740): keep the text, and when a task ends while the
/// microphone is still on, ask for a new task instead of losing what is said next.
public struct SpeechFold: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case none
        /// The task ended during recording: start another on the same audio.
        case restart
        /// Recognition is over: nothing more will arrive.
        case finished
    }

    public static let stoppedEarlyNote = "Recognition stopped early. Check the text."
    /// Tasks in a row that ended without a word before recognition is given up.
    static let emptyTaskLimit = 3

    private var transcript = TranscriptAccumulator()
    private var taskHadText = false
    private var emptyTasks = 0
    public private(set) var restarts = 0
    /// Recognition ended; later callbacks are ignored.
    public private(set) var ended = false
    /// Why the text may be incomplete; empty when it is whole.
    public private(set) var note = ""
    /// The last recognition error.
    public private(set) var error: String?

    public init() {}

    public var text: String { transcript.text }

    public mutating func take(_ result: SpeechResult, recording: Bool) -> Action {
        guard !ended else { return .none }
        if let text = result.text, !text.isEmpty {
            taskHadText = true
            transcript.add(text, segmentEnded: result.segmentEnded || result.isFinal)
        }
        if let error = result.error { self.error = error }
        guard result.isFinal || result.error != nil else { return .none }
        guard recording else {
            ended = true
            return .finished
        }
        emptyTasks = taskHadText ? 0 : emptyTasks + 1
        guard emptyTasks < Self.emptyTaskLimit else {
            giveUp()
            return .finished
        }
        transcript.seal()
        taskHadText = false
        restarts += 1
        return .restart
    }

    /// A new task could not be started.
    public mutating func restartFailed() {
        giveUp()
    }

    private mutating func giveUp() {
        ended = true
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { note = Self.stoppedEarlyNote }
    }

    public func stats(seconds: TimeInterval) -> VoiceRecognitionStats {
        VoiceRecognitionStats(
            segments: transcript.segmentCount, resets: transcript.resets, restarts: restarts,
            characters: text.count, seconds: Int(seconds))
    }
}
