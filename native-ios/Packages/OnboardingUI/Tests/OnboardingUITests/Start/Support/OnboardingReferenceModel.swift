import Foundation
@testable import OnboardingUI

/// Reference model for state invariants ON (port of `flutter_test/support/onboarding_model.dart`):
/// the rules written down once more, independently of `decideTrialCard`, plus the world around
/// the app (device clock, store, pairing page, connected sheet). Tests drive the real code with
/// the same events and compare.
///
/// One deliberate difference from Dart: `computer_removed_all` also ends the "Pro trial is on"
/// notice. Home with no computer is the hero and does not host the trial card; in Flutter the card
/// widget (and its started-here state) was unmounted then, so the notice could never come back.

enum ModelCard: Equatable { case none, offer, ending, ended }

private let quiet: TimeInterval = 10
private let gaps: [TimeInterval] = [7 * days, 30 * days]
private let endingWindow: TimeInterval = 2 * days
private let endedWindow: TimeInterval = 7 * days
private let trialLength: TimeInterval = 14 * days
private let maxShows = 3

func modelDay(_ t: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: t)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}

/// The App Store as the app sees it: survives a reinstall.
final class ModelStore {
    var enabled: Bool
    let legacyUser: Bool
    var hasPro = false
    var trialAvailable = true
    var trialEndsAt: Date?
    var purchasePending = false

    init(enabled: Bool, legacyUser: Bool) {
        self.enabled = enabled
        self.legacyUser = legacyUser
    }

    func startTrial(_ deviceNow: Date) {
        guard enabled, !hasPro, trialAvailable, trialEndsAt == nil else { return }
        trialAvailable = false
        trialEndsAt = deviceNow.addingTimeInterval(trialLength)
    }

    func purchaseOk() {
        guard enabled else { return }
        hasPro = true
        purchasePending = false
    }

    func purchaseCancel() { purchasePending = false }
}

/// One new offer, as the rules saw it.
struct OfferShown {
    let number: Int
    let at: Date
    let day: String
    let aha: Date?
    let dismissedBefore: Date?
}

final class OnboardingReferenceModel {
    // The world.
    var raw: Date
    var latest: Date
    var launchedAt: Date
    let store: ModelStore
    var pairingOpen = false
    var pairDone = false
    var computers: Int

    // What this install remembers.
    var shows = 0
    var offerOpen = false
    var lastDismissed: Date?
    var lastShownDay: String?
    var endingDone = false, endedDone = false
    var lastAha: Date?
    var connectedSheetUsed = false

    // On screen.
    var card: ModelCard = .none
    var sheetUp = false
    /// The sheet's primary is Done (the Hook asked for notifications).
    var sheetDone = false
    var setupAfterSheet = false
    /// "Pro trial is on" after Start trial from the card, until OK.
    var startedNotice = false

    // History, per install.
    var offers: [OfferShown] = []
    var endingShown = 0, endedShown = 0, sheetsShown = 0
    var notificationSetups = 0
    /// Purchased or restored on this install (ON11).
    var purchased = false
    /// The store had a trial (running or used) when this install began (ON8).
    var trialUsedAtInstall = false

    var hero: Bool { computers == 0 }

    init(_ sequence: OnboardingSequence) {
        raw = sequence.startAt
        latest = sequence.startAt
        launchedAt = sequence.startAt
        computers = sequence.computersAtStart
        store = ModelStore(enabled: sequence.purchasesEnabled, legacyUser: sequence.legacyUser)
    }

    private func see() { if raw > latest { latest = raw } }

    func apply(_ event: OnboardingEvent) {
        switch event {
        case .launch:
            launchedAt = raw
            pairingOpen = false
            pairDone = false
            sheetUp = false
            setupAfterSheet = false
            startedNotice = false
        case .resume, .homeShown:
            break
        case .aha:
            see()
            lastAha = latest
        case .pairOpen:
            if !pairingOpen {
                pairingOpen = true
                pairDone = false
            }
        case .pairSuccess(let asked):
            if pairingOpen && !pairDone && !sheetUp {
                pairDone = true
                let first = computers == 0
                computers += 1
                if !connectedSheetUsed {
                    connectedSheetUsed = true
                    if first {
                        sheetUp = true
                        sheetsShown += 1
                        sheetDone = asked
                        setupAfterSheet = asked
                    } else if asked {
                        notificationSetups += 1
                    }
                } else if asked {
                    notificationSetups += 1
                }
            }
        case .pairClose:
            if pairingOpen && !sheetUp { pairingOpen = false }
        case .sheetLater:
            if sheetUp {
                sheetUp = false
                if setupAfterSheet { notificationSetups += 1 }
                setupAfterSheet = false
            }
        case .sheetTurnOn:
            if sheetUp && !sheetDone {
                sheetUp = false
                notificationSetups += 1
            }
        case .cardNotNow:
            // Home is under the pairing page: nothing to tap.
            if pairingOpen { break }
            if startedNotice {
                startedNotice = false
            } else {
                switch card {
                case .offer:
                    see()
                    offerOpen = false
                    lastDismissed = latest
                case .ending: endingDone = true
                case .ended: endedDone = true
                case .none: break
                }
                card = .none
            }
        case .cardStartTrial:
            if card == .offer {
                store.startTrial(raw)
                if store.trialEndsAt != nil { startedNotice = true }
            }
        case .cardBuy:
            if card == .ending || card == .ended { store.purchasePending = store.enabled }
        case .purchaseOk, .restoreOk:
            store.purchaseOk()
            if store.hasPro { purchased = true }
        case .purchaseCancel:
            store.purchaseCancel()
        case .trialTick:
            raw = raw.addingTimeInterval(12 * hours)
        case .clock(let delta):
            raw = raw.addingTimeInterval(delta)
        case .clockBack(let delta):
            raw = raw.addingTimeInterval(-delta)
        case .reinstall:
            // Prefs and saved computers are gone; the store is not.
            latest = raw
            launchedAt = raw
            shows = 0
            offerOpen = false
            lastDismissed = nil
            lastShownDay = nil
            endingDone = false
            endedDone = false
            lastAha = nil
            connectedSheetUsed = false
            computers = 0
            pairingOpen = false
            pairDone = false
            sheetUp = false
            setupAfterSheet = false
            startedNotice = false
            offers.removeAll()
            endingShown = 0
            endedShown = 0
            sheetsShown = 0
            purchased = store.hasPro
            trialUsedAtInstall = store.trialEndsAt != nil
        case .purchasesEnabled(let on):
            store.enabled = on
        case .computerRemovedAll:
            if !pairingOpen {
                computers = 0
                startedNotice = false
            }
        }
        decide()
    }

    private func decide() {
        see()
        let now = latest
        if offerOpen && (store.trialEndsAt != nil || store.hasPro) { offerOpen = false }
        if startedNotice, store.hasPro || store.trialEndsAt == nil || now >= store.trialEndsAt! {
            startedNotice = false
        }
        // Home without a computer is the hero: nothing is decided (or counted) there.
        let next = computers == 0 ? ModelCard.none : decideCard(now)
        if next == .offer && !offerOpen {
            shows += 1
            offerOpen = true
            lastShownDay = modelDay(now)
            offers.append(OfferShown(number: shows, at: now, day: lastShownDay!, aha: lastAha,
                                     dismissedBefore: lastDismissed))
        }
        if next == .ending && card != .ending { endingShown += 1 }
        if next == .ended && card != .ended { endedShown += 1 }
        card = next
    }

    private func decideCard(_ now: Date) -> ModelCard { .none }

    /// The store as the app reads it.
    var commerce: TrialCommerceState {
        TrialCommerceState(purchasesEnabled: store.enabled, hasPro: store.hasPro, legacyUser: store.legacyUser,
                           trialAvailable: store.trialAvailable, trialEndsAt: store.trialEndsAt)
    }
}
