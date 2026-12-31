import Foundation
import XCTest
@testable import OnboardingUI

/// NR-63 criterion 1: one red test per headline rule (ON1, ON2, ON4, ON7, ON11, ON13), through the
/// public start model on a fake clock and in-memory prefs.
final class OnboardingRedTests: XCTestCase {
    private let day = TrialTiming.day
    private let start = Date(timeIntervalSince1970: 1_770_000_000) // 2026-02-02, mid-morning UTC+8

    private final class World {
        var now: Date
        var store = TrialCommerceState(purchasesEnabled: true, hasPro: false, legacyUser: false,
                                       trialAvailable: true, trialEndsAt: nil)
        let prefs = MemoryOnboardingPrefs()
        init(_ now: Date) { self.now = now }
    }

    private func make(_ world: World, computers: Int = 1) -> OnboardingStartModel {
        OnboardingStartModel(prefs: world.prefs, computers: computers, clock: { world.now },
                             commerce: { world.store })
    }

    private func pass(_ world: World, _ seconds: TimeInterval, _ model: OnboardingStartModel) {
        world.now = world.now.addingTimeInterval(seconds)
        model.refresh()
    }

    func test140NoOffersPerInstall() {
        let world = World(start)
        let model = make(world)
        model.launch()
        pass(world, 12, model)
        var offers = 0
        for wait in [0, 8 * day, 31 * day, 31 * day, 300 * day] {
            pass(world, wait, model)
            model.aha()
            if model.card == .offer(busy: false) {
                offers += 1
                model.cardNotNow()
            }
        }
        XCTAssertEqual(offers, 0)
        XCTAssertEqual(model.trial.state.shows, 0)
    }

    func testON2AtMostOneOfferPerCalendarDay() {
        let morning = Calendar.current.date(bySettingHour: 0, minute: 0, second: 1, of: start)!
        let decision = decideTrialCard(
            state: TrialCadenceState(shows: 1, lastDismissed: morning.addingTimeInterval(-40 * day),
                                     lastShownDay: trialDay(morning)),
            lastAha: morning.addingTimeInterval(3600), now: morning.addingTimeInterval(12 * 3600),
            sinceLaunch: 300, pairing: false,
            commerce: TrialCommerceState(purchasesEnabled: true, hasPro: false, legacyUser: false,
                                         trialAvailable: true, trialEndsAt: nil))
        XCTAssertEqual(decision, .none, "ON2: an offer was shown today")
    }

    func test140QuietAfterLaunch() {
        let world = World(start)
        let model = make(world)
        model.launch()
        model.aha()
        XCTAssertEqual(model.card, .none, "ON4: 0 s after launch")
        pass(world, 9.999, model)
        XCTAssertEqual(model.card, .none, "ON4: 9.999 s after launch")
        pass(world, 0.001, model)
        XCTAssertEqual(model.card, .none)
    }

    func test140ClockBackNeverShowsOffer() {
        let world = World(start)
        let model = make(world)
        model.launch()
        pass(world, 12, model)
        model.aha()
        XCTAssertEqual(model.card, .none)
        world.now = start.addingTimeInterval(-10 * day) // the user moves the time back
        model.cardNotNow()
        world.now = start.addingTimeInterval(1 * day)
        model.aha()
        XCTAssertEqual(model.card, .none, "ON7: 1 day < 7 since the dismissal")
        world.now = start.addingTimeInterval(7 * day + 12)
        model.aha()
        XCTAssertEqual(model.card, .none)
    }

    func testON11PurchaseWinsOverEveryTrialCard() {
        let world = World(start)
        world.store.trialAvailable = false
        world.store.trialEndsAt = start.addingTimeInterval(day) // 1 day left: "ending"
        let model = make(world)
        model.launch()
        pass(world, 12, model)
        XCTAssertEqual(model.card.trialCard, .none)
        world.store.hasPro = true
        model.refresh()
        XCTAssertEqual(model.card, .none, "ON11: no trial card in the same event")
        pass(world, 3 * day, model)
        XCTAssertEqual(model.card, .none, "ON11: none again")
    }

    func testON13ConnectedSheetOncePerInstall() {
        let world = World(start)
        let model = make(world, computers: 0)
        model.launch()
        model.pairingOpened()
        model.pairingSucceeded(hookAskedNotifications: false)
        XCTAssertEqual(model.sheet, .turnOnNotifications)
        model.sheetClosed(turnOn: false)
        model.pairingClosed()
        model.computersChanged(0)
        model.launch()
        model.pairingOpened()
        model.pairingSucceeded(hookAskedNotifications: false)
        XCTAssertNil(model.sheet, "ON13: the sheet is used up on this install")
        XCTAssertNil(model.moments.claimConnectedSheet(firstComputer: true, canTurnOnNotifications: true))
    }
}
