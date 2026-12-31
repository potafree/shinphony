package net.potafree.shinphony.core.pairing

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import net.potafree.shinphony.core.auth.AuthMode
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.auth.DeviceKeyError
import net.potafree.shinphony.core.auth.DeviceKeyProvider
import net.potafree.shinphony.core.auth.DeviceKeyResult
import net.potafree.shinphony.core.auth.GateOutcome
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.kit.AppClock

data class PairingHostSummary(
    val name: String,
    val address: String,
    val port: Int,
    val username: String,
    val primaryFingerprint: String,
    val helperHashPrefix: String,
)

sealed interface PairingStage {
    data object Idle : PairingStage
    data object FetchingHello : PairingStage
    data class VerifySas(
        val code6Digits: String,
        val hostSummary: PairingHostSummary,
        val deviceKeyFingerprint: String,
    ) : PairingStage
    data object SendingGrant : PairingStage
    data class Completed(
        val profile: ServerProfile,
        val hostKey: KnownHostEntry,
        val host: SshPairHost,
    ) : PairingStage
    data class Failed(val error: PairingException) : PairingStage
    data object Cancelled : PairingStage
}

class SshPairingCoordinator(
    private val transport: PairingRelayTransport,
    private val deviceKeyProvider: DeviceKeyProvider,
    private val clock: AppClock = AppClock.System,
    private val maxPollAttempts: Int = DEFAULT_MAX_POLL_ATTEMPTS,
    private val pollIntervalMs: Long = DEFAULT_POLL_INTERVAL_MS,
    private val requireBiometricAuth: Boolean = true,
    private val credentialGate: CredentialGate? = null,
    private val biometricReason: String = "",
    private val keyAliasGenerator: () -> String = { "se-p256:${java.util.UUID.randomUUID()}" },
    private val profileIdGenerator: () -> String = { java.util.UUID.randomUUID().toString() },
    private val isoTimestampProvider: () -> String = { java.time.Instant.ofEpochMilli(clock.nowMillis()).toString() },
    private val hardwareKeyPolicyProvider: () -> HardwareKeyPolicy = { HardwareKeyPolicy.BIOMETRIC_BURST },
    private val burstWindowSecondsProvider: () -> Int = { DeviceKeyProvider.DEFAULT_BURST_WINDOW_SECONDS },
) {
    private data class PendingSession(
        val invitation: SshPairInvitation,
        val host: SshPairHost,
        val keyAlias: String,
        val keyMessage: PairMessage,
        val keyFingerprint: String,
        val hardwareKeyPolicy: HardwareKeyPolicy,
    )

    private val _stage = MutableStateFlow<PairingStage>(PairingStage.Idle)
    val stage: StateFlow<PairingStage> = _stage.asStateFlow()

    @Volatile
    private var pending: PendingSession? = null

    suspend fun fetchHelloAndPrepareSas(rawInvitationText: String): PairingStage {
        cleanupPendingKeySuspend()
        _stage.value = PairingStage.FetchingHello
        var createdKeyAlias: String? = null
        return try {
            val invitation = SshPairInvitation.parse(rawInvitationText, clock.nowMillis())
            val helloMessage = pollForMessage(invitation, expectedKind = "hello")
                ?: throw PairingException.TransportFailure(reason = "hello_timeout")
            val host = SshPairHost.verify(invitation, helloMessage)
            checkExpiry(invitation)

            val keyAlias = keyAliasGenerator()
            createdKeyAlias = keyAlias
            val activePolicy = hardwareKeyPolicyProvider()
            val activeBurstSeconds = burstWindowSecondsProvider()
            val keyInfo = when (
                val res = deviceKeyProvider.ensureKey(
                    alias = keyAlias,
                    policy = activePolicy,
                    requireBiometricAuth = requireBiometricAuth,
                    burstWindowSeconds = activeBurstSeconds,
                )
            ) {
                is DeviceKeyResult.Success -> res.value
                is DeviceKeyResult.Error -> throw mapDeviceKeyError("create", res.error)
            }
            currentCoroutineContext().ensureActive()
            checkExpiry(invitation)

            val keyMessage = invitation.seal(
                "key",
                listOf(
                    PairJsonValue.Str(PairCrypto.sha256Base64Url(host.message.payload)),
                    PairJsonValue.Str(keyAlias),
                    PairJsonValue.Str(keyInfo.openSshPublicKey),
                    PairJsonValue.Str(host.address),
                    PairJsonValue.IntNum(host.port.toLong()),
                    PairJsonValue.Str(host.username),
                ),
            )
            val sasCode = invitation.sas(host.message, keyMessage)
            val summary = PairingHostSummary(
                name = host.name,
                address = host.address,
                port = host.port,
                username = host.username,
                primaryFingerprint = host.pins.first(),
                helperHashPrefix = host.helperHash.take(12),
            )
            pending = PendingSession(
                invitation = invitation,
                host = host,
                keyAlias = keyAlias,
                keyMessage = keyMessage,
                keyFingerprint = keyInfo.fingerprintSha256,
                hardwareKeyPolicy = activePolicy,
            )
            val next = PairingStage.VerifySas(
                code6Digits = sasCode,
                hostSummary = summary,
                deviceKeyFingerprint = keyInfo.fingerprintSha256,
            )
            _stage.value = next
            next
        } catch (ex: CancellationException) {
            pending = null
            createdKeyAlias?.let { alias ->
                withContext(NonCancellable) {
                    runCatching { deviceKeyProvider.deleteKey(alias) }
                }
            }
            _stage.value = PairingStage.Cancelled
            throw ex
        } catch (ex: PairingException) {
            pending = null
            createdKeyAlias?.let { runCatching { deviceKeyProvider.deleteKey(it) } }
            val failed = PairingStage.Failed(ex)
            _stage.value = failed
            failed
        }
    }

    suspend fun confirmSasAndComplete(): PairingStage {
        val session = pending ?: return PairingStage.Failed(PairingException.Expired).also {
            _stage.value = it
        }
        _stage.value = PairingStage.SendingGrant
        return try {
            checkExpiry(session.invitation)
            val proofPayload = "$KEY_PROOF_DOMAIN\u0000${session.keyMessage.payload}"
            val proofBytes = signProof(session.keyAlias, proofPayload.toByteArray(Charsets.UTF_8))
            checkExpiry(session.invitation)

            val signedKey = session.keyMessage.copy(proof = PairCrypto.base64UrlEncode(proofBytes))
            postAndValidate(
                invitation = session.invitation,
                body = PairJsonValue.Obj(
                    linkedMapOf(
                        "id" to PairJsonValue.Str(session.invitation.id),
                        "kind" to PairJsonValue.Str("key"),
                        "message" to signedKey.toJsonObject(),
                    ),
                ),
            )

            val receipt = pollForMessage(session.invitation, expectedKind = "receipt")
                ?: throw PairingException.TransportFailure(reason = "receipt_timeout")
            verifyReceipt(session.invitation, session.keyAlias, signedKey, receipt)

            val ackMessage = session.invitation.seal(
                "acknowledgement",
                listOf(
                    PairJsonValue.Str(session.keyAlias),
                    PairJsonValue.Str(PairCrypto.sha256Base64Url(signedKey.payload)),
                    PairJsonValue.Str("verified"),
                ),
            )
            postAndValidate(
                invitation = session.invitation,
                body = PairJsonValue.Obj(
                    linkedMapOf(
                        "id" to PairJsonValue.Str(session.invitation.id),
                        "kind" to PairJsonValue.Str("acknowledgement"),
                        "message" to ackMessage.toJsonObject(),
                    ),
                ),
            )

            val profile = ServerProfile(
                id = profileIdGenerator(),
                name = session.host.name,
                host = session.host.address,
                port = session.host.port,
                username = session.host.username,
                authMethod = SshAuthMethod.DEVICE_KEY,
                identityKeyId = session.keyAlias,
                hardwareKeyPolicy = session.hardwareKeyPolicy,
            ).normalized()

            val hostKey = KnownHostEntry(
                host = session.host.address,
                port = session.host.port,
                keyType = "",
                fingerprintSha256 = session.host.pins.first(),
                trustedAtIso = isoTimestampProvider(),
            )
            pending = null
            val completed = PairingStage.Completed(profile = profile, hostKey = hostKey, host = session.host)
            _stage.value = completed
            completed
        } catch (ex: CancellationException) {
            pending = null
            withContext(NonCancellable) {
                runCatching { deviceKeyProvider.deleteKey(session.keyAlias) }
            }
            _stage.value = PairingStage.Cancelled
            throw ex
        } catch (ex: PairingException) {
            pending = null
            runCatching { deviceKeyProvider.deleteKey(session.keyAlias) }
            val failed = PairingStage.Failed(ex)
            _stage.value = failed
            failed
        }
    }

    fun cancel() {
        cleanupPendingKeySync()
        _stage.value = PairingStage.Cancelled
    }

    fun reset() {
        cleanupPendingKeySync()
        _stage.value = PairingStage.Idle
    }

    private suspend fun cleanupPendingKeySuspend() {
        val stale = pending
        pending = null
        if (stale != null) {
            runCatching { deviceKeyProvider.deleteKey(stale.keyAlias) }
        }
    }

    private fun cleanupPendingKeySync() {
        val stale = pending
        pending = null
        if (stale != null) {
            runCatching { runBlocking { deviceKeyProvider.deleteKey(stale.keyAlias) } }
        }
    }

    private suspend fun signProof(keyAlias: String, payload: ByteArray): ByteArray {
        val gate = credentialGate
        if (gate != null) {
            return when (
                val outcome = gate.signWithDeviceKey(
                    deviceKeyProvider = deviceKeyProvider,
                    keyAlias = keyAlias,
                    payload = payload,
                    mode = AuthMode.INTERACTIVE,
                    reason = biometricReason,
                )
            ) {
                is GateOutcome.Unlocked -> outcome.value
                GateOutcome.AuthRequired -> throw PairingException.DeviceKeyFailure("sign", "authentication_required")
                is GateOutcome.KeyInvalidated -> throw PairingException.DeviceKeyFailure("sign", "key_invalidated")
                is GateOutcome.Failed -> throw PairingException.DeviceKeyFailure("sign", outcome.reason)
            }
        }
        return when (val res = deviceKeyProvider.sign(alias = keyAlias, payload = payload)) {
            is DeviceKeyResult.Success -> res.value
            is DeviceKeyResult.Error -> throw mapDeviceKeyError("sign", res.error)
        }
    }

    private suspend fun pollForMessage(
        invitation: SshPairInvitation,
        expectedKind: String,
    ): PairMessage? {
        val attempts = maxPollAttempts.coerceAtLeast(1)
        for (attempt in 0 until attempts) {
            checkExpiry(invitation)
            val reply = postAndValidate(
                invitation = invitation,
                body = PairJsonValue.Obj(
                    linkedMapOf("id" to PairJsonValue.Str(invitation.id)),
                ),
            )
            val replyKind = (reply.fields["kind"] as? PairJsonValue.Str)?.value
            val messageObj = reply.fields["message"] as? PairJsonValue.Obj
            if (replyKind == expectedKind && messageObj != null) {
                return PairMessage.fromJsonObject(messageObj) ?: throw PairingException.InvalidResponse
            }
            if (attempt + 1 < attempts && pollIntervalMs > 0L) {
                delay(pollIntervalMs)
            }
        }
        return null
    }

    private suspend fun postAndValidate(
        invitation: SshPairInvitation,
        body: PairJsonValue.Obj,
    ): PairJsonValue.Obj {
        checkExpiry(invitation)
        val raw = transport.post(
            path = "/phone",
            auth = invitation.auth(SshPairInvitation.Role.PHONE),
            bodyJson = PairJson.encode(body),
        )
        checkExpiry(invitation)
        val reply = PairJson.parseOrNull(raw) as? PairJsonValue.Obj
            ?: throw PairingException.InvalidResponse
        val schema = reply.fields["schema"]
        val id = reply.fields["id"]
        val expires = (reply.fields["expires"] as? PairJsonValue.IntNum)?.value
        val mode = reply.fields["mode"]
        if (schema != PairJsonValue.IntNum(1L) ||
            id != PairJsonValue.Str(invitation.id) ||
            expires == null ||
            expires <= clock.nowMillis() ||
            expires != invitation.expires ||
            mode != PairJsonValue.Str(invitation.mode.rawValue)
        ) {
            throw PairingException.InvalidResponse
        }
        return reply
    }

    private fun verifyReceipt(
        invitation: SshPairInvitation,
        keyAlias: String,
        keyMessage: PairMessage,
        receipt: PairMessage,
    ) {
        val values = invitation.open(receipt, "receipt")
        if (values.size != 3 ||
            values[0] != PairJsonValue.Str(keyAlias) ||
            values[1] != PairJsonValue.Str(PairCrypto.sha256Base64Url(keyMessage.payload)) ||
            values[2] != PairJsonValue.Str("installed")
        ) {
            throw PairingException.ReceiptMismatch
        }
    }

    private fun checkExpiry(invitation: SshPairInvitation) {
        if (clock.nowMillis() >= invitation.expires) {
            throw PairingException.Expired
        }
    }

    private fun mapDeviceKeyError(stage: String, error: DeviceKeyError): PairingException.DeviceKeyFailure {
        val reason = when (error) {
            is DeviceKeyError.AuthenticationRequired -> "authentication_required"
            is DeviceKeyError.KeyPermanentlyInvalidated -> "key_invalidated"
            is DeviceKeyError.KeyNotFound -> "key_not_found"
            is DeviceKeyError.HardwareFailure -> "hardware_failure"
        }
        return PairingException.DeviceKeyFailure(stage = stage, reason = reason)
    }

    companion object {
        const val DEFAULT_MAX_POLL_ATTEMPTS: Int = 8
        const val DEFAULT_POLL_INTERVAL_MS: Long = 500L
        const val KEY_PROOF_DOMAIN: String = "Shinphony-SSH-Key-Proof-v1"
    }
}
