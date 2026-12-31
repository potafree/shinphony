import Foundation
@testable import ShinAuth
import ShinAuthTesting
import ShinKit
import ShinKitTesting
import XCTest

final class ProtectedPasswordStoreTests: XCTestCase {
    private static let key = ProtectedPasswordKey(id: "pw-bio:12345678-1234-1234-1234-123456789abc",
                                           binding: String(repeating: "ab", count: 32))!

    private func makeStore(_ script: PasswordScript) async -> KeychainProtectedPasswordStore<ScriptedPasswordContext> {
        await KeychainProtectedPasswordStore.make(
            lifecycle: ManualLifecyclePhaseSource(.active), clock: ManualClock(),
            makeContext: { script.makeContext() },
            deleteItem: { try script.delete(id: $0, binding: $1) })
    }

    func testSaveThenReadRoundTripsThroughTheGatedQuery() async {
        let key = Self.key
        let script = PasswordScript()
        let store = await makeStore(script)
        let saved = await store.save("hunter2", for: key)
        let read = await store.read(key)
        XCTAssertEqual(saved, .success(true))
        XCTAssertEqual(read, .success("hunter2"))
        XCTAssertEqual(script.events, ["save", "keychain_done", "read", "keychain_done"])
    }

    func testCancelDuringProtectedPasswordWriteIsReportedNotSwallowed() async {
        let key = Self.key
        let script = PasswordScript()
        let store = await makeStore(script)
        let (entered, enteredSignal) = AsyncStream.makeStream(of: Void.self)
        script.hold { enteredSignal.yield() }

        let saving = Task { await store.save("hunter2", for: key) }
        for await _ in entered { break }
        saving.cancel()
        let saved = await saving.value

        XCTAssertEqual(saved, .cancelled(reason: "caller_cancelled"))
        XCTAssertEqual(script.events, ["save"])
        let deleting = Task { await store.delete(key) }
        script.release()
        let deleted = await deleting.value
        XCTAssertEqual(deleted, .success(true))
        XCTAssertEqual(script.events, ["save", "keychain_done", "delete"])
        XCTAssertFalse(script.stored(id: key.id, binding: key.binding))
    }

    func testUserCancelIsCancelledNotFailed() async {
        let key = Self.key
        let script = PasswordScript([.cancel])
        let store = await makeStore(script)
        let read = await store.read(key)
        XCTAssertEqual(read, .cancelled(reason: "user_cancelled"))
        XCTAssertEqual(read.unlockOutcome, .cancelled)
    }

    func testBackgroundDuringReadInterrupts() async {
        let key = Self.key
        let script = PasswordScript()
        let store = await makeStore(script)
        _ = await store.save("hunter2", for: key)
        let (entered, enteredSignal) = AsyncStream.makeStream(of: Void.self)
        script.hold { enteredSignal.yield() }

        async let reading = store.read(key)
        for await _ in entered { break }
        await store.apply(.background)
        script.release()
        let read = await reading

        XCTAssertEqual(read, .interrupted(reason: "interrupted"))
    }

    func testMissingItemIsMissing() async {
        let key = Self.key
        let store = await makeStore(PasswordScript())
        let read = await store.read(key)
        XCTAssertEqual(read, .failed(AuthFailure(.missing, reason: "item_read", systemCode: Int(errSecItemNotFound))))
    }

    func testKeyRejectsMalformedIdentifiers() {
        let key = Self.key
        XCTAssertNil(ProtectedPasswordKey(id: "se-p256:12345678-1234-1234-1234-123456789abc", binding: key.binding))
        XCTAssertNil(ProtectedPasswordKey(id: key.id, binding: "ABC"))
    }
}
