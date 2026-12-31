import Foundation
@testable import ShinAuth
import ShinAuthTesting
import ShinKit
import ShinKitTesting
import XCTest

/// AU-1 (1)(2): the app's protected-data notifications and lifecycle reach the device-key store, the protected
/// password store and the Face ID gate, in order.
final class DeviceLockRelayTests: XCTestCase {
    private static let willLock = Notification.Name("test.protectedDataWillBecomeUnavailable")
    private static let didUnlock = Notification.Name("test.protectedDataDidBecomeAvailable")
    private static let passwordKey = ProtectedPasswordKey(
        id: "pw-bio:12345678-1234-1234-1234-123456789abc", binding: String(repeating: "ab", count: 32))!

    /// Collects what the relay has finished handing to every follower.
    private final class Handled: @unchecked Sendable {
        let stream: AsyncStream<DeviceLockRelay.Event>
        let continuation: AsyncStream<DeviceLockRelay.Event>.Continuation
        private var iterator: AsyncStream<DeviceLockRelay.Event>.Iterator

        init() {
            (stream, continuation) = AsyncStream.makeStream(of: DeviceLockRelay.Event.self)
            iterator = stream.makeAsyncIterator()
        }

        func until(_ event: DeviceLockRelay.Event) async {
            while let next = await iterator.next() {
                if next == event { return }
            }
        }
    }

    func testLockThenProtectedDataAvailableSignsAndReadsAgain() async throws {
        let center = NotificationCenter()
        let lifecycle = ManualLifecyclePhaseSource(.active)
        let script = BiometricScript([.confirm])
        let keys = await SecureEnclaveDeviceKeyStore.make(
            backend: SoftwareDeviceKeyBackend(), lifecycle: lifecycle, clock: ManualClock(),
            makeContext: { script.makeContext() })
        let passwordScript = PasswordScript()
        let passwords = await KeychainProtectedPasswordStore.make(
            lifecycle: lifecycle, clock: ManualClock(), makeContext: { passwordScript.makeContext() },
            deleteItem: { try passwordScript.delete(id: $0, binding: $1) })
        let id = DeviceKeyID.generate()
        _ = await keys.create(id, biometry: true)
        _ = await passwords.save("hunter2", for: Self.passwordKey)
        let handled = Handled()
        let relay = DeviceLockRelay(
            center: center, willLock: Self.willLock, didUnlock: Self.didUnlock, lifecycle: nil,
            followers: [keys, passwords], handled: { handled.continuation.yield($0) })

        center.post(name: Self.willLock, object: nil)
        await handled.until(.locked)
        let whileLocked = await keys.sign(id, data: Data([1]))
        XCTAssertNil(whileLocked.value, "locked: no signature")
        let readLocked = await passwords.read(Self.passwordKey)
        XCTAssertNil(readLocked.value, "locked: no password")

        center.post(name: Self.didUnlock, object: nil)
        await handled.until(.unlocked)
        let signed = await keys.sign(id, data: Data([2]))
        XCTAssertNotNil(signed.value, "unlocked: \(signed)")
        let read = await passwords.read(Self.passwordKey)
        XCTAssertEqual(read, .success("hunter2"))
        withExtendedLifetime(relay) {}
    }

    private func openGate(_ lifecycle: ManualLifecyclePhaseSource, handled: Handled)
        async -> (GateRig, DeviceLockRelay, NotificationCenter) {
        let rig = GateRig(stored: .ok(StoredBiometricValues(enabled: true, policy: .oncePerUnlock)))
        let center = NotificationCenter()
        let relay = DeviceLockRelay(
            center: center, willLock: Self.willLock, didUnlock: Self.didUnlock, lifecycle: lifecycle,
            followers: [rig.gate], handled: { handled.continuation.yield($0) })
        await handled.until(.phase(.active))
        let first = await rig.gate.unlockForKey("k")
        XCTAssertEqual(first, .confirmed)
        return (rig, relay, center)
    }

    func testGateWindowClosesOnLock() async {
        let handled = Handled()
        let (rig, relay, center) = await openGate(ManualLifecyclePhaseSource(.active), handled: handled)

        center.post(name: Self.willLock, object: nil)
        await handled.until(.locked)

        let open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        let again = await rig.gate.unlockForKey("k")
        XCTAssertEqual(again, .confirmed)
        withExtendedLifetime(relay) {}
    }

    func testGateWindowClosesAfterBackgroundLongerThanTheTimeout() async {
        let handled = Handled()
        let lifecycle = ManualLifecyclePhaseSource(.active)
        let (rig, relay, _) = await openGate(lifecycle, handled: handled)

        lifecycle.set(.background)
        await handled.until(.phase(.background))
        rig.advance(minutes: 16)
        lifecycle.set(.active)
        await handled.until(.phase(.active))

        let open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        withExtendedLifetime(relay) {}
    }

    func testShortBackgroundTripKeepsTheGateWindow() async {
        let handled = Handled()
        let lifecycle = ManualLifecyclePhaseSource(.active)
        let (rig, relay, _) = await openGate(lifecycle, handled: handled)

        lifecycle.set(.background)
        await handled.until(.phase(.background))
        rig.advance(minutes: 5)
        lifecycle.set(.active)
        await handled.until(.phase(.active))

        let open = await rig.gate.hasOpenWindow()
        XCTAssertTrue(open)
        withExtendedLifetime(relay) {}
    }
}
