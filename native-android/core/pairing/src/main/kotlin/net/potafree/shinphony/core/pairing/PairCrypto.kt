package net.potafree.shinphony.core.pairing

import java.security.MessageDigest
import java.util.Base64
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

object PairCrypto {
    private const val HMAC_SHA256 = "HmacSHA256"
    private const val TRANSPORT_DOMAIN = "Shinphony-SSH-Transport-v1"
    private const val MAC_DOMAIN = "Shinphony-SSH-Pair-MAC-v1"
    private const val SAS_DOMAIN = "Shinphony-SSH-SAS-v1"
    private const val MAX_MAC_BASE64_LENGTH = 43

    fun base64UrlEncode(bytes: ByteArray): String =
        Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

    fun base64UrlDecode(value: String, limit: Int): ByteArray? {
        if (value.isEmpty() || value.length > limit) return null
        for (ch in value) {
            val valid = ch in 'A'..'Z' || ch in 'a'..'z' || ch in '0'..'9' || ch == '-' || ch == '_'
            if (!valid) return null
        }
        val decoded = runCatching { Base64.getUrlDecoder().decode(value) }.getOrNull() ?: return null
        return if (base64UrlEncode(decoded) == value) decoded else null
    }

    fun sha256Base64Url(value: String): String =
        base64UrlEncode(MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8)))

    fun sha256Hex(value: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8))
        val chars = CharArray(digest.size * 2)
        val hex = "0123456789abcdef"
        for (i in digest.indices) {
            val v = digest[i].toInt() and 0xFF
            chars[i * 2] = hex[v ushr 4]
            chars[i * 2 + 1] = hex[v and 0x0F]
        }
        return String(chars)
    }

    fun hmacSha256(key: ByteArray, message: String): ByteArray {
        val mac = Mac.getInstance(HMAC_SHA256)
        mac.init(SecretKeySpec(key, HMAC_SHA256))
        return mac.doFinal(message.toByteArray(Charsets.UTF_8))
    }

    fun constantTimeEquals(a: ByteArray, b: ByteArray): Boolean {
        if (a.size != b.size) return false
        var diff = 0
        for (i in a.indices) {
            diff = diff or (a[i].toInt() xor b[i].toInt())
        }
        return diff == 0
    }

    fun relayAuthCapability(
        secret: ByteArray,
        id: String,
        role: SshPairInvitation.Role,
    ): String = base64UrlEncode(hmacSha256(secret, "$TRANSPORT_DOMAIN\u0000$id\u0000${role.rawValue}"))

    fun signMessagePayload(secret: ByteArray, payload: String): String =
        base64UrlEncode(hmacSha256(secret, "$MAC_DOMAIN\u0000$payload"))

    fun verifyMessageMac(secret: ByteArray, message: PairMessage): Boolean {
        val provided = base64UrlDecode(message.mac, MAX_MAC_BASE64_LENGTH) ?: return false
        val expected = hmacSha256(secret, "$MAC_DOMAIN\u0000${message.payload}")
        return constantTimeEquals(provided, expected)
    }

    fun computeSasCode(secret: ByteArray, hello: PairMessage, key: PairMessage): String {
        val digest = hmacSha256(secret, "$SAS_DOMAIN\u0000${hello.payload}\u0000${key.payload}")
        val value = ((digest[0].toLong() and 0xFFL) shl 24) or
            ((digest[1].toLong() and 0xFFL) shl 16) or
            ((digest[2].toLong() and 0xFFL) shl 8) or
            (digest[3].toLong() and 0xFFL)
        return (value % 1_000_000L).toString().padStart(6, '0')
    }
}
