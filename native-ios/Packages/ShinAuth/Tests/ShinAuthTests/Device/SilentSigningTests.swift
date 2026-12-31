import Foundation
@testable import ShinAuth
import ShinAuthTesting
import ShinKit
import ShinKitTesting
import XCTest

final class SilentSigningTests: XCTestCase {
    private let backend = SoftwareDeviceKeyBackend()
    private let clock = ManualClock()
    private let lifecycle = ManualLifecyclePhaseSource(.active)
    private var script = BiometricScript()

    private func makeStore() async -> SecureEnclaveDeviceKeyStore<ScriptedBiometricContext> {
        let script = script
        return await SecureEnclaveDeviceKeyStore.make(backend: backend, lifecycle: lifecycle, clock: clock,
                                                      makeContext: { script.makeContext() })
    }

    private func enrolled(biometry: Bool = true) async throws
        -> (SecureEnclaveDeviceKeyStore<ScriptedBiometricContext>, DeviceKeyID) {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        _ = try unwrap(await store.create(id, biometry: biometry))
        return (store, id)
    }

    func testWindowClosingBetweenCheckAndSigningShowsNothing() async throws {
        let (store, id) = try await enrolled()
        let open = await store.hasOpenWindow()
        XCTAssertTrue(open)
        await store.lockNow()
        let contexts = script.contextsMade
        let evaluations = script.evaluations

        let key = await store.signingKeyWithoutPrompt(id)

        XCTAssertTrue(DeviceKeyWindow.isClosed(key), "\(key)")
        XCTAssertEqual(script.evaluations, evaluations)
        XCTAssertEqual(script.contextsMade, contexts)
    }

    func testOpenWindowHandsOverTheKeyWithoutPrompt() async throws {
        let (store, id) = try await enrolled()
        clock.advance(by: .seconds(30))

        let key = try unwrap(await store.signingKeyWithoutPrompt(id))

        XCTAssertTrue(key.unlock.reused)
        XCTAssertEqual(key.unlock.ageSeconds ?? -1, 30, accuracy: 0.001)
        XCTAssertEqual(script.evaluations, 1)
    }

    func testExpiredWindowShowsNothing() async throws {
        let (store, id) = try await enrolled()
        await store.configure(UnlockWindow(seconds: 3600, maxAgeSeconds: 60, keepOpen: true))
        clock.advance(by: .seconds(61))

        let key = await store.signingKeyWithoutPrompt(id)

        XCTAssertTrue(DeviceKeyWindow.isClosed(key), "\(key)")
        XCTAssertEqual(script.evaluations, 1)
    }

    func testAlwaysAskKeyShowsNothingInsideTheWindow() async throws {
        let (store, id) = try await enrolled()
        await store.configure(UnlockWindow(seconds: 900, alwaysAsk: [id]))

        let key = await store.signingKeyWithoutPrompt(id)

        XCTAssertTrue(DeviceKeyWindow.isClosed(key), "\(key)")
        XCTAssertEqual(script.evaluations, 1)
    }

    func testEveryConnectionShowsNothing() async throws {
        let (store, id) = try await enrolled()
        await store.configure(UnlockWindow(seconds: 0))

        let key = await store.signingKeyWithoutPrompt(id)

        XCTAssertTrue(DeviceKeyWindow.isClosed(key), "\(key)")
        XCTAssertEqual(script.evaluations, 1)
    }

    func testKeyWithoutBiometryHandsOverAfterLock() async throws {
        let (store, id) = try await enrolled(biometry: false)
        await store.lockNow()
        let evaluations = script.evaluations

        let key = try unwrap(await store.signingKeyWithoutPrompt(id))

        XCTAssertEqual(key.unlock, .withoutBiometry)
        XCTAssertEqual(script.evaluations, evaluations)
    }
}
