import Foundation
import XCTest
@testable import ShinStore

final class KeyBarPinnedActionsStoreTests: XCTestCase {
    func testPinnedActionsKeyStoredUnderFlutterNamespaceAndCatalogued() async throws {
        XCTAssertEqual(DefaultsKeys.terminalPinnedActions.storedName, "flutter.shinphony.terminalPinnedActions.v1")
        XCTAssertEqual(DefaultsKeys.terminalPinnedActions.group, .u14)
        XCTAssertNotNil(DefaultsCatalog.entry(forStoredName: "flutter.shinphony.terminalPinnedActions.v1"))

        let backend = InMemoryDefaultsBackend()
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        try await store.write(["attach", "voice", "enter"], to: DefaultsKeys.terminalPinnedActions, receipt: receipt)
        let raw = await backend.snapshot()
        XCTAssertEqual(raw["flutter.shinphony.terminalPinnedActions.v1"], .stringList(["attach", "voice", "enter"]))
        XCTAssertNil(raw["shinphony.terminalPinnedActions.v1"], "no unprefixed key")
        guard case let .ok(readBack) = await store.read(DefaultsKeys.terminalPinnedActions) else {
            return XCTFail("expected ok readBack")
        }
        XCTAssertEqual(readBack, ["attach", "voice", "enter"])
    }

    func testEmptyPinnedListAndUserDefaultsSuiteRoundTrip() async throws {
        let suite = "shinstore-keybar-pinned-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = DefaultsStore(backend: UserDefaultsBackend(suiteName: suite))
        let receipt = await store.migrationRead().receipt
        try await store.write([], to: DefaultsKeys.terminalPinnedActions, receipt: receipt)
        XCTAssertEqual(defaults.stringArray(forKey: "flutter.shinphony.terminalPinnedActions.v1"), [])
        XCTAssertNil(defaults.object(forKey: "shinphony.terminalPinnedActions.v1"))
        guard case let .ok(empty) = await store.read(DefaultsKeys.terminalPinnedActions) else {
            return XCTFail("expected ok empty list")
        }
        XCTAssertEqual(empty, [])
    }
}
