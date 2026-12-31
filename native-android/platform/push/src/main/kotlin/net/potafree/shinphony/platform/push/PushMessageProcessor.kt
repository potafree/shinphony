package net.potafree.shinphony.platform.push

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import java.net.URLDecoder
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.notify.DeliveredNotificationLedger
import net.potafree.shinphony.core.notify.DeliveredPush
import net.potafree.shinphony.core.notify.EncryptedPushEnvelope
import net.potafree.shinphony.core.notify.NotificationPresenceTracker
import net.potafree.shinphony.core.notify.PushCipherSuite
import net.potafree.shinphony.core.notify.PushCryptoException
import net.potafree.shinphony.core.notify.PushLane
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.PushPreviewFormatter
import net.potafree.shinphony.core.notify.PushRegistrationSpec
import net.potafree.shinphony.core.notify.PushRelayProtocol
import net.potafree.shinphony.core.notify.SensitiveKeyMaterial
import net.potafree.shinphony.core.notify.WidgetPulseSnapshot
import net.potafree.shinphony.core.notify.X25519
import org.json.JSONException
import org.json.JSONObject

enum class RejectionReason {
    EMPTY_PAYLOAD,
    OVERSIZED_PAYLOAD,
    UNSUPPORTED_VERSION,
    UNSUPPORTED_CIPHER,
    MALFORMED_ENVELOPE,
    KEY_NOT_FOUND,
    DECRYPTION_FAILED,
    INVALID_PAYLOAD,
}

sealed interface PushProcessResult {
    data class Delivered(
        val push: DeliveredPush,
        val notificationId: Int,
        val suppressedByPresence: Boolean,
        val duplicate: Boolean,
        val suppressedBySilent: Boolean = false,
    ) : PushProcessResult

    data class Rejected(val reason: RejectionReason) : PushProcessResult
}

data class ResolvedPushHostBinding(
    val serverId: String,
    val privateKey: SensitiveKeyMaterial,
)

/**
 * Purely unit-testable processor for E2E-encrypted data-only FCM push payloads.
 * Strictly validates envelope bounds, wipes key/plaintext buffers, suppresses active foreground
 * sessions, records in [DeliveredNotificationLedger], posts monochrome notifications, and triggers
 * event-driven Pulse widget updates.
 */
class PushMessageProcessor(
    private val ledger: DeliveredNotificationLedger,
    private val presenceTracker: NotificationPresenceTracker,
    private val keyLookup: (String) -> SensitiveKeyMaterial?,
    private val copyProvider: () -> PushDisplayCopy = { PushDisplayCopy() },
    private val pulseSnapshotProvider: ((DeliveredPush) -> WidgetPulseSnapshot?)? = null,
    private val launchIntentFactory: ((Context, String?) -> Intent)? = null,
    private val privateModeProvider: () -> Boolean = { false },
    private val previewModeProvider: (() -> NotificationPreviewMode)? = null,
    private val hostLabelProvider: ((String) -> String?)? = null,
    private val hostRefResolver: ((hostRef: String) -> ResolvedPushHostBinding?)? = null,
) {
    fun process(
        context: Context,
        data: Map<String, String>,
        nowMs: Long = System.currentTimeMillis(),
    ): PushProcessResult {
        if (data.isEmpty()) {
            return PushProcessResult.Rejected(RejectionReason.EMPTY_PAYLOAD)
        }
        val totalBytes = data.entries.sumOf { (k, v) -> k.length + v.length }
        if (totalBytes > MAX_DATA_MAP_CHARS) {
            return PushProcessResult.Rejected(RejectionReason.OVERSIZED_PAYLOAD)
        }

        val versionRaw = data["v"]?.trim()
        if (versionRaw != PushPayloadCrypto.ENVELOPE_VERSION_V1.toString()) {
            return PushProcessResult.Rejected(RejectionReason.UNSUPPORTED_VERSION)
        }

        val cipher = parseCipher(data["cipher"])
            ?: return PushProcessResult.Rejected(RejectionReason.UNSUPPORTED_CIPHER)

        val nonceRaw = data["n"] ?: data["nonce"]
            ?: return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
        val ciphertextRaw = data["ct"] ?: data["ciphertext"]
            ?: return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)

        if (nonceRaw.length > PushPayloadCrypto.MAX_BASE64URL_LENGTH ||
            ciphertextRaw.length > PushPayloadCrypto.MAX_BASE64URL_LENGTH
        ) {
            return PushProcessResult.Rejected(RejectionReason.OVERSIZED_PAYLOAD)
        }

        val nonce = PushPayloadCrypto.decodeBase64Url(nonceRaw)
            ?: return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
        val ciphertext = PushPayloadCrypto.decodeBase64Url(ciphertextRaw)
            ?: return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
        if (nonce.size != PushPayloadCrypto.NONCE_SIZE_BYTES ||
            ciphertext.size < PushPayloadCrypto.TAG_SIZE_BYTES ||
            ciphertext.size > PushPayloadCrypto.MAX_CIPHERTEXT_BYTES
        ) {
            return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
        }

        val hostRef = (data["host_ref"] ?: data["hostRef"])?.trim()?.takeIf { it.isNotEmpty() }
        val outerSilent = data["silent"]?.trim()?.let { it == "1" || it.equals("true", ignoreCase = true) } ?: false

        val epk = data["epk"]?.let { raw ->
            if (raw.length > PushPayloadCrypto.MAX_BASE64URL_LENGTH) {
                return PushProcessResult.Rejected(RejectionReason.OVERSIZED_PAYLOAD)
            }
            val decoded = PushPayloadCrypto.decodeBase64Url(raw)
                ?: return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
            if (decoded.size != X25519.KEY_SIZE_BYTES) {
                return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
            }
            decoded
        }

        val aad: ByteArray
        val keyMaterial: SensitiveKeyMaterial
        val boundLocalServerId: String?
        val serverKeyId = data["server_id"] ?: data["host_id"] ?: data["key_id"] ?: ""

        if (epk != null) {
            // Wire-contract lockstep with shinphony-hook/e2e.go:
            // REQUIRE valid 22-char host_ref and bind AAD locally to "shinphony-notify-v1" + hostRef.
            if (hostRef == null || !PushRelayProtocol.isValidHostRef(hostRef)) {
                return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
            }
            val expectedAad = PushPayloadCrypto.aadForHostRef(hostRef)
            val outerAadRaw = data["aad"]
            if (outerAadRaw != null) {
                if (outerAadRaw.length > PushPayloadCrypto.MAX_BASE64URL_LENGTH) {
                    return PushProcessResult.Rejected(RejectionReason.OVERSIZED_PAYLOAD)
                }
                val decodedOuterAad = PushPayloadCrypto.decodeBase64Url(outerAadRaw)
                    ?: return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
                if (!decodedOuterAad.contentEquals(expectedAad)) {
                    return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
                }
            }
            aad = expectedAad

            val resolver = hostRefResolver
            if (resolver != null) {
                // Strictly resolve (localServerId, privateKey) from phone-local hostRef binding;
                // NEVER trust relay-supplied outer server_id/host_id!
                val binding = resolver(hostRef)
                    ?: return PushProcessResult.Rejected(RejectionReason.KEY_NOT_FOUND)
                boundLocalServerId = binding.serverId
                keyMaterial = binding.privateKey
            } else {
                boundLocalServerId = null
                keyMaterial = keyLookup(hostRef)
                    ?: serverKeyId.takeIf { it.isNotBlank() }?.let { keyLookup(it) }
                    ?: return PushProcessResult.Rejected(RejectionReason.KEY_NOT_FOUND)
            }
        } else {
            aad = data["aad"]?.let { raw ->
                if (raw.length > PushPayloadCrypto.MAX_BASE64URL_LENGTH) {
                    return PushProcessResult.Rejected(RejectionReason.OVERSIZED_PAYLOAD)
                }
                PushPayloadCrypto.decodeBase64Url(raw)
                    ?: return PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE)
            } ?: hostRef?.let { PushPayloadCrypto.aadForHostRef(it) }
                ?: PushPayloadCrypto.AAD_PREFIX_V1
            boundLocalServerId = null
            keyMaterial = keyLookup(serverKeyId)
                ?: hostRef?.let { keyLookup(it) }
                ?: return PushProcessResult.Rejected(RejectionReason.KEY_NOT_FOUND)
        }

        val plaintext = try {
            keyMaterial.use { key ->
                val envelope = EncryptedPushEnvelope(
                    version = PushPayloadCrypto.ENVELOPE_VERSION_V1,
                    cipher = cipher,
                    nonce = nonce,
                    ciphertextAndTag = ciphertext,
                    epk = epk,
                )
                if (epk != null) {
                    PushPayloadCrypto.decryptX25519(envelope = envelope, privateKeySeed = key, aad = aad)
                } else {
                    PushPayloadCrypto.decrypt(envelope = envelope, key = key, aad = aad)
                }
            }
        } catch (_: PushCryptoException) {
            return PushProcessResult.Rejected(RejectionReason.DECRYPTION_FAILED)
        }

        val parsed = try {
            parseDeliveredPush(plaintext, data, hostRef, boundLocalServerId, nowMs)
        } finally {
            plaintext.fill(0)
        } ?: return PushProcessResult.Rejected(RejectionReason.INVALID_PAYLOAD)
        val push = parsed.push
        val isSilent = outerSilent || parsed.silent

        // Anti-spoofing:
        // - For hostRef-bound X25519 pushes, push.serverId MUST match phone-local boundLocalServerId (ignoring spoofed outer server_id).
        // - For symmetric pushes without hostRefResolver, outer server_id must match decrypted payload serverId.
        if (boundLocalServerId != null) {
            if (push.serverId != boundLocalServerId) {
                return PushProcessResult.Rejected(RejectionReason.INVALID_PAYLOAD)
            }
        } else if (serverKeyId.isNotBlank() && push.serverId != serverKeyId) {
            return PushProcessResult.Rejected(RejectionReason.INVALID_PAYLOAD)
        }
        // Validate routeUri binds to the exact same serverId under shinphony://session?.
        if (!isRouteUriConsistentWithServer(push.routeUri, push.serverId)) {
            return PushProcessResult.Rejected(RejectionReason.INVALID_PAYLOAD)
        }

        val notificationId = notificationIdFor(push.id)
        val duplicate = ledger.active().any { it.id == push.id }
        if (duplicate) {
            return PushProcessResult.Delivered(
                push = push,
                notificationId = notificationId,
                suppressedByPresence = false,
                duplicate = true,
                suppressedBySilent = isSilent,
            )
        }

        ledger.record(push, nowMs)
        val suppressedByPresence = presenceTracker.shouldSuppress(push, nowMs)
        val copy = copyProvider()

        if (!suppressedByPresence && !isSilent) {
            postNotification(context, push, notificationId, copy)
        }

        pulseSnapshotProvider?.invoke(push)?.let { snapshot ->
            ShinphonyPulseWidgetUpdater.update(context, snapshot, copy)
        }

        return PushProcessResult.Delivered(
            push = push,
            notificationId = notificationId,
            suppressedByPresence = suppressedByPresence,
            duplicate = false,
            suppressedBySilent = isSilent,
        )
    }

    private fun postNotification(
        context: Context,
        push: DeliveredPush,
        notificationId: Int,
        copy: PushDisplayCopy,
    ) {
        PushChannels.ensureChannels(context, copy)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val channelId = when (push.lane) {
            PushLane.NEEDS_YOU -> PushChannels.CHANNEL_NEEDS_YOU
            PushLane.ERROR -> PushChannels.CHANNEL_ERROR
            PushLane.WORKING -> PushChannels.CHANNEL_WORKING
            PushLane.DONE -> PushChannels.CHANNEL_DONE
        }
        val priority = when (push.lane) {
            PushLane.NEEDS_YOU, PushLane.ERROR -> NotificationCompat.PRIORITY_HIGH
            PushLane.DONE -> NotificationCompat.PRIORITY_DEFAULT
            PushLane.WORKING -> NotificationCompat.PRIORITY_LOW
        }
        val effectiveMode = previewModeProvider?.invoke()
            ?: if (privateModeProvider()) NotificationPreviewMode.PRIVATE else NotificationPreviewMode.FULL
        val previewCopy = copy.toPreviewCopy()
        val hostLabel = hostLabelProvider?.invoke(push.serverId)
        val displayPreview = PushPreviewFormatter.format(
            push = push,
            mode = effectiveMode,
            copy = previewCopy,
            hostLabel = hostLabel,
        )
        val lockscreenPreview = PushPreviewFormatter.format(
            push = push,
            mode = NotificationPreviewMode.PRIVATE,
            copy = previewCopy,
        )
        val pendingIntent = PushIntents.buildDeepLinkPendingIntent(
            context = context,
            requestCode = notificationId,
            routeUri = displayPreview.routeUri,
            factory = launchIntentFactory,
        )
        val publicNotification: Notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_shinphony_notify)
            .setColor(PushChannels.MONOCHROME_ACCENT)
            .setColorized(false)
            .setContentTitle(lockscreenPreview.title)
            .setContentText(lockscreenPreview.body)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()

        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_shinphony_notify)
            .setColor(PushChannels.MONOCHROME_ACCENT)
            .setColorized(false)
            .setContentTitle(displayPreview.title)
            .setContentText(displayPreview.body)
            .setPriority(priority)
            .setAutoCancel(true)
            .setOnlyAlertOnce(false)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicNotification)
            .setContentIntent(pendingIntent)
            .apply {
                if (!displayPreview.subText.isNullOrBlank()) {
                    setSubText(displayPreview.subText)
                }
            }
            .build()

        try {
            manager.notify(notificationId, notification)
        } catch (_: SecurityException) {
            // POST_NOTIFICATIONS denied on API 33+; fail cleanly without crashing.
        }
    }

    private fun parseCipher(raw: String?): PushCipherSuite? = when (raw?.trim()?.lowercase()) {
        null, "", "chacha20-poly1305", "chacha20_poly1305" -> PushCipherSuite.CHACHA20_POLY1305
        "aes-256-gcm", "aes_256_gcm" -> PushCipherSuite.AES_256_GCM
        else -> null
    }

    private data class ParsedPushPayload(
        val push: DeliveredPush,
        val silent: Boolean,
    )

    private fun parseDeliveredPush(
        plaintext: ByteArray,
        outerData: Map<String, String>,
        hostRef: String?,
        boundLocalServerId: String?,
        nowMs: Long,
    ): ParsedPushPayload? {
        return try {
            val json = JSONObject(String(plaintext, Charsets.UTF_8))
            val routeObj = json.optJSONObject("route")
            val isHookSchema = !json.has("targetIdentity") &&
                (json.has("category") || routeObj != null || json.has("agent") || json.has("lines"))

            val jsonServerId = json.nonBlankString("serverId")
            val serverId = if (boundLocalServerId != null) {
                if (jsonServerId != null && jsonServerId != boundLocalServerId) {
                    return null
                }
                boundLocalServerId
            } else {
                jsonServerId
                    ?: if (isHookSchema) {
                        outerData["server_id"]?.trim()?.takeIf { it.isNotEmpty() }
                            ?: outerData["host_id"]?.trim()?.takeIf { it.isNotEmpty() }
                            ?: hostRef
                    } else {
                        null
                    }
                    ?: return null
            }

            val eventId = json.nonBlankString("eventId")
                ?: routeObj?.nonBlankString("route")
                ?: outerData["event_id"]?.trim()?.takeIf { it.isNotEmpty() }

            val rawId = json.nonBlankString("id")
                ?: if (isHookSchema) eventId ?: "hook-$nowMs" else null
                ?: return null
            val id = if (PushRegistrationSpec.IDENTIFIER_REGEX.matches(rawId)) {
                rawId
            } else {
                return null
            }

            val provider = json.nonBlankString("provider")
                ?: if (isHookSchema) {
                    routeObj?.nonBlankString("multiplexer")
                        ?: json.nonBlankString("agent")
                        ?: "ssh"
                } else {
                    null
                }
                ?: return null

            val session = json.nonBlankString("session")
                ?: routeObj?.nonBlankString("session")
            val windowName = json.nonBlankString("windowName")
                ?: routeObj?.nonBlankString("window")

            val targetIdentity = json.nonBlankString("targetIdentity")
                ?: if (isHookSchema) {
                    buildHookTargetIdentity(
                        provider = provider,
                        routeObj = routeObj,
                        session = session,
                        windowName = windowName,
                    )
                } else {
                    null
                }
                ?: return null

            val title = json.nonBlankString("title")
                ?: routeObj?.nonBlankString("title")
                ?: ""
            val linesBody = json.optJSONArray("lines")?.let { arr ->
                buildList {
                    for (i in 0 until arr.length()) {
                        val line = arr.optString(i)?.trim().orEmpty()
                        if (line.isNotEmpty()) add(line)
                    }
                }.takeIf { it.isNotEmpty() }?.joinToString("\n")
            }
            val body = json.nonBlankString("body") ?: linesBody ?: ""
            val category = json.nonBlankString("category")
                ?: outerData["category"]?.trim()?.takeIf { it.isNotEmpty() }
            val status = json.nonBlankString("status")
                ?: outerData["status"]?.trim()?.takeIf { it.isNotEmpty() }
            val visibility = json.nonBlankString("visibility")
            val silent = visibility.equals("silent", ignoreCase = true)
            val createdAtMs = if (json.has("createdAtMs") && !json.isNull("createdAtMs")) {
                json.optLong("createdAtMs", nowMs)
            } else {
                nowMs
            }
            val routeUri = json.nonBlankString("routeUri")
                ?: DeliveredPush.buildRouteUri(serverId, targetIdentity, provider)

            val push = DeliveredPush(
                id = id,
                serverId = serverId,
                targetIdentity = targetIdentity,
                provider = provider,
                lane = PushLane.fromCategoryOrStatus(category, status),
                title = title,
                body = body,
                windowName = windowName,
                createdAtMs = createdAtMs,
                routeUri = routeUri,
                session = session,
                eventId = eventId,
                category = category,
            )
            if (push.isValid()) ParsedPushPayload(push = push, silent = silent) else null
        } catch (_: JSONException) {
            null
        }
    }

    private fun buildHookTargetIdentity(
        provider: String,
        routeObj: JSONObject?,
        session: String?,
        windowName: String?,
    ): String {
        val mux = routeObj?.nonBlankString("multiplexer") ?: provider
        val win = windowName ?: routeObj?.nonBlankString("window")
        val sess = routeObj?.nonBlankString("session") ?: session
        return when {
            !win.isNullOrBlank() -> "$mux:$win"
            !sess.isNullOrBlank() -> if (sess.contains(':')) sess else "$mux:$sess"
            else -> "$mux:default"
        }
    }

    private fun isRouteUriConsistentWithServer(routeUri: String, expectedServerId: String): Boolean {
        if (!routeUri.startsWith(DeliveredPush.ROUTE_SCHEME_PREFIX)) return false
        val query = routeUri.substringAfter('?', missingDelimiterValue = "")
        if (query.isBlank()) return false
        var foundServerId: String? = null
        for (part in query.split('&')) {
            val idx = part.indexOf('=')
            if (idx <= 0) continue
            val key = runCatching { URLDecoder.decode(part.substring(0, idx), Charsets.UTF_8.name()) }
                .getOrElse { part.substring(0, idx) }
            if (key == "serverId") {
                foundServerId = runCatching { URLDecoder.decode(part.substring(idx + 1), Charsets.UTF_8.name()) }
                    .getOrElse { part.substring(idx + 1) }
                break
            }
        }
        return foundServerId == expectedServerId
    }

    private fun JSONObject.nonBlankString(key: String): String? {
        if (!has(key) || isNull(key)) return null
        return optString(key).takeIf { it.isNotBlank() }
    }

    companion object {
        const val MAX_DATA_MAP_CHARS: Int = 16_384
        const val HOME_ROUTE_URI: String = "shinphony://home"

        fun notificationIdFor(pushId: String): Int =
            (pushId.hashCode() and 0x7FFF_FFFF).let { if (it == 0) 1 else it }
    }
}

/**
 * Process-wide hook registry connecting [ShinphonyFirebaseMessagingService] to app-level wiring
 * without coupling `:platform:push` to `:app`.
 */
object PushServiceHooks {
    @Volatile
    var onNewToken: ((String) -> Unit)? = null

    @Volatile
    var onDataMessage: ((Context, Map<String, String>) -> Unit)? = null

    @Volatile
    var processor: PushMessageProcessor? = null

    fun clear() {
        onNewToken = null
        onDataMessage = null
        processor = null
    }
}
