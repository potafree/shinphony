import Foundation
import ShinConnect
import ShinKit
import ShinL10n
import ShinStore

public enum HostKeyConfirmationKind: Sendable, Hashable, CaseIterable {
    case firstSeen
    case newType
    case changedRefused
    case recordsUnreadable
}

public struct HostKeyConfirmationModel: Sendable, Hashable {
    public let question: HostKeyQuestion
    public let note: KnownHostsNote

    public init(question: HostKeyQuestion, note: KnownHostsNote) {
        self.question = question
        self.note = note
    }

    public var kind: HostKeyConfirmationKind {
        switch question.change {
        case .replaces:
            return .changedRefused
        case .newType:
            return .newType
        case .firstSeen:
            return note == .recordsUnreadable ? .recordsUnreadable : .firstSeen
        }
    }

    public var showsTrustButton: Bool { kind != .changedRefused }

    public var address: String { "\(question.host):\(question.port)" }

    public var fingerprint: String { question.fingerprint }

    public var algorithm: String { question.algorithm }

    public var previousFingerprint: String? {
        switch question.change {
        case let .replaces(previous): return previous
        case let .newType(_, previous): return previous
        case .firstSeen: return nil
        }
    }

    /// The key type the host was trusted with before, when it now shows a different one (#733).
    public var previousAlgorithm: String? {
        if case let .newType(previousAlgorithm, _) = question.change { return previousAlgorithm }
        return nil
    }

    public var hopLabel: String {
        switch question.hop {
        case .target:
            return L10n.Server.hopServer
        case let .jump(index):
            return L10n.Server.hopJumpHost(index + 1)
        }
    }

    public var title: String {
        switch kind {
        case .firstSeen, .recordsUnreadable:
            return L10n.Server.trustTitle
        case .newType:
            return L10n.Server.trustTypeChangedTitle
        case .changedRefused:
            return L10n.Server.trustChangedTitle
        }
    }

    public var explanation: String {
        switch kind {
        case .firstSeen:
            return L10n.Server.trustFirstSeenBody(hopLabel.lowercased())
        case .newType:
            return L10n.Server.trustTypeChangedBody(hopLabel.lowercased())
        case .changedRefused:
            return L10n.Server.trustChangedBody
        case .recordsUnreadable:
            return L10n.Server.trustFirstSeenBody(hopLabel.lowercased())
        }
    }

    public var noteText: String {
        switch kind {
        case .recordsUnreadable:
            return L10n.Server.trustRecordsUnreadable
        case .firstSeen, .newType, .changedRefused:
            return ""
        }
    }
}

public struct PasswordFeedback: Sendable, Hashable {
    public let message: String
    public let offersRetry: Bool
    public let isLocal: Bool
    public let offersSettingJumpPassword: Bool

    public init(cause: ConnectCause, hop: HopScope) {
        let isJump: Bool
        switch hop {
        case .target:
            isJump = false
        case .jump:
            isJump = true
        }
        switch cause {
        case .unlockCancelled:
            message = isJump ? L10n.Server.errUnlockCancelledJump : L10n.Server.errUnlockCancelled
            offersRetry = true
            isLocal = true
            offersSettingJumpPassword = false
        case .unlockInterrupted:
            message = L10n.Server.errFaceIdUnfinished
            offersRetry = true
            isLocal = true
            offersSettingJumpPassword = false
        case .unlockUnavailable, .passwordUnavailable:
            message = isJump
                ? L10n.Server.errJumpPasswordUnreadable
                : L10n.Server.errPasswordUnreadable
            offersRetry = true
            isLocal = true
            offersSettingJumpPassword = isJump && cause == .passwordUnavailable
        case .authRejected:
            message = L10n.Server.errPasswordRefused
            offersRetry = false
            isLocal = false
            offersSettingJumpPassword = false
        default:
            message = cause.isLocal
                ? L10n.Server.errCredentialNotFinished
                : L10n.Server.errConnectionFailedRetry
            offersRetry = cause.isLocal
            isLocal = cause.isLocal
            offersSettingJumpPassword = false
        }
    }

    public init(message: String, offersRetry: Bool, isLocal: Bool, offersSettingJumpPassword: Bool = false) {
        self.message = message
        self.offersRetry = offersRetry
        self.isLocal = isLocal
        self.offersSettingJumpPassword = offersSettingJumpPassword
    }
}

public struct PasswordFeedbackState: Sendable, Hashable {
    public private(set) var error: PasswordFeedback?

    public init() {
        error = nil
    }

    public var offersRetry: Bool { error?.offersRetry ?? false }

    public mutating func markFailed(_ feedback: PasswordFeedback) {
        error = feedback
    }

    public mutating func markSucceeded() {
        error = nil
    }
}

public enum SecretLoadOutcome: Sendable, Hashable {
    case ready(String)
    case explained
}

public struct SecretLoadRetry {
    public init() {}

    public static func load(_ attempt: () async throws -> String?) async -> SecretLoadOutcome {
        for _ in 0..<2 {
            do {
                if let secret = try await attempt() {
                    return .ready(secret)
                }
            } catch {
                continue
            }
        }
        return .explained
    }
}

public struct KeyboardInteractiveFieldDraft: Sendable, Hashable {
    public let label: String
    public let isSecret: Bool
    public let sourceText: String

    public init(label: String, isSecret: Bool, sourceText: String) {
        self.label = label
        self.isSecret = isSecret
        self.sourceText = sourceText
    }
}

public struct KeyboardInteractiveDrafts {
    public static func make(_ prompts: [(text: String, echo: Bool)]) -> [KeyboardInteractiveFieldDraft] {
        prompts.map { prompt in
            var label = prompt.text.trimmingCharacters(in: .whitespacesAndNewlines)
            while label.last == ":" || label.last == "?" {
                label = String(label.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return KeyboardInteractiveFieldDraft(
                label: label.isEmpty ? prompt.text : label,
                isSecret: !prompt.echo,
                sourceText: prompt.text)
        }
    }

    public static func answers(_ texts: [String]) -> [String] {
        texts
    }
}

public struct KnownHostRow: Sendable, Hashable {
    public let title: String
    public let keyType: String
    public let fingerprint: String
    public let trustedAt: String

    public init(entry: KnownHostEntry) {
        title = "\(entry.host):\(entry.port)"
        keyType = entry.keyType
        fingerprint = entry.fingerprint
        trustedAt = entry.trustedAt
    }

    public var formattedTrustedAt: String {
        Self.formattedTrustedAt(trustedAt)
    }

    /// Formats ISO-8601 UTC timestamps or YYYY-MM-DD dates as a concise human date (e.g. "Dec 18, 2026"),
    /// matching DeviceKeyListViewController and keeping hostnames from breaking mid-word (P1-7).
    public static func formattedTrustedAt(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return raw }
        let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
        let parsed: Date? = {
            let isoFractional = ISO8601DateFormatter()
            isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFractional.date(from: trimmed) { return date }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            if let date = iso.date(from: trimmed) { return date }
            let dateOnly = DateFormatter()
            dateOnly.locale = Locale(identifier: "en_US_POSIX")
            dateOnly.timeZone = utc
            dateOnly.dateFormat = "yyyy-MM-dd"
            return dateOnly.date(from: trimmed)
        }()
        guard let parsed else { return raw }
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX")
        out.timeZone = utc
        out.dateFormat = "MMM d, yyyy"
        return out.string(from: parsed)
    }
}

public struct KnownHostsListModel: Sendable, Hashable {
    public let rows: [KnownHostRow]

    public init(entries: [KnownHostEntry]) {
        rows = entries
            .sorted { lhs, rhs in
                if lhs.host != rhs.host { return lhs.host < rhs.host }
                return lhs.port < rhs.port
            }
            .map(KnownHostRow.init(entry:))
    }
}

public struct PasswordEntryModel: Sendable, Hashable {
    public let protectOnly: Bool

    public init(protectOnly: Bool) {
        self.protectOnly = protectOnly
    }

    public var title: String { protectOnly ? L10n.Server.protectPassword : L10n.Server.usePassword }

    public var actionLabel: String { protectOnly ? L10n.Server.verifyAndProtect : L10n.Server.verifyPassword }

    public var compactActionLabel: String { L10n.Server.verify }

    public var showsSaveToggle: Bool { !protectOnly }

    public func canSubmit(_ text: String) -> Bool { !text.isEmpty }
}

public struct HostKeyFingerprintText {
    public static func wrapped(_ fingerprint: String) -> String {
        let characters = Array(fingerprint)
        guard characters.count > 32 else { return fingerprint }
        let midpoint = (characters.count + 1) / 2
        return String(characters[..<midpoint]) + "\n" + String(characters[midpoint...])
    }
}
