package net.potafree.shinphony.core.notify

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class PushRelayProtocolTest {
    private val validFcmToken = "dK7_aB9c:APA91b" + "X".repeat(120) + "-0123456789"
    private val hostRef = "A5MFjVveSmFFyXjgEwCOLa"

    @Test
    fun x25519MatchesRfc7748TestVectors() {
        // RFC 7748 Section 6.1 test vector
        val scalar = hexToBytes("a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4")
        val uCoord = hexToBytes("e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c")
        val expected = hexToBytes("c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552")

        val derived = X25519.scalarMult(scalar, uCoord)
        assertArrayEquals(expected, derived)

        // Base-point vector from RFC 7748 Section 6.1 (Alice)
        val alicePriv = hexToBytes("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
        val alicePubExpected = hexToBytes("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")
        assertArrayEquals(alicePubExpected, X25519.publicKeyFromPrivate(alicePriv))
    }

    @Test
    fun encodesDeviceRegistrationRequestAndRejectsBadUrlOrToken() {
        val ownerToken = PushRelayProtocol.generateOwnerToken()
        assertEquals(43, ownerToken.length)
        assertTrue(PushRelayProtocol.isValidOwnerToken(ownerToken))

        val spec = PushRegistrationSpec(
            token = validFcmToken,
            serverIds = listOf("srv-1", "srv-2"),
            appBundleId = "net.potafree.shinphony",
        )
        val body = PushRelayProtocol.encodeRegisterRequest(ownerToken = ownerToken, spec = spec)
        assertTrue(body.contains("\"transport\":\"fcm\""))
        assertTrue(body.contains("\"ownerToken\":\"$ownerToken\""))
        assertTrue(body.contains("\"deviceToken\":\"$validFcmToken\""))
        assertTrue(body.contains("\"bundle\":\"net.potafree.shinphony\""))
        assertFalse(body.contains("device_id"))
        assertFalse(body.contains("host_ids"))
        assertFalse(body.contains("app_bundle"))

        // Non-allowlisted bundle must be omitted cleanly
        val unallowedBundleBody = PushRelayProtocol.encodeRegisterRequest(
            ownerToken = ownerToken,
            spec = spec.copy(appBundleId = "com.example.other"),
        )
        assertFalse(unallowedBundleBody.contains("\"bundle\""))

        // PUT /v1/device body carries strict allowlisted fields
        val updateBody = PushRelayProtocol.encodeDeviceUpdateRequest(spec)
        assertTrue(updateBody.contains("\"deviceToken\":\"$validFcmToken\""))
        assertTrue(updateBody.contains("\"transport\":\"fcm\""))
        assertFalse(updateBody.contains("ownerToken"))

        // HTTPS allowed, loopback HTTP allowed, remote HTTP rejected
        assertEquals("https://notify.potafree.net", PushRelayProtocol.validateRelayUrl("https://notify.potafree.net/"))
        assertEquals("http://127.0.0.1:8080", PushRelayProtocol.validateRelayUrl("http://127.0.0.1:8080/"))
        assertEquals("http://localhost:9000", PushRelayProtocol.validateRelayUrl("http://localhost:9000"))
        assertThrows(PushRelayProtocolException::class.java) {
            PushRelayProtocol.validateRelayUrl("http://notify.potafree.net")
        }
        assertThrows(PushRelayProtocolException::class.java) {
            PushRelayProtocol.validateRelayUrl("ftp://notify.potafree.net")
        }
        assertThrows(IllegalArgumentException::class.java) {
            PushRelayProtocol.encodeRegisterRequest(
                ownerToken = ownerToken,
                spec = PushRegistrationSpec(token = "short"),
            )
        }
    }

    @Test
    fun decryptsHookFormatSealedInventoryResponseEndToEnd() {
        val phonePrivSeed = ByteArray(32) { (it + 11).toByte() }
        val phonePub = X25519.publicKeyFromPrivate(phonePrivSeed)
        val ephPrivSeed = ByteArray(32) { (it + 51).toByte() }
        val nonce = ByteArray(12) { (it + 7).toByte() }
        val plaintext = """
            {
              "schema": 1,
              "generatedAt": 1700000123000,
              "host": "mac-mini",
              "conversations": [
                {
                  "id": "hc:alpha",
                  "title": "Build pipeline",
                  "state": "working",
                  "message": "Running unit tests",
                  "since": 1700000100000
                }
              ]
            }
        """.trimIndent().toByteArray(Charsets.UTF_8)

        val envelope = PushRelayProtocol.sealInventoryEnvelope(
            plaintext = plaintext,
            recipientPublicKey = phonePub,
            hostRef = hostRef,
            ephemeralPrivateKey = ephPrivSeed,
            nonce = nonce,
        )
        val responseJson = """
            [
              {
                "hostRef": "$hostRef",
                "receivedAt": 1700000123456,
                "envelope": {
                  "v": ${envelope.v},
                  "epk": "${envelope.epk}",
                  "n": "${envelope.n}",
                  "ct": "${envelope.ct}"
                }
              }
            ]
        """.trimIndent()

        val snapshots = SensitiveKeyMaterial(phonePrivSeed).use { key ->
            PushRelayProtocol.decryptInventoryResponse(responseJson, key)
        }
        assertEquals(1, snapshots.size)
        val snap = snapshots.single()
        assertEquals("mac-mini", snap.serverId)
        assertEquals(1_700_000_123_000L, snap.capturedAtEpochMs)
        assertEquals(1, snap.items.size)
        assertEquals("hc:alpha", snap.items[0].sessionKey)
        assertEquals("Build pipeline", snap.items[0].title)
        assertEquals("working", snap.items[0].state)
        assertEquals("Running unit tests", snap.items[0].summary)
        assertEquals(1_700_000_100_000L, snap.items[0].updatedAtEpochMs)

        // Envelope toString never leaks ciphertext
        assertFalse(envelope.toString().contains(envelope.ct))
    }

    @Test
    fun failsClosedOnTamperedEnvelopeWrongKeyOrInvalidJsonWithoutLeakingPlaintext() {
        val phonePrivSeed = ByteArray(32) { (it + 13).toByte() }
        val wrongPrivSeed = ByteArray(32) { (it + 99).toByte() }
        val phonePub = X25519.publicKeyFromPrivate(phonePrivSeed)
        val secretMarker = "TOP_SECRET_INVENTORY_MARKER"
        val envelope = PushRelayProtocol.sealInventoryEnvelope(
            plaintext = """{"host":"srv","conversations":[{"id":"s1","title":"$secretMarker","state":"idle"}]}""".toByteArray(),
            recipientPublicKey = phonePub,
            hostRef = hostRef,
        )
        val rawCt = PushPayloadCrypto.decodeBase64Url(envelope.ct, PushRelayProtocol.MAX_INVENTORY_BLOB_BYTES)!!
        rawCt[0] = (rawCt[0].toInt() xor 0xFF).toByte()
        val tamperedCt = PushPayloadCrypto.encodeBase64Url(rawCt)

        val tamperedJson = """[{"hostRef":"$hostRef","receivedAt":1700000000000,"envelope":{"v":1,"epk":"${envelope.epk}","n":"${envelope.n}","ct":"$tamperedCt"}}]"""
        val tamperedEx = assertThrows(PushRelayProtocolException::class.java) {
            SensitiveKeyMaterial(phonePrivSeed).use { key ->
                PushRelayProtocol.decryptInventoryResponse(tamperedJson, key)
            }
        }
        assertEquals("decryption_failed", tamperedEx.code)
        assertFalse(tamperedEx.message.orEmpty().contains(secretMarker))

        val validJson = """[{"hostRef":"$hostRef","receivedAt":1700000000000,"envelope":{"v":1,"epk":"${envelope.epk}","n":"${envelope.n}","ct":"${envelope.ct}"}}]"""
        val wrongKeyEx = assertThrows(PushRelayProtocolException::class.java) {
            SensitiveKeyMaterial(wrongPrivSeed).use { key ->
                PushRelayProtocol.decryptInventoryResponse(validJson, key)
            }
        }
        assertEquals("decryption_failed", wrongKeyEx.code)
        assertFalse(wrongKeyEx.message.orEmpty().contains(secretMarker))

        val badJsonEx = assertThrows(PushRelayProtocolException::class.java) {
            SensitiveKeyMaterial(phonePrivSeed).use { key ->
                PushRelayProtocol.decryptInventoryResponse("{not-json", key)
            }
        }
        assertEquals("invalid_response", badJsonEx.code)
    }

    @Test
    fun round2_p0a_registerPathMatchesRealRelayWireContract() {
        assertEquals("/v1/register", PushRelayProtocol.REGISTER_DEVICE_PATH)
    }

    @Test
    fun round2_p0b_x25519RejectsLowOrderAllZeroSharedSecret() {
        val privSeed = ByteArray(32) { (it + 5).toByte() }
        val lowOrderZeroPoint = ByteArray(32) // RFC 7748 low-order point yielding all-zero shared secret
        assertThrows(PushCryptoException::class.java) {
            SensitiveKeyMaterial(privSeed).use { key ->
                PushPayloadCrypto.deriveX25519PayloadKey(
                    privateKeySeed = key,
                    ephemeralPublicKey = lowOrderZeroPoint,
                )
            }
        }
    }

    @Test
    fun round2_p0b_perHostInventoryDecryptionIsolatesSingleHostFailures() {
        val privA = ByteArray(32) { (it + 11).toByte() }
        val pubA = X25519.publicKeyFromPrivate(privA)
        val privB = ByteArray(32) { (it + 77).toByte() }
        val pubB = X25519.publicKeyFromPrivate(privB)
        val hostRefA = PushPayloadCrypto.hostRefForProfile("host-a")
        val hostRefB = PushPayloadCrypto.hostRefForProfile("host-b")

        val envA = PushRelayProtocol.sealInventoryEnvelope(
            plaintext = """{"host":"host-a","generatedAt":1700000100000,"conversations":[{"id":"hc:a","title":"Good Host","state":"working"}]}""".toByteArray(),
            recipientPublicKey = pubA,
            hostRef = hostRefA,
        )
        // Tamper entry B ciphertext
        val envB = PushRelayProtocol.sealInventoryEnvelope(
            plaintext = """{"host":"host-b","generatedAt":1700000200000,"conversations":[{"id":"hc:b","title":"Bad Host","state":"working"}]}""".toByteArray(),
            recipientPublicKey = pubB,
            hostRef = hostRefB,
        )
        val ctB = PushPayloadCrypto.decodeBase64Url(envB.ct, PushRelayProtocol.MAX_INVENTORY_BLOB_BYTES)!!
        ctB[0] = (ctB[0].toInt() xor 0xFF).toByte()
        val tamperedCtB = PushPayloadCrypto.encodeBase64Url(ctB)

        val json = """
            [
              {"hostRef":"$hostRefA","receivedAt":1700000100000,"envelope":{"v":1,"epk":"${envA.epk}","n":"${envA.n}","ct":"${envA.ct}"}},
              {"hostRef":"$hostRefB","receivedAt":1700000200000,"envelope":{"v":1,"epk":"${envB.epk}","n":"${envB.n}","ct":"$tamperedCtB"}}
            ]
        """.trimIndent()

        val decrypted = PushRelayProtocol.decryptInventoryResponse(json) { ref ->
            when (ref) {
                hostRefA -> "local-srv-a" to SensitiveKeyMaterial(privA)
                hostRefB -> "local-srv-b" to SensitiveKeyMaterial(privB)
                else -> null
            }
        }
        assertEquals(1, decrypted.size)
        assertEquals("local-srv-a", decrypted.single().serverId)
        assertEquals("Good Host", decrypted.single().items.single().title)
    }

    @Test
    fun round3_p1_splitRelayUrlAndLaneAndHookLaneNameMatchEdgeGuardAcrossAllThreeLanes() {
        // Explicit URL suffixes win over defaultLanePrefix and strip the suffix from baseUrl.
        assertEquals(
            "https://relay.example.com" to "/production",
            PushRelayProtocol.splitRelayUrlAndLane("https://relay.example.com/production", defaultLanePrefix = ""),
        )
        assertEquals(
            "https://relay.example.com" to "/production",
            PushRelayProtocol.splitRelayUrlAndLane("https://relay.example.com/production/", defaultLanePrefix = ""),
        )
        assertEquals(
            "https://relay.example.com" to "/testflight",
            PushRelayProtocol.splitRelayUrlAndLane("https://relay.example.com/testflight/", defaultLanePrefix = "/production"),
        )
        assertEquals(
            "https://relay.example.com" to "",
            PushRelayProtocol.splitRelayUrlAndLane("https://relay.example.com/sandbox/", defaultLanePrefix = "/production"),
        )

        // Bare URLs inherit defaultLanePrefix cleanly.
        assertEquals(
            "https://relay.example.com" to "/production",
            PushRelayProtocol.splitRelayUrlAndLane("https://relay.example.com/", defaultLanePrefix = "/production"),
        )
        assertEquals(
            "https://relay.example.com" to "",
            PushRelayProtocol.splitRelayUrlAndLane("https://relay.example.com", defaultLanePrefix = ""),
        )

        // Hook lane mapping matches edge-guard.mjs strictly 1:1 (empty -> sandbox, NEVER production!).
        assertEquals("sandbox", PushRelayProtocol.hookLaneNameForPrefix(""))
        assertEquals("sandbox", PushRelayProtocol.hookLaneNameForPrefix(null))
        assertEquals("sandbox", PushRelayProtocol.hookLaneNameForPrefix("/sandbox"))
        assertEquals("testflight", PushRelayProtocol.hookLaneNameForPrefix("/testflight"))
        assertEquals("production", PushRelayProtocol.hookLaneNameForPrefix("/production"))

        // Unknown lane prefix fails closed.
        try {
            PushRelayProtocol.normalizeLanePrefix("/staging")
            error("Expected invalid_lane")
        } catch (ex: PushRelayProtocolException) {
            assertEquals("invalid_lane", ex.code)
        }
    }

    private fun hexToBytes(hex: String): ByteArray =
        ByteArray(hex.length / 2) { i -> hex.substring(i * 2, i * 2 + 2).toInt(16).toByte() }
}
