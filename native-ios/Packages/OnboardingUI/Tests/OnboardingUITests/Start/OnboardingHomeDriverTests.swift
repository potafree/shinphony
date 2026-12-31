import Foundation
import XCTest
@testable import OnboardingUI

/// State invariants ON on Home's onboarding model (port of `flutter_test/onboarding_home_driver_test.dart`):
/// seeded and named sequences played on `OnboardingStartModel` (what Home draws: the trial card
/// incl. "Pro trial is on", the "You're connected" sheet and its variant, the hero, the Getting
/// started ticks, the notification setups), compared with the reference model after every event.
/// ON13 (sheet once, Done then setup, never stacked) and ON14 (hero exactly with no computers,
/// ticks stay) are checked here.
final class OnboardingHomeDriverTests: XCTestCase {
    /// Dart ran seeds 0..<60 x 40 events (widget tests are slow); the same seeds and 9940 more here, at
    /// 80 events, so the rare ON13 cases (a first computer again after the sheet was used) reach the floor.
    static let sequences = 10_000
    static let eventsPerSequence = 80
    static let floor = 40
    static let rules = [
        "ON13/sheet-shown", "ON13/done-variant", "ON13/setup-after-sheet", "ON13/used-up",
        "ON14/hero", "ON14/hero-after-removed-all", "ON14/tick-kept-without-computer"
    ]

    // Dart: 'ON driver: seed $seed' (seeds 0..<60, 40 events; here 0..<10000, 80 events)
    func testDriverSeeds() {
        let started = Date()
        let coverage = OnboardingCoverage()
        for seed in 0..<Self.sequences {
            let sequence = generateOnboardingSequence(seed, length: Self.eventsPerSequence)
            if let failure = Self.failure(of: sequence, coverage: coverage) {
                let shrunk = shrinkOnboardingSequence(sequence) { Self.failure(of: $0) != nil }
                XCTFail("\(failure)\nshrunk:\n\(Self.failure(of: shrunk) ?? shrunk.describe())")
                return
            }
        }
        let missing = Self.rules.filter { coverage.counts[$0, default: 0] < Self.floor }
        let report = Self.rules.map { "\($0)=\(coverage.counts[$0, default: 0])" }.joined(separator: " ")
        XCTAssertEqual(missing, [], report)
        print("NR-63 ON13/ON14 Home driver: \(Self.sequences) sequences x \(Self.eventsPerSequence) events in \(String(format: "%.2f", Date().timeIntervalSince(started))) s; \(report)")
    }

    // Dart: 'ON driver: ${named.name}' (lab scenarios + driver cases)
    func testDriverNamedCases() {
        let all = onboardingLabScenarios + homeDriverCases
        XCTAssertEqual(all.count, 14)
        for sequence in all { XCTAssertNil(Self.failure(of: sequence), sequence.name ?? "") }
    }

    // Dart: 'ON4 lab timing: ${named.name}'. The lab holds wall time after every event while the
    // onboarding clock stands still: Home's re-check timer then fires early (on wall time). An early
    // re-check must change nothing the model does not say.
    func testLabTimingEarlyRechecksChangeNothing() {
        for sequence in onboardingLabScenarios {
            XCTAssertNil(Self.failure(of: sequence, earlyRechecks: 3), sequence.name ?? "")
        }
    }

    func test140NoLaunchOrTrialBoundaryRecheck() {
        let start = localDate(2026, 4, 1, 9)
        var elapsed: TimeInterval = 0
        let store = TrialCommerceState(purchasesEnabled: true, hasPro: false, legacyUser: false,
                                       trialAvailable: false, trialEndsAt: start.addingTimeInterval(3 * days))
        let home = OnboardingStartModel(prefs: MemoryOnboardingPrefs(), computers: 1,
                                        clock: { start.addingTimeInterval(elapsed) }, commerce: { store })
        home.launch()
        home.aha()
        for delta in [0, 10, 60, days, 3 * days, 10 * days] {
            elapsed = delta
            home.refresh()
            XCTAssertEqual(home.card, .none)
            XCTAssertNil(home.nextRecheck())
        }
    }

    // MARK: - The run

    static func failure(of sequence: OnboardingSequence, earlyRechecks: Int = 0,
                        coverage: OnboardingCoverage = OnboardingCoverage()) -> String? {
        let run = Run(sequence, earlyRechecks: earlyRechecks, coverage: coverage)
        do {
            try run.play()
            return nil
        } catch let failure as OnboardingInvariantsTests.Failure {
            return "\(sequence.describe())\n\(failure.message)"
        } catch {
            return "\(error)"
        }
    }

    final class Run {
        let sequence: OnboardingSequence
        let model: OnboardingReferenceModel
        let prefs = MemoryOnboardingPrefs()
        let earlyRechecks: Int
        let coverage: OnboardingCoverage
        var home: OnboardingStartModel
        var ticked = Set<String>()
        var setups = 0

        init(_ sequence: OnboardingSequence, earlyRechecks: Int, coverage: OnboardingCoverage) {
            self.sequence = sequence
            self.earlyRechecks = earlyRechecks
            self.coverage = coverage
            let model = OnboardingReferenceModel(sequence)
            self.model = model
            home = Self.newHome(prefs: prefs, model: model, computers: sequence.computersAtStart)
            home.onNotificationSetup = { [unowned self] in setups += 1 }
        }

        static func newHome(prefs: OnboardingPrefs, model: OnboardingReferenceModel, computers: Int) -> OnboardingStartModel {
            OnboardingStartModel(prefs: prefs, computers: computers, clock: { model.raw }, commerce: { model.commerce })
        }

        private func expect(_ condition: Bool, _ message: @autoclosure () -> String) throws {
            if !condition { throw OnboardingInvariantsTests.Failure(message: message()) }
        }

        func play() throws {
            for (index, event) in sequence.events.enumerated() {
                let at = "after event \(index + 1) (\(event.describe))"
                // What was on screen: the notice hides the card under it.
                let noticeUp = model.startedNotice && !model.store.hasPro
                let before = (card: noticeUp ? ModelCard.none : model.card, pairing: model.pairingOpen, sheet: model.sheetUp,
                              setups: model.notificationSetups, used: model.connectedSheetUsed,
                              computers: model.computers)
                model.apply(event)
                try drive(event, beforeCard: before.card, beforePairing: before.pairing, at: at)
                try check(at)
                if model.sheetUp && !before.sheet { coverage.hit("ON13/sheet-shown") }
                if model.sheetUp && model.sheetDone { coverage.hit("ON13/done-variant") }
                if before.sheet && !model.sheetUp && model.notificationSetups > before.setups {
                    coverage.hit("ON13/setup-after-sheet")
                }
                if case .pairSuccess = event, before.used, before.computers == 0, model.computers == 1 {
                    coverage.hit("ON13/used-up")
                }
                if !model.pairingOpen && model.hero { coverage.hit("ON14/hero") }
                if event == .computerRemovedAll && !before.pairing && before.computers > 0 {
                    coverage.hit("ON14/hero-after-removed-all")
                }
                if !model.pairingOpen && model.hero && !ticked.isEmpty { coverage.hit("ON14/tick-kept-without-computer") }
                for _ in 0..<earlyRechecks {
                    if home.nextRecheck() != nil { home.refresh() }
                    try check("\(at) + early re-check")
                }
            }
        }

        private func drive(_ event: OnboardingEvent, beforeCard: ModelCard, beforePairing: Bool, at: String) throws {
            switch event {
            case .launch: home.launch()
            case .reinstall:
                prefs.clear()
                home = Self.newHome(prefs: prefs, model: model, computers: 0)
                home.onNotificationSetup = { [unowned self] in setups += 1 }
                ticked = []
                home.launch()
            case .resume, .homeShown, .trialTick, .clock, .clockBack, .purchaseOk, .restoreOk,
                 .purchaseCancel, .purchasesEnabled:
                home.refresh()
            case .aha: home.aha()
            case .pairOpen: home.pairingOpened()
            case .pairSuccess(let asked): home.pairingSucceeded(hookAskedNotifications: asked)
            case .pairClose: home.pairingClosed()
            case .sheetLater: home.sheetClosed(turnOn: false)
            case .sheetTurnOn: home.sheetClosed(turnOn: true)
            case .cardNotNow: home.cardNotNow()
            case .cardStartTrial:
                // The model already started the trial in the store when the offer was up.
                if home.beginStartTrial() { home.finishStartTrial() }
            case .cardBuy:
                let canBuy = !beforePairing && (beforeCard == .ending || beforeCard == .ended)
                try expect(home.canBuy() == canBuy || beforePairing, "Buy once offered: \(at)")
            case .computerRemovedAll:
                if !beforePairing { home.computersChanged(0) }
            }
        }

        private func check(_ at: String) throws {
            // ON13: the connected sheet, over the pairing page; its variant; once; setup after it.
            try expect((home.sheet != nil) == model.sheetUp, "ON13 sheet: \(String(describing: home.sheet)), \(at)")
            if model.sheetUp {
                try expect((home.sheet == .done) == model.sheetDone, "ON13 variant: \(at)")
            }
            try expect(model.sheetsShown <= 1, "ON13 once: \(at)")
            try expect(setups == model.notificationSetups,
                       "ON13 setup after the sheet, never stacked: \(setups) vs \(model.notificationSetups), \(at)")
            if model.pairingOpen { return } // Home is under the page.

            // ON14: the hero exactly when there is no computer.
            try expect(home.computers == model.computers, "computers: \(home.computers) vs \(model.computers), \(at)")
            try expect(home.showsHero == model.hero, "ON14 hero: \(at)")
            // ON14: getting-started ticks stay ticked (per install).
            for key in prefs.keys where key.hasPrefix(GettingStartedProgress.donePrefix) && prefs.bool(key) == true {
                ticked.insert(key)
            }
            for key in ticked { try expect(prefs.bool(key) == true, "ON14 tick kept \(key): \(at)") }
            if model.computers > 0 {
                try expect(home.gettingStarted.saved.contains("server"), "ON14 server step ticked: \(at)")
            }

            // The trial card on screen equals the model.
            let expected: StartTrialCardPresentation
            if model.startedNotice && !model.store.hasPro {
                expected = .started
            } else {
                switch model.card {
                case .none: expected = .none
                case .offer: expected = .offer(busy: false)
                case .ending: expected = home.card // label checked below
                case .ended: expected = .ended
                }
            }
            try expect(home.card == expected, "card \(home.card) (expected \(expected)): \(at)")
            if model.card == .ending && !(model.startedNotice && !model.store.hasPro) {
                guard case .ending = home.card else { throw OnboardingInvariantsTests.Failure(message: "ending: \(at)") }
            }
        }
    }
}
