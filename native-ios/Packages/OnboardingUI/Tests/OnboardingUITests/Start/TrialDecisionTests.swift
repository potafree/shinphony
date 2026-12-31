import Foundation
import XCTest
@testable import OnboardingUI

/// Port of `flutter_test/onboarding_test.dart` › `decideTrialCard`, `TrialCadenceState` and the
/// moments store.
final class TrialDecisionTests: XCTestCase {
    /// A fixed noon, so "today" and day boundaries are unambiguous.
    private let now = localDate(2026, 11, 18, 12)
    private let none = TrialDecision.none
    private var hour: Date { now.addingTimeInterval(-1 * hours) }

    private func shop(enabled: Bool = true, pro: Bool = false, legacy: Bool = false, available: Bool = true,
                      ends: Date? = nil) -> TrialCommerceState {
        TrialCommerceState(purchasesEnabled: enabled, hasPro: pro, legacyUser: legacy,
                           trialAvailable: available, trialEndsAt: ends)
    }

    private func decide(state: TrialCadenceState = TrialCadenceState(), aha: Date? = nil, at: Date? = nil,
                        sinceLaunch: TimeInterval = 300, pairing: Bool = false,
                        commerce: TrialCommerceState? = nil) -> TrialDecision {
        decideTrialCard(state: state, lastAha: aha, now: at ?? now, sinceLaunch: sinceLaunch, pairing: pairing,
                        commerce: commerce ?? shop())
    }

    func test140NeverShowsTrialCards() {
        XCTAssertEqual(decide(aha: hour), none)
        XCTAssertEqual(decide(state: TrialCadenceState(shows: 1, offerOpen: true)), none)
        XCTAssertEqual(decide(commerce: shop(ends: now.addingTimeInterval(days))), none)
        XCTAssertEqual(decide(commerce: shop(ends: now.addingTimeInterval(-days))), none)
    }

    func test140PromptNeverReturnsForPersistedCadenceOrStoreState() {
        for shows in 0...3 {
            for open in [true, false] {
                let state = TrialCadenceState(shows: shows, offerOpen: open)
                for end in [nil, now.addingTimeInterval(days), now, now.addingTimeInterval(-days)] {
                    XCTAssertEqual(decide(state: state, aha: hour, commerce: shop(ends: end)), none)
                    XCTAssertEqual(decide(state: state, aha: hour, commerce: shop(enabled: false, ends: end)), none)
                    XCTAssertEqual(decide(state: state, aha: hour, commerce: shop(pro: true, ends: end)), none)
                    XCTAssertEqual(decide(state: state, aha: hour, commerce: shop(legacy: true, ends: end)), none)
                }
            }
        }
    }

    // MARK: TrialCadenceState and moments

    func testMigratesTheRound01PermanentDismissal() {
        let prefs = MemoryOnboardingPrefs([OnboardingMoments.trialDismissedKey: true])
        let at = localDate(2026, 11, 18, 9)
        let state = TrialCadenceState.load(from: prefs, now: at)
        XCTAssertEqual(state.shows, 1)
        XCTAssertFalse(state.offerOpen)
        XCTAssertEqual(state.lastDismissed, at)
        XCTAssertNil(prefs.bool(OnboardingMoments.trialDismissedKey))
        XCTAssertEqual(prefs.int(TrialCadenceState.showsKey), 1)
        // Read again: stable, no second migration.
        let again = TrialCadenceState.load(from: prefs, now: at.addingTimeInterval(3 * days))
        XCTAssertEqual(again.shows, 1)
        XCTAssertEqual(again.lastDismissed, at)
    }

    func testRoundTrip() {
        let prefs = MemoryOnboardingPrefs()
        TrialCadenceState(shows: 2, offerOpen: true, lastDismissed: localDate(2026, 11, 1, 0),
                          lastShownDay: "2026-11-18", endingDone: true).save(to: prefs)
        let read = TrialCadenceState.load(from: prefs, now: now)
        XCTAssertEqual(read.shows, 2)
        XCTAssertTrue(read.offerOpen)
        XCTAssertEqual(read.lastDismissed, localDate(2026, 11, 1, 0))
        XCTAssertEqual(read.lastShownDay, "2026-11-18")
        XCTAssertTrue(read.endingDone)
        XCTAssertFalse(read.endedDone)
    }

    func testARound01AhaLoadsAsEpoch() {
        let moments = OnboardingMoments(prefs: MemoryOnboardingPrefs([OnboardingMoments.ahaKey: true]))
        XCTAssertEqual(moments.lastAha, Date(timeIntervalSince1970: 0))
    }

    func testMarkAhaKeepsTheLatestTime() {
        let prefs = MemoryOnboardingPrefs()
        let moments = OnboardingMoments(prefs: prefs)
        moments.markAha(localDate(2026, 11, 1, 0))
        moments.markAha(localDate(2026, 11, 9, 0))
        XCTAssertEqual(prefs.int(OnboardingMoments.lastAhaKey), OnboardingMillis.from(localDate(2026, 11, 9, 0)))
    }

    func testUserDefaultsPrefsKeepTypes() throws {
        let suite = "nr63.prefs.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = UserDefaultsOnboardingPrefs(defaults: defaults)
        prefs.set(true, for: "b")
        prefs.set(3, for: "i")
        prefs.set("x", for: "s")
        XCTAssertEqual(prefs.bool("b"), true)
        XCTAssertNil(prefs.int("b"), "a bool is not an int")
        XCTAssertEqual(prefs.int("i"), 3)
        XCTAssertNil(prefs.bool("i"), "an int is not a bool")
        XCTAssertEqual(prefs.string("s"), "x")
        prefs.remove("i")
        XCTAssertNil(prefs.int("i"))
    }
}
