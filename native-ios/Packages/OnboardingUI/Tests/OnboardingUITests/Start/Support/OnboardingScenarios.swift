import Foundation

/// Named scenarios, event for event the same as Dart: the onboarding lab
/// (`flutter_test/support/onboarding_scenarios.dart`), the invariants test's hand-written cases and
/// the Home driver's extra cases.

private let start = localDate(2026, 2, 2, 10)

let onboardingLabScenarios: [OnboardingSequence] = [
    // A fresh phone: hero, pair the first computer, "You're connected", then the first aha brings
    // offer #1 after the 10 s launch quiet (ON4, ON13, ON14).
    OnboardingSequence(seed: -101, startAt: start, events: [
        .launch, .pairOpen, .pairSuccess(hookAskedNotifications: false), .sheetLater, .pairClose,
        .aha(.needsYouOpen), .clock(12)
    ], computersAtStart: 0, name: "first-run"),
    // Not now, an aha during the 7-day wait (nothing), then one after it: #2.
    OnboardingSequence(seed: -102, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardNotNow, .clock(3 * days), .aha(.notificationTap),
        .clock(4 * days), .aha(.liveActivityTap)
    ], name: "offer-dismiss-7d-aha"),
    // Three offers, each dismissed; a fourth never comes (ON1).
    OnboardingSequence(seed: -103, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardNotNow, .clock(8 * days), .aha(.needsYouOpen),
        .cardNotNow, .clock(31 * days), .aha(.needsYouOpen), .cardNotNow, .clock(31 * days), .aha(.needsYouOpen)
    ], name: "offer-cap-3"),
    // Start trial, "Pro trial is on", then 2 days left; Not now is final (ON9).
    OnboardingSequence(seed: -104, startAt: start, events: [
        .launch, .clock(12), .aha(.liveActivityFollow), .cardStartTrial, .cardNotNow,
        .clock(12 * days + 1 * hours), .cardNotNow, .homeShown
    ], name: "trial-ending"),
    // The trial ended while the app was not opened; 3 days later it says so once (ON10).
    OnboardingSequence(seed: -105, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardStartTrial, .cardNotNow, .clock(17 * days),
        .launch, .clock(12), .cardNotNow, .homeShown
    ], name: "trial-ended-late"),
    // Bought during the trial: every trial card goes, for good (ON11, ON12).
    OnboardingSequence(seed: -106, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardStartTrial, .cardNotNow, .clock(12 * days + 1 * hours),
        .cardBuy, .purchaseCancel, .purchaseOk, .clock(3 * days), .homeShown
    ], name: "purchase-mid-trial"),
    // The clock moved back while dismissing: the 7-day wait still counts from the latest time (ON7).
    OnboardingSequence(seed: -107, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .clockBack(10 * days), .cardNotNow, .clock(11 * days),
        .aha(.needsYouOpen), .clock(7 * days), .aha(.needsYouOpen)
    ], name: "clock-back"),
    // Reinstalled after the trial was used: the hero again, and after pairing no offer ever (ON8).
    OnboardingSequence(seed: -108, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardStartTrial, .cardNotNow, .clock(20 * days), .reinstall,
        .pairOpen, .pairSuccess(hookAskedNotifications: true), .sheetLater, .pairClose, .clock(12),
        .aha(.needsYouOpen)
    ], name: "reinstall")
]

/// `onboarding_invariants_test.dart` › `_namedCases`: (rule, sequence).
let invariantNamedCases: [(String, OnboardingSequence)] = [
    ("ON3", OnboardingSequence(seed: -1, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardNotNow, .clock(3 * days),
        .aha(.notificationTap), // during the wait: never counts
        .clock(4 * days), .homeShown,
        .aha(.liveActivityTap), // after the wait: offer #2
        .cardNotNow
    ], name: "offer-dismiss-7d-aha")),
    ("ON1", OnboardingSequence(seed: -2, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardNotNow, .clock(8 * days), .aha(.needsYouOpen),
        .cardNotNow, .clock(31 * days), .aha(.needsYouOpen), .cardNotNow, .clock(31 * days),
        .aha(.needsYouOpen), .clock(300 * days), .aha(.needsYouOpen)
    ], name: "offer-cap-3")),
    ("ON9", OnboardingSequence(seed: -3, startAt: start, events: [
        .launch, .clock(12), .aha(.liveActivityFollow), .cardStartTrial, .clock(12 * days), .homeShown,
        .cardNotNow, .trialTick, .launch, .clock(12)
    ], name: "trial-ending")),
    ("ON10", OnboardingSequence(seed: -4, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardStartTrial, .clock(14 * days), .clock(3 * days),
        .launch, .clock(12), .cardNotNow, .clock(1 * days), .homeShown
    ], name: "trial-ended-late")),
    ("ON11", OnboardingSequence(seed: -5, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardStartTrial, .clock(12 * days + 1 * hours), .cardBuy,
        .purchaseCancel, .purchaseOk, .clock(3 * days), .homeShown
    ], name: "purchase-mid-trial")),
    ("ON7", OnboardingSequence(seed: -6, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .clockBack(10 * days), .cardNotNow, .clock(11 * days),
        .aha(.needsYouOpen), .clockBack(3 * days), .aha(.needsYouOpen), .clock(9 * days), .aha(.needsYouOpen)
    ], name: "clock-back")),
    ("ON8", OnboardingSequence(seed: -7, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardStartTrial, .clock(20 * days), .reinstall, .launch,
        .clock(12), .aha(.needsYouOpen), .clock(40 * days), .aha(.needsYouOpen)
    ], name: "reinstall")),
    ("ON4", OnboardingSequence(seed: -8, startAt: start, events: [
        .launch, .pairOpen, .pairSuccess(hookAskedNotifications: false),
        .aha(.liveActivityFollow), // while pairing: no offer
        .sheetLater, .pairClose, .launch,
        .clock(3), // inside the 10 s quiet
        .clock(8) // now past it
    ], computersAtStart: 0, name: "first-run"))
]

/// `onboarding_home_driver_test.dart` › `_driverCases`.
let homeDriverCases: [OnboardingSequence] = [
    OnboardingSequence(seed: -1, startAt: start, events: [
        .launch, .clock(12), .pairOpen, .pairSuccess(hookAskedNotifications: false), .sheetLater, .pairClose,
        .aha(.needsYouOpen), .pairOpen, .pairSuccess(hookAskedNotifications: true), .pairClose
    ], computersAtStart: 0, name: "first-run"),
    OnboardingSequence(seed: -2, startAt: start, events: [
        .launch, .pairOpen, .pairSuccess(hookAskedNotifications: true),
        .sheetTurnOn, // Done variant: no setup button
        .sheetLater, // Done: the setup starts now
        .pairClose, .computerRemovedAll, .homeShown
    ], computersAtStart: 0, name: "first-run-hook-asked"),
    OnboardingSequence(seed: -3, startAt: start, events: [
        .launch,
        .aha(.needsYouOpen), // inside the 10 s quiet
        .clock(12), // the launch re-check shows it
        .cardNotNow, .clock(3 * days), .aha(.notificationTap), .clock(4 * days), .aha(.liveActivityTap),
        .launch, .clock(12), .cardNotNow
    ], name: "offer-dismiss-7d-aha"),
    OnboardingSequence(seed: -4, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen),
        .cardStartTrial, // "Pro trial is on"
        .purchaseOk, // ON11: the notice goes too
        .clock(12 * days + 1 * hours), .homeShown
    ], name: "purchase-mid-trial"),
    OnboardingSequence(seed: -5, startAt: start, events: [
        .launch, .clock(12), .aha(.needsYouOpen), .cardStartTrial,
        .cardNotNow, // OK on the notice
        .clock(12 * days + 1 * hours), .cardBuy, .purchaseCancel, .cardNotNow, .clock(3 * days), .launch,
        .clock(12), .cardNotNow, .clockBack(1 * days)
    ], name: "trial-ending-ended"),
    // Kept from seed 7450 (shrunk): the clock moved forward while Home showed the hero, then back;
    // a trial started later must be judged on the latest time seen (ON7), so no "Pro trial is on".
    OnboardingSequence(seed: 7450, startAt: localDate(2031, 12, 14, 7), events: [
        .launch, .clock(31 * days), .clockBack(40 * days), .pairOpen, .pairSuccess(hookAskedNotifications: false),
        .launch, .aha(.notificationTap), .trialTick, .cardStartTrial
    ], computersAtStart: 0, name: "hero-clock-back-trial")
]
