package net.potafree.shinphony.core.pairing

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.security.SecureRandom

class SshPairInvitationAndCryptoTest {
    private val nowMs = 1_700_000_000_000L
    private val validId = PairCrypto.base64UrlEncode(ByteArray(16) { (it + 1).toByte() })
    private val validSecret = PairCrypto.base64UrlEncode(ByteArray(32) { (it + 10).toByte() })
    private val validHelloHash = PairCrypto.base64UrlEncode(ByteArray(32) { (it + 42).toByte() })

    private fun qrJson(
        v: String = "1",
        id: String = "\"$validId\"",
        secret: String = "\"$validSecret\"",
        expires: Long = nowMs + 120_000L,
        mode: String = "\"qr\"",
        helloHash: String? = "\"$validHelloHash\"",
        extra: String = "",
    ): String {
        val hashEntry = if (helloHash != null) ",\"helloHash\":$helloHash" else ""
        return """{"v":$v,"id":$id,"secret":$secret,"expires":$expires,"mode":$mode$hashEntry$extra}"""
    }

    @Test
    fun base64UrlEncodeDecodeRoundTripAndCanonicalChecks() {
        val raw = byteArrayOf(0x00, 0xFF.toByte(), 0xFB.toByte(), 0xEF.toByte(), 0x3E, 0x3F)
        val encoded = PairCrypto.base64UrlEncode(raw)
        assertFalse(encoded.contains('='))
        assertFalse(encoded.contains('+'))
        assertFalse(encoded.contains('/'))
        assertArrayEquals(raw, PairCrypto.base64UrlDecode(encoded, limit = 64))
        assertNull(PairCrypto.base64UrlDecode("", limit = 64))
        assertNull(PairCrypto.base64UrlDecode("$encoded=", limit = 64))
        assertNull(PairCrypto.base64UrlDecode(encoded, limit = encoded.length - 1))
        // Non-canonical trailing bits: last char 'B' instead of 'A' for a 1-byte padded encoding.
        assertNull(PairCrypto.base64UrlDecode("AB", limit = 10))
    }

    @Test
    fun constantTimeEqualsMatchesByteArrays() {
        assertTrue(PairCrypto.constantTimeEquals(byteArrayOf(1, 2, 3), byteArrayOf(1, 2, 3)))
        assertFalse(PairCrypto.constantTimeEquals(byteArrayOf(1, 2, 3), byteArrayOf(1, 2, 4)))
        assertFalse(PairCrypto.constantTimeEquals(byteArrayOf(1, 2), byteArrayOf(1, 2, 3)))
    }

    @Test
    fun parseValidRawJsonAndLinkRoundTrip() {
        val fromJson = SshPairInvitation.parse(qrJson(), nowMs)
        assertEquals(validId, fromJson.id)
        assertEquals(SshPairInvitation.Mode.QR, fromJson.mode)
        assertEquals(nowMs + 120_000L, fromJson.expires)
        assertEquals(validHelloHash, fromJson.helloHash)

        val link = fromJson.toLink()
        assertTrue(link.startsWith("shinphony://ssh-pair#"))
        val fromLink = SshPairInvitation.parse(link, nowMs)
        assertEquals(fromJson, fromLink)
    }

    @Test
    fun parseRejectsInvalidInvitationsWithoutLeakingSecretOrInput() {
        val cases = listOf(
            "x".repeat(SshPairInvitation.MAXIMUM_TEXT + 1) to InvitationProblem.TOO_LONG,
            "shinphony://wrong-host#abc" to InvitationProblem.BAD_LINK,
            "shinphony://ssh-pair/path#abc" to InvitationProblem.BAD_LINK,
            "shinphony://ssh-pair?q=1#abc" to InvitationProblem.BAD_LINK,
            "shinphony://ssh-pair:8080#abc" to InvitationProblem.BAD_LINK,
            "not-json" to InvitationProblem.MALFORMED,
            qrJson(extra = ",\"unexpected\":true") to InvitationProblem.UNKNOWN_FIELD,
            qrJson(v = "2") to InvitationProblem.UNSUPPORTED_VERSION,
            qrJson(v = "true") to InvitationProblem.UNSUPPORTED_VERSION,
            qrJson(mode = "\"usb\"") to InvitationProblem.BAD_FIELD,
            qrJson(expires = nowMs) to InvitationProblem.EXPIRED,
            qrJson(expires = nowMs + 310_001L) to InvitationProblem.EXPIRY_TOO_FAR,
            qrJson(id = "\"short\"") to InvitationProblem.BAD_ENCODING,
            qrJson(secret = "\"short\"") to InvitationProblem.BAD_ENCODING,
            qrJson(helloHash = null) to InvitationProblem.MISSING_HELLO_HASH,
            qrJson(helloHash = "\"short\"") to InvitationProblem.BAD_ENCODING,
        )
        for ((input, expectedProblem) in cases) {
            val ex = assertThrows(PairingException.InvalidInvitation::class.java) {
                SshPairInvitation.parse(input, nowMs)
            }
            assertEquals(expectedProblem, ex.problem, "Input length=${input.length}")
            assertFalse(ex.message.orEmpty().contains(validSecret))
            if (input.length >= 8 && !input.startsWith("x")) {
                assertFalse(ex.message.orEmpty().contains(input))
            }
        }
    }

    @Test
    fun commandGeneratorProducesValidFiveMinuteInvitationAndRedactsToString() {
        val inv = SshPairInvitation.command(nowMs, SecureRandom.getInstanceStrong())
        assertEquals(SshPairInvitation.Mode.COMMAND, inv.mode)
        assertEquals(nowMs + SshPairInvitation.COMMAND_LIFETIME_MS, inv.expires)
        assertNull(inv.helloHash)
        assertEquals(16, PairCrypto.base64UrlDecode(inv.id, 22)?.size)
        assertEquals(32, PairCrypto.base64UrlDecode(inv.secret, 43)?.size)
        assertFalse(inv.toString().contains(inv.secret))
        assertTrue(inv.toString().contains("<redacted>"))
        assertEquals(inv, SshPairInvitation.parse(inv.toLink(), nowMs))
    }

    @Test
    fun relayAuthAndSealOpenAndSasMatchProtocolSpec() {
        val inv = SshPairInvitation.parse(qrJson(), nowMs)
        val phoneAuth = inv.auth(SshPairInvitation.Role.PHONE)
        val hostAuth = inv.auth(SshPairInvitation.Role.HOST)
        assertNotEquals(phoneAuth, hostAuth)
        assertNotEquals(phoneAuth, inv.secret)
        assertEquals(43, phoneAuth.length)

        val hello = inv.seal(
            "hello",
            listOf(
                PairJsonValue.Str("dev-mac"),
                PairJsonValue.Str("workstation.example"),
                PairJsonValue.IntNum(22),
                PairJsonValue.Str("devuser"),
                PairJsonValue.Arr(listOf(PairJsonValue.Str("SHA256:" + "A".repeat(43)))),
                PairJsonValue.Str("a".repeat(64)),
                PairJsonValue.Str("qr"),
                PairJsonValue.IntNum(inv.expires),
            ),
        )
        val opened = inv.open(hello, "hello")
        assertEquals(PairJsonValue.Str("dev-mac"), opened[0])

        val tampered = hello.copy(mac = PairCrypto.base64UrlEncode(ByteArray(32) { 0x55 }))
        assertThrows(PairingException.AuthenticationFailed::class.java) {
            inv.open(tampered, "hello")
        }
        assertThrows(PairingException.MessageMismatch::class.java) {
            inv.open(hello, "receipt")
        }
        val otherInv = SshPairInvitation.parse(
            qrJson(id = "\"${PairCrypto.base64UrlEncode(ByteArray(16) { 0x7F })}\""),
            nowMs,
        )
        assertThrows(PairingException.MessageMismatch::class.java) {
            otherInv.open(hello, "hello")
        }

        val keyMsg = inv.seal("key", listOf(PairJsonValue.Str("k1")))
        val sas1 = inv.sas(hello, keyMsg)
        val sas2 = inv.sas(hello, keyMsg)
        assertEquals(sas1, sas2)
        assertTrue(sas1.matches(Regex("^\\d{6}$")))
        assertEquals(PairCrypto.computeSasCode(PairCrypto.base64UrlDecode(validSecret, 43)!!, hello, keyMsg), sas1)
    }

    @Test
    fun canonicalJsonSortsObjectKeysWithoutWhitespace() {
        val obj = PairJsonValue.Obj(
            linkedMapOf(
                "z" to PairJsonValue.IntNum(1),
                "a" to PairJsonValue.Str("hello\n\"world\""),
                "m" to PairJsonValue.Bool(true),
            ),
        )
        assertEquals("""{"a":"hello\n\"world\"","m":true,"z":1}""", PairJson.encode(obj))
        assertEquals(obj, PairJson.parseOrNull(""" { "z" : 1 , "a" : "hello\n\"world\"" , "m" : true } """))
        assertNull(PairJson.parseOrNull("""{"a":1} trailing"""))
    }
}
