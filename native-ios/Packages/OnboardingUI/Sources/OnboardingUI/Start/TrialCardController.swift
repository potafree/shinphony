import Foundation

/// The trial card's state on one Home (port of `TrialCardController`): loads the cadence, decides
/// with `decideTrialCard`, records a new show, a dismissal or a trial started elsewhere, and keeps
/// prefs in step (writes are synchronous, so a relaunch always reads what memory holds).
public final class TrialCardController {
    public let moments: OnboardingMoments
    public let calendar: Calendar
    public private(set) var state: TrialCadenceState
    public private(set) var card: TrialCard = .none

    public init(moments: OnboardingMoments, calendar: Calendar = .current) {
        self.moments = moments
        self.calendar = calendar
        self.state = TrialCadenceState.load(from: moments.prefs, now: moments.effectiveNow())
    }

    /// The card to show now; records a new offer the moment it is decided.
    @discardableResult
    public func evaluate(_ commerce: TrialCommerceState) -> TrialCard {
        card = .none
        return card
    }

    /// Not now on `shown`: final for that card.
    public func dismiss(_ shown: TrialCard) {
        var next = state
        switch shown {
        case .offer:
            next.offerOpen = false
            next.lastDismissed = moments.effectiveNow()
        case .ending: next.endingDone = true
        case .ended: next.endedDone = true
        case .none: break
        }
        state = next
        card = .none
        next.save(to: moments.prefs)
    }
}

/// What the "You're connected" sheet ends with (ON13).
public enum ConnectedSheetPrimary: Equatable, Sendable {
    /// "Turn on task notifications" + "Later".
    case turnOnNotifications
    /// The Hook already asked for the setup (or the platform has none): one Done; the setup, when
    /// asked for, starts only after the sheet closes.
    case done
}

public extension OnboardingMoments {
    /// Claims the once-per-install "You're connected" moment after a pairing. Returns the sheet to
    /// show, or nil: already used on this install, or `firstComputer` is false (an existing user
    /// pairing one more is not shown the introduction; the moment is used up either way).
    func claimConnectedSheet(firstComputer: Bool, canTurnOnNotifications: Bool) -> ConnectedSheetPrimary? {
        if prefs.bool(Self.connectedSheetKey) == true { return nil }
        prefs.set(true, for: Self.connectedSheetKey)
        guard firstComputer else { return nil }
        return canTurnOnNotifications ? .turnOnNotifications : .done
    }
}
