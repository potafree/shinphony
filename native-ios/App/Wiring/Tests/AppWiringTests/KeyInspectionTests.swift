import AppWiring
import ShinSSH
import XCTest

final class KeyInspectionTests: XCTestCase {
    func testSSHKeyErrorsMapToTheImportPageClasses() {
        XCTAssertEqual(KeyInspection.classify(.passphraseIncorrect), .wrongPassphrase)
        XCTAssertEqual(KeyInspection.classify(SSHPrivateKeyInfo.encryptedPKCS8Refused), .unsupportedFormat)
        XCTAssertEqual(KeyInspection.classify(.invalidPrivateKey(code: -16, message: "truncated openssh-key-v1")), .truncated)
        XCTAssertEqual(KeyInspection.classify(.invalidPrivateKey(code: -16, message: "bad PKCS#1")), .truncated)
        XCTAssertEqual(KeyInspection.classify(.invalidPrivateKey(code: -16, message: "no PEM block")), .notAKey)
        XCTAssertEqual(KeyInspection.classify(.invalidPrivateKey(code: -16, message: "unsupported EC curve")), .unsupportedFormat)
    }

    func testAKeyWithoutAPEMBlockIsNotAKey() {
        XCTAssertThrowsError(try KeyInspection.inspect("hello", passphrase: nil)) { error in
            XCTAssertEqual(error as? KeyInspectionClass, .notAKey)
        }
    }
}
