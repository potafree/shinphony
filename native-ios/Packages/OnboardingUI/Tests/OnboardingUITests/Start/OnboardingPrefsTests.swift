import Foundation
import XCTest
@testable import OnboardingUI

final class OnboardingPrefsTests: XCTestCase {
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "mg1.onboarding.\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// U30: the Flutter app's SharedPreferences keys are `flutter.<name>`.
    func testTheFlutterKeyNamesHoldTheOnboardingMoments() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        for (key, value) in [
            "flutter.onboarding.clock.latest": 1_700_000_000_000,
            "flutter.onboarding.trial.endingDone": true,
            "flutter.onboarding.trial.lastShownDay": "2026-12-14",
        ] {
            defaults.set(value, forKey: key)
        }
        let prefs = UserDefaultsOnboardingPrefs(defaults: defaults)

        XCTAssertEqual(prefs.int(OnboardingMoments.latestSeenKey), 1_700_000_000_000)
        XCTAssertEqual(prefs.bool(TrialCadenceState.endingKey), true)
        XCTAssertEqual(prefs.string(TrialCadenceState.dayKey), "2026-12-14")
        XCTAssertTrue(prefs.keys.contains(OnboardingMoments.latestSeenKey))
        XCTAssertFalse(prefs.keys.contains("flutter.onboarding.clock.latest"))
        let moments = OnboardingMoments(prefs: prefs)
        XCTAssertEqual(moments.lastAha, nil)

        prefs.set(true, for: OnboardingMoments.ahaKey)
        XCTAssertEqual(defaults.object(forKey: "flutter.onboarding.aha") as? Bool, true)
        XCTAssertNil(defaults.object(forKey: "onboarding.aha"))
        prefs.remove(OnboardingMoments.ahaKey)
        XCTAssertNil(defaults.object(forKey: "flutter.onboarding.aha"))
    }

    func testAnAhaWrittenByTheFlutterAppIsRead() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(1_600_000_000_000, forKey: "flutter.onboarding.aha.last")
        let prefs = UserDefaultsOnboardingPrefs(defaults: defaults)
        XCTAssertEqual(OnboardingMoments(prefs: prefs).lastAha,
                       Date(timeIntervalSince1970: 1_600_000_000))
    }
}
