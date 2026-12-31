import Foundation
import ShinStore
import XCTest
@testable import SettingsUI

@MainActor
final class TerminalFrameRateSettingsModelTests: XCTestCase {
    private func makeModel(_ backend: InMemoryDefaultsBackend) -> TerminalFrameRateSettingsModel {
        TerminalFrameRateSettingsModel(store: DefaultsTerminalFrameRateStore(store: DefaultsStore(backend: backend)))
    }

    func testAbsentStoreLoadsAuto() async {
        let model = makeModel(InMemoryDefaultsBackend())
        await model.load()
        XCTAssertEqual(model.current, .auto)
        XCTAssertEqual(model.current.label, "Auto")
    }

    func testChoicesAreAuto60_120_30() {
        XCTAssertEqual(TerminalFrameRateSetting.allCases.map(\.label), ["Auto", "60", "120", "30"])
        XCTAssertEqual(TerminalFrameRateSetting.allCases.map(\.rawValue), ["auto", "60", "120", "30"])
    }

    func testSelectionPersistsTheRawValueAndReloads() async {
        let backend = InMemoryDefaultsBackend()
        let model = makeModel(backend)
        await model.load()
        XCTAssertTrue(model.select(.fps120))
        await model.flush()

        let stored = await DefaultsStore(backend: backend).read(DefaultsTerminalFrameRateStore.key)
        XCTAssertEqual(stored.value, "120")
        XCTAssertEqual(DefaultsTerminalFrameRateStore.key.name, "shinphony.terminalFrameRate.v1")

        let reread = makeModel(backend)
        await reread.load()
        XCTAssertEqual(reread.current, .fps120)
    }

    func testReselectingIsANoop() async {
        let model = makeModel(InMemoryDefaultsBackend())
        await model.load()
        XCTAssertFalse(model.select(.auto), "already Auto")
        XCTAssertTrue(model.select(.fps30))
        XCTAssertFalse(model.select(.fps30))
    }
}
