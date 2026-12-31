import Foundation
import Security
@testable import ShinAuth
@testable import ShinAuthShared
import ShinAuthTesting
import ShinKit
import ShinKitTesting
import XCTest

/// #723: Face ID is optional and off by default. New device keys and saved passwords carry no biometry flag unless
/// the person turned Face ID on; a stored choice is kept as it is.
final class FaceIDDefaultOffTests: XCTestCase {
    private static let binding = String(repeating: "ab", count: 32)
    private static let slot = "pw-bio:00000000-0000-0000-0000-0000000000aa"

    func testFreshSettingsAreOff() async {
        XCTAssertFalse(BiometricSettings().enabled)
        XCTAssertFalse(BiometricSettings(stored: StoredBiometricValues()).enabled, "a missing value means off")
        let rig = GateRig()
        let enabled = await rig.gate.currentSettings().enabled
        XCTAssertFalse(enabled)
        let unlock = await rig.gate.unlockForKey("imported-a")
        XCTAssertEqual(unlock, .notNeeded)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
    }

    func testStoredOnSurvivesAndMigratedKeepUnlockedMapsUnchanged() async {
        let migrated = StoredBiometricValues(enabled: true, policy: .keepWhileOpen, keepOpenHours: 4)
        let rig = GateRig(stored: .ok(migrated))
        let settings = await rig.gate.currentSettings()
        XCTAssertTrue(settings.enabled, "a stored on is never reset to the new default")
        XCTAssertEqual(settings.policy, .keepWhileOpen)
        XCTAssertEqual(settings.keepOpenHours, 4)
        let saves = await rig.settings.saves
        XCTAssertEqual(saves, 0, "loading writes nothing")
    }

    func testNewDeviceKeyAccessControlHasNoBiometryFlag() {
        XCTAssertEqual(HardwareSshKeychain.accessFlags(biometry: false), [.privateKeyUsage])
        XCTAssertEqual(HardwareSshKeychain.accessFlags(biometry: true), [.privateKeyUsage, .biometryCurrentSet])
        XCTAssertTrue(CFEqual(HardwareSshKeychain.keyAccessibility, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly))
    }

    func testCreatingAKeyWithoutFaceIDAsksNothing() async throws {
        let script = BiometricScript()
        let store = await SecureEnclaveDeviceKeyStore.make(
            backend: SoftwareDeviceKeyBackend(), lifecycle: ManualLifecyclePhaseSource(.active), clock: ManualClock(),
            makeContext: { script.makeContext() })
        let id = DeviceKeyID.generate()
        _ = try unwrap(await store.create(id, biometry: false))
        XCTAssertEqual(script.evaluations, 0, "creating a key without Face ID shows no prompt")
        let key = try unwrap(await store.signingKey(id))
        XCTAssertFalse(key.unlock.biometry)
        XCTAssertEqual(script.evaluations, 0)
    }

    func testSavedPasswordWithoutFaceIDHasNoBiometryFlag() throws {
        let calls = RecordingPasswordCalls()
        let context = KeychainProtectedPasswordContext(calls: calls.system, biometry: false)
        let data = try context.perform(id: Self.slot, binding: Self.binding, saving: Data("secret".utf8))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "secret")
        XCTAssertEqual(calls.preflights, 0, "no biometry check")
        XCTAssertEqual(calls.accessControls, 0, "no access control with a biometry flag")
        let added = try XCTUnwrap(calls.added.first)
        XCTAssertNil(added[kSecAttrAccessControl as String])
        XCTAssertTrue(CFEqual(added[kSecAttrAccessible as String] as CFTypeRef,
                              kSecAttrAccessibleWhenUnlockedThisDeviceOnly))
        XCTAssertEqual(added[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertNil(calls.reads.last?[kSecUseAuthenticationContext as String], "the read-back asks nothing")
    }

    func testSavedPasswordWithFaceIDKeepsTheBiometryItem() throws {
        let calls = RecordingPasswordCalls()
        calls.missingPlain = true
        let context = KeychainProtectedPasswordContext(calls: calls.system, biometry: true)
        _ = try context.perform(id: Self.slot, binding: Self.binding, saving: Data("secret".utf8))
        XCTAssertEqual(calls.preflights, 1)
        XCTAssertEqual(calls.accessControls, 1)
        XCTAssertNotNil(calls.added.first?[kSecAttrAccessControl as String])
        XCTAssertNotNil(calls.reads.last?[kSecUseAuthenticationContext as String])
    }

    func testReadingAPasswordSavedWithoutFaceIDAsksNothing() throws {
        let calls = RecordingPasswordCalls()
        let context = KeychainProtectedPasswordContext(calls: calls.system, biometry: true)
        let data = try context.perform(id: Self.slot, binding: Self.binding, saving: nil)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "secret")
        XCTAssertEqual(calls.preflights, 0)
        XCTAssertNil(calls.reads.first?[kSecUseAuthenticationContext as String])
    }

    func testReadingAPasswordSavedWithFaceIDStillAsks() throws {
        let calls = RecordingPasswordCalls()
        calls.missingPlain = true
        let context = KeychainProtectedPasswordContext(calls: calls.system, biometry: false)
        _ = try context.perform(id: Self.slot, binding: Self.binding, saving: nil)
        XCTAssertEqual(calls.preflights, 1)
        XCTAssertNotNil(calls.reads.last?[kSecUseAuthenticationContext as String], "the biometry item is read gated")
    }

    func testPasswordStoreSavesWithTheCurrentChoice() async throws {
        let script = PasswordScript()
        let choices = ChoiceLog()
        let requires = BoolFlag(false)
        let store = await KeychainProtectedPasswordStore.make(
            lifecycle: ManualLifecyclePhaseSource(.active), clock: ManualClock(),
            requiresFaceID: { requires.value },
            makeContext: { biometry in choices.append(biometry); return script.makeContext() },
            deleteItem: { try script.delete(id: $0, binding: $1) })
        let key = try XCTUnwrap(ProtectedPasswordKey(id: Self.slot, binding: Self.binding))
        _ = await store.save("secret", for: key)
        requires.value = true
        _ = await store.save("secret", for: key)
        XCTAssertEqual(choices.values, [false, true])
    }

    func testTurningFaceIDOffAsksNothing() async {
        let rig = GateRig(stored: .ok(StoredBiometricValues(enabled: true)), answers: [.cancelled])
        let off = await rig.gate.setEnabled(false)
        XCTAssertTrue(off)
        let enabled = await rig.gate.currentSettings().enabled
        XCTAssertFalse(enabled)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
    }

    /// A key made while Face ID was off cannot gain a biometry flag; turning Face ID on asks through the gate.
    func testKeyWithoutBiometryAsksThroughTheGateWhenFaceIDIsOn() async {
        let request = UnlockRequest(credentialID: "se-p256:11111111-1111-1111-1111-111111111111", hop: .target)
        let open = UnlockFacts.withoutBiometry
        let rig = GateRig(stored: .ok(StoredBiometricValues(enabled: true, policy: .everyConnection)))
        await rig.keys.setSignFacts(open)
        let credentials = PolicyCredentialGate(gate: rig.gate, deviceKeys: rig.keys,
                                               lifecycle: ManualLifecyclePhaseSource(.active), clock: rig.clock)
        let use = await credentials.deviceSigningKey(request, intent: .interactive)
        XCTAssertTrue(use.isReady)
        var prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1, "Face ID on: the key is used after a confirmation")
        let silent = await credentials.deviceSigningKey(request, intent: .silent)
        XCTAssertEqual(silent.authorization, .needsUser, "silent use never prompts")
        prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)

        let off = GateRig()
        await off.keys.setSignFacts(open)
        let plain = PolicyCredentialGate(gate: off.gate, deviceKeys: off.keys,
                                         lifecycle: ManualLifecyclePhaseSource(.active), clock: off.clock)
        let ready = await plain.deviceSigningKey(request, intent: .interactive)
        XCTAssertTrue(ready.isReady)
        let silentReady = await plain.deviceSigningKey(request, intent: .silent)
        XCTAssertTrue(silentReady.isReady)
        prompts = await off.prompts()
        XCTAssertEqual(prompts, 0, "Face ID off: no prompt")
    }
}

extension FaceIDDefaultOffTests {
    /// Round 2 (1): a password saved while Face ID was off is a plain item. Once Face ID is on, reading it goes through
    /// the gate: one Face ID, then the Ask-again window covers the next read. While off, no prompt.
    func testPasswordSavedWhileOffAsksOnceAfterFaceIDIsTurnedOn() async throws {
        let rig = GateRig()
        let calls = RecordingPasswordCalls()
        let store = await Self.plainGatedStore(rig: rig, calls: calls)
        let key = try XCTUnwrap(ProtectedPasswordKey(id: Self.slot, binding: Self.binding))
        _ = try unwrap(await store.save("secret", for: key))
        var value = try unwrap(await store.read(key))
        XCTAssertEqual(value, "secret")
        var prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0, "Face ID off: reading the plain item asks nothing")

        _ = await rig.settings.save(StoredBiometricValues(enabled: true, policy: .oncePerUnlock))
        await rig.gate.reloadSettings()
        value = try unwrap(await store.read(key))
        XCTAssertEqual(value, "secret")
        prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1, "Face ID on: the plain item is read after one confirmation")
        value = try unwrap(await store.read(key))
        XCTAssertEqual(value, "secret")
        prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1, "the open Ask-again window covers the next read")
        XCTAssertEqual(calls.preflights, 0, "the plain item itself never carries a biometry check")
    }

    /// Round 2 (1): a cancelled Face ID hands over nothing.
    func testPasswordSavedWhileOffIsNotReadWhenFaceIDIsCancelled() async throws {
        let rig = GateRig(stored: .ok(StoredBiometricValues(enabled: true, policy: .everyConnection)),
                          answers: [.cancelled])
        let calls = RecordingPasswordCalls()
        let store = await Self.plainGatedStore(rig: rig, calls: calls, requiresFaceID: { false })
        let key = try XCTUnwrap(ProtectedPasswordKey(id: Self.slot, binding: Self.binding))
        _ = try unwrap(await store.save("secret", for: key))
        let reads = calls.reads.count
        let read = await store.read(key)
        guard case .cancelled = read else { return XCTFail("expected cancelled, got \(read)") }
        XCTAssertEqual(calls.reads.count, reads + 1, "only the no-prompt existence check ran; the value was not read")
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
    }

    /// Round 2 (5): a device key made without Face ID needs nobody while Face ID is off.
    func testNeedsUserIsNoForAKeyWithoutBiometryWhileFaceIDIsOff() async {
        let request = UnlockRequest(credentialID: "se-p256:11111111-1111-1111-1111-111111111111", hop: .target)
        let off = GateRig()
        await off.keys.setSignFacts(.withoutBiometry)
        await off.keys.setWindowOpen(false)
        let plain = PolicyCredentialGate(gate: off.gate, deviceKeys: off.keys,
                                         lifecycle: ManualLifecyclePhaseSource(.active), clock: off.clock)
        let offAnswer = await plain.needsUser(request)
        XCTAssertEqual(offAnswer, .no)

        let on = GateRig(stored: .ok(StoredBiometricValues(enabled: true, policy: .everyConnection)))
        await on.keys.setSignFacts(.withoutBiometry)
        await on.keys.setWindowOpen(false)
        let gated = PolicyCredentialGate(gate: on.gate, deviceKeys: on.keys,
                                         lifecycle: ManualLifecyclePhaseSource(.active), clock: on.clock)
        let onAnswer = await gated.needsUser(request)
        XCTAssertEqual(onAnswer, .yes, "Face ID on: the gate would ask")
        let offPrompts = await off.prompts()
        let onPrompts = await on.prompts()
        XCTAssertEqual(offPrompts + onPrompts, 0, "answering never prompts")
    }

    private static func plainGatedStore(
        rig: GateRig, calls: RecordingPasswordCalls, requiresFaceID: (@Sendable () async -> Bool)? = nil
    ) async -> KeychainProtectedPasswordStore<KeychainProtectedPasswordContext> {
        let gate = rig.gate
        let system = calls.system
        return await KeychainProtectedPasswordStore.make(
            lifecycle: ManualLifecyclePhaseSource(.active), clock: rig.clock,
            requiresFaceID: requiresFaceID ?? { await gate.currentSettings().enabled },
            makeContext: { KeychainProtectedPasswordContext(calls: system, biometry: $0) },
            deleteItem: { _, _ in },
            plainGate: PlainPasswordGate(
                exists: { KeychainProtectedPasswordContext.hasPlainItem(id: $0.id, binding: $0.binding, calls: system) },
                unlock: { await gate.unlockForKey($0.id) }))
    }
}

final class RecordingPasswordCalls: @unchecked Sendable {
    var preflights = 0
    var accessControls = 0
    var added: [[String: Any]] = []
    var reads: [[String: Any]] = []
    /// No item without biometry: a read finds only the biometry item.
    var missingPlain = false

    var system: ProtectedPasswordSystemCalls {
        var calls = ProtectedPasswordSystemCalls()
        calls.preflight = { _ in self.preflights += 1; return (true, nil) }
        calls.accessControl = {
            self.accessControls += 1
            return (SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                    .biometryCurrentSet, nil), nil)
        }
        calls.add = { self.added.append($0); return errSecSuccess }
        calls.read = { query in
            self.reads.append(query)
            let plain = query[kSecUseAuthenticationContext as String] == nil
            let service = query[kSecAttrService as String] as? String
            let match = self.added.last { $0[kSecAttrService as String] as? String == service }
            if let saved = match?[kSecValueData as String] as? Data { return (errSecSuccess, saved) }
            if plain, self.missingPlain || !self.added.isEmpty { return (errSecItemNotFound, nil) }
            return (errSecSuccess, Data("secret".utf8))
        }
        return calls
    }
}

final class ChoiceLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bool] = []
    var values: [Bool] { lock.withLock { stored } }
    func append(_ value: Bool) { lock.withLock { stored.append(value) } }
}

final class BoolFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool
    init(_ value: Bool) { stored = value }
    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
