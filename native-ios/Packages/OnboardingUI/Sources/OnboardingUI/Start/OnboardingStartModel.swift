import Foundation
import ShinL10n

/// The trial card as Home draws it.
public enum StartTrialCardPresentation: Equatable, Sendable {
    case none
    /// "Pro trial · 14 days of everything": Start trial / Not now (`busy` while the trial starts).
    case offer(busy: Bool)
    /// "Pro trial is on · 14 days", once after Start trial from the card, until OK.
    case started
    /// "Pro trial · <left> left": Buy once / Not now (ON9).
    case ending(left: String)
    /// "Your Pro trial has ended": Buy once / Not now (ON10).
    case ended

    /// The card kind for invariant checks (`started` is not a trial card of its own).
    public var trialCard: TrialCard {
        switch self {
        case .none, .started: .none
        case .offer: .offer
        case .ending: .ending
        case .ended: .ended
        }
    }
}

/// The onboarding part of Home on one install (port of the Flutter Home's onboarding behaviour:
/// `EmptyHomeHero`, `TrialMomentCard`, `showConnectedSheetOnce`, the Getting started ticks). Pure and
/// clock-injected; Home (NR-99) forwards events and draws `showsHero`, `card`, `sheet` and
/// `gettingStarted`. The seeded ON driver plays the same events against the reference model.
public final class OnboardingStartModel {
    public let prefs: OnboardingPrefs
    public let calendar: Calendar
    private let clock: () -> Date
    /// The store; nil where there is none (no trial card at all).
    private let commerce: () -> TrialCommerceState?

    public private(set) var moments: OnboardingMoments
    public private(set) var trial: TrialCardController
    public let gettingStarted: GettingStartedProgress

    public private(set) var computers: Int
    public private(set) var pairingOpen = false
    private var pairDone = false
    /// The "You're connected" sheet on screen, and what it ends with (ON13).
    public private(set) var sheet: ConnectedSheetPrimary?
    private var setupAfterSheet = false
    /// Notification setups started by the onboarding (ON13: never stacked on the sheet).
    public private(set) var notificationSetups = 0
    public var onNotificationSetup: (() -> Void)?

    private var startedHere = false
    private var startedDone = false
    public private(set) var card: StartTrialCardPresentation = .none

    public init(prefs: OnboardingPrefs, computers: Int, calendar: Calendar = .current,
                clock: @escaping () -> Date = Date.init,
                commerce: @escaping () -> TrialCommerceState?) {
        self.prefs = prefs
        self.calendar = calendar
        self.clock = clock
        self.commerce = commerce
        self.computers = computers
        let moments = OnboardingMoments(prefs: prefs, clock: clock)
        self.moments = moments
        self.trial = TrialCardController(moments: moments, calendar: calendar)
        self.gettingStarted = GettingStartedProgress(prefs: prefs)
        refresh()
    }

    /// ON14: the hero and Pair a Computer show exactly when there are no computers.
    public var showsHero: Bool { computers == 0 }

    /// D5: the compact Next Step pill after the first computer. Nil on the empty Home (the hero is
    /// there instead), once dismissed (persisted in `OnboardingPrefs`), or when every listed step is done.
    public func nextStepPill(liveSupported: Bool, secureAvailable: Bool) -> NextStepPill? {
        guard computers > 0 else { return nil }
        let steps = gettingStarted.steps(liveSupported: liveSupported, secureAvailable: secureAvailable)
        guard gettingStarted.isVisible(in: steps), let next = gettingStarted.next(in: steps) else { return nil }
        let action = next.id == "session" ? L10n.Onboarding.startSession : next.action
        return NextStepPill(stepID: next.id, title: next.title, actionTitle: action,
                            done: gettingStarted.doneCount(in: steps), total: steps.count)
    }

    // MARK: - Events

    /// A new process on the same install: moments are read again from prefs; the 10 s quiet starts.
    public func launch() {
        moments = OnboardingMoments(prefs: prefs, clock: clock)
        moments.markLaunch()
        trial = TrialCardController(moments: moments, calendar: calendar)
        pairingOpen = false
        pairDone = false
        sheet = nil
        setupAfterSheet = false
        startedHere = false
        startedDone = false
        refresh()
    }

    /// Back from the background, Home shown again, the store changed, or the onboarding clock moved
    /// (a device time change, the re-check timer): look again.
    public func refresh() {
        // Every look records the latest device time seen, hero or not (ON7): a clock moved back
        // later must not make an old trial look current.
        _ = moments.effectiveNow()
        gettingStarted.record(GettingStarted.reached(
            hasServer: computers > 0, connected: false, hasSession: false,
            notificationsReady: false, following: false))
        card = decideCard()
    }

    /// What Home sees now (F3, A7②): a computer connected, a session open, notifications arriving. A step once
    /// reached stays done (ON14). True when a step was newly ticked, so Home redraws the Next Step pill.
    @discardableResult
    public func progress(connected: Bool, hasSession: Bool, notificationsReady: Bool) -> Bool {
        !gettingStarted.record(GettingStarted.reached(
            hasServer: computers > 0, connected: connected, hasSession: hasSession,
            notificationsReady: notificationsReady, following: false)).isEmpty
    }

    /// An agent reached the user (Needs you opened, a notification or Live Activity tapped/followed).
    public func aha() {
        moments.markAha()
        refresh()
    }

    public func pairingOpened() {
        guard !pairingOpen else { return }
        pairingOpen = true
        pairDone = false
        moments.pairingPages = 1
        refresh()
    }

    /// The pairing page reached "ready" and the computer was saved.
    public func pairingSucceeded(hookAskedNotifications: Bool) {
        guard pairingOpen, !pairDone, sheet == nil else { return }
        pairDone = true
        let first = computers == 0
        computers += 1
        if let primary = moments.claimConnectedSheet(firstComputer: first,
                                                     canTurnOnNotifications: !hookAskedNotifications) {
            sheet = primary
            setupAfterSheet = hookAskedNotifications
        } else if hookAskedNotifications {
            startSetup()
        }
        refresh()
    }

    /// The pairing page closed (not while the sheet is over it).
    public func pairingClosed() {
        guard pairingOpen, sheet == nil else { return }
        pairingOpen = false
        moments.pairingPages = 0
        refresh()
    }

    /// The sheet closed: `turnOn` is "Turn on task notifications"; otherwise Later / Done.
    public func sheetClosed(turnOn: Bool) {
        guard let primary = sheet else { return }
        if turnOn {
            guard primary == .turnOnNotifications else { return }
            sheet = nil
            startSetup()
        } else {
            sheet = nil
            if setupAfterSheet { startSetup() }
        }
        setupAfterSheet = false
        refresh()
    }

    /// Not now on the trial card (OK on the "Pro trial is on" notice).
    public func cardNotNow() {
        guard !pairingOpen else { return }
        switch card {
        case .started: startedDone = true
        case .offer(busy: false): trial.dismiss(.offer)
        case .ending: trial.dismiss(.ending)
        case .ended: trial.dismiss(.ended)
        case .none, .offer(busy: true): break
        }
        refresh()
    }

    /// Start trial on the offer. Returns true when Home should start the trial in the store, then
    /// call `finishStartTrial()`.
    @discardableResult
    public func beginStartTrial() -> Bool {
        guard card == .offer(busy: false) else { return false }
        startedHere = true
        refresh()
        return true
    }

    /// The store answered: a trial that did not start brings the offer back as it was.
    public func finishStartTrial() {
        guard startedHere else { return }
        if commerce()?.trialEndsAt == nil { startedHere = false }
        refresh()
    }

    /// Buy once on the ending / ended card: true when Home should open the purchase.
    public func canBuy() -> Bool {
        if case .ending = card { return true }
        return card == .ended
    }

    /// The saved computers changed (removed, or added outside pairing).
    public func computersChanged(_ count: Int) {
        computers = count
        // Home without a computer is the hero: the trial card (and its notice) leaves the screen.
        if count == 0 {
            startedHere = false
            startedDone = false
        }
        refresh()
    }

    /// Trial boundaries no longer schedule Home rechecks.
    public func nextRecheck() -> TimeInterval? { nil }

    // MARK: - Deciding

    private func startSetup() {
        notificationSetups += 1
        onNotificationSetup?()
    }

    private func decideCard() -> StartTrialCardPresentation { .none }

    /// "less than a day", "1 day", "2 days" (rounded up from hours).
    public static func left(until end: Date, now: Date) -> String {
        let hours = Int(end.timeIntervalSince(now) / 3600)
        if hours < 24 { return L10n.Onboarding.lessThanADay }
        let days = Int((Double(hours) / 24).rounded(.up))
        return days == 1 ? L10n.Onboarding.oneDay : L10n.Onboarding.days(days)
    }
}
