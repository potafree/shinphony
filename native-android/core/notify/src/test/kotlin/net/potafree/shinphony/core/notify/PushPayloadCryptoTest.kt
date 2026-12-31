package net.potafree.shinphony.core.notify

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class PushPayloadCryptoTest {
    private val keyBytes = ByteArray(32) { (it + 1).toByte() }
    private val aad = "shinphony-notify-v1:A5MFjVveSmFFyXjgEwCOLa".toByteArray(Charsets.UTF_8)
    private val nonce = ByteArray(12) { (0x30 + it).toByte() }

    @Test
    fun chaCha20Poly1305RoundTripsAndAuthenticatesAad() {
        val plaintext = """{"title":"Deploy finished","body":"All checks green"}""".toByteArray(Charsets.UTF_8)
        SensitiveKeyMaterial(keyBytes.copyOf()).use { key ->
            val envelope = PushPayloadCrypto.encrypt(
                plaintext = plaintext,
                key = key,
                aad = aad,
                cipher = PushCipherSuite.CHACHA20_POLY1305,
                nonce = nonce,
            )
            assertEquals(1, envelope.version)
            assertEquals(PushCipherSuite.CHACHA20_POLY1305, envelope.cipher)
            assertEquals(12, envelope.nonce.size)
            assertEquals(plaintext.size + 16, envelope.ciphertextAndTag.size)

            val decrypted = PushPayloadCrypto.decrypt(envelope, key, aad)
            assertArrayEquals(plaintext, decrypted)

            assertThrows(PushCryptoException::class.java) {
                PushPayloadCrypto.decrypt(envelope, key, "wrong-aad".toByteArray(Charsets.UTF_8))
            }
            val tampered = envelope.ciphertextAndTag.copyOf().also { it[0] = (it[0].toInt() xor 0x01).toByte() }
            assertThrows(PushCryptoException::class.java) {
                PushPayloadCrypto.decrypt(envelope.copy(ciphertextAndTag = tampered), key, aad)
            }
        }
    }

    @Test
    fun aes256GcmRoundTripsAndRejectsWrongKey() {
        val plaintext = "Approval needed for prod deploy".toByteArray(Charsets.UTF_8)
        SensitiveKeyMaterial(keyBytes.copyOf()).use { key ->
            val envelope = PushPayloadCrypto.encrypt(
                plaintext = plaintext,
                key = key,
                aad = aad,
                cipher = PushCipherSuite.AES_256_GCM,
                nonce = nonce,
            )
            assertEquals(PushCipherSuite.AES_256_GCM, envelope.cipher)
            val decrypted = PushPayloadCrypto.decrypt(envelope, key, aad)
            assertArrayEquals(plaintext, decrypted)

            SensitiveKeyMaterial(ByteArray(32) { 9.toByte() }).use { wrongKey ->
                assertThrows(PushCryptoException::class.java) {
                    PushPayloadCrypto.decrypt(envelope, wrongKey, aad)
                }
            }
        }
    }

    @Test
    fun hkdfSha256DerivesDeterministicRfc5869Vector() {
        // RFC 5869 Appendix A.1 Test Case 1
        val ikm = ByteArray(22) { 0x0b.toByte() }
        val salt = hexToBytes("000102030405060708090a0b0c")
        val info = hexToBytes("f0f1f2f3f4f5f6f7f8f9")
        val okm = PushPayloadCrypto.hkdfSha256(ikm = ikm, salt = salt, info = info, length = 42)
        assertEquals(
            "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865",
            okm.toHex(),
        )
    }

    @Test
    fun enforcesMax64KiBPlaintextAndCiphertextBounds() {
        val maxPlaintext = ByteArray(65_536) { 0x41 }
        val oversizedPlaintext = ByteArray(65_537) { 0x41 }
        SensitiveKeyMaterial(keyBytes.copyOf()).use { key ->
            val okEnv = PushPayloadCrypto.encrypt(maxPlaintext, key, aad, nonce = nonce)
            assertEquals(65_536 + 16, okEnv.ciphertextAndTag.size)
            assertArrayEquals(maxPlaintext, PushPayloadCrypto.decrypt(okEnv, key, aad))

            assertThrows(PushCryptoException::class.java) {
                PushPayloadCrypto.encrypt(oversizedPlaintext, key, aad, nonce = nonce)
            }
            val oversizedCipher = EncryptedPushEnvelope(
                version = 1,
                cipher = PushCipherSuite.CHACHA20_POLY1305,
                nonce = nonce,
                ciphertextAndTag = ByteArray(65_536 + 17),
            )
            assertThrows(PushCryptoException::class.java) {
                PushPayloadCrypto.decrypt(oversizedCipher, key, aad)
            }
            val truncatedCipher = EncryptedPushEnvelope(
                version = 1,
                cipher = PushCipherSuite.CHACHA20_POLY1305,
                nonce = nonce,
                ciphertextAndTag = ByteArray(15),
            )
            assertThrows(PushCryptoException::class.java) {
                PushPayloadCrypto.decrypt(truncatedCipher, key, aad)
            }
        }
    }

    @Test
    fun wipeZeroesKeyAndRedactsToString() {
        val raw = keyBytes.copyOf()
        val secret = SensitiveKeyMaterial(raw)
        val env = PushPayloadCrypto.encrypt("secret-body".toByteArray(), secret, aad, nonce = nonce)

        assertFalse(secret.toString().contains("0102"))
        assertFalse(secret.toString().contains(PushPayloadCrypto.encodeBase64Url(keyBytes)))
        assertFalse(env.toString().contains(PushPayloadCrypto.encodeBase64Url(env.ciphertextAndTag)))

        assertFalse(secret.isWiped)
        secret.wipe()
        assertTrue(secret.isWiped)
        assertThrows(IllegalStateException::class.java) {
            secret.copyBytes()
        }
        assertThrows(IllegalStateException::class.java) {
            PushPayloadCrypto.decrypt(env, secret, aad)
        }
    }

    @Test
    fun generatesRandomNoncesWhenOmittedAndValidatesBase64Url() {
        SensitiveKeyMaterial(keyBytes.copyOf()).use { key ->
            val a = PushPayloadCrypto.encrypt("hi".toByteArray(), key, aad)
            val b = PushPayloadCrypto.encrypt("hi".toByteArray(), key, aad)
            assertNotEquals(a.nonce.toHex(), b.nonce.toHex())
        }
        val sample = "shinphony-notify-v1".toByteArray(Charsets.UTF_8)
        val encoded = PushPayloadCrypto.encodeBase64Url(sample)
        assertFalse(encoded.contains('='))
        assertArrayEquals(sample, PushPayloadCrypto.decodeBase64Url(encoded))
        assertNull(PushPayloadCrypto.decodeBase64Url("bad!base64"))
        assertNull(PushPayloadCrypto.decodeBase64Url("A".repeat(4097)))
    }

    @Test
    fun derivesV1PayloadKeyAndRejectsInvalidNonceOrVersion() {
        val epk = ByteArray(32) { 0x11 }
        val receiver = ByteArray(32) { 0x22 }
        val salt = epk + receiver
        SensitiveKeyMaterial(keyBytes.copyOf()).use { shared ->
            val derived = PushPayloadCrypto.derivePayloadKey(shared, salt)
            assertNotNull(derived)
            derived.use { key ->
                assertEquals(32, key.size)
                assertThrows(PushCryptoException::class.java) {
                    PushPayloadCrypto.encrypt("x".toByteArray(), key, aad, nonce = ByteArray(8))
                }
                val badVersion = EncryptedPushEnvelope(
                    version = 2,
                    cipher = PushCipherSuite.CHACHA20_POLY1305,
                    nonce = nonce,
                    ciphertextAndTag = ByteArray(32),
                )
                assertThrows(PushCryptoException::class.java) {
                    PushPayloadCrypto.decrypt(badVersion, key, aad)
                }
            }
        }
    }

    @Test
    fun x25519SealAndDecryptMatchHookDomainAndHostRefAad() {
        val phonePriv = ByteArray(X25519.KEY_SIZE_BYTES) { (it + 17).toByte() }
        val phonePub = X25519.publicKeyFromPrivate(phonePriv)
        val ephPriv = ByteArray(X25519.KEY_SIZE_BYTES) { (it + 53).toByte() }
        val hostRef = "AbCdEfGhIjKlMnOpQrStUv"
        val hostAad = PushPayloadCrypto.aadForHostRef(hostRef)
        assertEquals("shinphony-notify-v1$hostRef", String(hostAad, Charsets.UTF_8))

        val plaintext = """{"category":"question","title":"Ship?"}""".toByteArray(Charsets.UTF_8)
        val envelope = PushPayloadCrypto.sealX25519(
            plaintext = plaintext,
            recipientPublicKey = phonePub,
            aad = hostAad,
            ephemeralPrivateKey = ephPriv,
            nonce = nonce,
        )
        assertNotNull(envelope.epk)
        assertEquals(X25519.KEY_SIZE_BYTES, envelope.epk!!.size)

        SensitiveKeyMaterial(phonePriv).use { priv ->
            val opened = PushPayloadCrypto.decryptX25519(envelope, priv, hostAad)
            assertArrayEquals(plaintext, opened)

            assertThrows(PushCryptoException::class.java) {
                PushPayloadCrypto.decryptX25519(envelope, priv, PushPayloadCrypto.aadForHostRef("WrongHostRef0123456789"))
            }
        }
    }

    private fun hexToBytes(hex: String): ByteArray {
        val clean = hex.replace(" ", "")
        return ByteArray(clean.length / 2) { i ->
            clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
    }

    private fun ByteArray.toHex(): String = joinToString("") { "%02x".format(it) }
}
