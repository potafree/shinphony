import Foundation
import XCTest
@testable import ShinStore

final class UserDefaultsBackendTests: XCTestCase {
    func testStoredShapesMapToTheFlutterPluginTypes() async throws {
        let suite = "shinstore-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("dark", forKey: "flutter.shinphony.appColorMode.v1")
        defaults.set(true, forKey: "flutter.security.biometricKeys")
        defaults.set(15, forKey: "flutter.security.biometricKeys.windowMinutes")
        defaults.set(18.0, forKey: "flutter.fontSize")
        defaults.set(["a", "b"], forKey: "flutter.security.deviceKeys.noFaceId")
        defaults.set(Data([1, 2]), forKey: "shinterm.serverProfiles.v1")

        let backend = UserDefaultsBackend(suiteName: suite)
        let color = await backend.value(forKey: "flutter.shinphony.appColorMode.v1")
        let enabled = await backend.value(forKey: "flutter.security.biometricKeys")
        let minutes = await backend.value(forKey: "flutter.security.biometricKeys.windowMinutes")
        let size = await backend.value(forKey: "flutter.fontSize")
        let list = await backend.value(forKey: "flutter.security.deviceKeys.noFaceId")
        let legacy = await backend.value(forKey: "shinterm.serverProfiles.v1")
        XCTAssertEqual(color, .string("dark"))
        XCTAssertEqual(enabled, .bool(true))
        XCTAssertEqual(minutes, .int(15))
        XCTAssertEqual(size, .double(18))
        XCTAssertEqual(list, .stringList(["a", "b"]))
        XCTAssertEqual(legacy, .data(Data([1, 2])))
    }

    func testWritesThroughTheStoreKeepTheFlutterPrefixAndType() async throws {
        let suite = "shinstore-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DefaultsStore(backend: UserDefaultsBackend(suiteName: suite))
        let receipt = await store.migrationRead().receipt
        try await store.write(["k1"], to: DefaultsKeys.deviceKeysWithoutFaceId, receipt: receipt)
        try await store.write(true, to: DefaultsKeys.biometricKeys, receipt: receipt)
        try await store.write(4, to: DefaultsKeys.biometricKeepOpenHours, receipt: receipt)
        XCTAssertEqual(defaults.stringArray(forKey: "flutter.security.deviceKeys.noFaceId"), ["k1"])
        XCTAssertEqual(defaults.object(forKey: "flutter.security.biometricKeys") as? Bool, true)
        XCTAssertEqual(defaults.object(forKey: "flutter.security.biometricKeys.keepOpenHours") as? Int, 4)
        try await store.remove(DefaultsKeys.biometricKeys, receipt: receipt)
        XCTAssertNil(defaults.object(forKey: "flutter.security.biometricKeys"))
    }
}
