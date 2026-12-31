import CryptoKit
import Foundation
import Security
@testable import ShinSSH
import XCTest

#if os(macOS)

final class AuthenticationTests: ShinSSHTestCase {
    private var servers: [TestSSHD] = []

    override func tearDown() {
        for s in servers { s.stop() }
        servers = []
    }

    private func server(keys: [String] = [], _ options: TestSSHD.Options = TestSSHD.Options()) throws -> TestSSHD {
        let s = try TestSSHD(extraAuthorizedKeys: keys, options: options)
        servers.append(s)
        return s
    }

    private func connected(_ sshd: TestSSHD) async throws -> SSHSession {
        let session = SSHSession(configuration: SSHConfiguration(
            host: "127.0.0.1", port: sshd.port, connectTimeout: .seconds(10), keepaliveInterval: nil))
        let expected = sshd.hostFingerprint
        try await session.connect { $0.sha256Fingerprint == expected }
        return session
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func assertKeyLogin(type: String, bits: Int? = nil, passphrase: String = "", format: String? = nil,
                                serverAlgorithms: [String] = [], expectedAlgorithm: String,
                                file: StaticString = #filePath, line: UInt = #line) async throws {
        let key = try TestSSHD.makeKey(type: type, bits: bits, passphrase: passphrase, format: format)
        try await assertKeyLogin(key: key, passphrase: passphrase, serverAlgorithms: serverAlgorithms,
                                 expectedAlgorithm: expectedAlgorithm, file: file, line: line)
    }

    private func assertKeyLogin(key: (privateKey: String, publicLine: String), passphrase: String = "",
                                serverAlgorithms: [String] = [], expectedAlgorithm: String,
                                file: StaticString = #filePath, line: UInt = #line) async throws {
        let sshd = try server(keys: [key.publicLine], TestSSHD.Options(publicKeyAlgorithms: serverAlgorithms))
        let session = try await connected(sshd)
        let result = try await session.authenticate(
            username: TestSSHD.user, privateKey: key.privateKey, passphrase: passphrase.isEmpty ? nil : passphrase)
        XCTAssertEqual(result, SSHAuthResult(method: .publicKey, signatureAlgorithm: expectedAlgorithm, signatures: 1),
                       file: file, line: line)
        XCTAssertTrue(result.provesKey, file: file, line: line)
        let authed = await session.isAuthenticated
        XCTAssertTrue(authed, file: file, line: line)
        let accepted = await eventually { sshd.events().contains { $0.hasPrefix("accepted publickey ") } }
        XCTAssertTrue(accepted, "\(sshd.events())", file: file, line: line)
        await session.close()
    }


    func testRsaLogsInWithRsaSha2_256WhenServerOnlyAllowsIt() async throws {
        try await assertKeyLogin(type: "rsa", bits: 2048, serverAlgorithms: ["rsa-sha2-256"],
                                 expectedAlgorithm: "rsa-sha2-256")
    }

    func testRsaLogsInWithRsaSha2_512WhenServerOnlyAllowsIt() async throws {
        try await assertKeyLogin(type: "rsa", bits: 2048, serverAlgorithms: ["rsa-sha2-512"],
                                 expectedAlgorithm: "rsa-sha2-512")
    }

    func testEcdsaP256LogsIn() async throws {
        try await assertKeyLogin(type: "ecdsa", bits: 256, expectedAlgorithm: "ecdsa-sha2-nistp256")
    }

    func testEcdsaP384LogsIn() async throws {
        try await assertKeyLogin(type: "ecdsa", bits: 384, expectedAlgorithm: "ecdsa-sha2-nistp384")
    }

    /// FU-SSHHANG: macOS `ssh-keygen -m PEM` keys (explicit curve parameters,
    /// leading zero bytes of the scalar dropped) log in on every curve.
    func testExplicitParameterEcdsaKeysFromMacSshKeygenLogIn() async throws {
        let cases: [((privateKey: String, publicLine: String), String)] = [
            (ECKeyFixtures.p256Explicit, "ecdsa-sha2-nistp256"),
            (ECKeyFixtures.p256ShortScalar, "ecdsa-sha2-nistp256"),
            (ECKeyFixtures.p384ShortScalar, "ecdsa-sha2-nistp384"),
            (ECKeyFixtures.p521ShortScalar, "ecdsa-sha2-nistp521"),
            (ECKeyFixtures.p521ShortScalarPKCS8, "ecdsa-sha2-nistp521"),
        ]
        for (key, algorithm) in cases {
            try await assertKeyLogin(key: key, expectedAlgorithm: algorithm)
        }
    }

    func testEd25519WithPassphraseLogsIn() async throws {
        try await assertKeyLogin(type: "ed25519", passphrase: "example-passphrase", expectedAlgorithm: "ssh-ed25519")
    }

    func testServerOnlyAcceptingSshRsaSha1IsRefusedWithoutSigning() async throws {
        let key = try TestSSHD.makeKey(type: "rsa", bits: 2048)
        let sshd = try server(keys: [key.publicLine], TestSSHD.Options(publicKeyAlgorithms: ["ssh-rsa"]))
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user, privateKey: key.privateKey)
            XCTFail("logged in with an ssh-rsa (SHA-1) signature")
        } catch let e as SSHError {
            XCTAssertEqual(e, .outdatedSignatureAlgorithm(algorithm: "ssh-rsa"))
            XCTAssertEqual(e.kind, .outdatedAlgorithm)
            XCTAssertEqual(e.description, "server only supports an outdated signature algorithm (ssh-rsa)")
        }
        XCTAssertFalse(sshd.events().contains { $0.hasPrefix("accepted publickey ") }, "\(sshd.events())")
        let authed = await session.isAuthenticated
        XCTAssertFalse(authed)
        await session.close()
    }


    func testWrongPassphraseIsALocalFailureAndSessionStaysUsable() async throws {
        let key = try TestSSHD.makeKey(type: "ed25519", passphrase: "example-passphrase")
        let sshd = try server(keys: [key.publicLine])
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user, privateKey: key.privateKey, passphrase: "wrong")
            XCTFail("wrong passphrase accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e, .passphraseIncorrect)
            XCTAssertTrue(e.isLocal)
            XCTAssertNotEqual(e.kind, .authentication)
        }
        XCTAssertFalse(sshd.events().contains { $0.hasPrefix("accepted publickey ") })
        let result = try await session.authenticate(
            username: TestSSHD.user, privateKey: key.privateKey, passphrase: "example-passphrase")
        XCTAssertEqual(result.signatures, 1)
        await session.close()
    }

    func testMissingPassphraseIsReportedAsRequired() async throws {
        let key = try TestSSHD.makeKey(type: "ecdsa", bits: 256, passphrase: "example-passphrase")
        let sshd = try server(keys: [key.publicLine])
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user, privateKey: key.privateKey)
            XCTFail("encrypted key used without a passphrase")
        } catch let e as SSHError {
            XCTAssertEqual(e, .passphraseRequired)
            XCTAssertTrue(e.isLocal)
        }
        await session.close()
    }

    func testEncryptedRsaPemLogsIn() async throws {
        try await assertKeyLogin(type: "rsa", bits: 2048, passphrase: "example-passphrase", format: "PEM",
                                 serverAlgorithms: ["rsa-sha2-512"], expectedAlgorithm: "rsa-sha2-512")
    }

    func testEncryptedEcP256PemLogsIn() async throws {
        try await assertKeyLogin(type: "ecdsa", bits: 256, passphrase: "example-passphrase", format: "PEM",
                                 expectedAlgorithm: "ecdsa-sha2-nistp256")
    }

    func testEncryptedPemWrongPassphraseIsLocalAndNothingIsSent() async throws {
        let key = try TestSSHD.makeKey(type: "rsa", bits: 2048, passphrase: "example-passphrase", format: "PEM")
        let sshd = try server(keys: [key.publicLine])
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user, privateKey: key.privateKey, passphrase: "wrong-passphrase")
            XCTFail("wrong passphrase accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e, .passphraseIncorrect)
            XCTAssertTrue(e.isLocal)
        }
        XCTAssertFalse(sshd.events().contains { $0.hasPrefix("auth publickey") }, "\(sshd.events())")
        await session.close()
    }

    func testEncryptedPkcs8IsRefusedWithDocumentedError() async throws {
        let key = try TestSSHD.makeKey(type: "ecdsa", bits: 256, passphrase: "example-passphrase", format: "PKCS8")
        XCTAssertTrue(key.privateKey.contains("BEGIN ENCRYPTED PRIVATE KEY"))
        let sshd = try server(keys: [key.publicLine])
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user, privateKey: key.privateKey, passphrase: "example-passphrase")
            XCTFail("encrypted PKCS#8 accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e, SSHPrivateKeyInfo.encryptedPKCS8Refused)
            XCTAssertTrue(e.isLocal)
        }
        XCTAssertFalse(sshd.events().contains { $0.hasPrefix("auth publickey") })
        await session.close()
    }

    func testRemoteRejectionIsNotLocal() async throws {
        let key = try TestSSHD.makeKey(type: "ecdsa", bits: 256)
        let sshd = try server()
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user, privateKey: key.privateKey)
            XCTFail("unauthorized key accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .authentication, "\(e)")
            XCTAssertFalse(e.isLocal)
        }
        await session.close()
    }


    func testKeyboardInteractiveSinglePrompt() async throws {
        let sshd = try server(TestSSHD.Options(keyboardInteractive: [[("Password: ", "example-password")]]))
        let session = try await connected(sshd)
        let seen = ChallengeLog()
        let result = try await session.authenticate(username: TestSSHD.user) { challenge in
            seen.append(challenge)
            return ["example-password"]
        }
        XCTAssertEqual(result, SSHAuthResult(method: .keyboardInteractive, signatureAlgorithm: nil, signatures: 0))
        XCTAssertEqual(seen.all, [SSHKeyboardInteractiveChallenge(
            name: "round 1", instruction: "example instruction",
            prompts: [SSHKeyboardInteractivePrompt(text: "Password: ", echo: false)])])
        XCTAssertTrue(sshd.events().contains("auth kbd user=example round=1 prompts=1 ok=true"))
        let authed = await session.isAuthenticated
        XCTAssertTrue(authed)
        await session.close()
    }

    func testKeyboardInteractiveTwoPrompts() async throws {
        let sshd = try server(TestSSHD.Options(keyboardInteractive: [
            [("Password: ", "example-password"), ("Verification code: ", "123456")],
        ]))
        let session = try await connected(sshd)
        let seen = ChallengeLog()
        let result = try await session.authenticate(username: TestSSHD.user) { challenge in
            seen.append(challenge)
            return ["example-password", "123456"]
        }
        XCTAssertEqual(result.method, .keyboardInteractive)
        XCTAssertEqual(seen.all.map(\.prompts), [[
            SSHKeyboardInteractivePrompt(text: "Password: ", echo: false),
            SSHKeyboardInteractivePrompt(text: "Verification code: ", echo: true),
        ]])
        XCTAssertTrue(sshd.events().contains("auth kbd user=example round=1 prompts=2 ok=true"))
        await session.close()
    }

    func testKeyboardInteractiveTwoRoundsAndWrongAnswerIsRemoteRejection() async throws {
        let sshd = try server(TestSSHD.Options(keyboardInteractive: [
            [("Password: ", "example-password")], [("Verification code: ", "123456")],
        ]))
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user) { _ in ["wrong"] }
            XCTFail("wrong answer accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .authentication, "\(e)")
            XCTAssertFalse(e.isLocal)
        }
        let seen = ChallengeLog()
        let result = try await session.authenticate(username: TestSSHD.user) { challenge in
            seen.append(challenge)
            return challenge.name == "round 1" ? ["example-password"] : ["123456"]
        }
        XCTAssertEqual(result.method, .keyboardInteractive)
        XCTAssertEqual(seen.all.map(\.name), ["round 1", "round 2"])
        await session.close()
    }

    func testKeyboardInteractiveResponderErrorIsLocal() async throws {
        let sshd = try server(TestSSHD.Options(keyboardInteractive: [[("Password: ", "example-password")]]))
        let session = try await connected(sshd)
        do {
            try await session.authenticate(username: TestSSHD.user) { _ in throw ExampleSignerError() }
            XCTFail("responder error swallowed")
        } catch let e as SSHError {
            XCTAssertEqual(e, .responderFailed(message: "example: user cancelled biometry"))
            XCTAssertTrue(e.isLocal)
        }
        XCTAssertFalse(sshd.events().contains { $0.contains("ok=true") })
        await session.close()
    }


    func testNoneAcceptingServerIsNotReportedAsKeyLogin() async throws {
        let key = try TestSSHD.makeKey(type: "ed25519")
        let sshd = try server(keys: [key.publicLine], TestSSHD.Options(acceptNone: true))
        let session = try await connected(sshd)
        let result = try await session.authenticate(username: TestSSHD.user, privateKey: key.privateKey)
        XCTAssertEqual(result, SSHAuthResult(method: .none, signatureAlgorithm: nil, signatures: 0))
        XCTAssertFalse(result.provesKey)
        XCTAssertTrue(sshd.events().contains("auth none user=example ok=true"))
        XCTAssertFalse(sshd.events().contains { $0.hasPrefix("auth publickey") })
        await session.close()
    }

    func testNoneAcceptingServerNeverCallsTheSigner() async throws {
        let signer = CountingSigner(SoftwareP256Signer(privateKey: P256.Signing.PrivateKey()))
        let sshd = try server(keys: [signer.authorizedKeyLine(comment: "example")], TestSSHD.Options(acceptNone: true))
        let session = try await connected(sshd)
        let result = try await session.authenticate(username: TestSSHD.user, signer: signer)
        XCTAssertEqual(result.method, .none)
        XCTAssertEqual(result.signatures, 0)
        XCTAssertEqual(signer.calls, 0)
        let password = try await session.authenticate(username: TestSSHD.user, password: "anything")
        XCTAssertEqual(password.method, .none)
        await session.close()
    }


    func testP256ExternalSignerAuthenticatesWithSshdAndPerDeviceRevocationRejectsIt() async throws {
        let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                    kSecAttrKeySizeInBits as String: 256]
        var error: Unmanaged<CFError>?
        let priv = try XCTUnwrap(SecKeyCreateRandomKey(attrs as CFDictionary, &error))
        let signer = CountingSigner(try SecKeyP256Signer(privateKey: priv))
        let control = try TestSSHD.makeKey(type: "ed25519")
        let sshd = try server()
        try sshd.setAuthorizedKeys([control.publicLine, signer.authorizedKeyLine(comment: "se-p256:example-device")])

        let first = try await connected(sshd)
        let result = try await first.authenticate(username: TestSSHD.user, signer: signer)
        XCTAssertEqual(result, SSHAuthResult(method: .publicKey, signatureAlgorithm: "ecdsa-sha2-nistp256", signatures: 1))
        XCTAssertEqual(signer.calls, 1)
        await first.close()

        try sshd.setAuthorizedKeys([control.publicLine])
        let second = try await connected(sshd)
        do {
            try await second.authenticate(username: TestSSHD.user, signer: signer)
            XCTFail("revoked device key accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .authentication, "\(e)")
        }
        XCTAssertEqual(signer.calls, 1)
        let controlResult = try await second.authenticate(username: TestSSHD.user, privateKey: control.privateKey)
        XCTAssertTrue(controlResult.provesKey)
        await second.close()
    }

    func testPasswordResultReportsPasswordMethod() async throws {
        let sshd = try server()
        let session = try await connected(sshd)
        let result = try await session.authenticate(username: TestSSHD.user, password: TestSSHD.password)
        XCTAssertEqual(result, SSHAuthResult(method: .password, signatureAlgorithm: nil, signatures: 0))
        await session.close()
    }
}

private final class ChallengeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SSHKeyboardInteractiveChallenge] = []
    func append(_ c: SSHKeyboardInteractiveChallenge) { lock.withLock { items.append(c) } }
    var all: [SSHKeyboardInteractiveChallenge] { lock.withLock { items } }
}

#endif

final class PrivateKeyInfoTests: ShinSSHTestCase {
    #if os(macOS)
    private func assertPublicHalf(type: String, bits: Int? = nil, passphrase: String = "", format: String? = nil,
                                  encrypted: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        let key = try TestSSHD.makeKey(type: type, bits: bits, passphrase: passphrase, format: format)
        let info = try SSHPrivateKeyInfo(key.privateKey)
        let fields = key.publicLine.split(separator: " ")
        XCTAssertEqual(info.algorithm, String(fields[0]), file: file, line: line)
        XCTAssertEqual(info.publicKeyBlob?.base64EncodedString(), String(fields[1]), file: file, line: line)
        XCTAssertEqual(info.isEncrypted, encrypted, file: file, line: line)
    }

    func testOpenSSHFormatPublicHalfIsReadWithoutPassphrase() throws {
        try assertPublicHalf(type: "ed25519", passphrase: "example-passphrase", encrypted: true)
        try assertPublicHalf(type: "ecdsa", bits: 384, encrypted: false)
        try assertPublicHalf(type: "rsa", bits: 2048, passphrase: "example-passphrase", encrypted: true)
    }

    func testPEMAndPKCS8PublicHalves() throws {
        try assertPublicHalf(type: "rsa", bits: 2048, format: "PEM", encrypted: false)
        try assertPublicHalf(type: "ecdsa", bits: 256, format: "PEM", encrypted: false)
        try assertPublicHalf(type: "ecdsa", bits: 384, format: "PKCS8", encrypted: false)
        try assertPublicHalf(type: "rsa", bits: 2048, format: "PKCS8", encrypted: false)
    }

    func testEncryptedPemPublicHalfWithAes256And3DES() throws {
        guard let openssl = ["/opt/homebrew/bin/openssl", "/usr/local/bin/openssl", "/usr/bin/openssl"]
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("no openssl")
        }
        for (type, bits, tool, cipher) in [("rsa", 2048, "rsa", "-des3"), ("ecdsa", 384, "ec", "-aes256")] {
            let key = try TestSSHD.makeKey(type: type, bits: bits, format: "PEM")
            let dir = try TestSSHD.makeTempDir("shinssh-pem")
            defer { try? FileManager.default.removeItem(at: dir) }
            let plain = dir.appendingPathComponent("plain")
            try key.privateKey.write(to: plain, atomically: true, encoding: .utf8)
            var args = [tool, "-in", plain.path, cipher, "-passout", "pass:example-passphrase"]
            if tool == "rsa" { args.append("-traditional") }
            let encrypted = try TestSSHD.runTool(openssl, args)
            XCTAssertTrue(encrypted.contains("Proc-Type: 4,ENCRYPTED"), encrypted)
            let info = try SSHPrivateKeyInfo(encrypted, passphrase: "example-passphrase")
            XCTAssertTrue(info.isEncrypted)
            XCTAssertEqual(info.publicKeyBlob?.base64EncodedString(), String(key.publicLine.split(separator: " ")[1]))
            XCTAssertThrowsError(try SSHPrivateKeyInfo(encrypted, passphrase: "wrong-passphrase")) { error in
                XCTAssertEqual(error as? SSHError, .passphraseIncorrect)
            }
        }
    }
    #endif

    func testGarbageIsAnInvalidPrivateKey() {
        XCTAssertThrowsError(try SSHPrivateKeyInfo("not a key")) { error in
            XCTAssertEqual((error as? SSHError)?.kind, .privateKey)
        }
    }

    /// FU-SSHHANG: explicit curve parameters (no OID) are matched against
    /// the NIST P-256/384/521 primes, and a scalar whose leading zero bytes
    /// were dropped is left-padded; the public half equals `ssh-keygen -y`.
    func testExplicitCurveParametersAndShortScalarsGiveSshKeygenPublicHalf() throws {
        let fixtures = [
            ECKeyFixtures.p256Explicit, ECKeyFixtures.p256ShortScalar,
            ECKeyFixtures.p384Explicit, ECKeyFixtures.p384ShortScalar,
            ECKeyFixtures.p521Explicit, ECKeyFixtures.p521ShortScalar, ECKeyFixtures.p521ShortScalarPKCS8,
        ]
        for key in fixtures {
            let fields = key.publicLine.split(separator: " ")
            let info = try SSHPrivateKeyInfo(key.privateKey)
            XCTAssertEqual(info.algorithm, String(fields[0]), key.publicLine)
            XCTAssertEqual(info.publicKeyBlob?.base64EncodedString(), String(fields[1]), key.publicLine)
            XCTAssertFalse(info.isEncrypted)
        }
    }

    /// Explicit parameters of a curve we do not support are refused with a
    /// clear local error instead of being guessed from the scalar length.
    func testUnknownExplicitCurveIsRefusedClearly() throws {
        let der = try Self.der(ECKeyFixtures.p256Explicit.privateKey)
        let p256PrimeHead = Data([0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01])
        let lastPrimeByte = try XCTUnwrap(der.firstRange(of: p256PrimeHead)).lowerBound + 31
        var other = der
        other[lastPrimeByte] ^= 0x02
        XCTAssertThrowsError(try SSHPrivateKeyInfo(Self.pem("EC PRIVATE KEY", other))) { error in
            XCTAssertEqual((error as? SSHError)?.kind, .privateKey)
            XCTAssertTrue("\(error)".contains("unsupported EC curve"), "\(error)")
        }
    }

    /// The embedded public key must belong to the scalar on the named curve.
    func testEmbeddedPublicKeyMismatchIsRefused() throws {
        var der = try Self.der(ECKeyFixtures.p256Explicit.privateKey)
        let lastPublicPointByte = der.count - 1
        der[lastPublicPointByte] ^= 0x01
        XCTAssertThrowsError(try SSHPrivateKeyInfo(Self.pem("EC PRIVATE KEY", der))) { error in
            XCTAssertEqual((error as? SSHError)?.kind, .privateKey)
        }
    }

    private static func der(_ pem: String) throws -> Data {
        let body = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        return try XCTUnwrap(Data(base64Encoded: body))
    }

    private static func pem(_ label: String, _ der: Data) -> String {
        "-----BEGIN \(label)-----\n\(der.base64EncodedString(options: .lineLength64Characters))\n-----END \(label)-----\n"
    }

    func testSignedRequestAlgorithmIsReadFromUserAuthData() {
        let data = SSHEncoding.string(Data([1, 2, 3])) + Data([50]) + SSHEncoding.string("example")
            + SSHEncoding.string("ssh-connection") + SSHEncoding.string("publickey") + Data([1])
            + SSHEncoding.string("rsa-sha2-512") + SSHEncoding.string(Data([9]))
        XCTAssertEqual(UserAuthRequest.signatureAlgorithm(in: data), "rsa-sha2-512")
        XCTAssertNil(UserAuthRequest.signatureAlgorithm(in: Data([0, 0, 0, 9])))
    }
}
