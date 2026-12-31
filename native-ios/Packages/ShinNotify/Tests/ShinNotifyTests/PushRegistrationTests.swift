import Foundation
import ShinModels
import XCTest
@testable import ShinNotify

/// A fake UNUserNotificationCenter + UIApplication.
final class FakePushPlatform: PushPlatform, @unchecked Sendable {
    let state: Locked<(authorization: PushAuthorization, grant: Bool, fail: Bool, registerCalls: Int)>

    init(authorization: PushAuthorization = .notDetermined, grant: Bool = true, fail: Bool = false) {
        state = Locked((authorization, grant, fail, 0))
    }

    func authorization() async -> PushAuthorization { state.value.authorization }

    func requestAuthorization() async throws -> Bool {
        if state.value.fail { throw NSError(domain: "UNErrorDomain", code: 1) }
        let granted = state.value.grant
        if granted { state.mutate { $0.authorization = .authorized } }
        return granted
    }

    func registerForRemoteNotifications() async { state.mutate { $0.registerCalls += 1 } }
}

/// Port of the registration half of flutter_test/task_push_test.dart, plus the token callbacks.
final class PushRegistrationTests: XCTestCase {
    func testDesktopUnsupportedIsSafe() async throws {
        let registration = PushRegistration(platform: nil)
        let status = await registration.status()
        XCTAssertEqual(status.authorization, .unsupported)
        XCTAssertFalse(status.registered)
        let requested = try await registration.requestRegistration()
        XCTAssertFalse(requested)
    }

    func testPermissionDoesNotMeanRegistered() async throws {
        let platform = FakePushPlatform()
        let registration = PushRegistration(platform: platform)
        let requested = try await registration.requestRegistration()
        XCTAssertTrue(requested)
        XCTAssertEqual(platform.state.value.registerCalls, 1)
        let status = await registration.status()
        XCTAssertEqual(status.authorization, .authorized)
        XCTAssertFalse(status.registered)
    }

    func testRegistrationFailureClearsReadiness() async {
        let registration = PushRegistration(platform: FakePushPlatform(authorization: .authorized))
        await registration.didRegister(deviceToken: Data(repeating: 0xab, count: 32))
        var status = await registration.status()
        XCTAssertTrue(status.registered)
        await registration.didFailToRegister()
        status = await registration.status()
        XCTAssertEqual(status.authorization, .authorized)
        XCTAssertEqual(status.registrationError, "registration_failed")
        XCTAssertNil(status.deviceToken)
        XCTAssertFalse(status.registered)
    }

    func testRegisteredTokenIsReturnedOnlyToCaller() async {
        let registration = PushRegistration(platform: FakePushPlatform(authorization: .authorized))
        await registration.didRegister(deviceToken: Data([0x00, 0x0f, 0xa0, 0xff]))
        let status = await registration.status()
        XCTAssertTrue(status.registered)
        XCTAssertEqual(status.deviceToken, "000fa0ff")
        var dumped = ""
        dump(status, to: &dumped)
        for text in [String(describing: status), String(reflecting: status), dumped] {
            XCTAssertFalse(text.contains("000fa0ff"), text)
        }
    }

    func testNativeErrorsRemainVisibleToTheSettingsUI() async {
        let registration = PushRegistration(platform: FakePushPlatform(fail: true))
        await assertThrows({ _ = try await registration.requestRegistration() }) {
            ($0 as? PushRegistrationError) == .permissionFailed
        }
    }

    func testTokenIsLowercaseHexTwoDigitsPerByteAsInFlutter() {
        XCTAssertEqual(APNsToken.hex(Data([0x00, 0x01, 0x0a, 0xab, 0xff])), "00010aabff")
        XCTAssertEqual(APNsToken.hex(Data(repeating: 0xcd, count: 32)), String.times("c", 0) + String(repeating: "cd", count: 32))
        XCTAssertEqual(APNsToken.hex(Data()), "")
    }

    func testTokenChangeTriggersReRegistration() async throws {
        let store = MemoryNotificationStore()
        store.value = String.times("o", 43)
        let calls = Locked<[String]>([])
        let client = TaskNotificationClient(
            lane: .sandbox, freeTier: true, hasPro: { false }, purchaseProof: { "" }, store: store,
            transport: ClosureTransport { request in
                guard case let .string(token)? = request.body?["deviceToken"] else { return [:] }
                calls.mutate { $0.append("\(request.method) \(request.path) \(token.prefix(4))") }
                return [:]
            }
        )
        let registration = PushRegistration(platform: FakePushPlatform(authorization: .authorized)) { token in
            _ = try? await client.refreshToken(token)
        }
        await registration.didRegister(deviceToken: Data(repeating: 0xaa, count: 32))
        await registration.didRegister(deviceToken: Data(repeating: 0xaa, count: 32))
        await registration.didRegister(deviceToken: Data(repeating: 0xbb, count: 32))
        XCTAssertEqual(calls.value, ["PUT /v1/device aaaa", "PUT /v1/device bbbb"])

        store.value = nil
        await registration.didRegister(deviceToken: Data(repeating: 0xcc, count: 32))
        XCTAssertEqual(calls.value.count, 2)
        let refreshed = try await client.refreshToken(String(repeating: "dd", count: 32))
        XCTAssertFalse(refreshed)
    }
}
