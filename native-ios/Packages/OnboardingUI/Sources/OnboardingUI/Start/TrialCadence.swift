import Foundation

/// Trial-card timing (state invariants ON, `docs/design/state_invariants_20261117.md` › ON).
public enum TrialTiming {
    public static let day: TimeInterval = 24 * 3600
    /// Waits between offers, after the first and the second dismissal (ON3).
    public static let offerGaps: [TimeInterval] = [7 * day, 30 * day]
    public static let maxShows = 3
    /// No card in the first 10 s after launch (ON4).
    public static let launchQuiet: TimeInterval = 10
    /// "2 days left" shows while 0 < remaining ≤ 2 d (ON9).
    public static let endingWindow: TimeInterval = 2 * day
    /// "Trial has ended" waits for the first Home view within 7 d after the end (ON10).
    public static let endedWindow: TimeInterval = 7 * day
    public static let trialLength: TimeInterval = 14 * day
}

/// What the trial card has done so far on this install.
public struct TrialCadenceState: Equatable, Sendable {
    /// Offers shown so far (at most 3 ever, ON1).
    public var shows: Int
    /// The current offer is on Home and not answered: it stays until Not now (ON6).
    public var offerOpen: Bool
    public var lastDismissed: Date?
    /// The local calendar day of the last offer shown (`yyyy-mm-dd`, ON2).
    public var lastShownDay: String?
    /// "2 days left" and "ended" are each shown at most once (ON9, ON10).
    public var endingDone: Bool
    public var endedDone: Bool

    public static let showsKey = "onboarding.trial.shows"
    public static let openKey = "onboarding.trial.open"
    public static let dismissedKey = "onboarding.trial.lastDismissed"
    public static let dayKey = "onboarding.trial.lastShownDay"
    public static let endingKey = "onboarding.trial.endingDone"
    public static let endedKey = "onboarding.trial.endedDone"

    public init(shows: Int = 0, offerOpen: Bool = false, lastDismissed: Date? = nil,
                lastShownDay: String? = nil, endingDone: Bool = false, endedDone: Bool = false) {
        self.shows = shows
        self.offerOpen = offerOpen
        self.lastDismissed = lastDismissed
        self.lastShownDay = lastShownDay
        self.endingDone = endingDone
        self.endedDone = endedDone
    }

    /// Reads the state; a round-01 permanent dismissal becomes one show dismissed `now`.
    public static func load(from prefs: OnboardingPrefs, now: Date) -> TrialCadenceState {
        if prefs.bool(OnboardingMoments.trialDismissedKey) == true {
            let migrated = TrialCadenceState(shows: 1, lastDismissed: now)
            migrated.save(to: prefs)
            prefs.remove(OnboardingMoments.trialDismissedKey)
            return migrated
        }
        return TrialCadenceState(
            shows: prefs.int(showsKey) ?? 0,
            offerOpen: prefs.bool(openKey) ?? false,
            lastDismissed: prefs.int(dismissedKey).map(OnboardingMillis.date),
            lastShownDay: prefs.string(dayKey),
            endingDone: prefs.bool(endingKey) ?? false,
            endedDone: prefs.bool(endedKey) ?? false)
    }

    public func save(to prefs: OnboardingPrefs) {
        prefs.set(shows, for: Self.showsKey)
        prefs.set(offerOpen, for: Self.openKey)
        if let lastDismissed { prefs.set(OnboardingMillis.from(lastDismissed), for: Self.dismissedKey) }
        if let lastShownDay { prefs.set(lastShownDay, for: Self.dayKey) }
        prefs.set(endingDone, for: Self.endingKey)
        prefs.set(endedDone, for: Self.endedKey)
    }
}

/// The store, as far as the trial card cares.
public struct TrialCommerceState: Equatable, Sendable {
    public var purchasesEnabled: Bool
    public var hasPro: Bool
    public var legacyUser: Bool
    public var trialAvailable: Bool
    public var trialEndsAt: Date?

    public init(purchasesEnabled: Bool, hasPro: Bool, legacyUser: Bool, trialAvailable: Bool, trialEndsAt: Date?) {
        self.purchasesEnabled = purchasesEnabled
        self.hasPro = hasPro
        self.legacyUser = legacyUser
        self.trialAvailable = trialAvailable
        self.trialEndsAt = trialEndsAt
    }

    /// A trial is running at `now`.
    public func trialActive(at now: Date) -> Bool {
        guard let end = trialEndsAt else { return false }
        return now < end
    }
}

public enum TrialCard: String, Equatable, Sendable, CaseIterable {
    case none, offer, ending, ended
}

/// The card Home shows now, and whether showing it starts a new show.
public struct TrialDecision: Equatable, Sendable {
    public var card: TrialCard
    public var newShow: Bool
    public init(card: TrialCard, newShow: Bool) {
        self.card = card
        self.newShow = newShow
    }
    public static let none = TrialDecision(card: .none, newShow: false)
}

/// The local calendar day of `date`, `yyyy-mm-dd` (ON2 counts device days).
public func trialDay(_ date: Date, calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

/// Trial prompts are retired in 1.4.0.
public func decideTrialCard(state: TrialCadenceState, lastAha: Date?, now: Date, sinceLaunch: TimeInterval,
                            pairing: Bool, commerce: TrialCommerceState,
                            calendar: Calendar = .current) -> TrialDecision {
    .none
}
