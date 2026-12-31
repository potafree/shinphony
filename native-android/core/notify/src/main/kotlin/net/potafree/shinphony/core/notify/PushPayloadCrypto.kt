package net.potafree.shinphony.core.notify

import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

enum class PushCipherSuite(val jceTransformation: String, val keyAlgorithm: String) {
    CHACHA20_POLY1305("ChaCha20-Poly1305", "ChaCha20"),
    AES_256_GCM("AES/GCM/NoPadding", "AES"),
}

class PushCryptoException(message: String, cause: Throwable? = null) : RuntimeException(message, cause)

/**
 * Mutable key container that can be zeroed after use and never leaks raw bytes via [toString].
 */
class SensitiveKeyMaterial(bytes: ByteArray) : AutoCloseable {
    private val material: ByteArray = bytes.copyOf()

    @Volatile
    var isWiped: Boolean = false
        private set

    val size: Int
        get() = material.size

    fun copyBytes(): ByteArray {
        check(!isWiped) { "SensitiveKeyMaterial has already been wiped" }
        return material.copyOf()
    }

    fun wipe() {
        material.fill(0)
        isWiped = true
    }

    override fun close() = wipe()

    override fun toString(): String = "SensitiveKeyMaterial(***)"
}

data class EncryptedPushEnvelope(
    val version: Int = PushPayloadCrypto.ENVELOPE_VERSION_V1,
    val cipher: PushCipherSuite = PushCipherSuite.CHACHA20_POLY1305,
    val nonce: ByteArray,
    val ciphertextAndTag: ByteArray,
    val epk: ByteArray? = null,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is EncryptedPushEnvelope) return false
        return version == other.version &&
            cipher == other.cipher &&
            nonce.contentEquals(other.nonce) &&
            ciphertextAndTag.contentEquals(other.ciphertextAndTag) &&
            ((epk == null && other.epk == null) || (epk != null && other.epk != null && epk.contentEquals(other.epk)))
    }

    override fun hashCode(): Int {
        var result = version
        result = 31 * result + cipher.hashCode()
        result = 31 * result + nonce.contentHashCode()
        result = 31 * result + ciphertextAndTag.contentHashCode()
        result = 31 * result + (epk?.contentHashCode() ?: 0)
        return result
    }

    override fun toString(): String =
        "EncryptedPushEnvelope(v=$version, cipher=$cipher, nonceLen=${nonce.size}, ctLen=${ciphertextAndTag.size}, hasEpk=${epk != null})"
}

/**
 * Pure JDK `javax.crypto` E2E push payload crypto:
 * - RFC 5869 HKDF-SHA256
 * - RFC 8439 ChaCha20-Poly1305
 * - AES-256-GCM
 * Strictly enforces <= 64 KiB plaintext and <= 64 KiB + 16 byte ciphertext bounds.
 */
object PushPayloadCrypto {
    const val ENVELOPE_VERSION_V1: Int = 1
    const val KEY_SIZE_BYTES: Int = 32
    const val NONCE_SIZE_BYTES: Int = 12
    const val TAG_SIZE_BYTES: Int = 16
    const val MAX_PLAINTEXT_BYTES: Int = 65_536
    const val MAX_CIPHERTEXT_BYTES: Int = MAX_PLAINTEXT_BYTES + TAG_SIZE_BYTES
    const val MAX_BASE64URL_LENGTH: Int = 4_096

    val HKDF_INFO_V1: ByteArray = "shinphony-notify-v1".toByteArray(Charsets.UTF_8)
    val AAD_PREFIX_V1: ByteArray = "shinphony-notify-v1".toByteArray(Charsets.UTF_8)
    const val E2E_DOMAIN_V1: String = "shinphony-notify-v1"
    const val HOST_REF_DOMAIN_V1: String = "shinphony-hostref-v1"

    fun aadForHostRef(hostRef: String): ByteArray =
        (E2E_DOMAIN_V1 + hostRef).toByteArray(Charsets.UTF_8)

    /**
     * Exact wire-compatible hostRef matching `shinphony-hook/e2e.go` and iOS `PrivateNotifications.hostRef`:
     * `base64url(SHA-256("shinphony-hostref-v1" + profile))[:22]`.
     */
    fun hostRefForProfile(profile: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest((HOST_REF_DOMAIN_V1 + profile).toByteArray(Charsets.UTF_8))
        return encodeBase64Url(digest).take(22)
    }

    internal fun isAllZeroConstantTime(bytes: ByteArray): Boolean {
        var acc = 0
        for (b in bytes) {
            acc = acc or (b.toInt() and 0xFF)
        }
        return acc == 0
    }

    private const val HMAC_SHA256 = "HmacSHA256"
    private const val HASH_LEN = 32
    private val secureRandom = SecureRandom()
    private val base64UrlEncoder = Base64.getUrlEncoder().withoutPadding()
    private val base64UrlDecoder = Base64.getUrlDecoder()
    private val base64UrlRegex = Regex("^[A-Za-z0-9_-]*$")

    fun hkdfSha256(
        ikm: ByteArray,
        salt: ByteArray = ByteArray(HASH_LEN),
        info: ByteArray = HKDF_INFO_V1,
        length: Int = KEY_SIZE_BYTES,
    ): ByteArray {
        if (length <= 0 || length > 255 * HASH_LEN) {
            throw PushCryptoException("HKDF output length out of bounds: $length")
        }
        val effectiveSalt = if (salt.isEmpty()) ByteArray(HASH_LEN) else salt
        val prk = hmacSha256(effectiveSalt, ikm)
        val okm = ByteArray(length)
        var t = ByteArray(0)
        try {
            var offset = 0
            var counter = 1
            while (offset < length) {
                val mac = Mac.getInstance(HMAC_SHA256)
                mac.init(SecretKeySpec(prk, HMAC_SHA256))
                if (t.isNotEmpty()) mac.update(t)
                if (info.isNotEmpty()) mac.update(info)
                mac.update(counter.toByte())
                val next = mac.doFinal()
                t.fill(0)
                t = next
                val copyLen = minOf(t.size, length - offset)
                System.arraycopy(t, 0, okm, offset, copyLen)
                offset += copyLen
                counter++
            }
            return okm
        } finally {
            prk.fill(0)
            t.fill(0)
        }
    }

    fun derivePayloadKey(
        sharedSecret: SensitiveKeyMaterial,
        salt: ByteArray,
        info: ByteArray = HKDF_INFO_V1,
    ): SensitiveKeyMaterial {
        val ikm = sharedSecret.copyBytes()
        val derived = try {
            hkdfSha256(ikm = ikm, salt = salt, info = info, length = KEY_SIZE_BYTES)
        } finally {
            ikm.fill(0)
        }
        return try {
            SensitiveKeyMaterial(derived)
        } finally {
            derived.fill(0)
        }
    }

    /**
     * Single source of truth for Hook `e2e.go` key derivation:
     * `shared = X25519(privateKeySeed, epk)`, `salt = epk || phonePub`, `info = "shinphony-notify-v1"`.
     */
    fun deriveX25519PayloadKey(
        privateKeySeed: SensitiveKeyMaterial,
        ephemeralPublicKey: ByteArray,
        recipientPublicKey: ByteArray? = null,
        info: ByteArray = HKDF_INFO_V1,
    ): SensitiveKeyMaterial {
        val privBytes = privateKeySeed.copyBytes()
        var phonePub: ByteArray? = null
        var shared: ByteArray? = null
        try {
            if (privBytes.size != X25519.KEY_SIZE_BYTES) {
                throw PushCryptoException("Expected ${X25519.KEY_SIZE_BYTES}-byte X25519 private key")
            }
            if (ephemeralPublicKey.size != X25519.KEY_SIZE_BYTES) {
                throw PushCryptoException("Expected ${X25519.KEY_SIZE_BYTES}-byte ephemeral public key")
            }
            phonePub = recipientPublicKey?.copyOf() ?: X25519.publicKeyFromPrivate(privBytes)
            if (phonePub.size != X25519.KEY_SIZE_BYTES) {
                throw PushCryptoException("Expected ${X25519.KEY_SIZE_BYTES}-byte recipient public key")
            }
            shared = X25519.scalarMult(privBytes, ephemeralPublicKey)
            if (isAllZeroConstantTime(shared)) {
                throw PushCryptoException("Low-order X25519 shared secret rejected")
            }
            return SensitiveKeyMaterial(shared).use { sharedMaterial ->
                derivePayloadKey(
                    sharedSecret = sharedMaterial,
                    salt = ephemeralPublicKey + phonePub,
                    info = info,
                )
            }
        } catch (ex: PushCryptoException) {
            throw ex
        } catch (ex: IllegalArgumentException) {
            throw PushCryptoException("X25519 key derivation failed", ex)
        } finally {
            privBytes.fill(0)
            phonePub?.fill(0)
            shared?.fill(0)
        }
    }

    /**
     * Decrypts an X25519 + HKDF-SHA256 + ChaCha20-Poly1305 envelope matching `shinphony-hook/e2e.go`.
     */
    fun decryptX25519(
        envelope: EncryptedPushEnvelope,
        privateKeySeed: SensitiveKeyMaterial,
        aad: ByteArray,
        recipientPublicKey: ByteArray? = null,
    ): ByteArray {
        val epk = envelope.epk
            ?: throw PushCryptoException("Missing ephemeral public key for X25519 decryption")
        return deriveX25519PayloadKey(
            privateKeySeed = privateKeySeed,
            ephemeralPublicKey = epk,
            recipientPublicKey = recipientPublicKey,
            info = HKDF_INFO_V1,
        ).use { derivedKey ->
            decrypt(envelope = envelope, key = derivedKey, aad = aad)
        }
    }

    /**
     * Seals a plaintext using the exact `shinphony-hook/e2e.go` X25519 + HKDF-SHA256 + ChaCha20-Poly1305 scheme.
     */
    fun sealX25519(
        plaintext: ByteArray,
        recipientPublicKey: ByteArray,
        aad: ByteArray,
        ephemeralPrivateKey: ByteArray? = null,
        nonce: ByteArray? = null,
    ): EncryptedPushEnvelope {
        if (recipientPublicKey.size != X25519.KEY_SIZE_BYTES) {
            throw PushCryptoException("Expected ${X25519.KEY_SIZE_BYTES}-byte recipient public key")
        }
        val ephPriv = ephemeralPrivateKey?.copyOf()
            ?: ByteArray(X25519.KEY_SIZE_BYTES).also { secureRandom.nextBytes(it) }
        var shared: ByteArray? = null
        try {
            if (ephPriv.size != X25519.KEY_SIZE_BYTES) {
                throw PushCryptoException("Expected ${X25519.KEY_SIZE_BYTES}-byte ephemeral private key")
            }
            val epk = X25519.publicKeyFromPrivate(ephPriv)
            shared = X25519.scalarMult(ephPriv, recipientPublicKey)
            if (isAllZeroConstantTime(shared)) {
                throw PushCryptoException("Low-order X25519 recipient public key rejected")
            }
            return SensitiveKeyMaterial(shared).use { sharedMaterial ->
                derivePayloadKey(
                    sharedSecret = sharedMaterial,
                    salt = epk + recipientPublicKey,
                    info = HKDF_INFO_V1,
                ).use { derivedKey ->
                    encrypt(
                        plaintext = plaintext,
                        key = derivedKey,
                        aad = aad,
                        cipher = PushCipherSuite.CHACHA20_POLY1305,
                        nonce = nonce,
                        epk = epk,
                    )
                }
            }
        } catch (ex: PushCryptoException) {
            throw ex
        } catch (ex: IllegalArgumentException) {
            throw PushCryptoException("X25519 sealing failed", ex)
        } finally {
            ephPriv.fill(0)
            shared?.fill(0)
        }
    }

    fun encrypt(
        plaintext: ByteArray,
        key: SensitiveKeyMaterial,
        aad: ByteArray,
        cipher: PushCipherSuite = PushCipherSuite.CHACHA20_POLY1305,
        nonce: ByteArray? = null,
        epk: ByteArray? = null,
    ): EncryptedPushEnvelope {
        val keyBytes = key.copyBytes()
        try {
            if (keyBytes.size != KEY_SIZE_BYTES) {
                throw PushCryptoException("Expected $KEY_SIZE_BYTES-byte key")
            }
            if (plaintext.size > MAX_PLAINTEXT_BYTES) {
                throw PushCryptoException("Plaintext exceeds $MAX_PLAINTEXT_BYTES bytes")
            }
            val iv = if (nonce != null) {
                if (nonce.size != NONCE_SIZE_BYTES) {
                    throw PushCryptoException("Expected $NONCE_SIZE_BYTES-byte nonce")
                }
                nonce.copyOf()
            } else {
                ByteArray(NONCE_SIZE_BYTES).also { secureRandom.nextBytes(it) }
            }
            val jce = createCipher(cipher, Cipher.ENCRYPT_MODE, keyBytes, iv, aad)
            val sealed = jce.doFinal(plaintext)
            if (sealed.size > MAX_CIPHERTEXT_BYTES) {
                throw PushCryptoException("Ciphertext exceeds $MAX_CIPHERTEXT_BYTES bytes")
            }
            return EncryptedPushEnvelope(
                version = ENVELOPE_VERSION_V1,
                cipher = cipher,
                nonce = iv,
                ciphertextAndTag = sealed,
                epk = epk?.copyOf(),
            )
        } catch (e: PushCryptoException) {
            throw e
        } catch (e: GeneralSecurityException) {
            throw PushCryptoException("Encryption failed", e)
        } finally {
            keyBytes.fill(0)
        }
    }

    fun decrypt(
        envelope: EncryptedPushEnvelope,
        key: SensitiveKeyMaterial,
        aad: ByteArray,
    ): ByteArray {
        val keyBytes = key.copyBytes()
        try {
            if (envelope.version != ENVELOPE_VERSION_V1) {
                throw PushCryptoException("Unsupported envelope version: ${envelope.version}")
            }
            if (keyBytes.size != KEY_SIZE_BYTES) {
                throw PushCryptoException("Expected $KEY_SIZE_BYTES-byte key")
            }
            if (envelope.nonce.size != NONCE_SIZE_BYTES) {
                throw PushCryptoException("Expected $NONCE_SIZE_BYTES-byte nonce")
            }
            val ctSize = envelope.ciphertextAndTag.size
            if (ctSize < TAG_SIZE_BYTES || ctSize > MAX_CIPHERTEXT_BYTES) {
                throw PushCryptoException("Ciphertext size out of bounds")
            }
            val jce = createCipher(envelope.cipher, Cipher.DECRYPT_MODE, keyBytes, envelope.nonce, aad)
            val plaintext = jce.doFinal(envelope.ciphertextAndTag)
            if (plaintext.size > MAX_PLAINTEXT_BYTES) {
                plaintext.fill(0)
                throw PushCryptoException("Decrypted plaintext exceeds $MAX_PLAINTEXT_BYTES bytes")
            }
            return plaintext
        } catch (e: PushCryptoException) {
            throw e
        } catch (e: GeneralSecurityException) {
            throw PushCryptoException("Decryption failed", e)
        } finally {
            keyBytes.fill(0)
        }
    }

    fun encodeBase64Url(bytes: ByteArray): String = base64UrlEncoder.encodeToString(bytes)

    fun decodeBase64Url(encoded: String, maxLength: Int = MAX_BASE64URL_LENGTH): ByteArray? {
        if (encoded.isEmpty() || encoded.length > maxLength) return null
        if (!base64UrlRegex.matches(encoded)) return null
        return try {
            base64UrlDecoder.decode(encoded)
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    private fun createCipher(
        suite: PushCipherSuite,
        mode: Int,
        keyBytes: ByteArray,
        nonce: ByteArray,
        aad: ByteArray,
    ): Cipher {
        val cipher = Cipher.getInstance(suite.jceTransformation)
        val secretKey = SecretKeySpec(keyBytes, suite.keyAlgorithm)
        val params = when (suite) {
            PushCipherSuite.CHACHA20_POLY1305 -> IvParameterSpec(nonce)
            PushCipherSuite.AES_256_GCM -> GCMParameterSpec(TAG_SIZE_BYTES * 8, nonce)
        }
        cipher.init(mode, secretKey, params)
        if (aad.isNotEmpty()) {
            cipher.updateAAD(aad)
        }
        return cipher
    }

    private fun hmacSha256(key: ByteArray, data: ByteArray): ByteArray {
        val mac = Mac.getInstance(HMAC_SHA256)
        mac.init(SecretKeySpec(key, HMAC_SHA256))
        return mac.doFinal(data)
    }
}
