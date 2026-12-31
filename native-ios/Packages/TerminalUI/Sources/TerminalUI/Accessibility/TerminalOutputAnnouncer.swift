import Foundation

/// Decides what VoiceOver should announce for new terminal output
/// (NR-20): at most one announcement per second, coalescing everything
/// that arrived since the last one and capping the result at 200
/// characters (the newest text survives the cap). Nothing is announced
/// while VoiceOver is off, and output arriving within 300 ms of a
/// keystroke is the user's own echo and is dropped.
///
/// Pure and clock-injected so the throttling is host-testable; the view
/// posts whatever `noteOutput`/`flush` returns via
/// `UIAccessibility.post(.announcement, ...)`.
public final class TerminalOutputAnnouncer {
    public static let minimumInterval: TimeInterval = 1.0
    public static let maximumCharacters = 200
    public static let echoWindow: TimeInterval = 0.3

    /// Injectable for tests; the view wires `UIAccessibility.isVoiceOverRunning`.
    public var isVoiceOverRunning: () -> Bool

    public private(set) var announcementCount = 0

    private var buffered: [String] = []
    private var lastAnnouncementAt: Date?
    private var lastKeystrokeAt: Date?

    public init(isVoiceOverRunning: @escaping () -> Bool) {
        self.isVoiceOverRunning = isVoiceOverRunning
    }

    /// Records a user keystroke: output arriving within the echo window
    /// after this is the echo of the user's own input.
    public func noteKeystroke(at date: Date) {
        lastKeystrokeAt = date
    }

    /// Offers new output text. Returns the announcement to post now, if
    /// the throttle allows one; otherwise the text stays buffered for
    /// `flush(at:)`.
    @discardableResult
    public func noteOutput(_ text: String, at date: Date) -> String? {
        guard isVoiceOverRunning() else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let lastKeystrokeAt, date.timeIntervalSince(lastKeystrokeAt) <= Self.echoWindow {
            return nil
        }
        buffered.append(trimmed)
        return announceIfDue(at: date)
    }

    /// Posts the buffered text once the throttle interval has passed.
    @discardableResult
    public func flush(at date: Date) -> String? {
        guard isVoiceOverRunning(), !buffered.isEmpty else { return nil }
        return announceIfDue(at: date)
    }

    /// Whether buffered text is (or will be) waiting on the throttle.
    public var hasBufferedOutput: Bool { !buffered.isEmpty }

    private func announceIfDue(at date: Date) -> String? {
        if let lastAnnouncementAt, date.timeIntervalSince(lastAnnouncementAt) < Self.minimumInterval {
            return nil
        }
        let coalesced = buffered.joined(separator: "\n")
        buffered = []
        lastAnnouncementAt = date
        announcementCount += 1
        return String(coalesced.suffix(Self.maximumCharacters))
    }
}
