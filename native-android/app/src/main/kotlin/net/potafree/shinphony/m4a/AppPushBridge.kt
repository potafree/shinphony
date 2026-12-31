package net.potafree.shinphony.m4a

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import java.net.URLDecoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import net.potafree.shinphony.MainActivity
import net.potafree.shinphony.BuildConfig
import net.potafree.shinphony.core.inventory.HomeInventorySnapshot
import net.potafree.shinphony.core.inventory.TreeConversation
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.notification.PushRelayBinding
import net.potafree.shinphony.core.models.notification.RelayOfflineInventorySnapshot
import net.potafree.shinphony.core.notify.DeliveredNotificationLedger
import net.potafree.shinphony.core.notify.DeliveredPush
import net.potafree.shinphony.core.notify.LiveUpdateCandidate
import net.potafree.shinphony.core.notify.LiveUpdatePhase
import net.potafree.shinphony.core.notify.LiveUpdateProjection
import net.potafree.shinphony.core.notify.LiveUpdateSnapshot
import net.potafree.shinphony.core.notify.NotificationPresenceTracker
import net.potafree.shinphony.core.notify.PushCipherSuite
import net.potafree.shinphony.core.notify.PushLane
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.PushRegistrationSpec
import net.potafree.shinphony.core.notify.PushRelayProtocol
import net.potafree.shinphony.core.notify.SensitiveKeyMaterial
import net.potafree.shinphony.core.notify.SessionStateNews
import net.potafree.shinphony.core.notify.WidgetPulseHostInput
import net.potafree.shinphony.core.notify.WidgetPulseProjection
import net.potafree.shinphony.core.notify.WidgetPulsePushEntry
import net.potafree.shinphony.core.notify.WidgetPulseRow
import net.potafree.shinphony.core.notify.WidgetPulseSnapshot
import net.potafree.shinphony.core.notify.X25519
import net.potafree.shinphony.core.store.KeyValueStore
import net.potafree.shinphony.core.store.PushRelayBindingRepository
import net.potafree.shinphony.core.store.RelayOfflineInventoryRepository
import net.potafree.shinphony.core.store.SecretVault
import net.potafree.shinphony.l10n.ShinStrings
import net.potafree.shinphony.m4b.AppLocaleManager
import net.potafree.shinphony.platform.push.FcmBootstrap
import net.potafree.shinphony.platform.push.FcmBootstrapStatus
import net.potafree.shinphony.platform.push.FcmRuntimeConfig
import net.potafree.shinphony.platform.push.LiveUpdateNotificationManager
import net.potafree.shinphony.platform.push.PushChannels
import net.potafree.shinphony.platform.push.PushDisplayCopy
import net.potafree.shinphony.platform.push.PushMessageProcessor
import net.potafree.shinphony.platform.push.PushProcessResult
import net.potafree.shinphony.platform.push.PushRelayHttpClient
import net.potafree.shinphony.platform.push.PushServiceHooks
import net.potafree.shinphony.platform.push.ResolvedPushHostBinding
import net.potafree.shinphony.platform.push.ShinphonyPulseWidgetUpdater
import org.json.JSONArray
import org.json.JSONObject

data class PushDeepLinkTarget(
    val serverId: String,
    val targetIdentity: String,
    val provider: String,
)

data class HostPushKeyPairInfo(
    val serverId: String,
    val profile: String,
    val hostRef: String,
    val publicKeyB64Url: String,
    val keyAlias: String,
)

object FcmConfigStoreKeys {
    const val APPLICATION_ID: String = "fcm.config.application_id"
    const val API_KEY: String = "fcm.config.api_key"
    const val PROJECT_ID: String = "fcm.config.project_id"
    const val GCM_SENDER_ID: String = "fcm.config.gcm_sender_id"
    const val APP_NAME: String = "fcm.config.app_name"
    const val LAST_TOKEN: String = "fcm.registration.token"
    const val RELAY_AUTH_TOKEN: String = "fcm.relay.auth_token"
    const val RELAY_DEVICE_ID: String = "fcm.relay.device_id"
    const val RELAY_LANE_PREFIX: String = "fcm.relay.lane_prefix"
    const val PUSH_X25519_PRIVATE_KEY: String = "push.x25519.private_key"
    const val HOST_REF_MAP: String = "push.host_ref_map.v1"

    fun pushSecretKey(serverId: String): String =
        if (serverId.isBlank()) "push.key.default" else "push.key.$serverId"

    fun pushRegisteredKey(serverId: String): String =
        if (serverId.isBlank()) "push.registered.default" else "push.registered.$serverId"
}

/**
 * Event-driven bridge wiring `:core:notify` and `:platform:push` into `:app`:
 * - Localized [PushDisplayCopy] strictly from `:platform:l10n` (`ShinStrings.*`).
 * - Graceful programmatic [FcmBootstrap.initializeIfConfigured] (zero `google-services.json`).
 * - [PushMessageProcessor] decrypting push envelopes with [SecretVault] keys,
 *   suppressing active foreground targets via [NotificationPresenceTracker],
 *   deduplicating via [DeliveredNotificationLedger], and emitting event-driven
 *   Android 16 Live Updates and zero-polling Pulse Widget snapshots.
 */
class AppPushBridge(
    private val context: Context,
    private val keyValueStore: KeyValueStore,
    private val secretVault: SecretVault,
    private val scope: CoroutineScope? = null,
    val presenceTracker: NotificationPresenceTracker =
        NotificationPresenceTracker(leaseTtlMs = NotificationPresenceTracker.NO_EXPIRY_TTL_MS),
    val ledger: DeliveredNotificationLedger = DeliveredNotificationLedger(),
    private val copyProvider: (Context) -> PushDisplayCopy = ::buildPushDisplayCopy,
    private val configProvider: (suspend () -> FcmRuntimeConfig?)? = null,
    private val fcmInitializer: (Context, FcmRuntimeConfig?) -> FcmBootstrapStatus =
        FcmBootstrap::initializeIfConfigured,
    private val liveUpdateSink: ((Context, LiveUpdateSnapshot?, PushDisplayCopy) -> Boolean)? = null,
    private val widgetUpdateSink: (Context, WidgetPulseSnapshot?, PushDisplayCopy) -> Int =
        ShinphonyPulseWidgetUpdater::update,
    private val cancelNotification: (Context, Int) -> Unit = ::cancelAndroidNotification,
    private val launchIntentFactory: (Context, String?) -> Intent = ::buildDeepLinkIntent,
    private val onTokenRefreshed: ((String) -> Unit)? = null,
    val relayBindingRepo: PushRelayBindingRepository = PushRelayBindingRepository(keyValueStore),
    val offlineInventoryRepo: RelayOfflineInventoryRepository = RelayOfflineInventoryRepository(keyValueStore),
    private val relayHttpClient: PushRelayHttpClient = PushRelayHttpClient(),
    private val fcmMessagingActivator: suspend () -> String? = FcmBootstrap::enableMessagingAndGetToken,
) {
    private val lock = Any()

    @Volatile
    var privateMode: Boolean = false

    @Volatile
    var previewMode: NotificationPreviewMode = NotificationPreviewMode.FULL

    @Volatile
    var onDeliveredPush: ((DeliveredPush) -> Unit)? = null

    @Volatile
    var onOfflineInventorySynced: ((List<RelayOfflineInventorySnapshot>) -> Unit)? = null

    fun setPrivateMode(enabled: Boolean, nowMs: Long = System.currentTimeMillis()) {
        privateMode = enabled
        previewMode = when {
            enabled -> NotificationPreviewMode.PRIVATE
            previewMode == NotificationPreviewMode.PRIVATE -> NotificationPreviewMode.FULL
            else -> previewMode
        }
        emitProjections(nowMs = nowMs, forceLiveUpdate = true)
    }

    fun setPreviewMode(mode: NotificationPreviewMode, nowMs: Long = System.currentTimeMillis()) {
        previewMode = mode
        privateMode = mode == NotificationPreviewMode.PRIVATE
        emitProjections(nowMs = nowMs, forceLiveUpdate = true)
    }

    suspend fun ensurePushX25519PublicKey(): ByteArray {
        var priv = secretVault.getSecret(FcmConfigStoreKeys.PUSH_X25519_PRIVATE_KEY)
        if (priv == null || priv.size != X25519.KEY_SIZE_BYTES) {
            priv?.fill(0)
            priv = ByteArray(X25519.KEY_SIZE_BYTES).also { secureRandom.nextBytes(it) }
            secretVault.putSecret(FcmConfigStoreKeys.PUSH_X25519_PRIVATE_KEY, priv)
        }
        return try {
            X25519.publicKeyFromPrivate(priv)
        } finally {
            priv.fill(0)
        }
    }

    /**
     * Unified per-host X25519 key & phone-local `hostRef -> (serverId, keyAlias)` registration.
     * Private key material NEVER leaves [secretVault]; only the 43-char X25519 public key is returned.
     */
    suspend fun ensureHostPushX25519Key(
        serverId: String,
        profile: String = serverId,
    ): HostPushKeyPairInfo {
        val cleanServerId = serverId.trim()
        val cleanProfile = profile.trim().ifBlank { cleanServerId }
        val keyAlias = FcmConfigStoreKeys.pushSecretKey(cleanServerId)
        var priv = secretVault.getSecret(keyAlias)
        if (priv == null || priv.size != X25519.KEY_SIZE_BYTES) {
            priv?.fill(0)
            priv = ByteArray(X25519.KEY_SIZE_BYTES).also { secureRandom.nextBytes(it) }
            secretVault.putSecret(keyAlias, priv)
        }
        val pubB64Url = try {
            PushPayloadCrypto.encodeBase64Url(X25519.publicKeyFromPrivate(priv))
        } finally {
            priv.fill(0)
        }
        val hostRef = PushPayloadCrypto.hostRefForProfile(cleanProfile)
        registerHostRefBinding(
            hostRef = hostRef,
            serverId = cleanServerId,
            keyAlias = keyAlias,
            profile = cleanProfile,
        )
        return HostPushKeyPairInfo(
            serverId = cleanServerId,
            profile = cleanProfile,
            hostRef = hostRef,
            publicKeyB64Url = pubB64Url,
            keyAlias = keyAlias,
        )
    }

    suspend fun removeHostPushBinding(serverId: String) {
        val clean = serverId.trim()
        if (clean.isEmpty()) return
        secretVault.removeSecret(FcmConfigStoreKeys.pushSecretKey(clean))
        val map = loadHostRefMap().toMutableMap()
        val removed = map.entries.removeIf { it.value.serverId == clean }
        if (removed) {
            saveHostRefMap(map)
        }
    }

    suspend fun ensureRelayOwnerToken(): String {
        val existing = secretVault.getSecretString(FcmConfigStoreKeys.RELAY_AUTH_TOKEN)?.trim()
        if (existing != null && PushRelayProtocol.isValidOwnerToken(existing)) {
            return existing
        }
        val generated = PushRelayProtocol.generateOwnerToken()
        secretVault.putSecretString(FcmConfigStoreKeys.RELAY_AUTH_TOKEN, generated)
        return generated
    }

    /**
     * Registers this Android device (`transport = "fcm"`) with the configured Push Relay on demand
     * via `POST <lanePrefix>/v1/register`.
     * Persists a 32-byte CSPRNG 43-char `ownerToken` in [secretVault] BEFORE the first network call
     * so retries are idempotent and only non-secret binding metadata lives in [relayBindingRepo].
     */
    suspend fun registerWithRelay(
        relayUrl: String,
        invite: String = "",
        lanePrefix: String? = null,
        defaultLanePrefix: String = defaultRelayLanePrefix(context),
        serverIds: List<String> = emptyList(),
        appBundleId: String? = context.packageName,
        nowMs: Long = System.currentTimeMillis(),
    ): PushRelayBinding = withContext(Dispatchers.IO) {
        val token = enablePushMessagingForRegistration()
            ?: throw IllegalStateException("FCM registration token unavailable")
        val ownerToken = ensureRelayOwnerToken()
        val validServerIds = serverIds.filter { PushRegistrationSpec.IDENTIFIER_REGEX.matches(it) }
        val (normalizedBaseUrl, normalizedLanePrefix) = PushRelayProtocol.splitRelayUrlAndLane(
            rawUrl = relayUrl,
            defaultLanePrefix = lanePrefix ?: defaultLanePrefix,
        )
        val spec = PushRegistrationSpec(
            token = token,
            serverIds = validServerIds,
            transport = PushRegistrationSpec.TRANSPORT_FCM,
            appBundleId = appBundleId,
            lanePrefix = normalizedLanePrefix,
        )
        val response = relayHttpClient.registerDevice(
            relayUrl = normalizedBaseUrl,
            ownerToken = ownerToken,
            spec = spec,
            invite = invite.trim().takeIf { it.isNotEmpty() },
        )
        val effectiveOwnerToken = response.ownerToken?.takeIf { PushRelayProtocol.isValidOwnerToken(it) } ?: ownerToken
        if (effectiveOwnerToken != ownerToken) {
            secretVault.putSecretString(FcmConfigStoreKeys.RELAY_AUTH_TOKEN, effectiveOwnerToken)
        }
        val existingId = keyValueStore.getString(FcmConfigStoreKeys.RELAY_DEVICE_ID)?.trim()
        val resolvedDeviceId = response.deviceId
            ?.takeIf { PushRegistrationSpec.IDENTIFIER_REGEX.matches(it) }
            ?: existingId?.takeIf { PushRegistrationSpec.IDENTIFIER_REGEX.matches(it) }
            ?: "and-${UUID.randomUUID().toString().replace("-", "").take(16)}"
        keyValueStore.setString(FcmConfigStoreKeys.RELAY_DEVICE_ID, resolvedDeviceId)
        keyValueStore.setString(FcmConfigStoreKeys.RELAY_LANE_PREFIX, normalizedLanePrefix)
        ensurePushX25519PublicKey()
        val binding = PushRelayBinding(
            relayUrl = normalizedBaseUrl,
            deviceId = resolvedDeviceId,
            fcmTokenHash = sha256Hex(token),
            registeredAtEpochMs = nowMs,
            transport = PushRegistrationSpec.TRANSPORT_FCM,
        ).normalized()
        relayBindingRepo.save(binding)
        binding
    }

    /**
     * Requests a one-time pairing code from the registered relay (`POST <lanePrefix>/v1/pair`)
     * so `shinphony-hook pair` can pair a new host cleanly.
     */
    suspend fun requestPairingCodeForHost(serverId: String): String? = withContext(Dispatchers.IO) {
        val binding = relayBindingRepo.load() ?: return@withContext null
        val ownerToken = secretVault.getSecretString(FcmConfigStoreKeys.RELAY_AUTH_TOKEN)?.trim()
            ?.takeIf { PushRelayProtocol.isValidOwnerToken(it) }
            ?: return@withContext null
        val lanePrefix = keyValueStore.getString(FcmConfigStoreKeys.RELAY_LANE_PREFIX).orEmpty()
        relayHttpClient.requestPairingCode(
            relayUrl = binding.relayUrl,
            ownerToken = ownerToken,
            hostId = serverId,
            lanePrefix = lanePrefix,
        ).pairingCode
    }

    /**
     * On-demand offline inventory sync from Push Relay (cold start when binding exists,
     * explicit Home/Settings refresh, or FCM wake — ZERO background polling).
     * Uses per-host `hostRef` key lookup and isolates single-host decryption errors.
     */
    suspend fun syncOfflineInventory(
        authTokenOverride: String? = null,
    ): List<RelayOfflineInventorySnapshot> = withContext(Dispatchers.IO) {
        val binding = relayBindingRepo.load() ?: return@withContext emptyList()
        val authToken = authTokenOverride?.trim()?.takeIf { it.isNotEmpty() }
            ?: secretVault.getSecretString(FcmConfigStoreKeys.RELAY_AUTH_TOKEN)?.trim()?.takeIf { it.isNotEmpty() }
            ?: return@withContext emptyList()
        val lanePrefix = keyValueStore.getString(FcmConfigStoreKeys.RELAY_LANE_PREFIX).orEmpty()
        val hostRefMap = loadHostRefMap()
        val snapshots = relayHttpClient.fetchOfflineInventory(
            relayUrl = binding.relayUrl,
            authToken = authToken,
            lanePrefix = lanePrefix,
            keyLookup = { hostRef ->
                val mapped = hostRefMap[hostRef]
                val rawKey = if (mapped != null) {
                    runBlocking(Dispatchers.IO) { secretVault.getSecret(mapped.keyAlias) }
                } else {
                    runBlocking(Dispatchers.IO) {
                        secretVault.getSecret(FcmConfigStoreKeys.PUSH_X25519_PRIVATE_KEY)
                            ?: secretVault.getSecret(FcmConfigStoreKeys.pushSecretKey(""))
                    }
                }
                if (rawKey == null || rawKey.size != X25519.KEY_SIZE_BYTES) {
                    rawKey?.fill(0)
                    null
                } else {
                    try {
                        mapped?.serverId to SensitiveKeyMaterial(rawKey)
                    } finally {
                        rawKey.fill(0)
                    }
                }
            },
        )
        for (snapshot in snapshots) {
            offlineInventoryRepo.save(snapshot)
        }
        if (snapshots.isNotEmpty()) {
            onOfflineInventorySynced?.invoke(snapshots)
        }
        snapshots
    }

    @Volatile
    var bootstrapStatus: FcmBootstrapStatus = FcmBootstrapStatus.NOT_CONFIGURED
        private set

    val isFcmConfigured: Boolean
        get() = bootstrapStatus == FcmBootstrapStatus.INITIALIZED ||
            bootstrapStatus == FcmBootstrapStatus.ALREADY_INITIALIZED

    suspend fun readRedactedTokenPreview(): String? =
        redactTokenPreview(keyValueStore.getString(FcmConfigStoreKeys.LAST_TOKEN))

    /**
     * Fires a real local E2E-encrypted -> decrypted test notification using the 32-byte key in
     * [secretVault], exercising [PushMessageProcessor], [LiveUpdateNotificationManager], and
     * [ShinphonyPulseWidgetUpdater] even on builds without Firebase credentials.
     */
    suspend fun sendLocalTestNotification(
        serverId: String = "",
        serverName: String = "",
        nowMs: Long = System.currentTimeMillis(),
    ): PushProcessResult {
        val effectiveServerId = serverId.trim().takeIf {
            PushRegistrationSpec.IDENTIFIER_REGEX.matches(it)
        } ?: LOCAL_TEST_SERVER_ID
        val secretKeyName = FcmConfigStoreKeys.pushSecretKey(effectiveServerId)
        var rawKey = secretVault.getSecret(secretKeyName)
        if (rawKey == null || rawKey.size != PushPayloadCrypto.KEY_SIZE_BYTES) {
            rawKey?.fill(0)
            rawKey = ByteArray(PushPayloadCrypto.KEY_SIZE_BYTES).also { secureRandom.nextBytes(it) }
            secretVault.putSecret(secretKeyName, rawKey)
        }
        val localized = AppLocaleManager.wrapContext(context)
        val title = localized.getString(ShinStrings.SettingsPushTestNotificationTitle.resourceId)
        val body = if (serverName.isNotBlank()) {
            localized.getString(ShinStrings.SettingsPushTestNotificationBodyHost.resourceId, serverName)
        } else {
            localized.getString(ShinStrings.SettingsPushTestNotificationBody.resourceId)
        }
        val eventId = "local-test-${nowMs}-${UUID.randomUUID().toString().replace("-", "").take(8)}"
        val targetIdentity = "local:test"
        val provider = "ssh"
        val payloadBytes = JSONObject().apply {
            put("id", eventId)
            put("serverId", effectiveServerId)
            put("targetIdentity", targetIdentity)
            put("provider", provider)
            put("category", "attention")
            put("title", title)
            put("body", body)
            put("createdAtMs", nowMs)
            put("routeUri", DeliveredPush.buildRouteUri(effectiveServerId, targetIdentity, provider))
        }.toString().toByteArray(Charsets.UTF_8)

        val data = try {
            SensitiveKeyMaterial(rawKey).use { keyMaterial ->
                val envelope = PushPayloadCrypto.encrypt(
                    plaintext = payloadBytes,
                    key = keyMaterial,
                    aad = PushPayloadCrypto.AAD_PREFIX_V1,
                    cipher = PushCipherSuite.CHACHA20_POLY1305,
                )
                mapOf(
                    "v" to PushPayloadCrypto.ENVELOPE_VERSION_V1.toString(),
                    "cipher" to "chacha20-poly1305",
                    "server_id" to effectiveServerId,
                    "n" to PushPayloadCrypto.encodeBase64Url(envelope.nonce),
                    "ct" to PushPayloadCrypto.encodeBase64Url(envelope.ciphertextAndTag),
                    "aad" to PushPayloadCrypto.encodeBase64Url(PushPayloadCrypto.AAD_PREFIX_V1),
                )
            }
        } finally {
            rawKey.fill(0)
            payloadBytes.fill(0)
        }
        return processIncomingPush(context = context, data = data, nowMs = nowMs)
    }

    @Volatile
    var lastLiveUpdateSnapshot: LiveUpdateSnapshot? = null
        private set

    @Volatile
    var lastWidgetSnapshot: WidgetPulseSnapshot? = null
        private set

    @Volatile
    private var lastLiveUpdateAppliedAtMs: Long? = null

    @Volatile
    private var latestInventory: HomeInventorySnapshot = HomeInventorySnapshot()

    val processor: PushMessageProcessor = PushMessageProcessor(
        ledger = ledger,
        presenceTracker = presenceTracker,
        keyLookup = { serverId -> lookupPushKey(serverId) },
        copyProvider = { copyProvider(AppLocaleManager.wrapContext(context)) },
        pulseSnapshotProvider = null,
        launchIntentFactory = launchIntentFactory,
        privateModeProvider = { privateMode },
        previewModeProvider = { previewMode },
        hostLabelProvider = { serverId -> resolveHostLabel(serverId) },
        hostRefResolver = { hostRef -> resolveHostRefBinding(hostRef) },
    )

    fun installServiceHooks() {
        PushServiceHooks.processor = processor
        PushServiceHooks.onDataMessage = { ctx, data ->
            processIncomingPush(ctx, data)
        }
        PushServiceHooks.onNewToken = { token ->
            handleNewToken(token)
        }
        ShinphonyPulseWidgetUpdater.launchIntentFactory = { ctx ->
            launchIntentFactory(ctx, null)
        }
        ShinphonyPulseWidgetUpdater.onWidgetEnabled = { ctx ->
            val snapshot = lastWidgetSnapshot
            if (snapshot != null) {
                widgetUpdateSink(ctx, snapshot, copyProvider(AppLocaleManager.wrapContext(ctx)))
            }
        }
    }

    suspend fun start(): FcmBootstrapStatus {
        installServiceHooks()
        val config = configProvider?.invoke() ?: loadFcmRuntimeConfig(keyValueStore, secretVault)
            ?: FcmRuntimeConfig(
                applicationId = BuildConfig.SHINPHONY_FCM_APP_ID,
                apiKey = BuildConfig.SHINPHONY_FCM_API_KEY,
                projectId = BuildConfig.SHINPHONY_FCM_PROJECT_ID,
                gcmSenderId = BuildConfig.SHINPHONY_FCM_SENDER_ID,
            ).takeIf { it.isComplete() }
        val status = fcmInitializer(context, config)
        bootstrapStatus = status
        // Migrate previously registered devices to the opt-in auto-init setting.
        val priorBinding = relayBindingRepo.load()
        if (isFcmConfigured && priorBinding != null) {
            scope?.launch(Dispatchers.IO) {
                try {
                    val token = activateFcmMessaging()
                    if (token != null && sha256Hex(token) != priorBinding.fcmTokenHash) {
                        rotateRelayDeviceTokenIfBound(token)
                    }
                } catch (cancelled: kotlinx.coroutines.CancellationException) {
                    throw cancelled
                } catch (_: RuntimeException) {
                    // Token activation is retried on explicit registration.
                }
            }
        }

        val localizedContext = AppLocaleManager.wrapContext(context)
        val copy = copyProvider(localizedContext)
        runCatching { PushChannels.ensureChannels(localizedContext, copy) }
        return status
    }

    /** Explicit relay registration is the opt-in event; cold start alone cannot request a token. */
    suspend fun enablePushMessagingForRegistration(): String? {
        if (!isFcmConfigured) start()
        if (isFcmConfigured) {
            activateFcmMessaging()?.let { return it }
        }
        return keyValueStore.getString(FcmConfigStoreKeys.LAST_TOKEN)?.trim()
            ?.takeIf { PushRegistrationSpec.FCM_TOKEN_REGEX.matches(it) }
    }

    private suspend fun activateFcmMessaging(): String? {
        val token = fcmMessagingActivator()?.trim()
            ?.takeIf { PushRegistrationSpec.FCM_TOKEN_REGEX.matches(it) } ?: return null
        keyValueStore.setString(FcmConfigStoreKeys.LAST_TOKEN, token)
        onTokenRefreshed?.invoke(token)
        return token
    }

    fun stop() {
        if (PushServiceHooks.processor === processor) {
            PushServiceHooks.clear()
        }
        ShinphonyPulseWidgetUpdater.onWidgetEnabled = null
    }

    fun syncPresence(
        isForeground: Boolean,
        serverId: String?,
        targetIdentity: String?,
        sessionName: String? = null,
        windowName: String? = null,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        if (!isForeground) {
            presenceTracker.onBackground()
            return
        }
        if (serverId.isNullOrBlank() || targetIdentity.isNullOrBlank()) {
            presenceTracker.onBlur()
            return
        }
        presenceTracker.onFocus(
            serverId = serverId,
            targetIdentity = targetIdentity,
            session = sessionName,
            windowName = windowName,
            nowMs = nowMs,
        )
        val clearedIds = synchronized(lock) {
            val ids = ledger.idsToClearOnFocus(
                serverId = serverId,
                targetIdentity = targetIdentity,
                session = sessionName,
                nowMs = nowMs,
            )
            if (ids.isNotEmpty()) {
                ledger.markCleared(ids)
            }
            ids
        }
        for (id in clearedIds) {
            cancelNotification(context, PushMessageProcessor.notificationIdFor(id))
        }
        if (clearedIds.isNotEmpty()) {
            emitProjections(nowMs = nowMs, forceLiveUpdate = true)
        }
    }

    fun onInventoryUpdated(
        snapshot: HomeInventorySnapshot,
        nowMs: Long = System.currentTimeMillis(),
        force: Boolean = false,
    ) {
        latestInventory = snapshot
        val news = buildSessionStateNews(snapshot, nowMs)
        val clearedIds = synchronized(lock) {
            val ids = ledger.idsToClearForNews(news, nowMs)
            if (ids.isNotEmpty()) {
                ledger.markCleared(ids)
            }
            ids
        }
        for (id in clearedIds) {
            cancelNotification(context, PushMessageProcessor.notificationIdFor(id))
        }
        emitProjections(nowMs = nowMs, forceLiveUpdate = force || clearedIds.isNotEmpty())
    }

    fun processIncomingPush(
        context: Context = this.context,
        data: Map<String, String>,
        nowMs: Long = System.currentTimeMillis(),
    ): PushProcessResult {
        val result = synchronized(lock) {
            processor.process(context = context, data = data, nowMs = nowMs)
        }
        if (result is PushProcessResult.Delivered && !result.duplicate) {
            val urgent = result.push.lane.needsYou || result.push.lane == PushLane.ERROR
            emitProjections(nowMs = nowMs, forceLiveUpdate = urgent)
            onDeliveredPush?.invoke(result.push)
            scope?.launch(Dispatchers.IO) {
                runCatching {
                    if (relayBindingRepo.load() != null) {
                        syncOfflineInventory()
                    }
                }
            }
        }
        return result
    }

    internal fun handleNewToken(token: String) {
        val trimmed = token.trim()
        if (trimmed.isBlank()) return
        onTokenRefreshed?.invoke(trimmed)
        scope?.launch(Dispatchers.IO) {
            runCatching { keyValueStore.setString(FcmConfigStoreKeys.LAST_TOKEN, trimmed) }
            runCatching { rotateRelayDeviceTokenIfBound(trimmed) }
        }
    }

    suspend fun rotateRelayDeviceTokenIfBound(
        newToken: String,
        appBundleId: String? = context.packageName,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean = withContext(Dispatchers.IO) {
        val trimmed = newToken.trim()
        if (!PushRegistrationSpec.FCM_TOKEN_REGEX.matches(trimmed)) return@withContext false
        val binding = relayBindingRepo.load() ?: return@withContext false
        val ownerToken = secretVault.getSecretString(FcmConfigStoreKeys.RELAY_AUTH_TOKEN)?.trim()
            ?.takeIf { PushRelayProtocol.isValidOwnerToken(it) }
            ?: return@withContext false
        val lanePrefix = keyValueStore.getString(FcmConfigStoreKeys.RELAY_LANE_PREFIX).orEmpty()
        val spec = PushRegistrationSpec(
            token = trimmed,
            transport = PushRegistrationSpec.TRANSPORT_FCM,
            appBundleId = appBundleId,
            lanePrefix = lanePrefix,
        )
        relayHttpClient.updateDeviceToken(
            relayUrl = binding.relayUrl,
            ownerToken = ownerToken,
            spec = spec,
        )
        relayBindingRepo.save(
            binding.copy(
                fcmTokenHash = sha256Hex(trimmed),
                registeredAtEpochMs = nowMs,
            ).normalized(),
        )
        true
    }

    private data class StoredHostRefBinding(
        val serverId: String,
        val keyAlias: String,
        val profile: String,
    )

    private suspend fun loadHostRefMap(): Map<String, StoredHostRefBinding> {
        val raw = keyValueStore.getString(FcmConfigStoreKeys.HOST_REF_MAP) ?: return emptyMap()
        val obj = runCatching { JSONObject(raw) }.getOrNull() ?: return emptyMap()
        val out = LinkedHashMap<String, StoredHostRefBinding>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val ref = keys.next()
            if (!PushRelayProtocol.isValidHostRef(ref)) continue
            val entry = obj.optJSONObject(ref) ?: continue
            val serverId = entry.optString("serverId").trim()
            val keyAlias = entry.optString("keyAlias").trim()
            val profile = entry.optString("profile", serverId).trim()
            if (serverId.isNotEmpty() && keyAlias.isNotEmpty()) {
                out[ref] = StoredHostRefBinding(serverId = serverId, keyAlias = keyAlias, profile = profile)
            }
        }
        return out
    }

    private suspend fun saveHostRefMap(map: Map<String, StoredHostRefBinding>) {
        val root = JSONObject()
        for ((ref, entry) in map) {
            root.put(
                ref,
                JSONObject().apply {
                    put("serverId", entry.serverId)
                    put("keyAlias", entry.keyAlias)
                    put("profile", entry.profile)
                },
            )
        }
        keyValueStore.setString(FcmConfigStoreKeys.HOST_REF_MAP, root.toString())
    }

    private suspend fun registerHostRefBinding(
        hostRef: String,
        serverId: String,
        keyAlias: String,
        profile: String,
    ) {
        if (!PushRelayProtocol.isValidHostRef(hostRef)) return
        val current = loadHostRefMap().toMutableMap()
        current[hostRef] = StoredHostRefBinding(serverId = serverId, keyAlias = keyAlias, profile = profile)
        saveHostRefMap(current)
    }

    private fun resolveHostRefBinding(hostRef: String): ResolvedPushHostBinding? {
        if (!PushRelayProtocol.isValidHostRef(hostRef)) return null
        val binding = runCatching {
            runBlocking(Dispatchers.IO) { loadHostRefMap()[hostRef] }
        }.getOrNull() ?: return null
        val raw = runCatching {
            runBlocking(Dispatchers.IO) { secretVault.getSecret(binding.keyAlias) }
        }.getOrNull() ?: return null
        return try {
            if (raw.size != X25519.KEY_SIZE_BYTES) {
                null
            } else {
                ResolvedPushHostBinding(
                    serverId = binding.serverId,
                    privateKey = SensitiveKeyMaterial(raw.copyOf()),
                )
            }
        } finally {
            raw.fill(0)
        }
    }

    private fun resolveHostLabel(serverId: String): String? {
        val inv = latestInventory
        val fromComputers = inv.computers.firstOrNull { it.server.id == serverId }?.server?.name
        if (!fromComputers.isNullOrBlank()) return fromComputers
        val fromMachines = inv.machines.firstOrNull { it.serverId == serverId }?.serverName
        if (!fromMachines.isNullOrBlank()) return fromMachines
        return null
    }

    private fun lookupPushKey(serverId: String): SensitiveKeyMaterial? {
        val raw = runCatching {
            runBlocking(Dispatchers.IO) {
                // Never fall back from a non-blank unknown serverId to push.key.default.
                secretVault.getSecret(FcmConfigStoreKeys.pushSecretKey(serverId))
            }
        }.getOrNull() ?: return null
        return try {
            if (raw.size != 32) {
                null
            } else {
                SensitiveKeyMaterial(raw.copyOf())
            }
        } finally {
            raw.fill(0)
        }
    }

    private fun emitProjections(nowMs: Long, forceLiveUpdate: Boolean) {
        val copy = copyProvider(AppLocaleManager.wrapContext(context))
        val activePushes = synchronized(lock) {
            ledger.pruneExpired(nowMs)
            ledger.active()
        }
        val inventory = latestInventory

        // 1. Live Update projection with coalescing gate.
        val liveCandidates = buildLiveUpdateCandidates(inventory, activePushes)
        val nextLive = LiveUpdateProjection.build(
            candidates = liveCandidates,
            privateMode = privateMode,
            nowMs = nowMs,
            previewMode = previewMode,
        )
        val shouldApply = synchronized(lock) {
            val ok = LiveUpdateProjection.shouldApplyUpdate(
                previous = lastLiveUpdateSnapshot,
                next = nextLive,
                lastAppliedAtMs = lastLiveUpdateAppliedAtMs,
                nowMs = nowMs,
                force = forceLiveUpdate,
            )
            if (ok) {
                lastLiveUpdateSnapshot = nextLive
                lastLiveUpdateAppliedAtMs = nowMs
            }
            ok
        }
        if (shouldApply) {
            val effective = if (nextLive.phase == LiveUpdatePhase.IDLE && nextLive.activeCount == 0) {
                null
            } else {
                nextLive
            }
            val customSink = liveUpdateSink
            if (customSink != null) {
                customSink(context, effective, copy)
            } else {
                LiveUpdateNotificationManager.update(context, effective, copy, previewMode)
            }
        }

        // 2. Zero-polling Pulse Widget snapshot projection (preserving PR #1064 R3 rawTitle).
        val hostInputs = buildWidgetPulseHostInputs(inventory, activePushes)
        val nextWidget = WidgetPulseProjection.build(
            hosts = hostInputs,
            privateMode = privateMode,
            nowMs = nowMs,
            previewMode = previewMode,
        )
        lastWidgetSnapshot = nextWidget
        widgetUpdateSink(context, nextWidget, copy)
    }

    private fun buildLiveUpdateCandidates(
        inventory: HomeInventorySnapshot,
        activePushes: List<DeliveredPush>,
    ): List<LiveUpdateCandidate> {
        val candidates = mutableListOf<LiveUpdateCandidate>()
        val coveredTargetKeys = HashSet<String>()

        for (machine in inventory.machines) {
            for (conv in machine.conversations) {
                candidates += conv.toLiveCandidate(machine.serverName)
                conv.target?.canonicalIdentity?.let { coveredTargetKeys += "${machine.serverId}:$it" }
                for (helper in conv.helpers) {
                    candidates += helper.toLiveCandidate(machine.serverName)
                    helper.target?.canonicalIdentity?.let { coveredTargetKeys += "${machine.serverId}:$it" }
                }
            }
        }

        val serverNames = inventory.computers.associate { it.server.id to it.server.name }
        for (push in activePushes) {
            val key = "${push.serverId}:${push.targetIdentity}"
            if (key in coveredTargetKeys && !push.lane.needsYou && push.lane != PushLane.ERROR) continue
            candidates += LiveUpdateCandidate(
                id = "push:${push.id}",
                serverId = push.serverId,
                serverName = serverNames[push.serverId] ?: push.serverId,
                openTitle = push.title.ifBlank { null },
                hasCustomTitle = push.title.isNotBlank(),
                activity = push.lane.wireValue,
                updatedAtMs = push.createdAtMs,
                isFinished = push.lane == PushLane.DONE,
            )
        }
        return candidates
    }

    private fun TreeConversation.toLiveCandidate(serverName: String): LiveUpdateCandidate =
        LiveUpdateCandidate(
            id = id,
            serverId = serverId,
            serverName = serverName,
            target = target,
            openTitle = title,
            hasCustomTitle = title != rawTitle,
            agent = agent,
            activity = activity,
            rawTitle = rawTitle,
            updatedAtMs = updatedAtMs ?: 0L,
            isFinished = isFinished,
        )

    private fun buildWidgetPulseHostInputs(
        inventory: HomeInventorySnapshot,
        activePushes: List<DeliveredPush>,
    ): List<WidgetPulseHostInput> {
        val pushesByServer = activePushes
            .filter { it.lane.needsYou }
            .groupBy { it.serverId }
        val inputs = mutableListOf<WidgetPulseHostInput>()
        val coveredServers = HashSet<String>()

        for (machine in inventory.machines) {
            coveredServers += machine.serverId
            val rows = machine.conversations.map { it.toWidgetRow() }
            val pending = pushesByServer[machine.serverId].orEmpty().map { it.toWidgetPushEntry() }
            inputs += WidgetPulseHostInput(
                serverId = machine.serverId,
                serverName = machine.serverName,
                rows = rows,
                pendingNeedsYou = pending,
            )
        }

        for ((serverId, pushes) in pushesByServer) {
            if (serverId in coveredServers) continue
            inputs += WidgetPulseHostInput(
                serverId = serverId,
                serverName = serverId,
                rows = emptyList(),
                pendingNeedsYou = pushes.map { it.toWidgetPushEntry() },
            )
        }
        return inputs
    }

    private fun TreeConversation.toWidgetRow(): WidgetPulseRow =
        WidgetPulseRow(
            id = id,
            target = target,
            title = title,
            rawTitle = rawTitle,
            agent = agent,
            activity = activity,
            updatedAtMs = updatedAtMs ?: 0L,
            isFinished = isFinished,
            directory = target?.directory,
            mux = mux,
            sessionName = sessionName,
            windowName = windowName,
            openTitle = title,
            hasCustomTitle = title != rawTitle,
            helpers = helpers.map { it.toWidgetRow() },
        )

    private fun DeliveredPush.toWidgetPushEntry(): WidgetPulsePushEntry =
        WidgetPulsePushEntry(
            id = id,
            serverId = serverId,
            mux = provider,
            session = session,
            window = windowName,
            title = title,
            lane = lane,
            updatedAtMs = createdAtMs,
        )

    private fun buildSessionStateNews(
        snapshot: HomeInventorySnapshot,
        nowMs: Long,
    ): List<SessionStateNews> = buildList {
        val needsYouSet = setOf("blocked", "question", "approval", "attention", "needs_you")
        fun visit(serverId: String, conv: TreeConversation) {
            val session = conv.sessionName ?: conv.target?.name
            if (!session.isNullOrBlank()) {
                val ts = conv.updatedAtMs ?: nowMs
                add(
                    SessionStateNews(
                        serverId = serverId,
                        session = session,
                        atMs = ts,
                        needsYou = conv.activity in needsYouSet,
                    ),
                )
            }
            conv.helpers.forEach { visit(serverId, it) }
        }
        for (machine in snapshot.machines) {
            machine.conversations.forEach { visit(machine.serverId, it) }
        }
    }

    companion object {
        const val EXTRA_DEEP_LINK_URI: String = "shinphony.deep_link_uri"
        private const val LOCAL_TEST_SERVER_ID: String = "local-test"
        private val secureRandom = SecureRandom()

        fun redactTokenPreview(token: String?): String? {
            val trimmed = token?.trim().orEmpty()
            if (trimmed.isEmpty()) return null
            return if (trimmed.length <= 10) {
                "••••${trimmed.takeLast(2)}"
            } else {
                "${trimmed.take(6)}…${trimmed.takeLast(4)}"
            }
        }

        fun buildPushDisplayCopy(context: Context): PushDisplayCopy {
            val localized = AppLocaleManager.wrapContext(context)
            val privateBody = localized.getString(ShinStrings.NotifyLiveUpdatePrivate.resourceId)
            return PushDisplayCopy(
                channelNeedsYouName = localized.getString(ShinStrings.NotifyChannelNeedsYou.resourceId),
                channelDoneName = localized.getString(ShinStrings.NotifyChannelDone.resourceId),
                channelErrorName = localized.getString(ShinStrings.NotifyChannelError.resourceId),
                channelWorkingName = localized.getString(ShinStrings.NotifyChannelWorking.resourceId),
                channelLiveUpdateName = localized.getString(ShinStrings.NotifyLiveUpdateTitle.resourceId),
                liveUpdateTitle = localized.getString(ShinStrings.NotifyLiveUpdateTitle.resourceId),
                liveUpdateCountFormat = localized.getString(ShinStrings.NotifyLiveUpdateCount.resourceId),
                liveUpdatePrivateText = privateBody,
                widgetTitle = localized.getString(ShinStrings.NotifyWidgetTitle.resourceId),
                widgetEmpty = localized.getString(ShinStrings.NotifyWidgetEmpty.resourceId),
                widgetNeedsYouCountFormat = localized.getString(ShinStrings.NotifyWidgetNeedsYouCount.resourceId),
                widgetWorkingCountFormat = localized.getString(ShinStrings.HelperWorkingCount.resourceId),
                previewGenericNeedsYouTitle = localized.getString(ShinStrings.NotifyPreviewGenericNeedsYou.resourceId),
                previewGenericErrorTitle = localized.getString(ShinStrings.NotifyPreviewGenericError.resourceId),
                previewGenericWorkingTitle = localized.getString(ShinStrings.NotifyPreviewGenericWorking.resourceId),
                previewGenericDoneTitle = localized.getString(ShinStrings.NotifyPreviewGenericDone.resourceId),
                previewPrivateTitle = localized.getString(ShinStrings.AppName.resourceId),
                previewPrivateBody = privateBody,
            )
        }

        suspend fun loadFcmRuntimeConfig(
            keyValueStore: KeyValueStore,
            secretVault: SecretVault,
        ): FcmRuntimeConfig? {
            val applicationId = keyValueStore.getString(FcmConfigStoreKeys.APPLICATION_ID)?.trim().orEmpty()
            val apiKey = (secretVault.getSecretString(FcmConfigStoreKeys.API_KEY)
                ?: keyValueStore.getString(FcmConfigStoreKeys.API_KEY))?.trim().orEmpty()
            val projectId = keyValueStore.getString(FcmConfigStoreKeys.PROJECT_ID)?.trim().orEmpty()
            val gcmSenderId = keyValueStore.getString(FcmConfigStoreKeys.GCM_SENDER_ID)?.trim().orEmpty()
            val appName = keyValueStore.getString(FcmConfigStoreKeys.APP_NAME)?.trim()?.takeIf { it.isNotEmpty() }
            val candidate = FcmRuntimeConfig(
                applicationId = applicationId,
                apiKey = apiKey,
                projectId = projectId,
                gcmSenderId = gcmSenderId,
                appName = appName,
            )
            return candidate.takeIf { it.isComplete() }
        }

        fun buildDeepLinkIntent(context: Context, routeUri: String?): Intent =
            Intent(context, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                if (!routeUri.isNullOrBlank()) {
                    action = Intent.ACTION_VIEW
                    data = Uri.parse(routeUri)
                    putExtra(EXTRA_DEEP_LINK_URI, routeUri)
                }
            }

        fun parseDeepLinkIntent(intent: Intent?): PushDeepLinkTarget? {
            if (intent == null) return null
            val raw = intent.getStringExtra(EXTRA_DEEP_LINK_URI)
                ?.takeIf { it.isNotBlank() }
                ?: intent.dataString
            return parseDeepLinkUri(raw)
        }

        fun parseDeepLinkUri(uriString: String?): PushDeepLinkTarget? {
            val raw = uriString?.trim().orEmpty()
            if (!raw.startsWith(DeliveredPush.ROUTE_SCHEME_PREFIX)) return null
            val query = raw.substringAfter('?', missingDelimiterValue = "")
            if (query.isBlank()) return null
            val params = LinkedHashMap<String, String>()
            for (part in query.split('&')) {
                val idx = part.indexOf('=')
                if (idx <= 0) continue
                val key = runCatching { URLDecoder.decode(part.substring(0, idx), Charsets.UTF_8.name()) }
                    .getOrElse { part.substring(0, idx) }
                val value = runCatching { URLDecoder.decode(part.substring(idx + 1), Charsets.UTF_8.name()) }
                    .getOrElse { part.substring(idx + 1) }
                params[key] = value
            }
            val serverId = params["serverId"]?.takeIf { it.isNotBlank() } ?: return null
            val target = params["target"]?.takeIf { it.isNotBlank() } ?: return null
            val provider = params["provider"]?.takeIf { it.isNotBlank() } ?: return null
            return PushDeepLinkTarget(
                serverId = serverId,
                targetIdentity = target,
                provider = provider,
            )
        }

        /**
         * Extracts the clean multiplex session/pane name from canonical identities like
         * `hc:["default","/tmp/hc.sock","c1","t3g1",100]` or `tmux:[4001,"$2",1730000100]`
         * so cold-start deep links never pass raw JSON arrays into shell attach commands.
         */
        fun extractAttachNameFromIdentity(provider: String, targetIdentity: String): String {
            val trimmed = targetIdentity.trim()
            val lowerProvider = provider.trim().lowercase()
            if (trimmed.startsWith("hc:[") || (lowerProvider == "hc" && trimmed.contains('['))) {
                val jsonPart = trimmed.substring(trimmed.indexOf('['))
                val arr = runCatching { JSONArray(jsonPart) }.getOrNull()
                val pane = arr?.optString(3)?.takeIf { it.isNotBlank() }
                if (pane != null) return pane
            }
            if (trimmed.startsWith("tmux:[") || (lowerProvider == "tmux" && trimmed.contains('['))) {
                val jsonPart = trimmed.substring(trimmed.indexOf('['))
                val arr = runCatching { JSONArray(jsonPart) }.getOrNull()
                val sessionId = arr?.optString(1)?.takeIf { it.isNotBlank() }
                if (sessionId != null) return sessionId
            }
            if (trimmed.startsWith("rex:[") || (lowerProvider == "rex" && trimmed.contains('['))) {
                val jsonPart = trimmed.substring(trimmed.indexOf('['))
                val arr = runCatching { JSONArray(jsonPart) }.getOrNull()
                val name = arr?.optString(1)?.takeIf { it.isNotBlank() }
                    ?: arr?.optString(0)?.takeIf { it.isNotBlank() }
                if (name != null) return name
            }
            return trimmed.substringAfterLast(':').ifBlank { trimmed }
        }

        fun defaultRelayLanePrefix(context: Context): String {
            val isDebuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
            return if (isDebuggable) {
                PushRelayProtocol.LANE_PREFIX_SANDBOX
            } else {
                PushRelayProtocol.LANE_PREFIX_PRODUCTION
            }
        }

        private fun sha256Hex(value: String): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8))
            val sb = StringBuilder(digest.size * 2)
            for (b in digest) {
                sb.append("%02x".format(b.toInt() and 0xFF))
            }
            return sb.toString()
        }

        private fun cancelAndroidNotification(context: Context, notificationId: Int) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            runCatching { manager.cancel(notificationId) }
        }
    }
}
