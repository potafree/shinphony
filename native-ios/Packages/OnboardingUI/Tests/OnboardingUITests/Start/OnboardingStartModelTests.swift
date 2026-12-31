import Foundation
import XCTest
@testable import OnboardingUI

/// Port of `flutter_test/onboarding_test.dart` › `TrialMomentCard` and `You are connected`, the
/// NR-62 first-pairing sheet cases and `getting_started_test.dart`'s state cases, on Home's
/// onboarding model (what Home draws; the UIKit views are tested in OnboardingUIKitTests).
final class OnboardingStartModelTests: XCTestCase {
    private final class World {
        var now = localDate(2026, 11, 18, 12)
        var store: TrialCommerceState? = TrialCommerceState(purchasesEnabled: true, hasPro: false, legacyUser: false,
                                                            trialAvailable: true, trialEndsAt: nil)
        var prefs = MemoryOnboardingPrefs()
        /// The store's Start trial: a 14-day trial unless it fails.
        var failStart = false
        func startTrial() {
            guard !failStart, var s = store else { return }
            s.trialAvailable = false
            s.trialEndsAt = now.addingTimeInterval(14 * days)
            store = s
        }
    }

    /// Home on this install, launched a minute ago (past the 10 s quiet) unless `quiet`.
    private func home(_ world: World, computers: Int = 1, quiet: Bool = false) -> OnboardingStartModel {
        let model = OnboardingStartModel(prefs: world.prefs, computers: computers, clock: { world.now },
                                         commerce: { world.store })
        if !quiet {
            model.moments.markLaunch(world.now.addingTimeInterval(-60))
            model.refresh()
        }
        return model
    }

    // MARK: TrialMomentCard

    func test140HomeRemainsQuietAfterAhaPairingAndReopen() {
        let world = World()
        let model = home(world)
        model.aha()
        XCTAssertEqual(model.card, .none)
        model.pairingOpened()
        model.pairingClosed()
        model.launch()
        world.now = world.now.addingTimeInterval(40 * days)
        model.refresh()
        XCTAssertEqual(model.card, .none)
        XCTAssertNil(model.nextRecheck())
        XCTAssertNil(world.prefs.int(TrialCadenceState.showsKey))
        XCTAssertFalse(model.beginStartTrial())
        XCTAssertFalse(model.canBuy())
    }

    func test140ExistingTrialAndExpiredTrialNeverPresentCards() {
        let world = World()
        let model = home(world)
        world.startTrial()
        model.refresh()
        XCTAssertEqual(model.card, .none)
        world.now = world.now.addingTimeInterval(13 * days)
        model.refresh()
        XCTAssertEqual(model.card, .none)
        world.now = world.now.addingTimeInterval(2 * days)
        model.refresh()
        XCTAssertEqual(model.card, .none)
        XCTAssertNil(model.nextRecheck())
    }

    func testEndingLabelRoundsUpHoursAndSaysLessThanADay() {
        let now = World().now
        XCTAssertEqual(OnboardingStartModel.left(until: now.addingTimeInterval(23 * hours), now: now), "less than a day")
        XCTAssertEqual(OnboardingStartModel.left(until: now.addingTimeInterval(24 * hours), now: now), "1 day")
        XCTAssertEqual(OnboardingStartModel.left(until: now.addingTimeInterval(25 * hours), now: now), "2 days")
    }

    // MARK: You are connected (onboarding_test) and the first pairing (moved from NR-62)

    func testConnectedSheetShowsOncePerInstall() {
        let world = World()
        let model = home(world, computers: 0)
        model.pairingOpened()
        model.pairingSucceeded(hookAskedNotifications: false)
        XCTAssertEqual(model.sheet, .turnOnNotifications)
        model.sheetClosed(turnOn: false) // Later
        XCTAssertEqual(model.notificationSetups, 0)
        // The second pairing on this install: nothing.
        XCTAssertNil(model.moments.claimConnectedSheet(firstComputer: true, canTurnOnNotifications: true))
    }

    func testConnectedSheetPrimaryActionAsksForNotifications() {
        let world = World()
        let model = home(world, computers: 0)
        model.pairingOpened()
        model.pairingSucceeded(hookAskedNotifications: false)
        model.sheetClosed(turnOn: true)
        XCTAssertNil(model.sheet)
        XCTAssertEqual(model.notificationSetups, 1)
    }

    func testConnectedSheetNotForAPhoneThatAlreadyHadAComputerUsedUp() {
        let world = World()
        let model = home(world, computers: 1)
        model.pairingOpened()
        model.pairingSucceeded(hookAskedNotifications: false)
        XCTAssertNil(model.sheet)
        XCTAssertEqual(world.prefs.bool(OnboardingMoments.connectedSheetKey), true)
    }

    func testFirstPairingTheSheetOffersTheNotificationSetup() {
        let world = World()
        let model = home(world, computers: 0)
        var setups = 0
        model.onNotificationSetup = { setups += 1 }
        model.pairingOpened()
        model.pairingSucceeded(hookAskedNotifications: false)
        XCTAssertEqual(model.sheet, .turnOnNotifications)
        model.sheetClosed(turnOn: true)
        XCTAssertEqual(setups, 1)
    }

    func testFirstPairingWithAPairIntentDoneThenTheSetup() {
        let world = World()
        let model = home(world, computers: 0)
        var setups = 0
        model.onNotificationSetup = { setups += 1 }
        model.pairingOpened()
        model.pairingSucceeded(hookAskedNotifications: true)
        XCTAssertEqual(model.sheet, .done)
        // The setup waits for the sheet, so the two never stack.
        XCTAssertEqual(setups, 0)
        model.sheetClosed(turnOn: true) // no such button on the Done variant
        XCTAssertEqual(model.sheet, .done)
        model.sheetClosed(turnOn: false) // Done
        XCTAssertEqual(setups, 1)
    }

    func testTheFirstPairingSheetShowsOncePerInstall() {
        let world = World()
        var model = home(world, computers: 0)
        model.pairingOpened()
        model.pairingSucceeded(hookAskedNotifications: false)
        model.sheetClosed(turnOn: false)
        model.pairingClosed()
        // The computer is removed; a later pairing page on the same install.
        model = home(world, computers: 0)
        model.pairingOpened()
        model.pairingSucceeded(hookAskedNotifications: false)
        XCTAssertNil(model.sheet)
        XCTAssertEqual(model.computers, 1, "the computer is still paired (the page says it is ready)")
    }

    // MARK: Getting started (getting_started_test state cases)

    func testReachedStepsFollowTheAppState() {
        XCTAssertEqual(GettingStarted.reached(hasServer: true, connected: true, hasSession: false,
                                              notificationsReady: false, following: false),
                       ["server", "connect"])
    }

    func testAPairedNotificationHostTicksItsStepOff() {
        let prefs = MemoryOnboardingPrefs([
            "gettingStarted.done.server": true, "gettingStarted.done.connect": true, "gettingStarted.done.session": true
        ])
        let progress = GettingStartedProgress(prefs: prefs)
        let steps = progress.steps(liveSupported: false, secureAvailable: false)
        XCTAssertEqual(progress.next(in: steps)?.id, "notifications")
        func record(_ hostStates: [String]) {
            progress.record(GettingStarted.reached(
                hasServer: true, connected: false, hasSession: false,
                notificationsReady: GettingStarted.notificationsReady(hostStates: hostStates), following: false))
        }
        record(["Daemon running · pairing required"])
        XCTAssertEqual(progress.next(in: steps)?.id, "notifications", "a running daemon does not mean this phone is paired")
        XCTAssertNotEqual(prefs.bool("gettingStarted.done.notifications"), true)
        record(["Daemon running · phone paired"])
        XCTAssertFalse(progress.isVisible(in: steps), "all four done")
        XCTAssertEqual(prefs.bool("gettingStarted.done.notifications"), true)
    }

    func testTicksStayWhenTheComputerIsRemoved() {
        let world = World()
        let model = home(world, computers: 1)
        XCTAssertTrue(model.gettingStarted.saved.contains("server"))
        model.computersChanged(0)
        XCTAssertTrue(model.showsHero)
        XCTAssertTrue(model.gettingStarted.saved.contains("server"), "ON14: ticked steps stay ticked")
        XCTAssertEqual(world.prefs.bool("gettingStarted.done.server"), true)
    }
}
