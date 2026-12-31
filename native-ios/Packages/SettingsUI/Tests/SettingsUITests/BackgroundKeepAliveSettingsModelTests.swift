import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import SettingsUI

@MainActor
final class BackgroundKeepAliveSettingsModelTests: XCTestCase {
    private func makeModel(_ backend: InMemoryDefaultsBackend) -> BackgroundKeepAliveSettingsModel {
        BackgroundKeepAliveSettingsModel(
            store: DefaultsBackgroundKeepAliveStore(store: DefaultsStore(backend: backend)))
    }

    func testAbsentStoreLoadsTheDefaults() async {
        let model = makeModel(InMemoryDefaultsBackend())
        await model.load()
        XCTAssertEqual(model.current, BackgroundKeepAliveSettings())
        XCTAssertEqual(model.current.strategy, .readAndBuffer)
        XCTAssertEqual(model.current.scope, .mostRecent)
        XCTAssertFalse(model.current.notificationsEnabled)
        XCTAssertTrue(model.current.reconnectOnReturn)
    }

    func testScopeSelectionPersistsAndReloads() async {
        let backend = InMemoryDefaultsBackend()
        let model = makeModel(backend)
        await model.load()
        XCTAssertTrue(model.setScope(.all))
        await model.flush()

        let reread = makeModel(backend)
        await reread.load()
        XCTAssertEqual(reread.current.scope, .all)
        XCTAssertEqual(DefaultsBackgroundKeepAliveStore.key.name, "shinphony.backgroundKeepAliveSettings.v1")
    }

    func testStrategySelectionPersistsAndReloads() async {
        let backend = InMemoryDefaultsBackend()
        let model = makeModel(backend)
        await model.load()
        XCTAssertTrue(model.setStrategy(.pauseReading))
        await model.flush()

        let reread = makeModel(backend)
        await reread.load()
        XCTAssertEqual(reread.current.strategy, .pauseReading)
    }

    func testSwitchesPersistAndReselectingIsANoop() async {
        let backend = InMemoryDefaultsBackend()
        let model = makeModel(backend)
        await model.load()
        XCTAssertTrue(model.setNotificationsEnabled(true))
        XCTAssertFalse(model.setNotificationsEnabled(true), "no change, no write")
        XCTAssertTrue(model.setReconnectOnReturn(false))
        await model.flush()

        let reread = makeModel(backend)
        await reread.load()
        XCTAssertTrue(reread.current.notificationsEnabled)
        XCTAssertFalse(reread.current.reconnectOnReturn)
    }

    func testObserverFiresOncePerActualChange() async {
        let model = makeModel(InMemoryDefaultsBackend())
        await model.load()
        var observed: [BackgroundKeepAliveScope] = []
        model.observe { observed.append($0.scope) }
        XCTAssertTrue(model.setScope(.pinned))
        XCTAssertFalse(model.setScope(.pinned))
        XCTAssertEqual(observed, [.pinned])
    }
}
