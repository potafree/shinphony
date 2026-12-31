import ShinAuth
import XCTest
@testable import SettingsUI

/// AU-1 (5): any change that keeps a key unlocked for longer needs a successful Face ID; a failed one changes nothing.
@MainActor
final class SecurityLooseningTests: XCTestCase {
    private func loaded(_ values: StoredBiometricValues, allow: BoolBox, asked: Counter)
        async -> (SecuritySettingsModel, MemoryBiometricStore) {
        let store = MemoryBiometricStore(.ok(values))
        let model = SecuritySettingsModel(store: store, confirm: { asked.value += 1; return allow.value })
        await model.load()
        return (model, store)
    }

    func testEveryConnectionToOncePerUnlockNeedsFaceID() async {
        let allow = BoolBox()
        let asked = Counter()
        let (model, store) = await loaded(StoredBiometricValues(enabled: true, policy: .everyConnection),
                                          allow: allow, asked: asked)
        let refused = await model.setPolicy(.oncePerUnlock)
        XCTAssertFalse(refused)
        XCTAssertEqual(model.settings.policy, .everyConnection)
        XCTAssertEqual(store.saves.count, 0)
        XCTAssertEqual(asked.value, 1)
        allow.value = true
        let accepted = await model.setPolicy(.oncePerUnlock)
        XCTAssertTrue(accepted)
        XCTAssertEqual(model.settings.policy, .oncePerUnlock)
        XCTAssertEqual(store.saves.last?.policy, .oncePerUnlock)
        XCTAssertEqual(asked.value, 2)
    }

    func testLongerTimeoutNeedsFaceIDShorterDoesNot() async {
        let allow = BoolBox()
        let asked = Counter()
        let (model, store) = await loaded(
            StoredBiometricValues(enabled: true, policy: .oncePerUnlock, windowMinutes: 15), allow: allow, asked: asked)
        let refused = await model.setWindowMinutes(60)
        XCTAssertFalse(refused)
        XCTAssertEqual(model.settings.windowMinutes, 15)
        XCTAssertEqual(store.saves.count, 0)
        let shorter = await model.setWindowMinutes(5)
        XCTAssertTrue(shorter)
        XCTAssertEqual(model.settings.windowMinutes, 5)
        XCTAssertEqual(asked.value, 1, "a stricter timeout does not ask")
    }

    func testLongerKeepUnlockedNeedsFaceID() async {
        let allow = BoolBox()
        let asked = Counter()
        let (model, store) = await loaded(
            StoredBiometricValues(enabled: true, policy: .keepWhileOpen, keepOpenHours: 1), allow: allow, asked: asked)
        let refused = await model.setKeepOpenHours(8)
        XCTAssertFalse(refused)
        XCTAssertEqual(model.settings.keepOpenHours, 1)
        XCTAssertEqual(store.saves.count, 0)
        allow.value = true
        let accepted = await model.setKeepOpenHours(8)
        XCTAssertTrue(accepted)
        XCTAssertEqual(model.settings.keepOpenHours, 8)
        XCTAssertEqual(asked.value, 2)
    }

    func testStricterPolicyDoesNotAsk() async {
        let allow = BoolBox()
        let asked = Counter()
        let (model, _) = await loaded(StoredBiometricValues(enabled: true, policy: .keepWhileOpen),
                                      allow: allow, asked: asked)
        let toOnce = await model.setPolicy(.oncePerUnlock)
        let toEvery = await model.setPolicy(.everyConnection)
        XCTAssertTrue(toOnce)
        XCTAssertTrue(toEvery)
        XCTAssertEqual(asked.value, 0)
    }
}
