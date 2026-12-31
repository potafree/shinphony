package net.potafree.shinphony.core.notify

import java.security.SecureRandom
import net.potafree.shinphony.core.models.notification.PushRelayBinding
import net.potafree.shinphony.core.models.notification.RelayInventoryItem
import net.potafree.shinphony.core.models.notification.RelayOfflineInventorySnapshot

class PushRelayProtocolException(
    val code: String,
    message: String = code,
) : RuntimeException(message)

data class DeviceRegistrationResponse(
    val ok: Boolean,
    val deviceId: String? = null,
    val environment: String? = null,
    val ownerToken: String? = null,
) {
    override fun toString(): String =
        "DeviceRegistrationResponse(ok=$ok, hasDeviceId=${!deviceId.isNullOrBlank()}, hasOwnerToken=${!ownerToken.isNullOrBlank()}, environment=$environment)"
}

data class PairCodeResponse(
    val pairingCode: String,
    val expiresInSeconds: Int = 300,
) {
    override fun toString(): String =
        "PairCodeResponse(hasPairingCode=${pairingCode.isNotBlank()}, expiresInSeconds=$expiresInSeconds)"
}

data class RelaySealedInventoryEnvelope(
    val v: Int,
    val epk: String,
    val n: String,
    val ct: String,
) {
    override fun toString(): String =
        "RelaySealedInventoryEnvelope(v=$v, epkLen=${epk.length}, nLen=${n.length}, ctLen=${ct.length})"
}

data class RelaySealedInventoryEntry(
    val hostRef: String,
    val receivedAtMs: Long,
    val envelope: RelaySealedInventoryEnvelope,
) {
    override fun toString(): String =
        "RelaySealedInventoryEntry(hostRef=$hostRef, receivedAtMs=$receivedAtMs, envelope=$envelope)"
}

/**
 * Pure-JVM codecs, validators, and E2E X25519/ChaCha20-Poly1305 decryption for the Shinphony Push Relay.
 * Matches `shinphony-hook/server/relay-core.mjs` and `shinphony-hook/e2e.go`.
 */
object PushRelayProtocol {
    const val REGISTER_DEVICE_PATH: String = "/v1/register"
    const val UPDATE_DEVICE_PATH: String = "/v1/device"
    const val PAIR_PATH: String = "/v1/pair"
    const val INVENTORY_PATH: String = "/v1/inventory"
    const val LANE_PREFIX_SANDBOX: String = ""
    const val LANE_PREFIX_TESTFLIGHT: String = "/testflight"
    const val LANE_PREFIX_PRODUCTION: String = "/production"
    const val MAX_INVENTORY_ENTRIES: Int = 32
    const val MAX_INVENTORY_BLOB_BYTES: Int = 24_576
    const val MAX_RESPONSE_BYTES: Int = 1_048_576
    const val MAX_APP_BUNDLE_LENGTH: Int = 128

    val ALLOWED_BUNDLES: Set<String> = setOf(
        "net.potafree.shinphony",
        "net.potafree.shinphony.spike",
    )

    private val HOST_REF_REGEX = Regex("^[A-Za-z0-9_-]{22}$")
    private val OWNER_TOKEN_REGEX = Regex("^[A-Za-z0-9_-]{43}$")
    private val EPK_REGEX = Regex("^[A-Za-z0-9_-]{43}$")
    private val NONCE_REGEX = Regex("^[A-Za-z0-9_-]{16}$")
    private val BASE64URL_REGEX = Regex("^[A-Za-z0-9_-]+$")
    private val secureRandom = SecureRandom()

    fun isValidHostRef(hostRef: String): Boolean = HOST_REF_REGEX.matches(hostRef)

    fun isValidOwnerToken(token: String): Boolean = OWNER_TOKEN_REGEX.matches(token)

    fun generateOwnerToken(): String {
        val raw = ByteArray(32)
        secureRandom.nextBytes(raw)
        return try {
            PushPayloadCrypto.encodeBase64Url(raw)
        } finally {
            raw.fill(0)
        }
    }

    fun validateRelayUrl(relayUrl: String): String {
        val normalized = PushRelayBinding.normalizeRelayUrl(relayUrl)
        if (!PushRelayBinding.isValidRelayUrl(normalized)) {
            throw PushRelayProtocolException("invalid_url", "Relay URL must use HTTPS (or loopback HTTP for tests)")
        }
        return normalized
    }

    /**
     * Normalizes a relay lane prefix strictly 1:1 with `shinphony-hook/worker/src/edge-guard.mjs`:
     * - `""` / `"/sandbox"` / `"sandbox"` -> `""`
     * - `"/testflight"` / `"testflight"` -> `"/testflight"`
     * - `"/production"` / `"production"` -> `"/production"`
     */
    fun normalizeLanePrefix(rawPrefix: String?): String = when (rawPrefix?.trim()?.trimEnd('/')) {
        LANE_PREFIX_PRODUCTION, "production" -> LANE_PREFIX_PRODUCTION
        LANE_PREFIX_TESTFLIGHT, "testflight" -> LANE_PREFIX_TESTFLIGHT
        LANE_PREFIX_SANDBOX, "/", "/sandbox", "sandbox", null -> LANE_PREFIX_SANDBOX
        else -> throw PushRelayProtocolException("invalid_lane", "Unsupported relay lane prefix")
    }

    /**
     * Splits a relay URL into `(normalizedBaseUrl, normalizedLanePrefix)`, stripping any trailing
     * `/production`, `/testflight`, or `/sandbox` lane suffix so callers never double-prefix paths.
     */
    fun splitRelayUrlAndLane(
        rawUrl: String,
        defaultLanePrefix: String = LANE_PREFIX_SANDBOX,
    ): Pair<String, String> {
        val validated = validateRelayUrl(rawUrl).trimEnd('/')
        val (baseUrl, lanePrefix) = when {
            validated.endsWith("/production") ->
                validated.removeSuffix("/production") to LANE_PREFIX_PRODUCTION
            validated.endsWith("/testflight") ->
                validated.removeSuffix("/testflight") to LANE_PREFIX_TESTFLIGHT
            validated.endsWith("/sandbox") ->
                validated.removeSuffix("/sandbox") to LANE_PREFIX_SANDBOX
            else ->
                validated to normalizeLanePrefix(defaultLanePrefix)
        }
        return validateRelayUrl(baseUrl) to lanePrefix
    }

    /** Maps persisted relay lane prefix strictly 1:1 with `shinphony-hook/worker/src/edge-guard.mjs`. */
    fun hookLaneNameForPrefix(lanePrefix: String?): String = when (normalizeLanePrefix(lanePrefix)) {
        LANE_PREFIX_PRODUCTION -> "production"
        LANE_PREFIX_TESTFLIGHT -> "testflight"
        else -> "sandbox"
    }

    /**
     * Encodes `POST <lanePrefix>/v1/register` matching `shinphony-hook/server/relay-core.mjs`:
     * strict allowlisted fields: `ownerToken`, `deviceToken`, `transport` ("fcm"),
     * optional `invite`, and optional `bundle` ONLY when in [ALLOWED_BUNDLES].
     */
    fun encodeRegisterRequest(
        ownerToken: String,
        spec: PushRegistrationSpec,
        invite: String? = null,
    ): String {
        spec.requireValid()
        require(isValidOwnerToken(ownerToken)) { "Invalid 43-char base64url ownerToken" }
        val fields = linkedMapOf<String, NotifyJsonVal>(
            "ownerToken" to NotifyJsonVal.Str(ownerToken),
            "deviceToken" to NotifyJsonVal.Str(spec.token),
            "transport" to NotifyJsonVal.Str(PushRegistrationSpec.TRANSPORT_FCM),
        )
        val trimmedInvite = invite?.trim()?.takeIf { it.isNotEmpty() }
        if (trimmedInvite != null) {
            require(isValidOwnerToken(trimmedInvite)) { "Invalid relay invite token" }
            fields["invite"] = NotifyJsonVal.Str(trimmedInvite)
        }
        val bundle = spec.appBundleId?.trim()?.takeIf { it in ALLOWED_BUNDLES }
        if (bundle != null) {
            fields["bundle"] = NotifyJsonVal.Str(bundle)
        }
        return NotifyJson.encode(NotifyJsonVal.Obj(fields))
    }

    /**
     * Encodes `PUT <lanePrefix>/v1/device` for FCM token rotation matching `relay-core.mjs`:
     * strict allowlisted fields: `deviceToken`, `transport` ("fcm"), optional allowlisted `bundle`.
     */
    fun encodeDeviceUpdateRequest(
        spec: PushRegistrationSpec,
    ): String {
        spec.requireValid()
        val fields = linkedMapOf<String, NotifyJsonVal>(
            "deviceToken" to NotifyJsonVal.Str(spec.token),
            "transport" to NotifyJsonVal.Str(PushRegistrationSpec.TRANSPORT_FCM),
        )
        val bundle = spec.appBundleId?.trim()?.takeIf { it in ALLOWED_BUNDLES }
        if (bundle != null) {
            fields["bundle"] = NotifyJsonVal.Str(bundle)
        }
        return NotifyJson.encode(NotifyJsonVal.Obj(fields))
    }

    fun encodePairRequest(hostId: String): String {
        require(PushRegistrationSpec.IDENTIFIER_REGEX.matches(hostId)) { "Invalid hostId" }
        return NotifyJson.encode(NotifyJsonVal.Obj(linkedMapOf("hostId" to NotifyJsonVal.Str(hostId))))
    }

    fun parsePairResponse(json: String): PairCodeResponse {
        if (json.toByteArray(Charsets.UTF_8).size > MAX_RESPONSE_BYTES) {
            throw PushRelayProtocolException("oversized_response", "Response exceeds size limit")
        }
        val obj = NotifyJson.parseOrNull(json) as? NotifyJsonVal.Obj
            ?: throw PushRelayProtocolException("invalid_response", "Malformed pair response")
        val pairingCode = obj.str("pairingCode")
            ?.takeIf { isValidOwnerToken(it) }
            ?: throw PushRelayProtocolException("invalid_response", "Missing or invalid pairingCode")
        val expiresIn = (obj.longVal("expiresIn") ?: 300L).toInt().coerceAtLeast(1)
        return PairCodeResponse(pairingCode = pairingCode, expiresInSeconds = expiresIn)
    }

    fun parseDeviceRegistrationResponse(json: String): DeviceRegistrationResponse {
        if (json.toByteArray(Charsets.UTF_8).size > MAX_RESPONSE_BYTES) {
            throw PushRelayProtocolException("oversized_response", "Response exceeds size limit")
        }
        val obj = NotifyJson.parseOrNull(json) as? NotifyJsonVal.Obj
            ?: throw PushRelayProtocolException("invalid_response", "Malformed registration response")
        val okFlag = (obj.fields["ok"] as? NotifyJsonVal.Bool)?.value ?: true
        val deviceId = obj.str("device_id") ?: obj.str("deviceId")
        val environment = obj.str("environment")
        val ownerToken = obj.str("ownerToken")?.takeIf { isValidOwnerToken(it) }
        return DeviceRegistrationResponse(
            ok = okFlag,
            deviceId = deviceId,
            environment = environment,
            ownerToken = ownerToken,
        )
    }

    fun parseInventoryResponse(json: String): List<RelaySealedInventoryEntry> {
        if (json.toByteArray(Charsets.UTF_8).size > MAX_RESPONSE_BYTES) {
            throw PushRelayProtocolException("oversized_response", "Inventory response exceeds size limit")
        }
        val array = NotifyJson.parseOrNull(json) as? NotifyJsonVal.Arr
            ?: throw PushRelayProtocolException("invalid_response", "Inventory response must be a JSON array")
        val entries = mutableListOf<RelaySealedInventoryEntry>()
        for (raw in array.items.take(MAX_INVENTORY_ENTRIES)) {
            val obj = raw as? NotifyJsonVal.Obj ?: continue
            val hostRef = obj.str("hostRef") ?: continue
            if (!HOST_REF_REGEX.matches(hostRef)) continue
            val receivedAtMs = obj.longVal("receivedAt") ?: continue
            if (receivedAtMs <= 0L) continue
            val envObj = obj.obj("envelope") ?: continue
            val version = envObj.longVal("v") ?: continue
            val epk = envObj.str("epk") ?: continue
            val nonce = envObj.str("n") ?: continue
            val ct = envObj.str("ct") ?: continue
            if (version != PushPayloadCrypto.ENVELOPE_VERSION_V1.toLong() ||
                !EPK_REGEX.matches(epk) ||
                !NONCE_REGEX.matches(nonce) ||
                ct.isEmpty() ||
                ct.length > MAX_INVENTORY_BLOB_BYTES ||
                !BASE64URL_REGEX.matches(ct)
            ) {
                continue
            }
            entries += RelaySealedInventoryEntry(
                hostRef = hostRef,
                receivedAtMs = receivedAtMs,
                envelope = RelaySealedInventoryEnvelope(
                    v = 1,
                    epk = epk,
                    n = nonce,
                    ct = ct,
                ),
            )
        }
        return entries
    }

    /**
     * Parses and decrypts sealed offline inventory entries using per-host key lookup by `hostRef`.
     * Fails closed on malformed JSON/envelope structure, while isolating single-host key/decryption
     * failures so valid hosts in the same batch still decrypt cleanly.
     */
    fun decryptInventoryResponse(
        json: String,
        keyLookup: (hostRef: String) -> Pair<String?, SensitiveKeyMaterial>?,
    ): List<RelayOfflineInventorySnapshot> {
        val entries = parseInventoryResponse(json)
        val out = mutableListOf<RelayOfflineInventorySnapshot>()
        for (entry in entries) {
            val resolved = keyLookup(entry.hostRef) ?: continue
            val (localServerId, keyMaterial) = resolved
            val snapshot = try {
                keyMaterial.use { key ->
                    decryptInventoryEntry(entry, key)
                }
            } catch (_: PushRelayProtocolException) {
                continue
            } catch (_: PushCryptoException) {
                continue
            }
            val bound = if (!localServerId.isNullOrBlank()) {
                snapshot.copy(serverId = localServerId).normalized()
            } else {
                snapshot
            }
            out += bound
        }
        return out
    }

    /**
     * Parses and decrypts all sealed offline inventory entries with a single key.
     * Fails closed on invalid JSON, oversized payload, or ANY tampered/wrong-key envelope
     * without ever including plaintext or ciphertext in exception messages.
     */
    fun decryptInventoryResponse(
        json: String,
        privateKeySeed: SensitiveKeyMaterial,
        recipientPublicKey: ByteArray? = null,
    ): List<RelayOfflineInventorySnapshot> {
        val entries = parseInventoryResponse(json)
        return entries.map { entry ->
            decryptInventoryEntry(entry, privateKeySeed, recipientPublicKey)
        }
    }

    fun decryptInventoryEntry(
        entry: RelaySealedInventoryEntry,
        privateKeySeed: SensitiveKeyMaterial,
        recipientPublicKey: ByteArray? = null,
    ): RelayOfflineInventorySnapshot {
        var plaintext: ByteArray? = null
        try {
            if (!HOST_REF_REGEX.matches(entry.hostRef)) {
                throw PushRelayProtocolException("decryption_failed", "Invalid inventory host reference")
            }
            val env = entry.envelope
            if (env.v != PushPayloadCrypto.ENVELOPE_VERSION_V1) {
                throw PushRelayProtocolException("decryption_failed", "Unsupported envelope version")
            }
            val epk = PushPayloadCrypto.decodeBase64Url(env.epk, maxLength = 64)
                ?.takeIf { it.size == X25519.KEY_SIZE_BYTES }
                ?: throw PushRelayProtocolException("decryption_failed", "Invalid ephemeral public key")
            val nonce = PushPayloadCrypto.decodeBase64Url(env.n, maxLength = 32)
                ?.takeIf { it.size == PushPayloadCrypto.NONCE_SIZE_BYTES }
                ?: throw PushRelayProtocolException("decryption_failed", "Invalid nonce")
            val ct = PushPayloadCrypto.decodeBase64Url(env.ct, maxLength = MAX_INVENTORY_BLOB_BYTES)
                ?.takeIf { it.size >= PushPayloadCrypto.TAG_SIZE_BYTES && it.size <= PushPayloadCrypto.MAX_CIPHERTEXT_BYTES }
                ?: throw PushRelayProtocolException("decryption_failed", "Invalid ciphertext")

            plaintext = PushPayloadCrypto.decryptX25519(
                envelope = EncryptedPushEnvelope(
                    version = env.v,
                    cipher = PushCipherSuite.CHACHA20_POLY1305,
                    nonce = nonce,
                    ciphertextAndTag = ct,
                    epk = epk,
                ),
                privateKeySeed = privateKeySeed,
                aad = PushPayloadCrypto.aadForHostRef(entry.hostRef),
                recipientPublicKey = recipientPublicKey,
            )
            val jsonText = String(plaintext, Charsets.UTF_8)
            return parseDecryptedInventorySnapshot(jsonText, entry.hostRef, entry.receivedAtMs)
        } catch (ex: PushRelayProtocolException) {
            throw ex
        } catch (_: PushCryptoException) {
            throw PushRelayProtocolException("decryption_failed", "Failed to decrypt inventory envelope")
        } catch (_: IllegalArgumentException) {
            throw PushRelayProtocolException("decryption_failed", "Failed to decode inventory envelope")
        } finally {
            plaintext?.fill(0)
        }
    }

    /**
     * Seals an inventory payload using the exact Hook v1 scheme:
     * X25519 + HKDF-SHA256(salt = epk || phonePub, info = "shinphony-notify-v1") + ChaCha20-Poly1305(AAD = "shinphony-notify-v1" + hostRef).
     */
    fun sealInventoryEnvelope(
        plaintext: ByteArray,
        recipientPublicKey: ByteArray,
        hostRef: String,
        ephemeralPrivateKey: ByteArray? = null,
        nonce: ByteArray? = null,
    ): RelaySealedInventoryEnvelope {
        require(recipientPublicKey.size == X25519.KEY_SIZE_BYTES) { "Expected 32-byte recipient public key" }
        require(HOST_REF_REGEX.matches(hostRef)) { "Invalid hostRef" }
        val iv = nonce?.copyOf() ?: ByteArray(PushPayloadCrypto.NONCE_SIZE_BYTES).also { secureRandom.nextBytes(it) }
        require(iv.size == PushPayloadCrypto.NONCE_SIZE_BYTES) { "Expected 12-byte nonce" }
        val sealed = PushPayloadCrypto.sealX25519(
            plaintext = plaintext,
            recipientPublicKey = recipientPublicKey,
            aad = PushPayloadCrypto.aadForHostRef(hostRef),
            ephemeralPrivateKey = ephemeralPrivateKey,
            nonce = iv,
        )
        return RelaySealedInventoryEnvelope(
            v = 1,
            epk = PushPayloadCrypto.encodeBase64Url(sealed.epk!!),
            n = PushPayloadCrypto.encodeBase64Url(sealed.nonce),
            ct = PushPayloadCrypto.encodeBase64Url(sealed.ciphertextAndTag),
        )
    }

    private fun parseDecryptedInventorySnapshot(
        jsonText: String,
        fallbackHostRef: String,
        fallbackTimestampMs: Long,
    ): RelayOfflineInventorySnapshot {
        val obj = NotifyJson.parseOrNull(jsonText) as? NotifyJsonVal.Obj
            ?: throw PushRelayProtocolException("invalid_response", "Decrypted inventory payload is invalid")
        // Support both Hook v1 schema (`host`, `generatedAt`, `conversations`)
        // and Android snapshot schema (`serverId`, `capturedAtEpochMs`, `items`).
        val serverId = obj.str("host")?.takeIf { it.isNotBlank() }
            ?: obj.str("serverId")?.takeIf { it.isNotBlank() }
            ?: fallbackHostRef
        val capturedAt = obj.longVal("generatedAt")
            ?: obj.longVal("capturedAtEpochMs")
            ?: fallbackTimestampMs

        val itemsArray = obj.arr("conversations") ?: obj.arr("items")
        val items = itemsArray?.items?.mapNotNull { rawItem ->
            val itemObj = rawItem as? NotifyJsonVal.Obj ?: return@mapNotNull null
            val sessionKey = itemObj.str("id")?.takeIf { it.isNotBlank() }
                ?: itemObj.str("sessionKey")?.takeIf { it.isNotBlank() }
                ?: return@mapNotNull null
            RelayInventoryItem(
                sessionKey = sessionKey,
                title = itemObj.str("title") ?: "",
                state = itemObj.str("state") ?: "idle",
                summary = itemObj.str("message") ?: itemObj.str("summary") ?: "",
                updatedAtEpochMs = itemObj.longVal("since") ?: itemObj.longVal("updatedAtEpochMs") ?: 0L,
            ).normalized()
        } ?: emptyList()

        return RelayOfflineInventorySnapshot(
            serverId = serverId,
            capturedAtEpochMs = capturedAt.coerceAtLeast(0L),
            items = items,
        ).normalized()
    }
}
