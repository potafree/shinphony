package net.potafree.shinphony.core.mosh

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class MoshCryptoTest {

    @Test
    fun aes128EncryptsAndDecryptsKnownNistVector() {
        val key = MoshCrypto.hexToBytes("000102030405060708090A0B0C0D0E0F")
        val plaintext = MoshCrypto.hexToBytes("00112233445566778899AABBCCDDEEFF")
        val expectedCiphertext = MoshCrypto.hexToBytes("69C4E0D86A7B0430D8CDB78070B4C55A")

        val aes = Aes128(key)
        assertArrayEquals(expectedCiphertext, aes.encryptBlock(plaintext))
        assertArrayEquals(plaintext, aes.decryptBlock(expectedCiphertext))
    }

    @Test
    fun aes128ValidatesKeyAndBlockLengths() {
        assertThrows(MoshCryptoException.InvalidKeyLength::class.java) {
            Aes128(ByteArray(15))
        }
        val aes = Aes128(ByteArray(16))
        assertThrows(MoshCryptoException.InvalidBlockLength::class.java) {
            aes.encryptBlock(ByteArray(15))
        }
        assertThrows(MoshCryptoException.InvalidBlockLength::class.java) {
            aes.decryptBlock(ByteArray(17))
        }
    }

    @Test
    fun moshKeyParsesPrintableBase64RedactsToStringAndClearsMaterial() {
        val raw = MoshCrypto.hexToBytes("000102030405060708090A0B0C0D0E0F")
        val keyFromRaw = MoshKey.fromRaw(raw)
        val printable = keyFromRaw.printable()
        assertEquals(22, printable.length)

        val decoded = MoshKey.fromPrintable(printable)
        assertArrayEquals(raw, decoded.toRawBytes())
        assertEquals(keyFromRaw, decoded)

        // Redacted toString() must never leak printable key or hex bytes.
        val str = decoded.toString()
        assertFalse(str.contains(printable))
        assertFalse(str.contains("00010203"))
        assertTrue(str.contains("REDACTED"))

        // clear() zeroes internal key bytes and marks key cleared.
        assertFalse(decoded.isCleared)
        decoded.clear()
        assertTrue(decoded.isCleared)
        assertThrows(IllegalStateException::class.java) { decoded.toRawBytes() }
        assertThrows(IllegalStateException::class.java) { decoded.printable() }

        // Invalid key sizes and encodings rejected.
        assertThrows(MoshCryptoException.InvalidPrintableKeyLength::class.java) {
            MoshKey.fromRaw(ByteArray(15))
        }
        assertThrows(MoshCryptoException.InvalidPrintableKeyLength::class.java) {
            MoshKey.fromPrintable("too-short")
        }
        assertThrows(MoshCryptoException.InvalidPrintableKeyEncoding::class.java) {
            MoshKey.fromPrintable("!".repeat(22))
        }

        val generated = MoshKey.generate()
        assertEquals(22, generated.printable().length)
        assertEquals(16, generated.toRawBytes().size)
        generated.close()
        assertTrue(generated.isCleared)
    }

    @Test
    fun nonceUtilitiesValidateAndFormatMoshNonce() {
        assertEquals(12, OcbNonce.random().size)
        assertEquals(1, OcbNonce.random(1).size)
        assertEquals(15, OcbNonce.random(15).size)

        assertThrows(MoshCryptoException.InvalidNonceLength::class.java) { OcbNonce.random(0) }
        assertThrows(MoshCryptoException.InvalidNonceLength::class.java) { OcbNonce.random(16) }

        val nonce = OcbNonce.from(messageId = 0x11223344, sequence = 0x5566778899AABBCC)
        assertArrayEquals(MoshCrypto.hexToBytes("112233445566778899AABBCC"), nonce)
        OcbNonce.validate(nonce)
        assertThrows(MoshCryptoException.InvalidNonceLength::class.java) { OcbNonce.validate(ByteArray(0)) }

        // Mosh wire nonce: 4 zero bytes + 8-byte directional sequence.
        val moshNonce = OcbNonce.from(messageId = 0, sequence = Long.MIN_VALUE or 42L)
        assertArrayEquals(MoshCrypto.hexToBytes("00000000800000000000002A"), moshNonce)
    }

    @Test
    fun rfc7253AppendixAOfficialAes128Ocb3Vectors() {
        val key = MoshCrypto.hexToBytes("000102030405060708090A0B0C0D0E0F")
        val cipher = OcbCipher(key, tagLength = 16)

        // Vector 1: empty AAD, empty P
        val nonce1 = MoshCrypto.hexToBytes("BBAA99887766554433221100")
        val expected1 = MoshCrypto.hexToBytes("785407BFFFC8AD9EDCC5520AC9111EE6")
        val sealed1 = cipher.seal(ByteArray(0), nonce1, ByteArray(0))
        assertEquals(0, sealed1.ciphertext.size)
        assertArrayEquals(expected1, sealed1.tag)
        assertArrayEquals(ByteArray(0), cipher.open(sealed1.ciphertext, nonce1, sealed1.tag))

        // Vector 2: 000102030405060708090A0B nonce, empty AAD, empty P (from iOS ShinMosh)
        val nonceEmpty = MoshCrypto.hexToBytes("000102030405060708090A0B")
        val expectedEmptyTag = MoshCrypto.hexToBytes("197B9C3C441D3C83EAFB2BEF633B9182")
        val sealedEmpty = cipher.seal(ByteArray(0), nonceEmpty)
        assertEquals(0, sealedEmpty.ciphertext.size)
        assertArrayEquals(expectedEmptyTag, sealedEmpty.tag)

        // Vector 3: 8-byte AAD, 8-byte P
        val nonce3 = MoshCrypto.hexToBytes("BBAA99887766554433221101")
        val a3 = MoshCrypto.hexToBytes("0001020304050607")
        val p3 = MoshCrypto.hexToBytes("0001020304050607")
        val expected3 = MoshCrypto.hexToBytes("6820B3657B6F615A5725BDA0D3B4EB3A257C9AF1F8F03009")
        val sealed3 = cipher.seal(p3, nonce3, a3)
        assertArrayEquals(expected3, sealed3.ciphertext + sealed3.tag)
        assertArrayEquals(p3, cipher.open(sealed3.ciphertext, nonce3, sealed3.tag, a3))

        // Vector 4: 40-byte AAD + 40-byte P (multi-block + partial block)
        val nonceMulti = MoshCrypto.hexToBytes("BBAA9988776655443322110F")
        val aadMulti = MoshCrypto.hexToBytes(
            "000102030405060708090A0B0C0D0E0F101112131415161718191A1B1C1D1E1F2021222324252627",
        )
        val expectedMulti = MoshCrypto.hexToBytes(
            "4412923493C57D5DE0D700F753CCE0D1D2D95060122E9F15A5DDBFC5787E50B5" +
                "CC55EE507BCB084E240A353649432AC6C1BDA9ACBA93F56D",
        )
        val sealedMulti = cipher.seal(aadMulti, nonceMulti, aadMulti)
        assertArrayEquals(expectedMulti, sealedMulti.ciphertext + sealedMulti.tag)
        assertArrayEquals(aadMulti, cipher.open(sealedMulti.ciphertext, nonceMulti, sealedMulti.tag, aadMulti))

        // Vector 5: 96-bit tag (12 bytes), empty AAD/P + 40-byte AAD/P (verified against RFC 7253 & OpenSSL EVP_aes_128_ocb)
        val cipher96 = OcbCipher(key, tagLength = 12)
        val expected96Empty = MoshCrypto.hexToBytes("53556EF6EEFA1BDDE362562D")
        val sealed96Empty = cipher96.seal(ByteArray(0), nonce1, ByteArray(0))
        assertArrayEquals(expected96Empty, sealed96Empty.tag)
        assertArrayEquals(ByteArray(0), cipher96.open(sealed96Empty.ciphertext, nonce1, sealed96Empty.tag))

        val expected96 = MoshCrypto.hexToBytes(
            "645737A77D67B4BB743488055352818546F6DBA88A0BCCD9C872194A37518DAE" +
                "5E18F6717B4D618BEA35C47EE33B830811407921",
        )
        val sealed96 = cipher96.seal(aadMulti, nonceMulti, aadMulti)
        assertArrayEquals(expected96, sealed96.ciphertext + sealed96.tag)
        assertArrayEquals(aadMulti, cipher96.open(sealed96.ciphertext, nonceMulti, sealed96.tag, aadMulti))
    }

    @Test
    fun ocbRejectsTamperingAndInvalidParameters() {
        assertThrows(MoshCryptoException.InvalidTagLength::class.java) { OcbCipher(ByteArray(16), tagLength = 0) }
        assertThrows(MoshCryptoException.InvalidTagLength::class.java) { OcbCipher(ByteArray(16), tagLength = 17) }
        assertThrows(MoshCryptoException.InvalidKeyLength::class.java) { OcbCipher(ByteArray(15)) }

        val key = MoshCrypto.hexToBytes("000102030405060708090A0B0C0D0E0F")
        val cipher = OcbCipher(key, tagLength = 12)
        val nonce = MoshCrypto.hexToBytes("0102030405060708090A0B0C")
        val pt = byteArrayOf(1, 2, 3, 4, 5)
        val aad = byteArrayOf(9, 10)
        val box = cipher.seal(pt, nonce, aad)

        assertThrows(MoshCryptoException.InvalidTagLength::class.java) {
            cipher.open(box.ciphertext, nonce, box.tag.copyOf(box.tag.size - 1), aad)
        }

        val tamperedTag = box.tag.copyOf().apply { this[0] = (this[0].toInt() xor 0x01).toByte() }
        assertThrows(MoshCryptoException.AuthenticationFailed::class.java) {
            cipher.open(box.ciphertext, nonce, tamperedTag, aad)
        }

        val tamperedCt = box.ciphertext.copyOf().apply { this[0] = (this[0].toInt() xor 0x80).toByte() }
        assertThrows(MoshCryptoException.AuthenticationFailed::class.java) {
            cipher.open(tamperedCt, nonce, box.tag, aad)
        }

        assertThrows(MoshCryptoException.AuthenticationFailed::class.java) {
            cipher.open(box.ciphertext, nonce, box.tag, byteArrayOf(9, 11))
        }

        assertFalse(MoshCrypto.constantTimeEquals(byteArrayOf(0x01, 0x02), byteArrayOf(0x01)))
        assertTrue(MoshCrypto.constantTimeEquals(byteArrayOf(0xAA.toByte(), 0xBB.toByte()), byteArrayOf(0xAA.toByte(), 0xBB.toByte())))
    }
}
