import ShinAuth
import ShinKit
import ShinKitTesting
import ShinStore
import XCTest

final class DefaultsBiometricSettingsTests: XCTestCase {
    private static let names = (
        enabled: "flutter.security.biometricKeys",
        policy: "flutter.security.biometricKeys.policy",
        window: "flutter.security.biometricKeys.windowMinutes",
        keepOpen: "flutter.security.biometricKeys.keepOpenHours",
        alwaysAsk: "flutter.security.biometricKeys.alwaysAsk"
    )

    private func make(_ values: [String: DefaultsValue] = [:]) -> (DefaultsBiometricSettings, InMemoryDefaultsBackend) {
        let backend = InMemoryDefaultsBackend(values: values)
        return (DefaultsBiometricSettings(store: DefaultsStore(backend: backend)), backend)
    }

    func testNothingStoredReadsAsAbsent() async {
        let (settings, _) = make()
        let loaded = await settings.load()
        XCTAssertEqual(loaded, .absent)
    }

    func testStoredFlutterValuesReadBack() async {
        let (settings, _) = make([
            Self.names.enabled: .bool(true), Self.names.policy: .string("keepWhileOpen"),
            Self.names.window: .int(5), Self.names.keepOpen: .int(8), Self.names.alwaysAsk: .stringList(["key-a"]),
        ])
        let loaded = await settings.load()
        XCTAssertEqual(loaded, .ok(StoredBiometricValues(enabled: true, policy: .keepWhileOpen, windowMinutes: 5,
                                                         keepOpenHours: 8, alwaysAsk: ["key-a"])))
    }

    func testUnreadableValueFallsToTheStrictestLevelWithOneNotice() async {
        let (settings, _) = make([
            Self.names.enabled: .bool(true), Self.names.policy: .int(2), Self.names.alwaysAsk: .stringList(["key-a"]),
        ])
        let loaded = await settings.load()
        XCTAssertEqual(loaded, .unreadable(alwaysAsk: ["key-a"]))

        let gate = BiometricGate(settings: settings, authenticator: ScriptedAuthenticator(answers: [], fallback: .unlocked),
                                 deviceKeys: RecordingDeviceKeys(), clock: ManualClock(), trace: RecordingTraceSink(),
                                 available: true, promptText: { "prompt.\($0)" })
        let current = await gate.currentSettings()
        XCTAssertEqual(current, .strictest(alwaysAsk: ["key-a"]))
        let first = await gate.takeNotice()
        let second = await gate.takeNotice()
        XCTAssertEqual(first, .resetToStrictest)
        XCTAssertNil(second)
    }

    func testSaveWritesTheFlutterKeysAndReadsBack() async {
        let (settings, backend) = make()
        let values = StoredBiometricValues(enabled: true, policy: .everyConnection, windowMinutes: 60,
                                           keepOpenHours: 1, alwaysAsk: ["key-b", "key-a"])
        let saved = await settings.save(values)
        XCTAssertTrue(saved)
        let stored = await backend.snapshot()
        XCTAssertEqual(stored[Self.names.enabled], .bool(true))
        XCTAssertEqual(stored[Self.names.policy], .string("everyConnection"))
        XCTAssertEqual(stored[Self.names.window], .int(60))
        XCTAssertEqual(stored[Self.names.keepOpen], .int(1))
        XCTAssertEqual(stored[Self.names.alwaysAsk], .stringList(["key-b", "key-a"]))
        let loaded = await settings.load()
        XCTAssertEqual(loaded, .ok(values))
    }

    func testSaveNeverReplacesAnUnreadableValue() async {
        let (settings, backend) = make([Self.names.policy: .int(2)])
        let saved = await settings.save(StoredBiometricValues(enabled: true, policy: .oncePerUnlock))
        XCTAssertFalse(saved)
        let stored = await backend.snapshot()
        XCTAssertEqual(stored[Self.names.policy], .int(2))
    }
}
