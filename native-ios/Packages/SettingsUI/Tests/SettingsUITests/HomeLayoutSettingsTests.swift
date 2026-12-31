import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import SettingsUI

/// R2a (#670): Settings › Home layout, Cards (default) or List, stored as `shinphony.homeLayout.v1`.
@MainActor
final class HomeLayoutSettingsTests: XCTestCase {
    func testKeyNameAndGroup() {
        XCTAssertEqual(DefaultsKeys.homeLayout.name, "shinphony.homeLayout.v1")
        XCTAssertNotNil(DefaultsCatalog.entry(forStoredName: "flutter.shinphony.homeLayout.v1"))
    }

    func testAbsentKeyReadsAsCardsAndListPersists() async {
        let backend = InMemoryDefaultsBackend()
        let store = DefaultsHomeLayoutStore(store: DefaultsStore(backend: backend))
        let absent = await store.loadHomeLayout()
        XCTAssertEqual(absent, .cards)
        await store.saveHomeLayout(.list)
        let again = await DefaultsHomeLayoutStore(store: DefaultsStore(backend: backend)).loadHomeLayout()
        XCTAssertEqual(again, .list)
        let stored = await backend.value(forKey: "flutter.shinphony.homeLayout.v1")
        XCTAssertEqual(stored, .string("list"))
    }

    func testGarbageReadsAsCards() async {
        let backend = InMemoryDefaultsBackend(values: ["flutter.shinphony.homeLayout.v1": .string("grid")])
        let layout = await DefaultsHomeLayoutStore(store: DefaultsStore(backend: backend)).loadHomeLayout()
        XCTAssertEqual(layout, .cards)
    }

    func testModelNotifiesOncePerChangeAndPersists() async {
        let backend = InMemoryDefaultsBackend()
        var changes: [HomeLayout] = []
        let model = HomeLayoutSettingsModel(store: DefaultsHomeLayoutStore(store: DefaultsStore(backend: backend))) { changes.append($0) }
        await model.load()
        XCTAssertEqual(model.current, .cards)
        XCTAssertFalse(model.select(.cards))
        XCTAssertTrue(model.select(.list))
        await model.flush()
        XCTAssertEqual(changes, [.list])
        let reread = await DefaultsHomeLayoutStore(store: DefaultsStore(backend: backend)).loadHomeLayout()
        XCTAssertEqual(reread, .list)
    }
}
