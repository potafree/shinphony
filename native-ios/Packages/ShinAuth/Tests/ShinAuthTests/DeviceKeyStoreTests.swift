import CryptoKit
import Foundation
@testable import ShinAuth
import ShinAuthTesting
import ShinKit
import ShinKitTesting
import XCTest

final class DeviceKeyStoreTests: XCTestCase {
    private var backend: SoftwareDeviceKeyBackend!
    private var script: BiometricScript!
    private var clock: ManualClock!
    private var lifecycle: ManualLifecyclePhaseSource!

    override func setUp() {
        backend = SoftwareDeviceKeyBackend()
        script = BiometricScript()
        clock = ManualClock()
        lifecycle = ManualLifecyclePhaseSource(.active)
    }

    private func makeStore(_ answers: [BiometricScript.Answer] = [.confirm])
        async -> SecureEnclaveDeviceKeyStore<ScriptedBiometricContext> {
        script = BiometricScript(answers)
        let script = script!
        return await SecureEnclaveDeviceKeyStore.make(backend: backend, lifecycle: lifecycle, clock: clock,
                                                      makeContext: { script.makeContext() })
    }

    private func verify(_ signature: Data, _ data: Data, publicKey line: String) throws -> Bool {
        let blob = try XCTUnwrap(Data(base64Encoded: String(line.split(separator: " ")[1])))
        let point = blob.suffix(65)
        let key = try P256.Signing.PublicKey(x963Representation: point)
        return key.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: signature), for: data)
    }

    func testPublicKeyReadMakesZeroBiometricCalls() async throws {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        _ = await store.create(id, biometry: true)
        let contextsBefore = script.contextsMade
        let evaluationsBefore = script.evaluations
        let readsBefore = backend.privateKeyReads

        let read = await store.publicKey(id)

        XCTAssertNotNil(read.value)
        XCTAssertEqual(script.contextsMade - contextsBefore, 0)
        XCTAssertEqual(script.evaluations - evaluationsBefore, 0)
        XCTAssertEqual(backend.privateKeyReads - readsBefore, 0)
    }

    func testPublicKeyOfUnknownKeyIsMissingWithoutPrompt() async {
        let store = await makeStore()
        let read = await store.publicKey(DeviceKeyID.generate())
        XCTAssertEqual(read, .failed(AuthFailure(.missing, reason: "public_record_missing")))
        XCTAssertEqual(script.contextsMade, 0)
    }

    func testCreateThenPublicKeyThenSignVerifiesWithOnePrompt() async throws {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        let data = Data([1, 2, 3])

        let created = try unwrap(await store.create(id, biometry: true))
        let read = try unwrap(await store.publicKey(id))
        let signed = try unwrap(await store.sign(id, data: data))

        XCTAssertEqual(created, read)
        XCTAssertTrue(created.hasPrefix("ecdsa-sha2-nistp256 "))
        XCTAssertEqual(signed.raw.count, 64)
        XCTAssertTrue(try verify(signed.raw, data, publicKey: read))
        XCTAssertEqual(script.evaluations, 1)
        XCTAssertTrue(signed.unlock.reused)
    }

    func testSignAfterLockNowPromptsAndCarriesWhy() async throws {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        _ = await store.create(id, biometry: true)
        clock.advance(by: .seconds(70))
        await store.lockNow()

        let signed = try unwrap(await store.sign(id, data: Data([9])))

        XCTAssertFalse(signed.unlock.reused)
        XCTAssertEqual(signed.unlock.why, "closed_lock")
        XCTAssertEqual(signed.unlock.ageSeconds ?? -1, 70, accuracy: 0.001)
        XCTAssertEqual(script.evaluations, 2)
    }

    func testReuseThatWentInactiveDuringSigningIsReported() async throws {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        _ = await store.create(id, biometry: true)
        clock.advance(by: .seconds(700))
        let (entered, enteredSignal) = AsyncStream.makeStream(of: Void.self)
        let proceed = DispatchSemaphore(value: 0)
        backend.onKeyUse {
            enteredSignal.yield()
            proceed.wait()
        }

        async let signing = store.sign(id, data: Data([4]))
        for await _ in entered { break }
        await store.apply(.inactive)
        await store.apply(.active)
        backend.onKeyUse(nil)
        proceed.signal()
        let signed = try unwrap(await signing)

        XCTAssertTrue(signed.unlock.reused)
        XCTAssertTrue(signed.unlock.wentInactive)
        XCTAssertEqual(signed.unlock.ageSeconds ?? -1, 700, accuracy: 0.001)
        XCTAssertEqual(script.evaluations, 1)
    }

    func testCancelledPromptIsCancelledWithWhyAndNoSignature() async {
        let store = await makeStore([.confirm, .cancel])
        let id = DeviceKeyID.generate()
        _ = await store.create(id, biometry: true)
        await store.configure(UnlockWindow(seconds: 900, maxAgeSeconds: 60))
        clock.advance(by: .seconds(61))

        let signed = await store.sign(id, data: Data([1]))

        guard case let .cancelled(reason, unlock) = signed else { return XCTFail("expected cancelled, got \(signed)") }
        XCTAssertEqual(reason, "user_cancelled")
        XCTAssertEqual(unlock?.why, "expired")
        XCTAssertNil(signed.value)
        XCTAssertEqual(signed.unlockOutcome, .cancelled)
    }

    func testKeyWithoutBiometrySignsWithZeroPromptsAndNoFacts() async throws {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        let line = try unwrap(await store.create(id, biometry: false))
        await store.lockNow()
        let evaluations = script.evaluations

        let signed = try unwrap(await store.sign(id, data: Data([7])))

        XCTAssertEqual(script.evaluations, evaluations)
        XCTAssertEqual(signed.unlock, .withoutBiometry)
        XCTAssertTrue(try verify(signed.raw, Data([7]), publicKey: line))
    }

    func testAlwaysAskKeyPromptsInsideTheWindow() async throws {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        _ = await store.create(id, biometry: true)
        await store.configure(UnlockWindow(seconds: 900, alwaysAsk: [id]))

        let signed = try unwrap(await store.sign(id, data: Data([1])))

        XCTAssertEqual(signed.unlock.why, "always_ask_key")
        XCTAssertEqual(script.evaluations, 2)
    }

    func testBackgroundDuringSigningInterruptsAndNeverYieldsSignature() async {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        _ = await store.create(id, biometry: true)
        let (entered, enteredSignal) = AsyncStream.makeStream(of: Void.self)
        let proceed = DispatchSemaphore(value: 0)
        backend.onKeyUse {
            enteredSignal.yield()
            proceed.wait()
        }

        async let signing = store.sign(id, data: Data([4]))
        for await _ in entered { break }
        await store.apply(.background)
        backend.onKeyUse(nil)
        proceed.signal()
        let signed = await signing

        guard case let .interrupted(reason, _) = signed else { return XCTFail("expected interrupted, got \(signed)") }
        XCTAssertEqual(reason, "epoch_changed")
        XCTAssertNil(signed.value)
    }

    func testOversizedDataIsRejectedWithoutPrompt() async {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        let signed = await store.sign(id, data: Data(count: 65537))
        XCTAssertEqual(signed, .failed(AuthFailure(.invalidInput, reason: "data_too_large")))
        XCTAssertEqual(script.contextsMade, 0)
    }

    func testDeleteRemovesThePublicRecord() async {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        _ = await store.create(id, biometry: true)
        let deleted = await store.delete(id)
        let read = await store.publicKey(id)
        XCTAssertEqual(deleted, .success(true))
        XCTAssertEqual(read, .failed(AuthFailure(.missing, reason: "public_record_missing")))
    }

    func testSigningKeyIsAuthorisedSecKey() async throws {
        let store = await makeStore()
        let id = DeviceKeyID.generate()
        let line = try unwrap(await store.create(id, biometry: true))
        let key = try unwrap(await store.signingKey(id))
        let data = Data([5, 6])
        let raw = try HardwareSshKeychainProbe.sign(key.secKey, data)
        XCTAssertTrue(try verify(raw, data, publicKey: line))
        XCTAssertTrue(key.unlock.biometry)
    }

    func testKeyIDRejectsMalformedIdentifiers() {
        XCTAssertNil(DeviceKeyID("se-p256:../etc"))
        XCTAssertNil(DeviceKeyID("pw-bio:12345678-1234-1234-1234-123456789abc"))
        XCTAssertNotNil(DeviceKeyID("se-p256:12345678-1234-1234-1234-123456789abc"))
    }
}

func unwrap<T>(_ outcome: AuthOutcome<T>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
    guard case let .success(value) = outcome else {
        XCTFail("expected success, got \(outcome)", file: file, line: line)
        throw CancellationError()
    }
    return value
}

enum HardwareSshKeychainProbe {
    static func sign(_ key: SecKey, _ data: Data) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let der = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, data as CFData, &error) as Data? else {
            throw error!.takeRetainedValue()
        }
        return try P256.Signing.ECDSASignature(derRepresentation: der).rawRepresentation
    }
}
