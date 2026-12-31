import Foundation
import XCTest
@testable import OnboardingUI

/// Wave R2b (D5): the compact post-pair Next Step pill in the start model.
final class NextStepPillTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private func model(computers: Int, prefs: MemoryOnboardingPrefs = MemoryOnboardingPrefs()) -> OnboardingStartModel {
        let now = self.now
        let m = OnboardingStartModel(prefs: prefs, computers: computers, clock: { now }, commerce: { nil })
        m.moments.markLaunch(now.addingTimeInterval(-60))
        m.refresh()
        return m
    }

    func testNextStepPillShowsAfterFirstComputerWithProgressOneOfFour() {
        let pill = model(computers: 1).nextStepPill(liveSupported: false, secureAvailable: false)
        XCTAssertEqual(pill?.done, 1)
        XCTAssertEqual(pill?.total, 4)
        XCTAssertEqual(pill?.progressText, "1/4")
        XCTAssertEqual(pill?.stepID, "connect")
        XCTAssertEqual(pill?.actionTitle, "Connect")
    }

    /// F3 (A7②): Home feeds what it sees; the pill moves on and a step once reached stays done.
    func testProgressFromHomeAdvancesThePillAndIsSticky() {
        let m = model(computers: 1)
        XCTAssertEqual(m.nextStepPill(liveSupported: false, secureAvailable: false)?.stepID, "connect")
        XCTAssertTrue(m.progress(connected: true, hasSession: false, notificationsReady: false))
        var pill = m.nextStepPill(liveSupported: false, secureAvailable: false)
        XCTAssertEqual(pill?.stepID, "session")
        XCTAssertEqual(pill?.actionTitle, "Start a session")
        XCTAssertEqual(pill?.progressText, "2/4")
        XCTAssertFalse(m.progress(connected: true, hasSession: false, notificationsReady: false), "nothing new")
        XCTAssertFalse(m.progress(connected: false, hasSession: false, notificationsReady: false), "disconnecting undoes nothing")
        XCTAssertEqual(m.nextStepPill(liveSupported: false, secureAvailable: false)?.stepID, "session")
        XCTAssertTrue(m.progress(connected: true, hasSession: true, notificationsReady: false))
        pill = m.nextStepPill(liveSupported: false, secureAvailable: false)
        XCTAssertEqual(pill?.stepID, "notifications")
        XCTAssertEqual(pill?.progressText, "3/4")
        XCTAssertTrue(m.progress(connected: true, hasSession: true, notificationsReady: true))
        XCTAssertNil(m.nextStepPill(liveSupported: false, secureAvailable: false), "4/4: the pill is gone")
    }

    func testNextStepPillHiddenOnEmptyHome() {
        XCTAssertNil(model(computers: 0).nextStepPill(liveSupported: false, secureAvailable: false))
    }

    func testNextStepPillDismissPersistsAcrossLaunch() {
        let prefs = MemoryOnboardingPrefs()
        let first = model(computers: 1, prefs: prefs)
        XCTAssertNotNil(first.nextStepPill(liveSupported: false, secureAvailable: false))
        first.gettingStarted.hide()
        XCTAssertNil(first.nextStepPill(liveSupported: false, secureAvailable: false))
        XCTAssertEqual(prefs.bool(GettingStartedProgress.dismissedKey), true)
        XCTAssertNil(model(computers: 1, prefs: prefs).nextStepPill(liveSupported: false, secureAvailable: false),
                     "dismiss persists on the same install")
    }

    func testNextStepPillHiddenAtFourOfFour() {
        let prefs = MemoryOnboardingPrefs([
            "gettingStarted.done.server": true,
            "gettingStarted.done.connect": true,
            "gettingStarted.done.session": true,
            "gettingStarted.done.notifications": true,
        ])
        XCTAssertNil(model(computers: 1, prefs: prefs).nextStepPill(liveSupported: false, secureAvailable: false))
    }

    func testNextStepPillActionForSessionIsStartASession() {
        let prefs = MemoryOnboardingPrefs([
            "gettingStarted.done.server": true,
            "gettingStarted.done.connect": true,
            "gettingStarted.done.notifications": true,
        ])
        let pill = model(computers: 1, prefs: prefs).nextStepPill(liveSupported: false, secureAvailable: false)
        XCTAssertEqual(pill?.stepID, "session")
        XCTAssertEqual(pill?.done, 3)
        XCTAssertEqual(pill?.total, 4)
        XCTAssertEqual(pill?.actionTitle, "Start a session")
    }
}
