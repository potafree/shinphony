import Foundation
import XCTest
@testable import ShinNotify

final class NotificationDaemonStoreTests: XCTestCase {
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "mg1.daemon.\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// U22: the Flutter app writes `flutter.notification.daemon.<host>`.
    func testTheDaemonRegistryUsesTheFlutterKeyNames() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let binary = String(repeating: "a", count: 64)
        let store = UserDefaultsNotificationDaemonStore(defaults: defaults)
        let registry = NotificationDaemonRegistry(store: store)

        await registry.save(host: "example-host", binary: binary, profile: "phone")
        XCTAssertNotNil(defaults.string(forKey: "flutter.notification.daemon.example-host"))
        XCTAssertNil(defaults.string(forKey: "notification.daemon.example-host"))
        let hosts = await registry.storedHosts()
        XCTAssertEqual(hosts, ["example-host"])

        let reread = NotificationDaemonRegistry(store: store)
        let entry = await reread.read(host: "example-host")
        XCTAssertEqual(entry?.binary, binary)

        await registry.remove(host: "example-host")
        XCTAssertNil(defaults.string(forKey: "flutter.notification.daemon.example-host"))
        let removed = await registry.storedHosts()
        XCTAssertEqual(removed, [])
    }

    func testAFlutterWrittenEntryIsReadBack() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let binary = String(repeating: "b", count: 64)
        defaults.set(
            #"{"binary":"\#(binary)","profile":"phone","platform":"posix"}"#,
            forKey: "flutter.notification.daemon.example-two")
        let registry = NotificationDaemonRegistry(store: UserDefaultsNotificationDaemonStore(defaults: defaults))

        let entry = await registry.read(host: "example-two")
        XCTAssertEqual(entry?.binary, binary)
        XCTAssertEqual(entry?.platform, "posix")
        let hosts = await registry.storedHosts()
        XCTAssertEqual(hosts, ["example-two"])
    }
}
