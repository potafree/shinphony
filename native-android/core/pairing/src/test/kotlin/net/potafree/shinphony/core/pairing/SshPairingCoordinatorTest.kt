package net.potafree.shinphony.core.pairing

import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.auth.BiometricAuthenticator
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.auth.DeviceKeyError
import net.potafree.shinphony.core.auth.DeviceKeyInfo
import net.potafree.shinphony.core.auth.DeviceKeyProvider
import net.potafree.shinphony.core.auth.DeviceKeyResult
import net.potafree.shinphony.core.auth.InMemoryDeviceKeyProvider
import net.potafree.shinphony.core.auth.PromptResult
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.kit.ManualClock
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.net.InetSocketAddress
import java.util.Base64
import java.util.concurrent.atomic.AtomicInteger

class SshPairingCoordinatorTest {
    private val nowMs = 1_700_000_000_000L
    private val validPin = "SHA256:" + Base64.getEncoder().withoutPadding().encodeToString(ByteArray(32) { (it + 7).toByte() })
    private val validHelperHash = "0123456789abcdef".repeat(4)

    private fun buildHelloAndInvitation(
        expires: Long = nowMs + 180_000L,
        port: Int = 2222,
        helperHash: String = validHelperHash,
        overrideHelloHash: String? = null,
    ): Pair<SshPairInvitation, PairMessage> {
        val seed = SshPairInvitation.qr(
            nowMillis = nowMs,
            helloHash = PairCrypto.base64UrlEncode(ByteArray(32) { 1 }),
        )
        val tmp = SshPairInvitation(
            id = seed.id,
            secret = seed.secret,
            expires = expires,
            mode = SshPairInvitation.Mode.QR,
            helloHash = seed.helloHash,
        )
        val hello = tmp.seal(
            "hello",
            listOf(
                PairJsonValue.Str("Studio Box"),
                PairJsonValue.Str("studio.example"),
                PairJsonValue.IntNum(port.toLong()),
                PairJsonValue.Str("builder"),
                PairJsonValue.Arr(listOf(PairJsonValue.Str(validPin))),
                PairJsonValue.Str(helperHash),
                PairJsonValue.Str("qr"),
                PairJsonValue.IntNum(expires),
            ),
        )
        val invitation = SshPairInvitation(
            id = tmp.id,
            secret = tmp.secret,
            expires = expires,
            mode = SshPairInvitation.Mode.QR,
            helloHash = overrideHelloHash ?: PairCrypto.sha256Base64Url(hello.payload),
        )
        return invitation to hello
    }

    private class ScriptedRelayTransport(
        private val handler: (path: String, auth: String?, body: PairJsonValue.Obj) -> PairJsonValue.Obj,
    ) : PairingRelayTransport {
        val calls = mutableListOf<Triple<String, String?, PairJsonValue.Obj>>()

        override suspend fun post(path: String, auth: String?, bodyJson: String): String {
            val parsed = PairJson.parseOrNull(bodyJson) as PairJsonValue.Obj
            calls += Triple(path, auth, parsed)
            return PairJson.encode(handler(path, auth, parsed))
        }
    }

    private fun envelope(
        invitation: SshPairInvitation,
        kind: String? = null,
        message: PairMessage? = null,
    ): PairJsonValue.Obj {
        val map = linkedMapOf<String, PairJsonValue>(
            "schema" to PairJsonValue.IntNum(1),
            "id" to PairJsonValue.Str(invitation.id),
            "expires" to PairJsonValue.IntNum(invitation.expires),
            "mode" to PairJsonValue.Str(invitation.mode.rawValue),
        )
        if (kind != null) map["kind"] = PairJsonValue.Str(kind)
        if (message != null) map["message"] = message.toJsonObject()
        return PairJsonValue.Obj(map)
    }

    @Test
    fun fullQrPairingFlowEmitsSasSignsGrantPollsReceiptAndCompletes() = runTest {
        val clock = ManualClock(nowMs)
        val keys = InMemoryDeviceKeyProvider()
        val (invitation, hello) = buildHelloAndInvitation()
        var receiptPollCount = 0
        var capturedKeyMessage: PairMessage? = null
        var receivedAck = false

        val relay = ScriptedRelayTransport { path, auth, body ->
            assertEquals("/phone", path)
            assertEquals(invitation.auth(SshPairInvitation.Role.PHONE), auth)
            val kind = (body.fields["kind"] as? PairJsonValue.Str)?.value
            when (kind) {
                "key" -> {
                    capturedKeyMessage = PairMessage.fromJsonObject(body.fields["message"] as PairJsonValue.Obj)
                    envelope(invitation)
                }
                "acknowledgement" -> {
                    receivedAck = true
                    envelope(invitation)
                }
                null -> {
                    val keyMsg = capturedKeyMessage
                    if (keyMsg == null) {
                        envelope(invitation, kind = "hello", message = hello)
                    } else {
                        receiptPollCount++
                        if (receiptPollCount < 2) {
                            envelope(invitation)
                        } else {
                            val openedKey = invitation.open(keyMsg, "key")
                            val keyId = (openedKey[1] as PairJsonValue.Str).value
                            val receipt = invitation.seal(
                                "receipt",
                                listOf(
                                    PairJsonValue.Str(keyId),
                                    PairJsonValue.Str(PairCrypto.sha256Base64Url(keyMsg.payload)),
                                    PairJsonValue.Str("installed"),
                                ),
                            )
                            envelope(invitation, kind = "receipt", message = receipt)
                        }
                    }
                }
                else -> error("Unexpected kind $kind")
            }
        }

        val coordinator = SshPairingCoordinator(
            transport = relay,
            deviceKeyProvider = keys,
            clock = clock,
            maxPollAttempts = 4,
            pollIntervalMs = 0L,
            keyAliasGenerator = { "se-p256:00000000-0000-4000-8000-000000000001" },
            profileIdGenerator = { "srv-paired-1" },
        )

        val verifyStage = coordinator.fetchHelloAndPrepareSas(invitation.toLink())
        assertTrue(verifyStage is PairingStage.VerifySas)
        val sasStage = verifyStage as PairingStage.VerifySas
        assertTrue(sasStage.code6Digits.matches(Regex("^\\d{6}$")))
        assertEquals("Studio Box", sasStage.hostSummary.name)
        assertEquals("studio.example", sasStage.hostSummary.address)
        assertEquals(2222, sasStage.hostSummary.port)
        assertEquals("builder", sasStage.hostSummary.username)
        assertEquals(validPin, sasStage.hostSummary.primaryFingerprint)

        val completedStage = coordinator.confirmSasAndComplete()
        assertTrue(completedStage is PairingStage.Completed)
        val completed = completedStage as PairingStage.Completed
        assertEquals("srv-paired-1", completed.profile.id)
        assertEquals(SshAuthMethod.DEVICE_KEY, completed.profile.authMethod)
        assertEquals("se-p256:00000000-0000-4000-8000-000000000001", completed.profile.identityKeyId)
        assertEquals(validPin, completed.hostKey.fingerprintSha256)
        assertEquals(2, receiptPollCount)
        assertTrue(receivedAck)
        assertNotNull(capturedKeyMessage?.proof)
        assertEquals(sasStage.code6Digits, invitation.sas(hello, capturedKeyMessage!!))

        // Verify the device-key signature proof parses as RFC 5656 ECDSA and matches the spec domain.
        val proofBytes = PairCrypto.base64UrlDecode(capturedKeyMessage!!.proof!!, limit = 256)
        assertNotNull(proofBytes)
        val der = net.potafree.shinphony.core.auth.SshKeyCodec.rfc5656SignatureToDer(proofBytes!!)
        val keyInfo = (keys.publicKeyInfo(completed.profile.identityKeyId!!) as net.potafree.shinphony.core.auth.DeviceKeyResult.Success).value
        assertTrue(der.isNotEmpty())
        assertTrue(keyInfo.openSshPublicKey.startsWith("ecdsa-sha2-nistp256 "))
    }

    @Test
    fun rejectsHelloWithMismatchedHelloHash() = runTest {
        val clock = ManualClock(nowMs)
        val keys = InMemoryDeviceKeyProvider()
        val wrongHash = PairCrypto.base64UrlEncode(ByteArray(32) { 0xEE.toByte() })
        val (invitation, hello) = buildHelloAndInvitation(overrideHelloHash = wrongHash)
        val relay = ScriptedRelayTransport { _, _, _ ->
            envelope(invitation, kind = "hello", message = hello)
        }
        val coordinator = SshPairingCoordinator(relay, keys, clock, maxPollAttempts = 2, pollIntervalMs = 0L)

        val stage = coordinator.fetchHelloAndPrepareSas(invitation.toLink())
        assertEquals(PairingStage.Failed(PairingException.HostMismatch), stage)
    }

    @Test
    fun rejectsInvalidHostDetailsAndReceiptMismatch() = runTest {
        val clock = ManualClock(nowMs)
        val keys = InMemoryDeviceKeyProvider()
        val (badInv, badHello) = buildHelloAndInvitation(helperHash = "not-hex")
        assertThrows(PairingException.InvalidHostDetails::class.java) {
            SshPairHost.verify(badInv, badHello)
        }

        val (inv, hello) = buildHelloAndInvitation()
        // Use a stateful relay that returns hello first, then a mismatched receipt.
        var step = 0
        val receiptRelay = ScriptedRelayTransport { _, _, body ->
            val kind = (body.fields["kind"] as? PairJsonValue.Str)?.value
            when {
                kind == "key" -> envelope(inv)
                step++ == 0 -> envelope(inv, kind = "hello", message = hello)
                else -> {
                    val badReceipt = inv.seal(
                        "receipt",
                        listOf(
                            PairJsonValue.Str("se-p256:wrong"),
                            PairJsonValue.Str(PairCrypto.base64UrlEncode(ByteArray(32) { 1 })),
                            PairJsonValue.Str("installed"),
                        ),
                    )
                    envelope(inv, kind = "receipt", message = badReceipt)
                }
            }
        }
        val coordinator = SshPairingCoordinator(receiptRelay, keys, clock, maxPollAttempts = 2, pollIntervalMs = 0L)
        assertTrue(coordinator.fetchHelloAndPrepareSas(inv.toLink()) is PairingStage.VerifySas)
        val failed = coordinator.confirmSasAndComplete()
        assertEquals(PairingStage.Failed(PairingException.ReceiptMismatch), failed)
    }

    @Test
    fun boundedPollStopsAfterMaxAttemptsAndExpiryFails() = runTest {
        val clock = ManualClock(nowMs)
        val keys = InMemoryDeviceKeyProvider()
        val (inv, _) = buildHelloAndInvitation()
        var polls = 0
        val emptyRelay = ScriptedRelayTransport { _, _, _ ->
            polls++
            envelope(inv)
        }
        val coordinator = SshPairingCoordinator(emptyRelay, keys, clock, maxPollAttempts = 3, pollIntervalMs = 0L)
        val exhausted = coordinator.fetchHelloAndPrepareSas(inv.toLink())
        assertEquals(3, polls)
        assertTrue(exhausted is PairingStage.Failed)

        val (inv2, hello2) = buildHelloAndInvitation(expires = nowMs + 5_000L)
        val expiringRelay = ScriptedRelayTransport { _, _, _ ->
            envelope(inv2, kind = "hello", message = hello2)
        }
        val expiring = SshPairingCoordinator(expiringRelay, keys, clock, maxPollAttempts = 2, pollIntervalMs = 0L)
        assertTrue(expiring.fetchHelloAndPrepareSas(inv2.toLink()) is PairingStage.VerifySas)
        clock.advanceBy(6_000L)
        assertEquals(PairingStage.Failed(PairingException.Expired), expiring.confirmSasAndComplete())
    }

    @Test
    fun cancelDuringVerifySasTransitionsToCancelled() = runTest {
        val clock = ManualClock(nowMs)
        val keys = InMemoryDeviceKeyProvider()
        val (inv, hello) = buildHelloAndInvitation()
        val relay = ScriptedRelayTransport { _, _, _ ->
            envelope(inv, kind = "hello", message = hello)
        }
        val coordinator = SshPairingCoordinator(relay, keys, clock, maxPollAttempts = 2, pollIntervalMs = 0L)
        assertTrue(coordinator.fetchHelloAndPrepareSas(inv.toLink()) is PairingStage.VerifySas)
        coordinator.cancel()
        assertEquals(PairingStage.Cancelled, coordinator.stage.value)
    }

    @Test
    fun confirmSasRoutesSigningThroughCredentialGateAndDeletesUnpersistedKeyOnCancelOrFailure() = runTest {
        val clock = ManualClock(nowMs)
        val innerKeys = InMemoryDeviceKeyProvider()
        var unlocked = false
        val deletedAliases = mutableListOf<String>()
        val gatedKeys = object : DeviceKeyProvider {
            override suspend fun ensureKey(
                alias: String,
                policy: HardwareKeyPolicy,
                requireBiometricAuth: Boolean,
                burstWindowSeconds: Int,
                comment: String,
            ): DeviceKeyResult<DeviceKeyInfo> = innerKeys.ensureKey(alias, policy, requireBiometricAuth, burstWindowSeconds, comment)

            override suspend fun publicKeyInfo(alias: String): DeviceKeyResult<DeviceKeyInfo> = innerKeys.publicKeyInfo(alias)

            override suspend fun sign(alias: String, payload: ByteArray): DeviceKeyResult<ByteArray> =
                if (!unlocked) DeviceKeyResult.Error(DeviceKeyError.AuthenticationRequired(alias))
                else innerKeys.sign(alias, payload)

            override suspend fun deleteKey(alias: String): Boolean {
                deletedAliases += alias
                return innerKeys.deleteKey(alias)
            }

            override suspend fun isHardwareBacked(alias: String): Boolean = true
        }
        val prompts = AtomicInteger(0)
        val gate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ ->
                prompts.incrementAndGet()
                unlocked = true
                PromptResult.Authenticated
            },
            clock = clock,
        )

        val (inv, hello) = buildHelloAndInvitation()
        var capturedKeyMessage: PairMessage? = null
        val relay = ScriptedRelayTransport { _, _, body ->
            val kind = (body.fields["kind"] as? PairJsonValue.Str)?.value
            when (kind) {
                "key" -> {
                    capturedKeyMessage = PairMessage.fromJsonObject(body.fields["message"] as PairJsonValue.Obj)
                    envelope(inv)
                }
                "acknowledgement" -> envelope(inv)
                null -> {
                    val keyMsg = capturedKeyMessage
                    if (keyMsg == null) {
                        envelope(inv, kind = "hello", message = hello)
                    } else {
                        val opened = inv.open(keyMsg, "key")
                        val keyId = (opened[1] as PairJsonValue.Str).value
                        val receipt = inv.seal(
                            "receipt",
                            listOf(
                                PairJsonValue.Str(keyId),
                                PairJsonValue.Str(PairCrypto.sha256Base64Url(keyMsg.payload)),
                                PairJsonValue.Str("installed"),
                            ),
                        )
                        envelope(inv, kind = "receipt", message = receipt)
                    }
                }
                else -> error("Unexpected kind $kind")
            }
        }

        val coordinator = SshPairingCoordinator(
            transport = relay,
            deviceKeyProvider = gatedKeys,
            credentialGate = gate,
            clock = clock,
            maxPollAttempts = 3,
            pollIntervalMs = 0L,
            keyAliasGenerator = { "se-p256:gated-key" },
        )
        assertTrue(coordinator.fetchHelloAndPrepareSas(inv.toLink()) is PairingStage.VerifySas)
        val done = coordinator.confirmSasAndComplete()
        assertTrue(done is PairingStage.Completed, "Expected Completed after interactive biometric unlock, got $done")
        assertEquals(1, prompts.get())
        assertTrue(deletedAliases.isEmpty(), "Persisted paired key must not be deleted")

        // Cancel during VerifySas must delete the unpersisted key slot.
        capturedKeyMessage = null
        val cancelCoordinator = SshPairingCoordinator(
            transport = relay,
            deviceKeyProvider = gatedKeys,
            credentialGate = gate,
            clock = clock,
            maxPollAttempts = 2,
            pollIntervalMs = 0L,
            keyAliasGenerator = { "se-p256:cancelled-key" },
        )
        assertTrue(cancelCoordinator.fetchHelloAndPrepareSas(inv.toLink()) is PairingStage.VerifySas)
        cancelCoordinator.cancel()
        assertTrue(deletedAliases.contains("se-p256:cancelled-key"))
    }

    @Test
    fun cancellingFetchHelloAfterEnsureKeyDeletesUnpersistedKeyAlias() = runTest {
        val clock = ManualClock(nowMs)
        val innerKeys = InMemoryDeviceKeyProvider()
        val deletedAliases = mutableListOf<String>()
        val keyCreated = kotlinx.coroutines.CompletableDeferred<Unit>()
        val allowReturn = kotlinx.coroutines.CompletableDeferred<Unit>()
        val cancellingKeys = object : DeviceKeyProvider {
            override suspend fun ensureKey(
                alias: String,
                policy: HardwareKeyPolicy,
                requireBiometricAuth: Boolean,
                burstWindowSeconds: Int,
                comment: String,
            ): DeviceKeyResult<DeviceKeyInfo> {
                val created = innerKeys.ensureKey(alias, policy, requireBiometricAuth, burstWindowSeconds, comment)
                keyCreated.complete(Unit)
                allowReturn.await()
                return created
            }

            override suspend fun publicKeyInfo(alias: String): DeviceKeyResult<DeviceKeyInfo> = innerKeys.publicKeyInfo(alias)
            override suspend fun sign(alias: String, payload: ByteArray): DeviceKeyResult<ByteArray> = innerKeys.sign(alias, payload)
            override suspend fun deleteKey(alias: String): Boolean {
                deletedAliases += alias
                return innerKeys.deleteKey(alias)
            }

            override suspend fun isHardwareBacked(alias: String): Boolean = true
        }
        val (inv, hello) = buildHelloAndInvitation()
        val relay = ScriptedRelayTransport { _, _, _ ->
            envelope(inv, kind = "hello", message = hello)
        }
        val coordinator = SshPairingCoordinator(
            transport = relay,
            deviceKeyProvider = cancellingKeys,
            clock = clock,
            maxPollAttempts = 2,
            pollIntervalMs = 0L,
            keyAliasGenerator = { "se-p256:cancelled-mid-fetch" },
        )

        val job = launch {
            coordinator.fetchHelloAndPrepareSas(inv.toLink())
        }
        keyCreated.await()
        // Complete ensureKey return while cancelling the parent job immediately after.
        allowReturn.complete(Unit)
        job.cancel()
        job.join()

        assertTrue(
            deletedAliases.contains("se-p256:cancelled-mid-fetch"),
            "Expected unpersisted keyAlias to be deleted on CancellationException after ensureKey, deleted=$deletedAliases",
        )
    }

    @Test
    fun httpPairingRelayTransportPostsJsonWithBearerAuthAndHandlesErrors() = runTest {
        var seenAuth: String? = null
        var seenBody = ""
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/v1/ssh-pair/phone") { exchange ->
            seenAuth = exchange.requestHeaders.getFirst("Authorization")
            seenBody = exchange.requestBody.readBytes().decodeToString()
            val response = """{"schema":1,"ok":true}""".toByteArray(Charsets.UTF_8)
            exchange.responseHeaders.set("Content-Type", "application/json")
            exchange.sendResponseHeaders(200, response.size.toLong())
            exchange.responseBody.use { it.write(response) }
        }
        server.createContext("/v1/ssh-pair/err") { exchange ->
            val response = "sensitive-server-trace".toByteArray(Charsets.UTF_8)
            exchange.sendResponseHeaders(403, response.size.toLong())
            exchange.responseBody.use { it.write(response) }
        }
        server.start()
        try {
            val transport = HttpPairingRelayTransport(
                baseUrl = "http://127.0.0.1:${server.address.port}/v1/ssh-pair",
                allowInsecureLoopback = true,
            )
            val ok = transport.post("/phone", auth = "cap-token", bodyJson = """{"id":"abc"}""")
            assertEquals("Bearer cap-token", seenAuth)
            assertEquals("""{"id":"abc"}""", seenBody)
            assertEquals("""{"schema":1,"ok":true}""", ok)

            val ex = runCatching {
                transport.post("/err", auth = "cap-token", bodyJson = "{}")
            }.exceptionOrNull()
            assertTrue(ex is PairingException.TransportFailure)
            assertEquals(403, (ex as PairingException.TransportFailure).statusCode)
            assertTrue(!ex.message.orEmpty().contains("sensitive-server-trace"))
            assertTrue(!ex.message.orEmpty().contains("cap-token"))
        } finally {
            server.stop(0)
        }
    }
}
