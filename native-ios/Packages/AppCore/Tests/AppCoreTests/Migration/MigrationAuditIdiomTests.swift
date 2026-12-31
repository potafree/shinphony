import AppCore
import XCTest

final class MigrationAuditIdiomTests: XCTestCase {
    /// P1-1: Migration recovery default messages must not hardcode "this iPhone" outside phone idiom.
    func testP1_1_MigrationRecoveryDefaultMessagesDoNotHardcodeIPhoneOutsidePhone() {
        let deviceKeyMessage = MigrationRecoveryItem.Kind.deviceKeyNeedsPairing.defaultMessage
        let notifyMessage = MigrationRecoveryItem.Kind.notificationsNeedSetup.defaultMessage
        XCTAssertFalse(
            deviceKeyMessage.contains("this iPhone"),
            "deviceKeyNeedsPairing defaultMessage must not hardcode 'this iPhone': \(deviceKeyMessage)")
        XCTAssertFalse(
            notifyMessage.contains("this iPhone"),
            "notificationsNeedSetup defaultMessage must not hardcode 'this iPhone': \(notifyMessage)")
        XCTAssertEqual(
            MigrationRecoveryItem.Kind.deviceKeyNeedsPairing.defaultMessage(deviceName: "iPad"),
            "The device key on this iPad could not be read. Pair this computer again from its page.")
        XCTAssertEqual(
            MigrationRecoveryItem.Kind.notificationsNeedSetup.defaultMessage(deviceName: "iPad"),
            "Saved notification credentials could not be read. Set up notifications for this iPad again.")
        XCTAssertEqual(
            MigrationRecoveryItem.Kind.deviceKeyNeedsPairing.defaultMessage(deviceName: "iPhone"),
            "The device key on this iPhone could not be read. Pair this computer again from its page.")
    }
}
