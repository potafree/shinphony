import Foundation
import XCTest
@testable import ShinMosh

final class MoshCryptoTests: XCTestCase {
    func testAES128EncryptsAndDecryptsKnownNISTBlockVector() throws {
        let key = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let plaintext = try moshHexToData("00112233445566778899AABBCCDDEEFF")
        let expectedCiphertext = try moshHexToData("69C4E0D86A7B0430D8CDB78070B4C55A")

        let aes = try AES128(key: key)
        XCTAssertEqual(try aes.encryptBlock(plaintext), expectedCiphertext)
        XCTAssertEqual(try aes.decryptBlock(expectedCiphertext), plaintext)
    }

    func testAES128ValidatesKeyAndBlockLengths() throws {
        XCTAssertThrowsError(try AES128(key: Data(count: 15))) { error in
            XCTAssertEqual(error as? AES128Error, .invalidKeyLength(15))
        }

        let aes = try AES128(key: Data(count: 16))
        XCTAssertThrowsError(try aes.encryptBlock(Data(count: 15))) { error in
            XCTAssertEqual(error as? AES128Error, .invalidBlockLength(15))
        }
        XCTAssertThrowsError(try aes.decryptBlock(Data(count: 15))) { error in
            XCTAssertEqual(error as? AES128Error, .invalidBlockLength(15))
        }
    }

    func testNonceAndPrintableKeyUtilitiesMatchMoshBehavior() throws {
        XCTAssertEqual(try OCBNonce.random().count, OCBNonce.recommendedLength)
        XCTAssertEqual(try OCBNonce.random(length: 1).count, 1)
        XCTAssertEqual(try OCBNonce.random(length: 15).count, 15)

        XCTAssertThrowsError(try OCBNonce.random(length: 0)) { error in
            XCTAssertEqual(error as? OCBCipherError, .invalidNonceLength(0))
        }
        XCTAssertThrowsError(try OCBNonce.random(length: 16)) { error in
            XCTAssertEqual(error as? OCBCipherError, .invalidNonceLength(16))
        }

        let nonce = OCBNonce.from(messageId: 0x11223344, sequence: 0x5566778899AABBCC)
        XCTAssertEqual(nonce, try moshHexToData("112233445566778899AABBCC"))
        try OCBNonce.validate(nonce)
        XCTAssertThrowsError(try OCBNonce.validate(Data())) { error in
            XCTAssertEqual(error as? OCBCipherError, .invalidNonceLength(0))
        }

        let raw = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let keyFromRaw = try MoshBase64Key(raw: raw)
        let printable = keyFromRaw.printable
        XCTAssertEqual(printable.count, 22)
        XCTAssertEqual(try MoshBase64Key(printable: printable).raw, raw)

        XCTAssertThrowsError(try MoshBase64Key(raw: Data(count: 15))) { error in
            XCTAssertEqual(error as? OCBCipherError, .invalidPrintableKeyLength(15))
        }
        XCTAssertThrowsError(try MoshBase64Key(printable: "too-short")) { error in
            XCTAssertEqual(error as? OCBCipherError, .invalidPrintableKeyLength(9))
        }
        XCTAssertThrowsError(try MoshBase64Key(printable: String(repeating: "!", count: 22))) { error in
            XCTAssertEqual(error as? OCBCipherError, .invalidPrintableKeyEncoding)
        }
    }

    func testOCBSealsAndOpensAcrossBlockAndAssociatedDataShapes() throws {
        let key = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let cipher = try OCBCipher(key: key)
        let nonceBitShiftZero = try moshHexToData("0102030405060708090A0B00")

        let emptyBox = try cipher.seal(plaintext: Data(), nonce: nonceBitShiftZero)
        XCTAssertTrue(
            try cipher.open(
                ciphertext: emptyBox.ciphertext,
                nonce: nonceBitShiftZero,
                tag: emptyBox.tag
            ).isEmpty
        )

        let oneBlockPlaintext = Data((0..<16).map { UInt8($0) })
        let oneBlockAd = Data((0..<16).map { UInt8($0 + 100) })
        let exactBox = try cipher.seal(
            plaintext: oneBlockPlaintext,
            nonce: nonceBitShiftZero,
            associatedData: oneBlockAd
        )
        XCTAssertEqual(
            try cipher.open(
                ciphertext: exactBox.ciphertext,
                nonce: nonceBitShiftZero,
                tag: exactBox.tag,
                associatedData: oneBlockAd
            ),
            oneBlockPlaintext
        )

        let nonceBitShiftNonZero = try moshHexToData("A102030405060708090A0B01")
        let mixedPlaintext = Data((0..<37).map { UInt8(($0 * 7) & 0xFF) })
        let mixedAd = Data((0..<19).map { UInt8(($0 * 11) & 0xFF) })
        let mixedBox = try cipher.seal(
            plaintext: mixedPlaintext,
            nonce: nonceBitShiftNonZero,
            associatedData: mixedAd
        )
        XCTAssertEqual(
            try cipher.open(
                ciphertext: mixedBox.ciphertext,
                nonce: nonceBitShiftNonZero,
                tag: mixedBox.tag,
                associatedData: mixedAd
            ),
            mixedPlaintext
        )
    }

    func testOCBReportsValidationAndAuthenticationErrors() throws {
        XCTAssertThrowsError(try OCBCipher(key: Data(count: 16), tagLength: 0)) { error in
            XCTAssertEqual(error as? OCBCipherError, .invalidTagLength(0))
        }
        XCTAssertThrowsError(try OCBCipher(key: Data(count: 16), tagLength: 17)) { error in
            XCTAssertEqual(error as? OCBCipherError, .invalidTagLength(17))
        }
        XCTAssertThrowsError(try OCBCipher(key: Data(count: 15))) { error in
            XCTAssertEqual(error as? AES128Error, .invalidKeyLength(15))
        }

        let key = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let cipher12 = try OCBCipher(key: key, tagLength: 12)
        let nonce = try moshHexToData("0102030405060708090A0B0C")
        let box = try cipher12.seal(
            plaintext: Data([1, 2, 3]),
            nonce: nonce,
            associatedData: Data([9])
        )

        XCTAssertThrowsError(
            try cipher12.open(
                ciphertext: box.ciphertext,
                nonce: nonce,
                tag: Data(box.tag.prefix(box.tag.count - 1)),
                associatedData: Data([9])
            )
        ) { error in
            XCTAssertEqual(error as? OCBCipherError, .invalidTagLength(11))
        }

        var tamperedTag = box.tag
        tamperedTag[0] ^= 0x01
        XCTAssertThrowsError(
            try cipher12.open(
                ciphertext: box.ciphertext,
                nonce: nonce,
                tag: tamperedTag,
                associatedData: Data([9])
            )
        ) { error in
            XCTAssertEqual(error as? OCBCipherError, .authenticationFailed)
        }
    }

    func testConstantTimeEqualityAndRFC7253Vectors() throws {
        XCTAssertFalse(OCBTestHooks.constantTimeEqual(Data([0x01, 0x02]), Data([0x01])))
        XCTAssertTrue(OCBTestHooks.constantTimeEqual(Data([0xAA, 0xBB]), Data([0xAA, 0xBB])))

        let key = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let cipher = try OCBCipher(key: key)

        // RFC 7253 Appendix A: empty AAD, empty P
        let nonceEmpty = try moshHexToData("000102030405060708090A0B")
        let expectedEmptyTag = try moshHexToData("197B9C3C441D3C83EAFB2BEF633B9182")
        let sealedEmpty = try cipher.seal(plaintext: Data(), nonce: nonceEmpty)
        XCTAssertTrue(sealedEmpty.ciphertext.isEmpty)
        XCTAssertEqual(sealedEmpty.tag, expectedEmptyTag)

        // RFC 7253 Appendix A: 40-byte AAD + 40-byte P (multi-block + partial block)
        let nonceMulti = try moshHexToData("BBAA9988776655443322110F")
        let aadMulti = try moshHexToData(
            "000102030405060708090A0B0C0D0E0F101112131415161718191A1B1C1D1E1F2021222324252627"
        )
        let ptMulti = aadMulti
        let expectedMultiCombined = try moshHexToData(
            "4412923493C57D5DE0D700F753CCE0D1D2D95060122E9F15A5DDBFC5787E50B5"
            + "CC55EE507BCB084E240A353649432AC6C1BDA9ACBA93F56D"
        )
        let sealedMulti = try cipher.seal(
            plaintext: ptMulti,
            nonce: nonceMulti,
            associatedData: aadMulti
        )
        XCTAssertEqual(sealedMulti.ciphertext + sealedMulti.tag, expectedMultiCombined)
        XCTAssertEqual(
            try cipher.open(
                ciphertext: sealedMulti.ciphertext,
                nonce: nonceMulti,
                tag: sealedMulti.tag,
                associatedData: aadMulti
            ),
            ptMulti
        )
    }
}
