import Foundation
import ShinStore
import XCTest
@testable import SettingsUI

@MainActor
final class NotificationPreviewSettingsModelTests: XCTestCase {
    private func makeModel(_ backend: InMemoryKeychainBackend) -> NotificationPreviewSettingsModel {
        NotificationPreviewSettingsModel(
            store: KeychainNotificationPreviewStore(store: KeychainStore(backend: backend)))
    }

    func testAbsentKeychainLoadsFullAndLevelsMatchTheStoredValues() async {
        let model = makeModel(InMemoryKeychainBackend())
        await model.load()
        XCTAssertEqual(model.current, .full)
        XCTAssertEqual(NotificationPreviewLevel.allCases.map(\.label), ["Full", "Title", "None"])
        XCTAssertEqual(NotificationPreviewLevel.allCases.map(\.storageValue), ["full", "title", "none"])
    }

    func testSelectionPersistsAndReloads() async {
        let backend = InMemoryKeychainBackend()
        let model = makeModel(backend)
        await model.load()
        XCTAssertTrue(model.select(.none))
        await model.flush()

        let reread = makeModel(backend)
        await reread.load()
        XCTAssertEqual(reread.current, .none)
    }

    func testReselectingTheSameLevelIsANoop() async {
        let backend = InMemoryKeychainBackend()
        let model = makeModel(backend)
        await model.load()
        XCTAssertFalse(model.select(.full), "already Full")
        XCTAssertTrue(model.select(.title))
        XCTAssertFalse(model.select(.title))
        await model.flush()
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 1, "one write for the single real change")
    }

    func testUnknownStoredLevelReadsAsFull() async {
        let store = KeychainStore(backend: InMemoryKeychainBackend())
        let model = NotificationPreviewSettingsModel(store: KeychainNotificationPreviewStore(store: store))
        await model.load()
        XCTAssertEqual(model.current, .full)
    }
}
