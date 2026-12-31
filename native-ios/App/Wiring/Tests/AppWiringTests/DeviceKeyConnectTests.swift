import AppWiring
import Foundation
@preconcurrency import LocalAuthentication
import ShinAuth
import ShinAuthShared
import ShinAuthTesting
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import ShinStore
import XCTest

/// #735 (TF 226): a computer paired by the Dart app signs in with a Secure Enclave device key (`se-p256:…`, made
/// with Face ID on: `.biometryCurrentSet`). The connect path is the app's: `ConnectionPool` → `ChainRunner` →
/// `StoredHopSecrets` with the app's gate (`HopKeyAccess.gate`) → the real `SecureEnclaveDeviceKeyStore` over a
/// software enclave; only Face ID (`BiometricScript`) and the SSH server (`RecordingDialer`) are fakes.
final class DeviceKeyConnectTests: XCTestCase {
    private static let migratedOn = StoredBiometricValues(enabled: true, policy: .keepWhileOpen, keepOpenHours: 4)

    private final class Rig: @unchecked Sendable {
        let backend = SoftwareDeviceKeyBackend()
        let script: BiometricScript
        let authenticator: FakeDeviceAuthenticator
        let lifecycle = ManualLifecyclePhaseSource(.active)
        let clock = ManualClock()
        let trace = RecordingTraceSink()
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let dialer = RecordingDialer(signer: { _ in nil })
        var store: SecureEnclaveDeviceKeyStore<ScriptedBiometricContext>!
        var gate: PolicyCredentialGate!
        var pool: ConnectionPool!
        var keys: [StoredSshKey] = []

        init(script: BiometricScript, authenticator: FakeDeviceAuthenticator) {
            self.script = script
            self.authenticator = authenticator
        }

        func start(settings: StoredBiometricSettings, keyAccess: Bool = true) async {
            let script = script
            store = await SecureEnclaveDeviceKeyStore.make(
                backend: backend, lifecycle: lifecycle, clock: clock, makeContext: { script.makeContext() })
            let biometrics = BiometricGate(settings: FixedBiometricSettings(settings), authenticator: authenticator,
                                           deviceKeys: store, clock: clock, trace: trace, promptText: { _ in "unlock" })
            await biometrics.syncDeviceKeys()
            let gate = PolicyCredentialGate(gate: biometrics, deviceKeys: store, lifecycle: lifecycle, clock: clock)
            self.gate = gate
            let keychain = keychain
            let keys = keys
            let access: HopKeyAccess? = keyAccess ? .gate(gate) : nil
            pool = ConnectionPool(services: EnsureServices(
                connector: ChainRunner(dialer: dialer, clock: clock), knownHosts: MemoryHostRecords(),
                hostKeyPrompt: RecordingTrustPrompt(.trust), gate: gate,
                secrets: { intent in
                    StoredHopSecrets(keychain: keychain, servers: [], keys: keys, prompt: ScriptedSecretPrompt([]),
                                     intent: intent, keyAccess: access)
                },
                targetCheck: PresentTargetCheck(), lifecycle: lifecycle, clock: clock,
                userWait: DeadlineUserWaitClock(clock: clock), trace: trace))
        }

        func connect(_ server: ServerProfile, intent: ConnectIntent, entry: EnsureEntry) async throws -> EnsureOutcome {
            let target = EnsureTarget(id: "t:\(server.id)", plan: try ConnectionPlan(profile: server), attach: nil)
            return await pool.ensureConnected(target, intent: intent, entry: entry)
        }

        var sshFailures: [[String: TraceValue]] {
            trace.entries.filter { $0.reason == "connect.ssh_failed" || $0.reason == "ssh_failed" }.map(\.data)
        }
    }

    private func server(key: String) -> ServerProfile {
        ServerProfile(id: "s-paired", name: "Studio", host: "studio.example", port: 22, username: "me",
                      authMethod: .sshKey, identityKeyId: key)
    }

    /// A key as the Dart app made it: in the enclave already, nothing asked now.
    private func dartKey(_ rig: Rig, biometry: Bool) throws -> DeviceKeyID {
        let id = DeviceKeyID.generate()
        _ = try rig.backend.create(id: id.rawValue, context: LAContext(), biometry: biometry)
        return id
    }

    private static func isConnected(_ outcome: EnsureOutcome) -> Bool {
        if case .connected = outcome { return true }
        return false
    }

    private static func isNeedsUser(_ outcome: EnsureOutcome) -> Bool {
        if case .needsUser = outcome { return true }
        return false
    }

    private static func failureCause(_ outcome: EnsureOutcome) -> String? {
        if case let .failed(failure) = outcome, case let .connect(connect) = failure.cause { return connect.cause.code }
        return nil
    }

    // MARK: - the user's path

    /// The exact TF 226 path: migrated profile `storedKey("se-p256:…")`, Face ID on (Keep unlocked 4 h). Restore stays
    /// silent (needs_user, nothing shown); the tap asks Face ID once, the authorised signer signs, the connect is ok.
    func testMigratedDeviceKeyRestoreIsSilentThenTapAsksOnceAndConnects() async throws {
        let rig = Rig(script: BiometricScript([.confirm]), authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
        let id = try dartKey(rig, biometry: true)
        await rig.start(settings: .ok(Self.migratedOn))
        let server = server(key: id.rawValue)

        let restored = try await rig.connect(server, intent: .silent, entry: .restore)
        XCTAssertTrue(Self.isNeedsUser(restored), "\(restored)")
        XCTAssertEqual(rig.script.evaluations, 0, "restore shows nothing")

        let tapped = try await rig.connect(server, intent: .interactive, entry: .tap)
        XCTAssertTrue(Self.isConnected(tapped), "\(tapped)")
        XCTAssertEqual(rig.script.evaluations, 1, "one Face ID for the tap")
        let signed = await rig.dialer.authorisedSignatures
        XCTAssertEqual(signed, 1, "the authorised signer signed the sign-in")
        let prompts = await rig.authenticator.prompts
        XCTAssertEqual(prompts, 0, "the enclave key asks through its own Face ID only")
        XCTAssertEqual(rig.sshFailures.count, 0)
    }

    /// Inside the open window (Keep unlocked) a later connect, even a silent one, asks nothing.
    func testTheOpenWindowCoversTheNextConnectsWithoutAPrompt() async throws {
        let rig = Rig(script: BiometricScript([.confirm]), authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
        let id = try dartKey(rig, biometry: true)
        await rig.start(settings: .ok(Self.migratedOn))
        let server = server(key: id.rawValue)
        let first = try await rig.connect(server, intent: .interactive, entry: .tap)
        XCTAssertTrue(Self.isConnected(first))
        await rig.pool.connectionEnded("t:\(server.id)")
        let silent = try await rig.connect(server, intent: .silent, entry: .foreground)
        XCTAssertTrue(Self.isConnected(silent), "\(silent)")
        await rig.pool.connectionEnded("t:\(server.id)")
        let again = try await rig.connect(server, intent: .interactive, entry: .retry)
        XCTAssertTrue(Self.isConnected(again))
        XCTAssertEqual(rig.script.evaluations, 1, "one Face ID for all three")
    }

    /// Face ID off and a key made without it: no prompt at all.
    func testFaceIDOffAndAKeyWithoutBiometryConnectWithoutAPrompt() async throws {
        let rig = Rig(script: BiometricScript([.confirm]), authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
        let id = try dartKey(rig, biometry: false)
        await rig.start(settings: .ok(StoredBiometricValues(enabled: false)))
        let outcome = try await rig.connect(server(key: id.rawValue), intent: .interactive, entry: .tap)
        XCTAssertTrue(Self.isConnected(outcome), "\(outcome)")
        XCTAssertEqual(rig.script.evaluations, 0)
        let prompts = await rig.authenticator.prompts
        XCTAssertEqual(prompts, 0)
    }

    /// Face ID on and a key made without it (#723): the gate asks once, then it signs.
    func testFaceIDOnAndAKeyWithoutBiometryAsksTheGateOnce() async throws {
        let rig = Rig(script: BiometricScript([.confirm]), authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
        let id = try dartKey(rig, biometry: false)
        await rig.start(settings: .ok(Self.migratedOn))
        let outcome = try await rig.connect(server(key: id.rawValue), intent: .interactive, entry: .tap)
        XCTAssertTrue(Self.isConnected(outcome), "\(outcome)")
        XCTAssertEqual(rig.script.evaluations, 0)
        let prompts = await rig.authenticator.prompts
        XCTAssertEqual(prompts, 1)
    }

    /// Cancelling Face ID is a cancel, not key_unavailable.
    func testCancellingFaceIDIsACancelNotAFailure() async throws {
        let rig = Rig(script: BiometricScript([.cancel]), authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
        let id = try dartKey(rig, biometry: true)
        await rig.start(settings: .ok(Self.migratedOn))
        let outcome = try await rig.connect(server(key: id.rawValue), intent: .interactive, entry: .tap)
        guard case .cancelled = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(rig.script.evaluations, 1)
    }

    // MARK: - the trace names the producer and the reason (TR4: fixed codes and numbers only)

    /// Producer (a): the enclave lookup failed after Face ID. The trace says device_key, key_unusable, the OSStatus and
    /// that Face ID was shown.
    func testAnUnusableEnclaveKeyIsNamedInTheTrace() async throws {
        let rig = Rig(script: BiometricScript([.confirm]), authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
        let id = try dartKey(rig, biometry: true)
        rig.backend.keyFailure = HardwareSshKeyLookupFailure(stage: "copy", status: Int(errSecItemNotFound))
        await rig.start(settings: .ok(Self.migratedOn))
        let outcome = try await rig.connect(server(key: id.rawValue), intent: .interactive, entry: .tap)
        XCTAssertEqual(Self.failureCause(outcome), "key_unavailable")
        let data = try XCTUnwrap(rig.sshFailures.last)
        XCTAssertEqual(data["key_src"], .string("device_key"))
        XCTAssertEqual(data["key_fail"], .string("key_unusable"))
        XCTAssertEqual(data["status"], .int(Int(errSecItemNotFound)))
        XCTAssertEqual(data["prompt"], .bool(true))
        XCTAssertFalse(String(describing: rig.trace.entries).contains(id.rawValue), "no key id in the trace")
    }

    /// Face ID itself refused (LAError): the trace has the LocalAuthentication code.
    func testABiometryFailureIsNamedWithItsLAErrorCode() async throws {
        let rig = Rig(script: BiometricScript([.unavailable]), authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
        let id = try dartKey(rig, biometry: true)
        await rig.start(settings: .ok(Self.migratedOn))
        _ = try await rig.connect(server(key: id.rawValue), intent: .interactive, entry: .tap)
        let data = try XCTUnwrap(rig.sshFailures.last)
        XCTAssertEqual(data["key_src"], .string("device_key"))
        XCTAssertEqual(data["key_fail"], .string("unavailable"))
        XCTAssertEqual(data["status"], .int(LAError.Code.biometryNotAvailable.rawValue))
    }

    /// Without key access (the TF 226 wiring) a device key can never be used: named `no_key_access`, not a bare
    /// key_unavailable.
    func testWithoutKeyAccessTheTraceSaysSo() async throws {
        let rig = Rig(script: BiometricScript([.confirm]), authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
        let id = try dartKey(rig, biometry: true)
        await rig.start(settings: .ok(Self.migratedOn), keyAccess: false)
        let outcome = try await rig.connect(server(key: id.rawValue), intent: .interactive, entry: .tap)
        XCTAssertEqual(Self.failureCause(outcome), "key_unavailable")
        XCTAssertEqual(rig.sshFailures.last?["key_fail"], .string("no_key_access"))
        XCTAssertEqual(rig.script.evaluations, 0)
    }

    // MARK: - imported keys

    private func importedServer() -> ServerProfile {
        ServerProfile(id: "s-imported", name: "Lab", host: "lab.example", port: 22, username: "me",
                      authMethod: .sshKey, identityKeyId: "mig-key")
    }

    /// Producer (b): the imported key's PEM is not in the keychain. Named `imported_key absent`, nothing asked.
    func testAMissingImportedKeyIsNamedInTheTraceWithoutAPrompt() async throws {
        let rig = Rig(script: BiometricScript([.confirm]), authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
        await rig.start(settings: .ok(Self.migratedOn))
        let outcome = try await rig.connect(importedServer(), intent: .interactive, entry: .tap)
        XCTAssertEqual(Self.failureCause(outcome), "key_unavailable")
        let data = try XCTUnwrap(rig.sshFailures.last)
        XCTAssertEqual(data["key_src"], .string("imported_key"))
        XCTAssertEqual(data["key_fail"], .string("absent"))
        XCTAssertEqual(data["prompt"], .bool(false))
        let prompts = await rig.authenticator.prompts
        XCTAssertEqual(prompts, 0)
    }

    /// Imported keys go through the gate only while Face ID is on (#723): on asks once (then the window covers a
    /// silent reconnect), off asks nothing.
    func testAnImportedKeyAsksTheGateOnlyWhileFaceIDIsOn() async throws {
        for (enabled, expected) in [(true, 1), (false, 0)] {
            let rig = Rig(script: BiometricScript([.confirm]),
                          authenticator: FakeDeviceAuthenticator(answers: [.unlocked]))
            try await rig.keychain.write(Self.pem, to: KeychainKeys.privateKey("mig-key"))
            await rig.start(settings: .ok(StoredBiometricValues(enabled: enabled, policy: .keepWhileOpen,
                                                                 keepOpenHours: 4)))
            let outcome = try await rig.connect(importedServer(), intent: .interactive, entry: .tap)
            XCTAssertTrue(Self.isConnected(outcome), "Face ID \(enabled): \(outcome)")
            await rig.pool.connectionEnded("t:s-imported")
            // The host key is trusted now; inside the open window a silent reconnect asks nothing more.
            let silent = try await rig.connect(importedServer(), intent: .silent, entry: .foreground)
            XCTAssertTrue(Self.isConnected(silent), "Face ID \(enabled): \(silent)")
            let prompts = await rig.authenticator.prompts
            XCTAssertEqual(prompts, expected, "Face ID \(enabled)")
        }
    }

    private static let pem = "-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----"
}

/// Hop-secret level: one authorisation per key for one ensure, even when the key is asked for twice (a jump and its
/// target share it, or a retry round).
final class StoredHopSecretsKeyAccessTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func bump() { lock.withLock { value += 1 } }
    }

    func testADeviceKeyIsAuthorisedOncePerEnsure() async throws {
        let counter = Counter()
        let backend = SoftwareDeviceKeyBackend()
        let id = DeviceKeyID.generate()
        _ = try backend.create(id: id.rawValue, context: LAContext(), biometry: false)
        let key = DeviceSigningKey(secKey: try backend.key(id: id.rawValue, context: nil), unlock: .withoutBiometry)
        let access = HopKeyAccess(
            deviceKey: { _, _, _ in
                counter.bump()
                return .ready(key)
            },
            importedKey: { _, _, _ in .ready })
        let server = ServerProfile(id: "s", name: "S", host: "h", port: 22, username: "u", authMethod: .sshKey,
                                   identityKeyId: id.rawValue)
        let secrets = StoredHopSecrets(
            keychain: KeychainStore(backend: InMemoryKeychainBackend()), servers: [server], keys: [],
            prompt: ScriptedSecretPrompt([]), intent: .interactive, keyAccess: access)
        let hop = try ConnectionPlan(profile: server).target
        for _ in 0..<2 {
            guard case .ready(.signer) = await secrets.secret(for: hop) else { return XCTFail("no signer") }
        }
        XCTAssertEqual(counter.count, 1)
    }

    /// A keychain read error is named with its OSStatus (`keychain_status`).
    func testAKeychainReadErrorIsNamedWithItsStatus() async throws {
        let server = ServerProfile(id: "s", name: "S", host: "h", port: 22, username: "u", authMethod: .sshKey,
                                   identityKeyId: "k-old")
        let secrets = StoredHopSecrets(
            keychain: KeychainStore(backend: RefusingKeychainBackend(status: errSecInteractionNotAllowed)),
            servers: [server], keys: [], prompt: ScriptedSecretPrompt([]), intent: .interactive)
        let lookup = await secrets.secret(for: try ConnectionPlan(profile: server).target)
        guard case let .unusable(cause, detail) = lookup else { return XCTFail("\(lookup)") }
        XCTAssertEqual(cause, .keyUnavailable)
        XCTAssertEqual(detail, CredentialFailureDetail(source: "imported_key", reason: "keychain_status",
                                                       status: Int(errSecInteractionNotAllowed), prompted: false))
    }
}

actor FixedBiometricSettings: BiometricSettingsStore {
    private var stored: StoredBiometricSettings

    init(_ stored: StoredBiometricSettings) { self.stored = stored }

    func load() -> StoredBiometricSettings { stored }

    func save(_ values: StoredBiometricValues) -> Bool {
        stored = .ok(values)
        return true
    }
}

struct RefusingKeychainBackend: KeychainBackend {
    let status: OSStatus
    func data(for id: KeychainItemID) async throws -> Data? { throw KeychainError.status(status) }
    func add(_ data: Data, for id: KeychainItemID, accessibility: KeychainAccessibility) async throws {
        throw KeychainError.status(status)
    }
    func update(_ data: Data, for id: KeychainItemID) async throws { throw KeychainError.status(status) }
    func delete(_ id: KeychainItemID, _ deletion: KeychainDeletion) async throws { throw KeychainError.status(status) }
}
