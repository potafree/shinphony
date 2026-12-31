import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import ShinExtensions

/// The app's preferences adapter writes the Flutter build's own keys (`flutter.` + the Dart name, data_migration
/// §5 U20/U21), so a record written by either build reads in the other.
final class DefaultsPreferencesTests: XCTestCase {
    func testTheAdapterReadsAndWritesTheFlutterKeys() async throws {
        let backend = InMemoryDefaultsBackend(values: [
            "flutter.liveActivity.followed": .string("{\"hostId\":\"host\",\"appBuild\":\"151\"}"),
            "flutter.liveActivity.auto.host": .bool(true),
        ])
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        let prefs = DefaultsExtensionPreferences(store: store, receipt: receipt)
        let followed = try await prefs.followedRecord()
        let decoded = try JSONSerialization.jsonObject(with: Data((followed ?? "").utf8)) as? [String: String]
        XCTAssertEqual(decoded, ["hostId": "host", "appBuild": "151"])
        let auto = try await prefs.bool(LiveActivityKeys.auto("host"))
        XCTAssertEqual(auto, true)
        try await prefs.set(String(repeating: "b", count: 64), for: LiveActivityKeys.sentToken)
        try await prefs.set(true, for: PrivateNotifications.linesKey)
        try await prefs.set(true, for: PrivateNotifications.appliedKey("host"))
        try await prefs.remove(LiveActivityKeys.followed)
        let stored = await backend.snapshot()
        XCTAssertEqual(stored["flutter.liveActivity.autoStartToken"], .string(String(repeating: "b", count: 64)))
        XCTAssertEqual(stored["flutter.shinphony.liveActivityLines.v1"], .bool(true))
        XCTAssertEqual(stored["flutter.shinphony.liveActivityLines.applied.host"], .bool(true))
        XCTAssertNil(stored["flutter.liveActivity.followed"])
        do {
            try await prefs.set("x", for: "some.other.key")
            XCTFail("an unknown key is refused")
        } catch {}
    }
}
