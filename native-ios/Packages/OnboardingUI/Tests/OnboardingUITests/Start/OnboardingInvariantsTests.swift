import Foundation
import XCTest
@testable import OnboardingUI

/// Model-based test of onboarding and the Pro trial (state invariants ON1–ON12; port of
/// `flutter_test/onboarding_invariants_test.dart`): the real `TrialCardController`
/// (`decideTrialCard`, the cadence state and its prefs, the latest-seen clock) is driven through
/// seeded event sequences on a fake clock and compared with the reference model after every event;
/// every rule is checked after every event against what the real code did. Seeds and sequences are
/// the Dart ones (the generator is pinned to a Dart golden digest). ON13/ON14 are checked by
/// `OnboardingHomeDriverTests`.
final class OnboardingInvariantsTests: XCTestCase {
    static let sequences = 3000
    static let eventsPerSequence = 80
    /// Fewest cases per rule a green run must have seen.
    static let floor = 40

    /// FNV-1a over every Dart sequence (seeds 0..<3000, 80 events), printed by a Dart script from
    /// `flutter_test/support/onboarding_event_generator.dart` (see STATE-NR-63).
    static let dartGolden: UInt64 = 0x7dca_c3aa_96db_a8eb

    func testGeneratorMatchesTheDartSequencesSeedForSeed() {
        var text = ""
        for seed in 0..<Self.sequences {
            let q = generateOnboardingSequence(seed, length: Self.eventsPerSequence)
            text += "seed \(seed) legacy \(q.legacyUser) purchases \(q.purchasesEnabled) computers \(q.computersAtStart)\n"
            for e in q.events { text += e.describe + "\n" }
        }
        XCTAssertEqual(text.utf8.count, 3_591_243)
        XCTAssertEqual(fnv1a64(text), Self.dartGolden)
        let s11 = generateOnboardingSequence(11, length: 80).events.prefix(8).map(\.describe)
        XCTAssertEqual(s11.joined(separator: " | "),
                       "launch | purchase_ok | clock(+167h) | purchase_ok | aha(notificationTap) | clock(+8s) | card_not_now | aha(needsYouOpen)")
    }

    // Dart: 'ON1–ON12: $_sequences seeded sequences follow the rules'
    func testSeededSequencesFollowTheRules() {
        let started = Date()
        let coverage = OnboardingCoverage()
        for seed in 0..<Self.sequences {
            let sequence = generateOnboardingSequence(seed, length: Self.eventsPerSequence)
            guard let failure = Self.failure(of: sequence, coverage) else { continue }
            let shrunk = shrinkOnboardingSequence(sequence) { Self.failure(of: $0, OnboardingCoverage()) != nil }
            XCTFail("\(failure)\nshrunk:\n\(shrunk.describe())\n\(Self.failure(of: shrunk, OnboardingCoverage()) ?? "")")
            return
        }
        XCTAssertEqual(coverage.missing(floor: Self.floor), [], coverage.report)
        let elapsed = Date().timeIntervalSince(started)
        print("NR-63 ON1-ON12 driver: \(Self.sequences) sequences x \(Self.eventsPerSequence) events in \(String(format: "%.2f", elapsed)) s; \(coverage.report)")
    }

    // Dart: 'a sequence is a pure function of its seed'
    func testASequenceIsAPureFunctionOfItsSeed() {
        XCTAssertEqual(generateOnboardingSequence(11).describe(), generateOnboardingSequence(11).describe())
    }

    // Dart: '${named.$1}: ${named.$2.name}' (hand-written cases and every lab scenario)
    func testNamedCasesAndLabScenarios() {
        let all = invariantNamedCases + onboardingLabScenarios.map { ("lab", $0) }
        XCTAssertEqual(all.count, 16)
        for (rule, sequence) in all {
            XCTAssertNil(Self.failure(of: sequence, OnboardingCoverage()), "\(rule): \(sequence.name ?? "")")
        }
    }

    // Dart: 'ON7 regression: a dismissal with the clock moved back does not shorten the 7-day wait'
    func test140ClockBackDoesNotShowTrialCard() {
        let start = localDate(2026, 3, 1, 9)
        var raw = start
        let prefs = MemoryOnboardingPrefs()
        let moments = OnboardingMoments(prefs: prefs, clock: { raw })
        moments.markLaunch(start.addingTimeInterval(-60))
        let store = TrialCommerceState(purchasesEnabled: true, hasPro: false, legacyUser: false,
                                       trialAvailable: true, trialEndsAt: nil)
        let trial = TrialCardController(moments: moments)
        moments.markAha()
        XCTAssertEqual(trial.evaluate(store), .none)
        raw = start.addingTimeInterval(-10 * days)
        trial.dismiss(.offer)
        raw = start.addingTimeInterval(1 * days)
        moments.markAha()
        XCTAssertEqual(trial.evaluate(store), .none, "ON7: 1 day < 7")
        raw = start.addingTimeInterval(7 * days)
        moments.markAha()
        XCTAssertEqual(trial.evaluate(store), .none)
    }

    // MARK: - The run

    struct Failure: Error { let message: String }

    static func failure(of sequence: OnboardingSequence, _ coverage: OnboardingCoverage) -> String? {
        do {
            try Run(sequence, coverage).play()
            return nil
        } catch let failure as Failure {
            return "\(sequence.describe())\n\(failure.message)"
        } catch {
            return "\(error)"
        }
    }

    final class Run {
        let sequence: OnboardingSequence
        let coverage: OnboardingCoverage
        let model: OnboardingReferenceModel
        let prefs = MemoryOnboardingPrefs()
        var moments: OnboardingMoments
        var trial: TrialCardController?
        var shown: TrialCard = .none
        var realOffers: [OfferShown] = []

        init(_ sequence: OnboardingSequence, _ coverage: OnboardingCoverage) {
            self.sequence = sequence
            self.coverage = coverage
            let model = OnboardingReferenceModel(sequence)
            self.model = model
            moments = OnboardingMoments(prefs: prefs, clock: { model.raw })
            moments.markLaunch(Date(timeIntervalSince1970: 0))
        }

        private func launch() {
            let model = self.model
            moments = OnboardingMoments(prefs: prefs, clock: { model.raw })
            moments.markLaunch(model.raw)
            trial = TrialCardController(moments: moments)
        }

        func play() throws {
            for (index, event) in sequence.events.enumerated() {
                let at = "after event \(index + 1) (\(event.describe))"
                let before = shown
                let beforeState = trial?.state
                let noticeBefore = model.startedNotice
                let pairingBefore = model.pairingOpen

                // The world moves (clock, store, pairing page): the model owns it.
                model.apply(event)
                moments.pairingPages = model.pairingOpen ? 1 : 0

                // The real code reacts to the same event.
                switch event {
                case .launch: launch()
                case .reinstall:
                    prefs.clear()
                    realOffers.removeAll()
                    launch()
                case .aha: moments.markAha()
                case .cardNotNow:
                    if !noticeBefore && before != .none { trial?.dismiss(before) }
                default: break
                }
                guard let trial else { throw Failure(message: "no launch before \(at)") }
                // Home hosts the trial card only once a computer exists.
                let card = model.computers == 0 ? TrialCard.none : trial.evaluate(model.commerce)
                shown = card

                try expect(card == real(model.card), "model: \(card) vs \(model.card), \(at)")

                // Prefs hold what memory holds (a relaunch reads the same state).
                let stored = TrialCadenceState.load(from: prefs, now: moments.effectiveNow())
                try expect(stored == trial.state, "persistence: \(stored) vs \(trial.state), \(at)")

                let base = event == .reinstall ? 0 : beforeState?.shows ?? 0
                let newOffer = trial.state.shows > base
                if newOffer {
                    realOffers.append(OfferShown(number: trial.state.shows, at: moments.effectiveNow(),
                                                 day: trial.state.lastShownDay ?? "?", aha: moments.lastAha,
                                                 dismissedBefore: beforeState?.lastDismissed))
                }
                try check(event: event, at: at, card: card, beforeState: beforeState, before: before,
                          newOffer: newOffer, pairingBefore: pairingBefore, trial: trial)
            }
        }

        private func real(_ card: ModelCard) -> TrialCard {
            switch card {
            case .none: .none
            case .offer: .offer
            case .ending: .ending
            case .ended: .ended
            }
        }

        private func expect(_ condition: Bool, _ message: @autoclosure () -> String) throws {
            if !condition { throw Failure(message: message()) }
        }

        // swiftlint:disable:next function_body_length cyclomatic_complexity
        private func check(event: OnboardingEvent, at: String, card: TrialCard, beforeState: TrialCadenceState?,
                           before: TrialCard, newOffer: Bool, pairingBefore: Bool,
                           trial: TrialCardController) throws {
            let store = model.store
            let state = trial.state

            try expect(card == .none, "1.4.0: trial prompt visible, \(at)")
            try expect(!newOffer, "1.4.0: recorded a trial offer, \(at)")
            try expect(state.shows == 0, "1.4.0: recorded trial cadence, \(at)")
            coverage.hit("140/no-card")
            if case .clockBack = event { coverage.hit("140/clock-back") }
            if case .reinstall = event { coverage.hit("140/reinstall") }
            if case .aha = event { coverage.hit("140/aha") }
            if model.pairingOpen { coverage.hit("140/pairing") }
            if store.hasPro { coverage.hit("140/owned") }
        }
    }
}

/// How many times each rule's case came up.
final class OnboardingCoverage {
    private(set) var counts: [String: Int] = [:]
    func hit(_ rule: String) { counts[rule, default: 0] += 1 }

    static let rules = [
        "140/no-card", "140/clock-back", "140/reinstall", "140/aha", "140/pairing"
    ]

    func missing(floor: Int) -> [String] { Self.rules.filter { counts[$0, default: 0] < floor } }

    var report: String { Self.rules.map { "\($0)=\(counts[$0, default: 0])" }.joined(separator: " ") }
}
