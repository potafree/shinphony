import CryptoKit
import Foundation
import ServerUI
import XCTest

final class KeyImportLogicTests: XCTestCase {
    private func blob(_ base64: String) -> Data {
        Data(base64Encoded: base64)!
    }

    private func scriptedInspector() -> PrivateKeyInspector {
        { text, passphrase in
            if text.contains(KeyImportFixtures.rsaPEMEncrypted) {
                guard let passphrase, !passphrase.isEmpty else {
                    return InspectedPrivateKey(algorithm: "ssh-rsa", publicKeyBlob: nil, isEncrypted: true)
                }
                guard passphrase == "test-pass-56a" else { throw PrivateKeyInspectionError.wrongPassphrase }
                return InspectedPrivateKey(
                    algorithm: KeyImportFixtures.rsaPublicLineAlgorithm,
                    publicKeyBlob: self.blob(KeyImportFixtures.rsaPublicLineBase64),
                    isEncrypted: true)
            }
            if text.contains(KeyImportFixtures.ecPEMExplicitParameters) {
                return InspectedPrivateKey(
                    algorithm: KeyImportFixtures.ecPublicLineAlgorithm,
                    publicKeyBlob: self.blob(KeyImportFixtures.ecPublicLineBase64),
                    isEncrypted: false)
            }
            if text.contains(KeyImportFixtures.ed25519OpenSSHEncrypted) {
                return InspectedPrivateKey(
                    algorithm: KeyImportFixtures.ed25519EncryptedPublicLineAlgorithm,
                    publicKeyBlob: self.blob(KeyImportFixtures.ed25519EncryptedPublicLineBase64),
                    isEncrypted: true)
            }
            if text.contains(KeyImportFixtures.ed25519OpenSSH) {
                return InspectedPrivateKey(
                    algorithm: KeyImportFixtures.ed25519PublicLineAlgorithm,
                    publicKeyBlob: self.blob(KeyImportFixtures.ed25519PublicLineBase64),
                    isEncrypted: false)
            }
            throw PrivateKeyInspectionError.notAKey
        }
    }

    private func model() -> KeyImportModel {
        KeyImportModel(inspector: scriptedInspector())
    }

    private func assertFailure(_ outcome: KeyImportOutcome, kind: KeyImportFailure.Kind, contains fragment: String, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .failure(failure) = outcome else {
            XCTFail("expected failure \(kind), got \(outcome)", file: file, line: line)
            return
        }
        XCTAssertEqual(failure.kind, kind, file: file, line: line)
        XCTAssertTrue(failure.message.contains(fragment), "\(failure.message)", file: file, line: line)
    }

    private func imported(_ outcome: KeyImportOutcome, file: StaticString = #filePath, line: UInt = #line) -> ImportedKey {
        guard case let .imported(key) = outcome else {
            XCTFail("expected imported, got \(outcome)", file: file, line: line)
            return ImportedKey(text: "", passphrase: nil, algorithm: "", fingerprint: "", publicKeyLine: "")
        }
        return key
    }

    func testNotAKeyShowsItsOwnMessage() {
        assertFailure(
            model().attempt(text: "hello, this is not a key", passphrase: nil),
            kind: .notAKey, contains: "does not look like a private key")
        assertFailure(
            model().attempt(text: "   ", passphrase: nil),
            kind: .notAKey, contains: "does not look like a private key")
        assertFailure(
            model().attempt(text: "-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----", passphrase: nil),
            kind: .unsupported, contains: "not supported")
    }

    func testTruncatedKeyShowsItsOwnMessage() {
        let truncated = String(KeyImportFixtures.ed25519OpenSSH.dropLast(80))
        assertFailure(
            model().attempt(text: truncated, passphrase: nil),
            kind: .truncated, contains: "cut off")
        let missingEnd = KeyImportFixtures.ed25519OpenSSH.components(separatedBy: "\n").dropLast().joined(separator: "\n")
        assertFailure(
            model().attempt(text: missingEnd, passphrase: nil),
            kind: .truncated, contains: "cut off")
    }

    func testWrongPassphraseShowsItsOwnMessage() {
        assertFailure(
            model().attempt(text: KeyImportFixtures.rsaPEMEncrypted, passphrase: "wrong"),
            kind: .wrongPassphrase, contains: "did not unlock")
    }

    func testEncryptedKeyWithoutPassphraseAsksForPassphrase() {
        assertFailure(
            model().attempt(text: KeyImportFixtures.rsaPEMEncrypted, passphrase: nil),
            kind: .passphraseRequired, contains: "encrypted")
        assertFailure(
            model().attempt(text: KeyImportFixtures.rsaPEMEncrypted, passphrase: ""),
            kind: .passphraseRequired, contains: "encrypted")
    }

    func testUnsupportedEncryptedPKCS8ShowsNR23Message() {
        assertFailure(
            model().attempt(text: KeyImportFixtures.encryptedPKCS8, passphrase: "test-pass-56a"),
            kind: .unsupported, contains: "encrypted PKCS#8 keys are not supported")
    }

    func testFourMalformedMessagesAreDistinct() {
        let messages = [
            model().attempt(text: "nope", passphrase: nil),
            model().attempt(text: String(KeyImportFixtures.ed25519OpenSSH.dropLast(40)), passphrase: nil),
            model().attempt(text: KeyImportFixtures.rsaPEMEncrypted, passphrase: "wrong"),
            model().attempt(text: KeyImportFixtures.encryptedPKCS8, passphrase: nil),
        ].map { outcome -> String in
            guard case let .failure(failure) = outcome else { return "<imported>" }
            return failure.message
        }
        XCTAssertEqual(Set(messages).count, 4)
    }

    func testEd25519OpenSSHImportsWithFingerprintAndPublicLine() {
        let key = imported(model().attempt(text: KeyImportFixtures.ed25519OpenSSH, passphrase: nil))
        let expectedBlob = blob(KeyImportFixtures.ed25519PublicLineBase64)
        let expectedFingerprint = "SHA256:" + Data(SHA256.hash(data: expectedBlob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(key.algorithm, "ssh-ed25519")
        XCTAssertEqual(key.fingerprint, expectedFingerprint)
        XCTAssertEqual(key.publicKeyLine, "ssh-ed25519 \(KeyImportFixtures.ed25519PublicLineBase64)")
        XCTAssertEqual(key.text, KeyImportFixtures.ed25519OpenSSH)
        XCTAssertNil(key.passphrase)
    }

    func testEncryptedOpenSSHImportsAndKeepsPassphrase() {
        let key = imported(model().attempt(text: KeyImportFixtures.ed25519OpenSSHEncrypted, passphrase: "test-pass-56a"))
        XCTAssertEqual(key.algorithm, "ssh-ed25519")
        XCTAssertEqual(key.passphrase, "test-pass-56a")
        XCTAssertEqual(key.publicKeyLine, "ssh-ed25519 \(KeyImportFixtures.ed25519EncryptedPublicLineBase64)")
    }

    func testTraditionalEncryptedRSAPEMImportsWithCorrectPassphrase() {
        let key = imported(model().attempt(text: KeyImportFixtures.rsaPEMEncrypted, passphrase: "test-pass-56a"))
        XCTAssertEqual(key.algorithm, "ssh-rsa")
        XCTAssertEqual(key.passphrase, "test-pass-56a")
    }

    func testExplicitParameterECPEMImports() {
        let key = imported(model().attempt(text: KeyImportFixtures.ecPEMExplicitParameters, passphrase: nil))
        XCTAssertEqual(key.algorithm, "ecdsa-sha2-nistp256")
        XCTAssertEqual(key.publicKeyLine, "ecdsa-sha2-nistp256 \(KeyImportFixtures.ecPublicLineBase64)")
    }

    func testInspectorErrorsMapToFailureKinds() {
        let throwing = KeyImportModel(inspector: { _, _ in throw PrivateKeyInspectionError.truncated })
        assertFailure(
            throwing.attempt(text: KeyImportFixtures.ed25519OpenSSH, passphrase: nil),
            kind: .truncated, contains: "cut off")
    }

    func testFileDataDecodesUTF8AndRejectsBinary() {
        let key = imported(model().attempt(fileData: Data(KeyImportFixtures.ed25519OpenSSH.utf8), passphrase: nil))
        XCTAssertEqual(key.algorithm, "ssh-ed25519")
        assertFailure(
            model().attempt(fileData: Data([0x00, 0xFF, 0xFE, 0x01]), passphrase: nil),
            kind: .notAKey, contains: "does not look like a private key")
    }

    func testPublicKeyDetailsCarryAlgorithmFingerprintAndLine() {
        let key = imported(model().attempt(text: KeyImportFixtures.ed25519OpenSSH, passphrase: nil))
        let details = PublicKeyDetails(imported: key)
        XCTAssertEqual(details.algorithm, "ssh-ed25519")
        XCTAssertEqual(details.fingerprint, key.fingerprint)
        XCTAssertEqual(details.publicKeyLine, key.publicKeyLine)
        XCTAssertEqual(details.wrappedFingerprint.replacingOccurrences(of: "\n", with: ""), key.fingerprint)
        XCTAssertFalse(details.publicKeyLine.contains("BEGIN"))
    }
}
