import CryptoKit
import Foundation
import Security
@testable import ShinSSH
import XCTest

private func ephemeralEnclaveKey() throws -> SecKey {
    guard SecureEnclave.isAvailable else { throw SecureEnclaveKeysUnavailable.notAvailable }
    var error: Unmanaged<CFError>?
    guard let access = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, [.privateKeyUsage], &error) else {
        throw SecureEnclaveKeysUnavailable.accessControl
    }
    let attributes: [String: Any] = [
        kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
        kSecAttrKeySizeInBits as String: 256,
        kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
        kSecPrivateKeyAttrs as String: [
            kSecAttrIsPermanent as String: false,
            kSecAttrAccessControl as String: access,
        ] as [String: Any],
    ]
    guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
        throw SecureEnclaveKeysUnavailable.create
    }
    return key
}

enum SecureEnclaveKeysUnavailable: Error {
    case notAvailable
    case accessControl
    case create
}

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

/// Counts calls to the wrapped signer (M22: the signer must be observed to
/// run, `authenticated` alone proves nothing).
final class CountingSigner: SSHSigner, @unchecked Sendable {
    let inner: SSHSigner
    let delay: Duration?
    private let lock = NSLock()
    private var _calls = 0
    private var _signed: [Data] = []

    init(_ inner: SSHSigner, delay: Duration? = nil) {
        self.inner = inner
        self.delay = delay
    }

    var calls: Int { lock.withLock { _calls } }
    var signedData: [Data] { lock.withLock { _signed } }
    var publicKeyBlob: Data { inner.publicKeyBlob }

    func sign(_ data: Data) async throws -> Data {
        lock.withLock {
            _calls += 1
            _signed.append(data)
        }
        if let delay { try await Task.sleep(for: delay) }
        return try await inner.sign(data)
    }
}

/// Presents one key's public half but signs with another key.
final class MismatchedSigner: SSHSigner, @unchecked Sendable {
    let shown: SSHSigner
    let actual: SSHSigner
    init(shown: SSHSigner, actual: SSHSigner) {
        self.shown = shown
        self.actual = actual
    }
    var publicKeyBlob: Data { shown.publicKeyBlob }
    func sign(_ data: Data) async throws -> Data { try await actual.sign(data) }
}

struct ExampleSignerError: Error, CustomStringConvertible {
    var description: String { "example: user cancelled biometry" }
}

final class FailingSigner: SSHSigner, @unchecked Sendable {
    let shown: SSHSigner
    init(shown: SSHSigner) { self.shown = shown }
    var publicKeyBlob: Data { shown.publicKeyBlob }
    func sign(_ data: Data) async throws -> Data { throw ExampleSignerError() }
}

/// A software P-256 key in a `SecKey` (not in the keychain, not in the
/// Secure Enclave): exercises the same `SecKeyCreateSignature` path the
/// Secure Enclave key uses on a device.
func makeSoftwareSecKey() throws -> SecKey {
    let attrs: [String: Any] = [
        kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
        kSecAttrKeySizeInBits as String: 256,
        kSecAttrIsPermanent as String: false,
    ]
    var error: Unmanaged<CFError>?
    guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &error) else {
        throw error!.takeRetainedValue() as Error
    }
    return key
}

/// Encoding checks (run on every platform, no server).
final class SignerEncodingTests: ShinSSHTestCase {
    func testPublicKeyBlobIsRFC5656() throws {
        let key = P256.Signing.PrivateKey()
        let signer = SoftwareP256Signer(privateKey: key)
        let blob = signer.publicKeyBlob
        var r = SSHReader(blob)
        XCTAssertEqual(try r.string(), "ecdsa-sha2-nistp256")
        XCTAssertEqual(try r.string(), "nistp256")
        XCTAssertEqual(try r.bytes(), key.publicKey.x963Representation)
        XCTAssertTrue(r.atEnd)
        XCTAssertEqual(SSHHostKey(blob: blob).algorithm, "ecdsa-sha2-nistp256")
        XCTAssertTrue(signer.authorizedKeyLine(comment: "example@host").hasPrefix("ecdsa-sha2-nistp256 AAAA"))
        XCTAssertTrue(signer.authorizedKeyLine(comment: "example@host").hasSuffix(" example@host"))
    }

    func testMpintEncodingStripsZerosAndKeepsSignPositive() {
        // RFC 4251 §5: no unnecessary leading zero bytes; a set high bit
        // gets one 0x00 so the value stays positive.
        XCTAssertEqual(SSHEncoding.mpint(Data([0x00, 0x00, 0x7f])), Data([0, 0, 0, 1, 0x7f]))
        XCTAssertEqual(SSHEncoding.mpint(Data([0x80, 0x01])), Data([0, 0, 0, 3, 0x00, 0x80, 0x01]))
        XCTAssertEqual(SSHEncoding.mpint(Data([0x00, 0x00])), Data([0, 0, 0, 0]))
    }

    func testSignatureBlobVerifiesWithCryptoKit() async throws {
        let key = P256.Signing.PrivateKey()
        let signer = SoftwareP256Signer(privateKey: key)
        let message = Data("example session id + userauth request".utf8)
        let blob = try await signer.sign(message)
        var r = SSHReader(blob)
        let rBytes = try r.bytes()
        let sBytes = try r.bytes()
        XCTAssertTrue(r.atEnd)
        func fixed(_ d: Data) -> Data {
            let trimmed = d.drop(while: { $0 == 0 })
            return Data(repeating: 0, count: 32 - trimmed.count) + trimmed
        }
        let sig = try P256.Signing.ECDSASignature(rawRepresentation: fixed(rBytes) + fixed(sBytes))
        XCTAssertTrue(key.publicKey.isValidSignature(sig, for: message))
    }

    func testSecKeySignerMatchesItsPublicKeyAndVerifies() async throws {
        let secKey = try makeSoftwareSecKey()
        let signer = try SecKeyP256Signer(privateKey: secKey)
        let pubX963 = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(secKey)!, nil)! as Data
        let pub = try P256.Signing.PublicKey(x963Representation: pubX963)
        var r = SSHReader(signer.publicKeyBlob)
        _ = try r.string()
        _ = try r.string()
        XCTAssertEqual(try r.bytes(), pubX963)
        let message = Data("example".utf8)
        var sr = SSHReader(try await signer.sign(message))
        func fixed(_ d: Data) -> Data {
            let t = d.drop(while: { $0 == 0 })
            return Data(repeating: 0, count: 32 - t.count) + t
        }
        let raw = fixed(try sr.bytes()) + fixed(try sr.bytes())
        XCTAssertTrue(pub.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: raw), for: message))
    }

    func testSecKeySignerRejectsNonP256Key() throws {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecAttrIsPermanent as String: false,
        ]
        let rsa = SecKeyCreateRandomKey(attrs as CFDictionary, nil)!
        XCTAssertThrowsError(try SecKeyP256Signer(privateKey: rsa))
    }
}

/// Minimal SSH wire reader for the tests.
struct SSHReader {
    private let data: Data
    private var offset = 0
    init(_ data: Data) { self.data = Data(data) }
    var atEnd: Bool { offset == data.count }
    mutating func bytes() throws -> Data {
        guard offset + 4 <= data.count else { throw SSHError.closed }
        let n = data[offset..<offset + 4].reduce(0) { ($0 << 8) | Int($1) }
        offset += 4
        guard offset + n <= data.count else { throw SSHError.closed }
        defer { offset += n }
        return data.subdata(in: offset..<offset + n)
    }
    mutating func string() throws -> String { String(decoding: try bytes(), as: UTF8.self) }
}

// Host-only: these start processes (sshd, go, ssh-keygen), which iOS lacks.
#if os(macOS)

/// SP-06 P2 against the loopback sshd: public-key login where libssh2 asks
/// our sign callback for the signature (the Secure Enclave code path).
final class SignerLoginTests: ShinSSHTestCase {
    private var sshd: TestSSHD?

    override func tearDown() {
        sshd?.stop()
        sshd = nil
    }

    /// Launched on the main actor, like the other suites' setUp (see
    /// TestSSHD.stop()).
    private func start(authorizing signers: [SSHSigner]) async throws -> TestSSHD {
        let lines = signers.map { $0.authorizedKeyLine(comment: "example@shinssh-test") }
        let s = try await MainActor.run { try TestSSHD(extraAuthorizedKeys: lines) }
        sshd = s
        return s
    }

    private func connected(_ sshd: TestSSHD) async throws -> SSHSession {
        let session = SSHSession(configuration: SSHConfiguration(
            host: "127.0.0.1", port: sshd.port, connectTimeout: .seconds(10), keepaliveInterval: nil))
        let expected = sshd.hostFingerprint
        try await withTimeout(60) { try await session.connect { $0.sha256Fingerprint == expected } }
        return session
    }

    /// Server events are written after the server sends its reply; poll.
    private func waitForEvent(_ sshd: TestSSHD, _ line: String, seconds: Double = 3) async throws -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if sshd.events().contains(line) { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    func testSecKeySignerLogsInWithExactlyOneSignCall() async throws {
        let signer = CountingSigner(try SecKeyP256Signer(privateKey: try makeSoftwareSecKey()))
        let sshd = try await start(authorizing: [signer])
        let session = try await connected(sshd)
        try await session.authenticate(username: TestSSHD.user, signer: signer)
        let authed = await session.isAuthenticated
        XCTAssertTrue(authed)
        XCTAssertEqual(signer.calls, 1, "signer must run exactly once (M22)")
        // The server verified the signature (AuthLogCallback ok=true runs
        // only after x/crypto checked it) with exactly this key.
        let accepted = "accepted publickey ecdsa-sha2-nistp256 \(signer.fingerprint)"
        let seen = try await waitForEvent(sshd, accepted)
        XCTAssertTrue(seen, "\(sshd.events())")
        XCTAssertTrue(sshd.events().contains("authlog method=publickey ok=true"), "\(sshd.events())")
        XCTAssertFalse(sshd.events().contains { $0.hasPrefix("auth password") })
        print("SP06-METRIC signer_calls=\(signer.calls) server=\(accepted)")
        // The signed data starts with the session id (RFC 4252 §7).
        XCTAssertGreaterThan(signer.signedData.first?.count ?? 0, 32)
        await session.close()
    }

    func testCryptoKitSignerLogsIn() async throws {
        let signer = CountingSigner(SoftwareP256Signer(privateKey: P256.Signing.PrivateKey()))
        let sshd = try await start(authorizing: [signer])
        let session = try await connected(sshd)
        try await session.authenticate(username: TestSSHD.user, signer: signer)
        XCTAssertEqual(signer.calls, 1)
        let seen = try await waitForEvent(sshd, "accepted publickey ecdsa-sha2-nistp256 \(signer.fingerprint)")
        XCTAssertTrue(seen, "\(sshd.events())")
        // The session is usable: run a command over it.
        let ch = try await session.exec("echo signed-in")
        var out = Data()
        for try await chunk in ch.stdout { out.append(chunk) }
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "signed-in\n")
        await session.close()
    }

    func testWrongSignatureIsRejectedByServer() async throws {
        let shown = SoftwareP256Signer(privateKey: P256.Signing.PrivateKey())
        let other = SoftwareP256Signer(privateKey: P256.Signing.PrivateKey())
        let signer = CountingSigner(MismatchedSigner(shown: shown, actual: other))
        let sshd = try await start(authorizing: [shown])
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user, signer: signer)
            XCTFail("a signature by another key was accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .authentication, "\(e)")
        }
        XCTAssertEqual(signer.calls, 1)
        let authed = await session.isAuthenticated
        XCTAssertFalse(authed)
        XCTAssertFalse(sshd.events().contains("authlog method=publickey ok=true"), "\(sshd.events())")
        await session.close()
    }

    func testUnauthorizedKeyIsRejectedWithoutSigning() async throws {
        let authorized = SoftwareP256Signer(privateKey: P256.Signing.PrivateKey())
        let signer = CountingSigner(SoftwareP256Signer(privateKey: P256.Signing.PrivateKey()))
        let sshd = try await start(authorizing: [authorized])
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user, signer: signer)
            XCTFail("unauthorized key accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .authentication, "\(e)")
        }
        // The key query failed, so no Face ID prompt would be shown.
        XCTAssertEqual(signer.calls, 0)
        await session.close()
    }

    func testSignerErrorIsClassifiedAndSessionStaysUsable() async throws {
        let key = SoftwareP256Signer(privateKey: P256.Signing.PrivateKey())
        let sshd = try await start(authorizing: [key])
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user, signer: FailingSigner(shown: key))
            XCTFail("failing signer accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .signer, "\(e)")
            XCTAssertTrue(e.description.contains("user cancelled biometry"), "\(e)")
        }
        // Retry (e.g. Face ID again) on the same session works.
        let retry = CountingSigner(key)
        try await session.authenticate(username: TestSSHD.user, signer: retry)
        let authed = await session.isAuthenticated
        XCTAssertTrue(authed)
        XCTAssertEqual(retry.calls, 1)
        await session.close()
    }

    /// A slow signer (Face ID prompt) must not hold the session queue.
    func testSlowSignerDoesNotBlockSessionQueue() async throws {
        try perfBudgetGate()
        let signer = CountingSigner(SoftwareP256Signer(privateKey: P256.Signing.PrivateKey()), delay: .milliseconds(600))
        let sshd = try await start(authorizing: [signer])
        let session = try await connected(sshd)
        let auth = Task { try await session.authenticate(username: TestSSHD.user, signer: signer) }
        while signer.calls == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let t0 = ContinuousClock.now
        let authedDuring = await session.isAuthenticated
        let hop = ContinuousClock.now - t0
        XCTAssertFalse(authedDuring)
        XCTAssertLessThan(hop, .milliseconds(100), "session queue blocked while signing")
        _ = try await auth.value
        XCTAssertEqual(signer.calls, 1)
        print("SP06-METRIC queue_hop_during_sign_ms=\(Double(hop.components.attoseconds) / 1e15)")
        await session.close()
    }

    /// Real Secure Enclave on the Mac host when the test runner may use it
    /// (in-memory key, no biometry). Skips, with the reason, otherwise; the
    /// device proof with Face ID stays pending D.
    func testSecureEnclaveKeyLogsInWhenHostAllowsIt() async throws {
        let key: SecKey
        do {
            key = try await withTimeout(30) { try ephemeralEnclaveKey() }
        } catch {
            throw XCTSkip("Secure Enclave key unavailable to this test runner: \(error)")
        }
        let attrs = SecKeyCopyAttributes(key) as? [String: Any]
        XCTAssertEqual(attrs?[kSecAttrTokenID as String] as? String, kSecAttrTokenIDSecureEnclave as String)
        let signer = CountingSigner(try SecKeyP256Signer(privateKey: key))
        let sshd = try await start(authorizing: [signer])
        let session = try await connected(sshd)
        try await session.authenticate(username: TestSSHD.user, signer: signer)
        XCTAssertEqual(signer.calls, 1)
        let accepted = "accepted publickey ecdsa-sha2-nistp256 \(signer.fingerprint)"
        let seen = try await waitForEvent(sshd, accepted)
        XCTAssertTrue(seen, "\(sshd.events())")
        print("SP06-METRIC secure_enclave_host signer_calls=\(signer.calls) server=\(accepted)")
        await session.close()
    }

    /// The authorized-keys line is the one OpenSSH tooling reads.
    func testAuthorizedKeyLineFingerprintMatchesSshKeygen() throws {
        let signer = try SecKeyP256Signer(privateKey: try makeSoftwareSecKey())
        let dir = try TestSSHD.makeTempDir("shinssh-pub")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("key.pub")
        try (signer.authorizedKeyLine(comment: "example@host") + "\n").write(to: url, atomically: true, encoding: .utf8)
        let out = try TestSSHD.runTool("/usr/bin/ssh-keygen", ["-l", "-f", url.path])
        // "256 SHA256:… example@host (ECDSA)"
        XCTAssertTrue(out.contains(" \(signer.fingerprint) "), out)
        XCTAssertTrue(out.contains("(ECDSA)"), out)
    }
}
#endif
