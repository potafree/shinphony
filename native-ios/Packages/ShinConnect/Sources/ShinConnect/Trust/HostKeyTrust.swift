import ShinKit

/// What the trust question adds beyond the key itself.
public enum KnownHostsNote: Sendable, Hashable, CaseIterable {
    case none
    /// The stored known hosts (U3) could not be read, which is why this host is asked about again (data_migration §5).
    case recordsUnreadable
}

/// Asks the person whether to trust a host key the known hosts do not have. A UI type implements it; it is called only
/// for an interactive intent and only inside `UserWaitClock.userWait`.
public protocol HostKeyTrustPrompt: Sendable {
    func decide(_ question: HostKeyQuestion, note: KnownHostsNote) async -> HostKeyDecision
}

/// The `HopHostKeys` of one connect: every hop's key is checked on its own against the known hosts. A stored key is
/// trusted without asking, a different stored key is refused without asking, an unknown key is put to the person.
/// A Trust is saved even when the host dropped meanwhile; it is re-checked first, so a key that another prompt trusted
/// for the same host while this one waited is never overwritten. When the known hosts cannot be read or written, a
/// Trust holds for the life of this object and the stored bytes stay as they are.
public actor HostKeyTrust: HopHostKeys {
    private let records: any KnownHostRecords
    private let prompt: any HostKeyTrustPrompt
    private let intent: ConnectIntent
    private let userWait: any UserWaitClock
    private let clock: any AppClock
    private var unsaved = KnownHostBook()
    private var trustedInAttempt: Set<HopScope> = []

    public init(
        records: any KnownHostRecords, prompt: any HostKeyTrustPrompt, intent: ConnectIntent,
        userWait: any UserWaitClock, clock: any AppClock
    ) {
        self.records = records
        self.prompt = prompt
        self.intent = intent
        self.userWait = userWait
        self.clock = clock
    }

    public func verify(_ key: PresentedHostKey, for hop: Hop) async -> HostKeyVerdict {
        let (book, readable) = await current()
        switch book.check(host: hop.host, port: hop.port, algorithm: key.algorithm, fingerprint: key.fingerprint) {
        case .trusted: return .trusted
        case .changed: return .rejected(.hostKeyChanged)
        case .unknown: break
        }
        guard intent == .interactive else { return .needsUser }
        // #733: the stored book already trusts another key type for this host. Say so on the trust page instead of
        // pretending this is a first connection. Unreadable records stay a plain first seen with the note: we cannot
        // claim what was stored.
        let change: HostKeyChange
        if readable, let previous = book.previouslyTrustedOtherType(
            host: hop.host, port: hop.port, algorithm: key.algorithm
        ) {
            change = .newType(previousAlgorithm: previous.keyType, previousFingerprint: previous.fingerprint)
        } else {
            change = .firstSeen
        }
        let question = HostKeyQuestion(host: hop.host, port: hop.port, hop: hop.scope, algorithm: key.algorithm,
                                       fingerprint: key.fingerprint, change: change)
        let note: KnownHostsNote = readable ? .none : .recordsUnreadable
        let prompt = prompt
        let decision = await userWait.userWait { await prompt.decide(question, note: note) }
        guard decision == .trust else { return .rejected(.hostKeyUntrusted) }
        return await keep(key, for: hop)
    }

    public func hostKeyAlgorithms(for hop: Hop) async -> [String] {
        await current().0.hostKeyAlgorithms(host: hop.host, port: hop.port)
    }

    func beginAttempt() {
        trustedInAttempt = []
    }

    func trustedThisAttempt() -> Set<HopScope> {
        trustedInAttempt
    }

    private func keep(_ key: PresentedHostKey, for hop: Hop) async -> HostKeyVerdict {
        let (book, readable) = await current()
        switch book.check(host: hop.host, port: hop.port, algorithm: key.algorithm, fingerprint: key.fingerprint) {
        case .trusted: return .trusted
        case .changed: return .rejected(.hostKeyChanged)
        case .unknown: break
        }
        let trustedAt = clock.wallTime
        var saved = false
        if readable, case .readable(let stored) = await records.load() {
            let next = stored.trusting(host: hop.host, port: hop.port, algorithm: key.algorithm,
                                       fingerprint: key.fingerprint, trustedAt: trustedAt)
            saved = await records.save(next) == .saved
        }
        if !saved {
            unsaved = unsaved.trusting(host: hop.host, port: hop.port, algorithm: key.algorithm,
                                       fingerprint: key.fingerprint, trustedAt: trustedAt)
        }
        trustedInAttempt.insert(hop.scope)
        return .trusted
    }

    private func current() async -> (KnownHostBook, readable: Bool) {
        guard case .readable(let stored) = await records.load() else { return (unsaved, false) }
        let extra = unsaved.entries.filter { entry in
            !stored.entries.contains { $0.host == entry.host && $0.port == entry.port && $0.keyType == entry.keyType }
        }
        return (KnownHostBook(stored.entries + extra), true)
    }
}
