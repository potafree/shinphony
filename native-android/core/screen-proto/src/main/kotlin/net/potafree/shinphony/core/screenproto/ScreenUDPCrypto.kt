package net.potafree.shinphony.core.screenproto

import java.security.GeneralSecurityException
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Engine C UDP media v1 cryptography (HKDF-SHA256 + RFC 8439 ChaCha20-Poly1305 AEAD).
 * Byte-for-byte parity with `ScreenUDPCrypto.swift` and `udp_media_v1.json`.
 */
class ScreenUDPSessionKeys(
    masterSecret: ByteArray,
    sessionId: ULong,
) {
    internal val c2h: ByteArray
    internal val h2c: ByteArray
    internal val saltC2h: ByteArray
    internal val saltH2c: ByteArray
    internal val token: ByteArray

    var isWiped: Boolean = false
        private set

    init {
        val salt = ByteArray(8)
        for (i in 0 until 8) {
            salt[i] = ((sessionId shr (56 - 8 * i)) and 0xFFuL).toByte()
        }
        val prk = ScreenUDPCrypto.hmacSha256(key = salt, data = masterSecret)
        try {
            c2h = ScreenUDPCrypto.hkdfExpand(prk, "shinphony-udp-v1-c2h".toByteArray(Charsets.UTF_8), 32)
            h2c = ScreenUDPCrypto.hkdfExpand(prk, "shinphony-udp-v1-h2c".toByteArray(Charsets.UTF_8), 32)
            saltC2h = ScreenUDPCrypto.hkdfExpand(prk, "shinphony-udp-v1-iv-c2h".toByteArray(Charsets.UTF_8), 4)
            saltH2c = ScreenUDPCrypto.hkdfExpand(prk, "shinphony-udp-v1-iv-h2c".toByteArray(Charsets.UTF_8), 4)
            token = ScreenUDPCrypto.hkdfExpand(prk, "shinphony-udp-v1-cookie".toByteArray(Charsets.UTF_8), 32)
        } finally {
            prk.fill(0)
        }
    }

    fun c2hCopy(): ByteArray = c2h.copyOf()
    fun h2cCopy(): ByteArray = h2c.copyOf()
    fun saltC2hCopy(): ByteArray = saltC2h.copyOf()
    fun saltH2cCopy(): ByteArray = saltH2c.copyOf()
    fun tokenCopy(): ByteArray = token.copyOf()

    fun wipe() {
        c2h.fill(0)
        h2c.fill(0)
        saltC2h.fill(0)
        saltH2c.fill(0)
        token.fill(0)
        isWiped = true
    }

    override fun toString(): String = "ScreenUDPSessionKeys(wiped=$isWiped)"
}

object ScreenUDPCrypto {
    const val KEY_SIZE: Int = 32
    const val NONCE_SIZE: Int = 12
    const val TAG_SIZE: Int = 16

    /** Nonce96 = salt (4 bytes) || packetSeq (8 bytes, big-endian). */
    fun nonce(salt: ByteArray, seq: ULong): ByteArray {
        val n = ByteArray(NONCE_SIZE)
        val prefixLen = minOf(4, salt.size)
        for (i in 0 until prefixLen) {
            n[i] = salt[i]
        }
        for (i in 0 until 8) {
            n[4 + i] = ((seq shr (56 - 8 * i)) and 0xFFuL).toByte()
        }
        return n
    }

    /**
     * Trunc32(HMAC-SHA256(K_token, src_ip || src_port_be16 || probe_nonce_be64)),
     * first 4 MAC bytes read big-endian as an unsigned 32-bit value in [Long].
     */
    fun pathToken(tokenKey: ByteArray, ip: ByteArray, port: Int, probeNonce: ULong): Long {
        val ipLen = minOf(16, ip.size)
        val msg = ByteArray(ipLen + 10)
        ip.copyInto(msg, destinationOffset = 0, startIndex = 0, endIndex = ipLen)
        msg[ipLen] = ((port ushr 8) and 0xFF).toByte()
        msg[ipLen + 1] = (port and 0xFF).toByte()
        for (i in 0 until 8) {
            msg[ipLen + 2 + i] = ((probeNonce shr (56 - 8 * i)) and 0xFFuL).toByte()
        }
        val mac = hmacSha256(key = tokenKey, data = msg)
        return ((mac[0].toLong() and 0xFFL) shl 24) or
            ((mac[1].toLong() and 0xFFL) shl 16) or
            ((mac[2].toLong() and 0xFFL) shl 8) or
            (mac[3].toLong() and 0xFFL)
    }

    /** RFC 8439 ChaCha20-Poly1305 AEAD seal: returns `ciphertext || tag(16)`. */
    fun seal(key: ByteArray, nonce: ByteArray, aad: ByteArray, plaintext: ByteArray): ByteArray? {
        if (key.size != KEY_SIZE || nonce.size != NONCE_SIZE) return null
        return try {
            val cipher = Cipher.getInstance("ChaCha20-Poly1305")
            cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "ChaCha20"), IvParameterSpec(nonce))
            cipher.updateAAD(aad)
            cipher.doFinal(plaintext)
        } catch (_: GeneralSecurityException) {
            null
        }
    }

    /** RFC 8439 ChaCha20-Poly1305 AEAD open of `ciphertext || tag(16)`; null on bad tag. */
    fun open(
        key: ByteArray,
        nonce: ByteArray,
        aad: ByteArray,
        sealed: ByteArray,
        offset: Int = 0,
        length: Int = sealed.size - offset,
    ): ByteArray? {
        if (key.size != KEY_SIZE || nonce.size != NONCE_SIZE || length < TAG_SIZE) return null
        if (offset < 0 || offset + length > sealed.size) return null
        return try {
            val cipher = Cipher.getInstance("ChaCha20-Poly1305")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "ChaCha20"), IvParameterSpec(nonce))
            cipher.updateAAD(aad)
            cipher.doFinal(sealed, offset, length)
        } catch (_: GeneralSecurityException) {
            null
        }
    }

    internal fun hmacSha256(key: ByteArray, data: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        val effectiveKey = if (key.isEmpty()) ByteArray(32) else key
        mac.init(SecretKeySpec(effectiveKey, "HmacSHA256"))
        return mac.doFinal(data)
    }

    internal fun hkdfExpand(prk: ByteArray, info: ByteArray, outputLength: Int): ByteArray {
        require(outputLength in 0..(255 * 32)) { "Invalid HKDF output length $outputLength" }
        val out = ByteArray(outputLength)
        var t = ByteArray(0)
        var generated = 0
        var counter = 1
        while (generated < outputLength) {
            val mac = Mac.getInstance("HmacSHA256")
            mac.init(SecretKeySpec(prk, "HmacSHA256"))
            mac.update(t)
            mac.update(info)
            mac.update(counter.toByte())
            t = mac.doFinal()
            val take = minOf(t.size, outputLength - generated)
            t.copyInto(out, destinationOffset = generated, startIndex = 0, endIndex = take)
            generated += take
            counter++
        }
        t.fill(0)
        return out
    }
}

/**
 * 128-packet anti-replay window (RFC 6479 style). Sequence 0 is never valid.
 * Call [check] before AEAD verification and [accept] only after tag verification.
 */
class ScreenUDPReplayWindow {
    private var bits0: ULong = 0uL
    private var bits1: ULong = 0uL

    var highest: ULong = 0uL
        private set

    fun check(seq: ULong): Boolean {
        if (seq == 0uL) return false
        if (seq > highest) return true
        val age = highest - seq
        if (age >= SIZE) return false
        val word = if (age < 64uL) bits0 else bits1
        return ((word shr (age.toInt() and 63)) and 1uL) == 0uL
    }

    fun accept(seq: ULong) {
        if (!check(seq)) return
        if (seq > highest) {
            val shift = seq - highest
            when {
                shift >= SIZE -> {
                    bits0 = 0uL
                    bits1 = 0uL
                }
                shift >= 64uL -> {
                    bits1 = bits0 shl (shift.toInt() - 64)
                    bits0 = 0uL
                }
                else -> {
                    val s = shift.toInt()
                    bits1 = (bits1 shl s) or (bits0 shr (64 - s))
                    bits0 = bits0 shl s
                }
            }
            bits0 = bits0 or 1uL
            highest = seq
            return
        }
        val age = (highest - seq).toInt()
        if (age < 64) {
            bits0 = bits0 or (1uL shl age)
        } else {
            bits1 = bits1 or (1uL shl (age - 64))
        }
    }

    companion object {
        const val SIZE: ULong = 128uL
    }
}
