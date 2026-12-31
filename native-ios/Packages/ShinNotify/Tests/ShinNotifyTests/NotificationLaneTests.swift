import Foundation
import ShinStore
import XCTest
@testable import ShinNotify

/// Lane choice (Astra 2026-12-11): an explicit Info.plist `ShinNotificationLane` wins and fails closed when unknown;
/// absent means DEBUG -> sandbox, any other build -> production. No receipt check.
final class NotificationLaneTests: XCTestCase {
    func testExplicitSandboxWinsInEveryBuild() throws {
        XCTAssertEqual(try NotificationLane.resolve(infoValue: "sandbox", isDebug: false), .sandbox)
        XCTAssertEqual(try NotificationLane.resolve(infoValue: "sandbox", isDebug: true), .sandbox)
    }

    func testExplicitTestflightWinsInEveryBuild() throws {
        XCTAssertEqual(try NotificationLane.resolve(infoValue: "testflight", isDebug: false), .testflight)
        XCTAssertEqual(try NotificationLane.resolve(infoValue: "testflight", isDebug: true), .testflight)
    }

    func testExplicitProductionWinsInEveryBuild() throws {
        XCTAssertEqual(try NotificationLane.resolve(infoValue: "production", isDebug: false), .production)
        XCTAssertEqual(try NotificationLane.resolve(infoValue: "production", isDebug: true), .production)
    }

    func testUnknownExplicitValueFailsClosed() {
        for value: Any in ["Production", "other", " testflight", 1, true] {
            for debug in [false, true] {
                XCTAssertThrowsError(try NotificationLane.resolve(infoValue: value, isDebug: debug), "\(value)") {
                    XCTAssertEqual($0 as? NotificationLaneError, .unknown)
                }
            }
        }
    }

    func testAbsentValueInADebugBuildIsSandbox() throws {
        XCTAssertEqual(try NotificationLane.resolve(infoValue: nil, isDebug: true), .sandbox)
        XCTAssertEqual(try NotificationLane.resolve(infoValue: "", isDebug: true), .sandbox)
    }

    func testAbsentValueInAReleaseBuildIsProduction() throws {
        XCTAssertEqual(try NotificationLane.resolve(infoValue: nil, isDebug: false), .production)
        XCTAssertEqual(try NotificationLane.resolve(infoValue: "", isDebug: false), .production)
    }

    func testCredentialStoreUsesK4OfItsLane() async throws {
        let backend = InMemoryKeychainBackend()
        let keychain = KeychainStore(backend: backend)
        let sandbox = KeychainNotificationCredentialStore(keychain: keychain, lane: .sandbox)
        let production = KeychainNotificationCredentialStore(keychain: keychain, lane: .production)
        try await sandbox.write("pending:owner")
        let sandboxValue = try await sandbox.read()
        let productionValue = try await production.read()
        XCTAssertEqual(sandboxValue, "pending:owner")
        XCTAssertNil(productionValue)
        let id = KeychainKeys.notificationOwner(lane: "sandbox").id
        XCTAssertEqual(id.account, "shinphony.taskNotifications.sandbox.owner.v1")
        let item = await backend.item(id)
        XCTAssertEqual(item?.accessibility, .whenUnlockedThisDeviceOnly)
        try await sandbox.delete()
        let deleted = try await sandbox.read()
        XCTAssertNil(deleted)
    }
}
