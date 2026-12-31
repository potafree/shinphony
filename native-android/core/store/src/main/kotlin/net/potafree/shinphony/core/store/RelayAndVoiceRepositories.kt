package net.potafree.shinphony.core.store

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import net.potafree.shinphony.core.models.notification.PushRelayBinding
import net.potafree.shinphony.core.models.notification.RelayInventoryItem
import net.potafree.shinphony.core.models.notification.RelayOfflineInventorySnapshot
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode

/**
 * Persists non-secret push relay binding metadata only.
 * Raw FCM tokens and E2E private keys must never be stored in this repository.
 */
class PushRelayBindingRepository(
    private val store: KeyValueStore,
) {
    private val mutex = Mutex()

    suspend fun load(): PushRelayBinding? =
        decodeBinding(store.getString(KEY))

    suspend fun save(binding: PushRelayBinding): Boolean {
        val normalized = binding.normalized()
        if (!normalized.isValid) return false
        return mutex.withLock {
            val current = decodeBinding(store.getString(KEY))
            if (current == normalized) return@withLock false
            store.setString(KEY, encodeBinding(normalized))
            true
        }
    }

    suspend fun clear(): Boolean = mutex.withLock {
        if (store.getString(KEY) == null) return@withLock false
        store.remove(KEY)
        true
    }

    fun observe(): Flow<PushRelayBinding?> =
        store.observeString(KEY).map(::decodeBinding).distinctUntilChanged()

    private fun decodeBinding(raw: String?): PushRelayBinding? {
        val obj = StoreJson.parseOrNull(raw) as? JsonVal.Obj ?: return null
        val relayUrl = obj.str("relayUrl") ?: return null
        val deviceId = obj.str("deviceId") ?: return null
        val fcmTokenHash = obj.str("fcmTokenHash") ?: return null
        val registeredAt = obj.longVal("registeredAtEpochMs") ?: 0L
        val transport = obj.str("transport") ?: PushRelayBinding.DEFAULT_TRANSPORT
        val binding = PushRelayBinding(
            relayUrl = relayUrl,
            deviceId = deviceId,
            fcmTokenHash = fcmTokenHash,
            registeredAtEpochMs = registeredAt,
            transport = transport,
        ).normalized()
        return binding.takeIf { it.isValid }
    }

    private fun encodeBinding(binding: PushRelayBinding): String = StoreJson.encode(
        JsonVal.Obj(
            linkedMapOf(
                "relayUrl" to JsonVal.Str(binding.relayUrl),
                "deviceId" to JsonVal.Str(binding.deviceId),
                "fcmTokenHash" to JsonVal.Str(binding.fcmTokenHash),
                "registeredAtEpochMs" to JsonVal.IntNum(binding.registeredAtEpochMs),
                "transport" to JsonVal.Str(binding.transport),
            ),
        ),
    )

    companion object {
        const val KEY: String = "shinphony.pushRelayBinding.v1"
    }
}

/**
 * Bounded per-server cache of offline relay session inventories.
 * Enforces [MAX_SERVERS] servers and [MAX_ITEMS_PER_SERVER] items per server.
 */
class RelayOfflineInventoryRepository(
    private val store: KeyValueStore,
) {
    private val mutex = Mutex()

    suspend fun loadAll(): Map<String, RelayOfflineInventorySnapshot> =
        decodeAll(store.getString(KEY))

    suspend fun load(serverId: String): RelayOfflineInventorySnapshot? {
        val key = serverId.trim()
        if (key.isEmpty()) return null
        return loadAll()[key]
    }

    suspend fun save(snapshot: RelayOfflineInventorySnapshot): Boolean {
        val normalized = normalizeAndBoundSnapshot(snapshot) ?: return false
        return mutex.withLock {
            val current = decodeAll(store.getString(KEY))
            if (current[normalized.serverId] == normalized) return@withLock false
            val next = LinkedHashMap(current)
            next[normalized.serverId] = normalized
            val bounded = boundServers(next)
            store.setString(KEY, encodeAll(bounded))
            true
        }
    }

    suspend fun remove(serverId: String): Boolean {
        val key = serverId.trim()
        if (key.isEmpty()) return false
        return mutex.withLock {
            val current = decodeAll(store.getString(KEY))
            if (!current.containsKey(key)) return@withLock false
            val next = LinkedHashMap(current)
            next.remove(key)
            store.setString(KEY, encodeAll(next))
            true
        }
    }

    suspend fun clear(): Boolean = mutex.withLock {
        if (store.getString(KEY) == null) return@withLock false
        store.remove(KEY)
        true
    }

    fun observeAll(): Flow<Map<String, RelayOfflineInventorySnapshot>> =
        store.observeString(KEY).map(::decodeAll).distinctUntilChanged()

    fun observe(serverId: String): Flow<RelayOfflineInventorySnapshot?> {
        val key = serverId.trim()
        return observeAll().map { it[key] }.distinctUntilChanged()
    }

    private fun normalizeAndBoundSnapshot(
        snapshot: RelayOfflineInventorySnapshot,
    ): RelayOfflineInventorySnapshot? {
        val clean = snapshot.normalized()
        if (clean.serverId.isEmpty()) return null
        val deduped = LinkedHashMap<String, RelayInventoryItem>()
        for (item in clean.items) {
            val existing = deduped[item.sessionKey]
            if (existing == null || item.updatedAtEpochMs >= existing.updatedAtEpochMs) {
                deduped[item.sessionKey] = item
            }
        }
        val boundedItems = deduped.values
            .sortedByDescending { it.updatedAtEpochMs }
            .take(MAX_ITEMS_PER_SERVER)
        return clean.copy(items = boundedItems)
    }

    private fun boundServers(
        map: Map<String, RelayOfflineInventorySnapshot>,
    ): LinkedHashMap<String, RelayOfflineInventorySnapshot> {
        if (map.size <= MAX_SERVERS) return LinkedHashMap(map)
        val kept = map.entries
            .sortedByDescending { it.value.capturedAtEpochMs }
            .take(MAX_SERVERS)
        val out = LinkedHashMap<String, RelayOfflineInventorySnapshot>(kept.size)
        for ((k, v) in kept) out[k] = v
        return out
    }

    private fun decodeAll(raw: String?): Map<String, RelayOfflineInventorySnapshot> {
        val root = StoreJson.parseOrNull(raw) as? JsonVal.Obj ?: return emptyMap()
        val parsed = LinkedHashMap<String, RelayOfflineInventorySnapshot>()
        for ((serverId, value) in root.fields) {
            val obj = value as? JsonVal.Obj ?: continue
            val capturedAt = obj.longVal("capturedAtEpochMs") ?: 0L
            val items = obj.arr("items")?.items?.mapNotNull { itemVal ->
                val iObj = itemVal as? JsonVal.Obj ?: return@mapNotNull null
                val sessionKey = iObj.str("sessionKey")?.trim()?.takeIf { it.isNotEmpty() }
                    ?: return@mapNotNull null
                RelayInventoryItem(
                    sessionKey = sessionKey,
                    title = iObj.str("title") ?: "",
                    state = iObj.str("state") ?: "",
                    summary = iObj.str("summary") ?: "",
                    updatedAtEpochMs = iObj.longVal("updatedAtEpochMs") ?: 0L,
                )
            } ?: emptyList()
            val bounded = normalizeAndBoundSnapshot(
                RelayOfflineInventorySnapshot(
                    serverId = serverId,
                    capturedAtEpochMs = capturedAt,
                    items = items,
                ),
            ) ?: continue
            parsed[bounded.serverId] = bounded
        }
        return boundServers(parsed)
    }

    private fun encodeAll(map: Map<String, RelayOfflineInventorySnapshot>): String = StoreJson.encode(
        JsonVal.Obj(
            map.mapValues { (_, snap) ->
                JsonVal.Obj(
                    linkedMapOf(
                        "capturedAtEpochMs" to JsonVal.IntNum(snap.capturedAtEpochMs),
                        "items" to JsonVal.Arr(
                            snap.items.map { item ->
                                JsonVal.Obj(
                                    linkedMapOf(
                                        "sessionKey" to JsonVal.Str(item.sessionKey),
                                        "title" to JsonVal.Str(item.title),
                                        "state" to JsonVal.Str(item.state),
                                        "summary" to JsonVal.Str(item.summary),
                                        "updatedAtEpochMs" to JsonVal.IntNum(item.updatedAtEpochMs),
                                    ),
                                )
                            },
                        ),
                    ),
                )
            },
        ),
    )

    companion object {
        const val KEY: String = "shinphony.relayOfflineInventory.v1"
        const val MAX_SERVERS: Int = 64
        const val MAX_ITEMS_PER_SERVER: Int = 64
    }
}

/**
 * Persists non-secret voice dictation provider mode and cloud endpoint configuration.
 * Cloud API keys are NEVER stored in KeyValueStore; they belong strictly in SecretVault.
 */
class VoiceConfigRepository(
    private val store: KeyValueStore,
) {
    private val mutex = Mutex()

    suspend fun loadProviderMode(): VoiceProviderMode =
        VoiceProviderMode.byRawValue(store.getString(PROVIDER_MODE_KEY))

    suspend fun saveProviderMode(mode: VoiceProviderMode): Boolean = mutex.withLock {
        val currentRaw = store.getString(PROVIDER_MODE_KEY)
        if (currentRaw == mode.rawValue) return@withLock false
        store.setString(PROVIDER_MODE_KEY, mode.rawValue)
        true
    }

    fun observeProviderMode(): Flow<VoiceProviderMode> =
        store.observeString(PROVIDER_MODE_KEY)
            .map(VoiceProviderMode::byRawValue)
            .distinctUntilChanged()

    suspend fun loadCloudConfig(): VoiceCloudConfig =
        decodeCloudConfig(store.getString(CLOUD_CONFIG_KEY))

    suspend fun saveCloudConfig(config: VoiceCloudConfig): Boolean {
        val normalized = config.normalized()
        if (!normalized.isValidEndpoint()) return false
        return mutex.withLock {
            val current = decodeCloudConfig(store.getString(CLOUD_CONFIG_KEY))
            if (current == normalized && store.getString(CLOUD_CONFIG_KEY) != null) {
                return@withLock false
            }
            store.setString(CLOUD_CONFIG_KEY, encodeCloudConfig(normalized))
            true
        }
    }

    fun observeCloudConfig(): Flow<VoiceCloudConfig> =
        store.observeString(CLOUD_CONFIG_KEY)
            .map(::decodeCloudConfig)
            .distinctUntilChanged()

    suspend fun clear(): Boolean = mutex.withLock {
        var changed = false
        if (store.getString(PROVIDER_MODE_KEY) != null) {
            store.remove(PROVIDER_MODE_KEY)
            changed = true
        }
        if (store.getString(CLOUD_CONFIG_KEY) != null) {
            store.remove(CLOUD_CONFIG_KEY)
            changed = true
        }
        changed
    }

    private fun decodeCloudConfig(raw: String?): VoiceCloudConfig {
        val obj = StoreJson.parseOrNull(raw) as? JsonVal.Obj ?: return VoiceCloudConfig()
        val cfg = VoiceCloudConfig(
            endpointUrl = obj.str("endpointUrl") ?: VoiceCloudConfig.DEFAULT_ENDPOINT_URL,
            model = obj.str("model") ?: VoiceCloudConfig.DEFAULT_MODEL,
            languageHint = obj.str("languageHint") ?: "",
            rewriteEnabled = obj.bool("rewriteEnabled") ?: false,
            rewriteModel = obj.str("rewriteModel") ?: VoiceCloudConfig.DEFAULT_REWRITE_MODEL,
        ).normalized()
        return if (cfg.isValidEndpoint()) cfg else VoiceCloudConfig()
    }

    private fun encodeCloudConfig(config: VoiceCloudConfig): String = StoreJson.encode(
        JsonVal.Obj(
            linkedMapOf(
                "endpointUrl" to JsonVal.Str(config.endpointUrl),
                "model" to JsonVal.Str(config.model),
                "languageHint" to JsonVal.Str(config.languageHint),
                "rewriteEnabled" to JsonVal.Bool(config.rewriteEnabled),
                "rewriteModel" to JsonVal.Str(config.rewriteModel),
            ),
        ),
    )

    companion object {
        const val PROVIDER_MODE_KEY: String = "shinphony.voice.v1.providerMode"
        const val CLOUD_CONFIG_KEY: String = "shinphony.voice.v1.cloudConfig"
    }
}
