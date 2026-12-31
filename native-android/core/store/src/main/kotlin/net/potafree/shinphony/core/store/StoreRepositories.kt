package net.potafree.shinphony.core.store

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.HostKeyTrustResult
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerPlatformNormalizer
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.server.SshJumpHost
import net.potafree.shinphony.core.models.session.HomePinRecord
import net.potafree.shinphony.core.models.session.HomePinSource
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer
import net.potafree.shinphony.core.models.terminal.BuiltInTerminalPaletteId
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalAutoPalettePair
import net.potafree.shinphony.core.models.terminal.TerminalBundledFont
import net.potafree.shinphony.core.models.terminal.TerminalCursorStyle
import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import net.potafree.shinphony.core.models.terminal.TerminalCustomActionKind
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.core.models.terminal.TerminalShortcutKey
import net.potafree.shinphony.core.models.terminal.TerminalShortcutModifiers

sealed interface ServerInvalidationEvent {
    data class EndpointChanged(
        val serverId: String,
        val previousHost: String,
        val previousPort: Int,
        val newHost: String,
        val newPort: Int,
    ) : ServerInvalidationEvent

    data class Deleted(
        val serverId: String,
        val host: String,
        val port: Int,
    ) : ServerInvalidationEvent
}

class ServerPlatformStore(
    private val store: KeyValueStore,
) {
    private val mutex = Mutex()

    suspend fun read(serverId: String): ServerPlatform? {
        if (serverId.isBlank()) return null
        return readAll()[serverId]
    }

    suspend fun readAll(): Map<String, ServerPlatform> =
        decodePlatforms(store.getString(KEY))

    suspend fun record(serverId: String, rawPlatform: String?): Boolean {
        val normalized = ServerPlatformNormalizer.normalize(rawPlatform) ?: return false
        return record(serverId, normalized)
    }

    suspend fun record(serverId: String, platform: ServerPlatform): Boolean {
        if (serverId.isBlank()) return false
        return mutex.withLock {
            val current = decodePlatforms(store.getString(KEY))
            if (current[serverId] == platform) return@withLock false
            val next = LinkedHashMap(current)
            next[serverId] = platform
            store.setString(KEY, encodePlatforms(next))
            true
        }
    }

    suspend fun remove(serverId: String): Boolean {
        if (serverId.isBlank()) return false
        return mutex.withLock {
            val current = decodePlatforms(store.getString(KEY))
            if (!current.containsKey(serverId)) return@withLock false
            val next = LinkedHashMap(current)
            next.remove(serverId)
            store.setString(KEY, encodePlatforms(next))
            true
        }
    }

    suspend fun keepOnly(validServerIds: Set<String>): Boolean = mutex.withLock {
        val current = decodePlatforms(store.getString(KEY))
        val filtered = current.filterKeys { it in validServerIds }
        if (filtered.size == current.size) return@withLock false
        store.setString(KEY, encodePlatforms(filtered))
        true
    }

    fun observeAll(): Flow<Map<String, ServerPlatform>> =
        store.observeString(KEY).map(::decodePlatforms)

    private fun decodePlatforms(raw: String?): Map<String, ServerPlatform> {
        val obj = StoreJson.parseOrNull(raw) as? JsonVal.Obj ?: return emptyMap()
        val out = LinkedHashMap<String, ServerPlatform>()
        for ((id, value) in obj.fields) {
            val str = (value as? JsonVal.Str)?.value ?: continue
            val platform = ServerPlatformNormalizer.normalize(str) ?: ServerPlatform.byRawValue(str) ?: continue
            if (id.isNotBlank()) out[id] = platform
        }
        return out
    }

    private fun encodePlatforms(map: Map<String, ServerPlatform>): String =
        StoreJson.encode(JsonVal.Obj(map.mapValues { JsonVal.Str(it.value.rawValue) }))

    companion object {
        const val KEY: String = "shinphony.serverPlatforms.v1"
    }
}

class KnownHostStore(
    private val store: KeyValueStore,
) {
    private val mutex = Mutex()

    suspend fun verify(
        host: String,
        port: Int = 22,
        keyType: String,
        fingerprintSha256: String,
    ): HostKeyTrustResult {
        val existing = get(host, port) ?: return HostKeyTrustResult.UNKNOWN
        val sameFp = existing.fingerprintSha256 == fingerprintSha256
        val sameType = existing.keyType.isEmpty() || keyType.isEmpty() || existing.keyType == keyType
        return if (sameFp && sameType) {
            HostKeyTrustResult.MATCHED
        } else {
            HostKeyTrustResult.MISMATCHED(
                expected = existing,
                actual = KnownHostEntry(
                    host = host.trim().lowercase(),
                    port = port.coerceIn(1, 65535),
                    keyType = keyType,
                    fingerprintSha256 = fingerprintSha256,
                    trustedAtIso = "",
                ),
            )
        }
    }

    suspend fun trust(entry: KnownHostEntry) {
        replace(entry)
    }

    suspend fun replace(entry: KnownHostEntry) {
        val normalized = entry.copy(
            host = entry.host.trim().lowercase(),
            port = entry.port.coerceIn(1, 65535),
        )
        val canonical = normalized.canonicalHostKey
        mutex.withLock {
            val map = decodeEntriesMap(store.getString(KEY))
            map[canonical] = normalized
            store.setString(KEY, encodeEntries(map.values.toList()))
        }
    }

    suspend fun get(host: String, port: Int = 22): KnownHostEntry? {
        val canonical = KnownHostEntry.canonicalKey(host, port)
        return decodeEntriesMap(store.getString(KEY))[canonical]
    }

    suspend fun remove(host: String, port: Int = 22): Boolean {
        val canonical = KnownHostEntry.canonicalKey(host, port)
        return removeByKey(canonical)
    }

    suspend fun removeByKey(canonicalKey: String): Boolean {
        val normalizedKey = canonicalKey.trim().lowercase()
        if (normalizedKey.isEmpty()) return false
        return mutex.withLock {
            val map = decodeEntriesMap(store.getString(KEY))
            if (map.remove(normalizedKey) == null) return@withLock false
            store.setString(KEY, encodeEntries(map.values.toList()))
            true
        }
    }

    suspend fun list(): List<KnownHostEntry> =
        decodeEntriesMap(store.getString(KEY)).values.toList()

    suspend fun listAll(): List<KnownHostEntry> = list()

    fun observeAll(): Flow<List<KnownHostEntry>> =
        store.observeString(KEY).map { decodeEntriesMap(it).values.toList() }

    private fun decodeEntriesMap(raw: String?): LinkedHashMap<String, KnownHostEntry> {
        val arr = StoreJson.parseOrNull(raw) as? JsonVal.Arr ?: return LinkedHashMap()
        val map = LinkedHashMap<String, KnownHostEntry>()
        for (item in arr.items) {
            val obj = item as? JsonVal.Obj ?: continue
            val host = obj.str("host")?.trim()?.takeIf { it.isNotEmpty() } ?: continue
            val fp = obj.str("fingerprint") ?: obj.str("fingerprintSHA256") ?: continue
            if (fp.isEmpty()) continue
            val port = obj.longVal("port")?.toInt()?.coerceIn(1, 65535) ?: 22
            val entry = KnownHostEntry(
                host = host.lowercase(),
                port = port,
                keyType = obj.str("keyType") ?: "",
                fingerprintSha256 = fp,
                trustedAtIso = obj.str("trustedAt") ?: "",
            )
            map[entry.canonicalHostKey] = entry
        }
        return map
    }

    private fun encodeEntries(entries: List<KnownHostEntry>): String = StoreJson.encode(
        JsonVal.Arr(
            entries.map { e ->
                JsonVal.Obj(
                    linkedMapOf(
                        "host" to JsonVal.Str(e.host),
                        "port" to JsonVal.IntNum(e.port.toLong()),
                        "keyType" to JsonVal.Str(e.keyType),
                        "fingerprint" to JsonVal.Str(e.fingerprintSha256),
                        "trustedAt" to JsonVal.Str(e.trustedAtIso),
                    ),
                )
            },
        ),
    )

    companion object {
        const val KEY: String = "shinphony.knownHosts.v1"
    }
}

class SessionCustomTitleStore(
    private val store: KeyValueStore,
) {
    private val mutex = Mutex()

    suspend fun readAll(): Map<String, Map<String, String>> =
        decodeAll(store.getString(KEY))

    suspend fun get(serverId: String, target: SessionTarget): String? {
        if (serverId.isBlank()) return null
        val serverMap = readAll()[serverId] ?: return null
        return SessionTitleSanitizer.customTitle(target, serverMap)
    }

    suspend fun getByKey(serverId: String, targetKey: String): String? {
        if (serverId.isBlank() || targetKey.isBlank()) return null
        return readAll()[serverId]?.get(targetKey)
    }

    suspend fun set(serverId: String, target: SessionTarget, title: String): Boolean {
        if (serverId.isBlank()) return false
        val clean = SessionTitleSanitizer.sanitize(title) ?: return false
        val exactKey = SessionTitleSanitizer.targetKey(target)
        return mutex.withLock {
            val all = decodeMutable(store.getString(KEY))
            val serverMap = all.getOrPut(serverId) { LinkedHashMap() }
            val staleKeys = SessionTitleSanitizer.matchingPartialKeys(target, serverMap.keys)
            if (staleKeys.isEmpty() && serverMap[exactKey] == clean) return@withLock false
            staleKeys.forEach { serverMap.remove(it) }
            serverMap[exactKey] = clean
            store.setString(KEY, encodeAll(all))
            true
        }
    }

    suspend fun setByKey(serverId: String, targetKey: String, title: String): Boolean {
        if (serverId.isBlank() || targetKey.isBlank()) return false
        val clean = SessionTitleSanitizer.sanitize(title) ?: return false
        return mutex.withLock {
            val all = decodeMutable(store.getString(KEY))
            val serverMap = all.getOrPut(serverId) { LinkedHashMap() }
            if (serverMap[targetKey] == clean) return@withLock false
            serverMap[targetKey] = clean
            store.setString(KEY, encodeAll(all))
            true
        }
    }

    suspend fun remove(serverId: String, targetKey: String): Boolean {
        if (serverId.isBlank() || targetKey.isBlank()) return false
        return mutex.withLock {
            val all = decodeMutable(store.getString(KEY))
            val serverMap = all[serverId] ?: return@withLock false
            if (serverMap.remove(targetKey) == null) return@withLock false
            if (serverMap.isEmpty()) all.remove(serverId)
            store.setString(KEY, encodeAll(all))
            true
        }
    }

    suspend fun remove(serverId: String, target: SessionTarget): Boolean {
        if (serverId.isBlank()) return false
        val exactKey = SessionTitleSanitizer.targetKey(target)
        return mutex.withLock {
            val all = decodeMutable(store.getString(KEY))
            val serverMap = all[serverId] ?: return@withLock false
            val toRemove = buildList {
                if (serverMap.containsKey(exactKey)) add(exactKey)
                addAll(SessionTitleSanitizer.matchingPartialKeys(target, serverMap.keys))
            }
            if (toRemove.isEmpty()) return@withLock false
            toRemove.forEach { serverMap.remove(it) }
            if (serverMap.isEmpty()) all.remove(serverId)
            store.setString(KEY, encodeAll(all))
            true
        }
    }

    suspend fun removeServer(serverId: String): Boolean {
        if (serverId.isBlank()) return false
        return mutex.withLock {
            val all = decodeMutable(store.getString(KEY))
            if (all.remove(serverId) == null) return@withLock false
            store.setString(KEY, encodeAll(all))
            true
        }
    }

    suspend fun keepOnly(validServerIds: Set<String>): Boolean = mutex.withLock {
        val all = decodeMutable(store.getString(KEY))
        val before = all.size
        all.keys.retainAll(validServerIds)
        if (all.size == before) return@withLock false
        store.setString(KEY, encodeAll(all))
        true
    }

    fun observeAll(): Flow<Map<String, Map<String, String>>> =
        store.observeString(KEY).map(::decodeAll)

    private fun decodeAll(raw: String?): Map<String, Map<String, String>> = decodeMutable(raw)

    private fun decodeMutable(raw: String?): LinkedHashMap<String, LinkedHashMap<String, String>> {
        val root = StoreJson.parseOrNull(raw) as? JsonVal.Obj ?: return LinkedHashMap()
        val out = LinkedHashMap<String, LinkedHashMap<String, String>>()
        for ((serverId, value) in root.fields) {
            if (serverId.isBlank()) continue
            val targets = value as? JsonVal.Obj ?: continue
            val serverMap = LinkedHashMap<String, String>()
            for ((targetKey, rawTitle) in targets.fields) {
                if (targetKey.isBlank()) continue
                val clean = SessionTitleSanitizer.sanitize((rawTitle as? JsonVal.Str)?.value) ?: continue
                serverMap[targetKey] = clean
            }
            if (serverMap.isNotEmpty()) out[serverId] = serverMap
        }
        return out
    }

    private fun encodeAll(map: Map<String, Map<String, String>>): String = StoreJson.encode(
        JsonVal.Obj(
            map.mapValues { (_, serverMap) ->
                JsonVal.Obj(serverMap.mapValues { (_, title) -> JsonVal.Str(title) })
            },
        ),
    )

    companion object {
        const val KEY: String = "shinphony.sessionCustomTitles.v1"
    }
}

class HomePinStore(
    private val store: KeyValueStore,
) {
    private val mutex = Mutex()

    private data class ReadResult(
        val records: List<HomePinRecord>,
        val unreadable: Boolean,
    )

    suspend fun list(): List<HomePinRecord> =
        readDocument(store.getString(KEY)).records

    suspend fun pin(
        serverId: String,
        targetIdentity: String,
        source: HomePinSource = HomePinSource.LOCAL,
        shortTitle: String = "",
        confirmedAtIso: String? = null,
    ): List<HomePinRecord> = mutex.withLock {
        val doc = readDocument(store.getString(KEY))
        if (doc.unreadable) return@withLock emptyList()
        val list = doc.records.toMutableList()
        val idx = list.indexOfFirst { it.serverId == serverId && it.targetIdentity == targetIdentity }
        if (idx >= 0) {
            val existing = list[idx]
            list[idx] = existing.copy(
                source = source,
                shortTitle = if (shortTitle.isNotEmpty()) shortTitle else existing.shortTitle,
                lastConfirmedAtIso = confirmedAtIso ?: existing.lastConfirmedAtIso,
            )
        } else {
            val nextRank = (list.maxOfOrNull { it.rank } ?: -1) + 1
            list.add(
                HomePinRecord(
                    serverId = serverId,
                    targetIdentity = targetIdentity,
                    source = source,
                    rank = nextRank,
                    shortTitle = shortTitle,
                    lastConfirmedAtIso = confirmedAtIso,
                ),
            )
        }
        val sorted = list.sortedBy { it.rank }
        store.setString(KEY, encodeDocument(sorted))
        sorted
    }

    suspend fun unpin(serverId: String, targetIdentity: String): List<HomePinRecord> = mutex.withLock {
        val doc = readDocument(store.getString(KEY))
        if (doc.unreadable) return@withLock emptyList()
        val next = doc.records.filterNot { it.serverId == serverId && it.targetIdentity == targetIdentity }
        if (next.size != doc.records.size) {
            store.setString(KEY, encodeDocument(next))
        }
        next
    }

    suspend fun reorder(orderedCanonicalKeys: List<String>): List<HomePinRecord> = mutex.withLock {
        val doc = readDocument(store.getString(KEY))
        if (doc.unreadable) return@withLock emptyList()
        val byKey = doc.records.associateBy { it.canonicalKey }
        val ordered = mutableListOf<HomePinRecord>()
        val seen = HashSet<String>()
        for (key in orderedCanonicalKeys) {
            val record = byKey[key] ?: continue
            if (seen.add(key)) ordered.add(record)
        }
        for (record in doc.records) {
            if (seen.add(record.canonicalKey)) ordered.add(record)
        }
        val reRanked = ordered.mapIndexed { idx, rec -> rec.copy(rank = idx) }
        store.setString(KEY, encodeDocument(reRanked))
        reRanked
    }

    suspend fun removeServer(serverId: String): List<HomePinRecord> = mutex.withLock {
        val doc = readDocument(store.getString(KEY))
        if (doc.unreadable) return@withLock emptyList()
        val next = doc.records.filterNot { it.serverId == serverId }
        if (next.size != doc.records.size) {
            store.setString(KEY, encodeDocument(next))
        }
        next
    }

    fun observeAll(): Flow<List<HomePinRecord>> =
        store.observeString(KEY).map { readDocument(it).records }

    private fun readDocument(raw: String?): ReadResult {
        if (raw == null) return ReadResult(emptyList(), unreadable = false)
        val obj = StoreJson.parseOrNull(raw) as? JsonVal.Obj ?: return ReadResult(emptyList(), unreadable = true)
        val version = obj.longVal("version")?.toInt()
        if (version != CURRENT_VERSION) return ReadResult(emptyList(), unreadable = true)
        val arr = obj.arr("records") ?: return ReadResult(emptyList(), unreadable = true)
        val records = arr.items.mapNotNull { item ->
            val recObj = item as? JsonVal.Obj ?: return@mapNotNull null
            val serverId = recObj.str("serverId")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val targetIdentity = recObj.str("targetIdentity")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            HomePinRecord(
                serverId = serverId,
                targetIdentity = targetIdentity,
                source = HomePinSource.byName(recObj.str("source")),
                rank = recObj.longVal("rank")?.toInt() ?: 0,
                shortTitle = recObj.str("shortTitle") ?: "",
                lastConfirmedAtIso = recObj.str("lastConfirmedAtIso"),
            )
        }.sortedBy { it.rank }
        return ReadResult(records, unreadable = false)
    }

    private fun encodeDocument(records: List<HomePinRecord>): String = StoreJson.encode(
        JsonVal.Obj(
            linkedMapOf(
                "version" to JsonVal.IntNum(CURRENT_VERSION.toLong()),
                "records" to JsonVal.Arr(
                    records.map { r ->
                        JsonVal.Obj(
                            linkedMapOf(
                                "serverId" to JsonVal.Str(r.serverId),
                                "targetIdentity" to JsonVal.Str(r.targetIdentity),
                                "source" to JsonVal.Str(r.source.rawValue),
                                "rank" to JsonVal.IntNum(r.rank.toLong()),
                                "shortTitle" to JsonVal.Str(r.shortTitle),
                                "lastConfirmedAtIso" to optStr(r.lastConfirmedAtIso),
                            ),
                        )
                    },
                ),
            ),
        ),
    )

    companion object {
        const val KEY: String = "shinphony.homePins.v1"
        const val CURRENT_VERSION: Int = 1
    }
}

class ServerRepository(
    private val store: KeyValueStore,
    private val platformStore: ServerPlatformStore? = null,
    private val knownHostStore: KnownHostStore? = null,
    private val customTitleStore: SessionCustomTitleStore? = null,
    private val homePinStore: HomePinStore? = null,
    private val onServerInvalidated: (suspend (ServerInvalidationEvent) -> Unit)? = null,
) {
    private val mutex = Mutex()

    suspend fun list(): List<ServerProfile> = decodeServers(store.getString(KEY))

    suspend fun get(id: String): ServerProfile? = list().firstOrNull { it.id == id }

    suspend fun add(profile: ServerProfile): ServerProfile {
        val norm = profile.normalized()
        mutex.withLock {
            val current = decodeServers(store.getString(KEY)).toMutableList()
            val idx = current.indexOfFirst { it.id == norm.id }
            if (idx >= 0) current[idx] = norm else current.add(norm)
            store.setString(KEY, encodeServers(current))
        }
        return norm
    }

    /** Import only new aliases, with one atomic repository write. */
    suspend fun addNewAliases(profiles: List<ServerProfile>): List<ServerProfile> = mutex.withLock {
        val current = decodeServers(store.getString(KEY))
        val existingNames = current.mapTo(hashSetOf()) { it.name.trim().lowercase() }
        val imported = profiles.map { it.normalized() }.filter { existingNames.add(it.name.trim().lowercase()) }
        if (imported.isNotEmpty()) store.setString(KEY, encodeServers(current + imported))
        imported
    }

    suspend fun update(profile: ServerProfile, purgeOldHostKey: Boolean = true): ServerProfile {
        val norm = profile.normalized()
        var endpointEvent: ServerInvalidationEvent.EndpointChanged? = null
        var usernameChanged = false
        var shouldPurgeHostKey = false
        var oldHost = ""
        var oldPort = 22

        mutex.withLock {
            val current = decodeServers(store.getString(KEY)).toMutableList()
            val idx = current.indexOfFirst { it.id == norm.id }
            if (idx >= 0) {
                val prev = current[idx]
                current[idx] = norm
                val endpointChanged = !prev.host.equals(norm.host, ignoreCase = true) || prev.port != norm.port
                usernameChanged = prev.username != norm.username
                if (endpointChanged) {
                    oldHost = prev.host
                    oldPort = prev.port
                    endpointEvent = ServerInvalidationEvent.EndpointChanged(
                        serverId = norm.id,
                        previousHost = prev.host,
                        previousPort = prev.port,
                        newHost = norm.host,
                        newPort = norm.port,
                    )
                    if (purgeOldHostKey) {
                        val oldCanonical = KnownHostEntry.canonicalKey(prev.host, prev.port)
                        val stillReferenced = current.any {
                            KnownHostEntry.canonicalKey(it.host, it.port) == oldCanonical
                        }
                        shouldPurgeHostKey = !stillReferenced
                    }
                }
            } else {
                current.add(norm)
            }
            store.setString(KEY, encodeServers(current))
        }

        // M35 invalidation outside repository mutex to prevent lock ordering issues
        val event = endpointEvent
        if (event != null) {
            platformStore?.remove(norm.id)
            if (shouldPurgeHostKey) {
                knownHostStore?.remove(oldHost, oldPort)
            }
            customTitleStore?.removeServer(norm.id)
            homePinStore?.removeServer(norm.id)
            onServerInvalidated?.invoke(event)
        } else if (usernameChanged) {
            customTitleStore?.removeServer(norm.id)
        }
        return norm
    }

    suspend fun delete(id: String, purgeHostKey: Boolean = false): Boolean {
        var deleted: ServerProfile? = null
        var shouldPurgeHostKey = false

        mutex.withLock {
            val current = decodeServers(store.getString(KEY)).toMutableList()
            val idx = current.indexOfFirst { it.id == id }
            if (idx < 0) return@withLock
            val removed = current.removeAt(idx)
            deleted = removed
            if (purgeHostKey) {
                val canonical = KnownHostEntry.canonicalKey(removed.host, removed.port)
                shouldPurgeHostKey = current.none {
                    KnownHostEntry.canonicalKey(it.host, it.port) == canonical
                }
            }
            store.setString(KEY, encodeServers(current))
        }

        val removed = deleted ?: return false
        platformStore?.remove(removed.id)
        customTitleStore?.removeServer(removed.id)
        homePinStore?.removeServer(removed.id)
        if (shouldPurgeHostKey) {
            knownHostStore?.remove(removed.host, removed.port)
        }
        onServerInvalidated?.invoke(
            ServerInvalidationEvent.Deleted(
                serverId = removed.id,
                host = removed.host,
                port = removed.port,
            ),
        )
        return true
    }

    fun observeAll(): Flow<List<ServerProfile>> =
        store.observeString(KEY).map(::decodeServers)

    private fun decodeServers(raw: String?): List<ServerProfile> {
        val arr = StoreJson.parseOrNull(raw) as? JsonVal.Arr ?: return emptyList()
        return arr.items.mapNotNull { item ->
            val obj = item as? JsonVal.Obj ?: return@mapNotNull null
            val id = obj.str("id")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val jumps = obj.arr("jumpChain")?.items?.mapNotNull { jItem ->
                val jObj = jItem as? JsonVal.Obj ?: return@mapNotNull null
                val jId = jObj.str("id")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                val jHost = jObj.str("host")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                SshJumpHost(
                    id = jId,
                    name = jObj.str("name"),
                    host = jHost,
                    port = jObj.longVal("port")?.toInt()?.coerceIn(1, 65535) ?: 22,
                    username = jObj.str("username"),
                    authMethod = jObj.str("authMethod")?.let { SshAuthMethod.byName(it) },
                    identityKeyId = jObj.str("identityKeyId"),
                    linkedServerId = jObj.str("linkedServerId"),
                    inheritIdentity = jObj.bool("inheritIdentity") ?: true,
                )
            } ?: emptyList()

            ServerProfile(
                id = id,
                name = obj.str("name") ?: "",
                host = obj.str("host") ?: "",
                port = obj.longVal("port")?.toInt()?.coerceIn(1, 65535) ?: 22,
                username = obj.str("username") ?: "",
                authMethod = SshAuthMethod.byName(obj.str("authMethod")),
                identityKeyId = obj.str("identityKeyId"),
                hardwareKeyPolicy = HardwareKeyPolicy.byName(obj.str("hardwareKeyPolicy")),
                workspacePath = obj.str("workspacePath"),
                jumpChain = jumps,
                tmuxPrefix = obj.str("tmuxPrefix"),
                colorTag = obj.str("colorTag") ?: "automatic",
            )
        }
    }

    private fun encodeServers(servers: List<ServerProfile>): String = StoreJson.encode(
        JsonVal.Arr(
            servers.map { s ->
                JsonVal.Obj(
                    linkedMapOf(
                        "id" to JsonVal.Str(s.id),
                        "name" to JsonVal.Str(s.name),
                        "host" to JsonVal.Str(s.host),
                        "port" to JsonVal.IntNum(s.port.toLong()),
                        "username" to JsonVal.Str(s.username),
                        "authMethod" to JsonVal.Str(s.authMethod.rawValue),
                        "identityKeyId" to optStr(s.identityKeyId),
                        "hardwareKeyPolicy" to JsonVal.Str(s.hardwareKeyPolicy.rawValue),
                        "workspacePath" to optStr(s.workspacePath),
                        "jumpChain" to JsonVal.Arr(
                            s.jumpChain.map { j ->
                                JsonVal.Obj(
                                    linkedMapOf(
                                        "id" to JsonVal.Str(j.id),
                                        "name" to optStr(j.name),
                                        "host" to JsonVal.Str(j.host),
                                        "port" to JsonVal.IntNum(j.port.toLong()),
                                        "username" to optStr(j.username),
                                        "authMethod" to optStr(j.authMethod?.rawValue),
                                        "identityKeyId" to optStr(j.identityKeyId),
                                        "linkedServerId" to optStr(j.linkedServerId),
                                        "inheritIdentity" to JsonVal.Bool(j.inheritIdentity),
                                    ),
                                )
                            },
                        ),
                        "tmuxPrefix" to optStr(s.tmuxPrefix),
                        "colorTag" to JsonVal.Str(s.colorTag),
                    ),
                )
            },
        ),
    )

    companion object {
        const val KEY: String = "shinphony.servers.v1"
    }
}

class TerminalAppearanceStore(
    private val store: KeyValueStore,
) {
    private val mutex = Mutex()

    suspend fun loadAppearance(): TerminalAppearance =
        decodeAppearance(store.getString(APPEARANCE_KEY))

    suspend fun saveAppearance(appearance: TerminalAppearance) {
        mutex.withLock {
            store.setString(APPEARANCE_KEY, encodeAppearance(appearance))
        }
    }

    fun observeAppearance(): Flow<TerminalAppearance> =
        store.observeString(APPEARANCE_KEY).map(::decodeAppearance)

    suspend fun loadKeyBarConfig(): KeyBarConfig =
        decodeKeyBarConfig(store.getString(KEYBAR_KEY))

    suspend fun saveKeyBarConfig(config: KeyBarConfig) {
        mutex.withLock {
            store.setString(KEYBAR_KEY, encodeKeyBarConfig(config.withNormalized()))
        }
    }

    fun observeKeyBarConfig(): Flow<KeyBarConfig> =
        store.observeString(KEYBAR_KEY).map(::decodeKeyBarConfig)

    private fun decodeAppearance(raw: String?): TerminalAppearance {
        val obj = StoreJson.parseOrNull(raw) as? JsonVal.Obj ?: return TerminalAppearance.DEFAULT
        val font = TerminalBundledFont.byName(obj.str("fontFamily"))
        val size = obj.doubleVal("fontSize") ?: TerminalAppearance.DEFAULT_FONT_SIZE
        val cursorStyle = obj.str("cursorStyle")?.let { rawStyle ->
            TerminalCursorStyle.entries.firstOrNull { it.rawValue == rawStyle }
        } ?: TerminalCursorStyle.BLOCK
        val cursorBlink = obj.bool("cursorBlink") ?: true
        val palette = TerminalPaletteChoice.byName(obj.str("palette"))
        val frameRate = obj.str("frameRateMode")?.let { rawMode ->
            TerminalFrameRateMode.entries.firstOrNull { it.rawValue == rawMode }
        } ?: TerminalFrameRateMode.AUTO
        val pairObj = obj.obj("autoPalettePair")
        val autoPair = if (pairObj != null) {
            TerminalAutoPalettePair(
                enabled = pairObj.bool("enabled") ?: false,
                light = BuiltInTerminalPaletteId.byRawValue(pairObj.str("light"))
                    ?: BuiltInTerminalPaletteId.SOLARIZED_LIGHT,
                dark = BuiltInTerminalPaletteId.byRawValue(pairObj.str("dark"))
                    ?: BuiltInTerminalPaletteId.SHINPHONY_DARK,
            ).normalized()
        } else {
            TerminalAutoPalettePair()
        }
        return TerminalAppearance(
            fontFamily = font,
            fontSize = size,
            cursorStyle = cursorStyle,
            cursorBlink = cursorBlink,
            palette = palette,
            frameRateMode = frameRate,
            autoPalettePair = autoPair,
        )
    }

    private fun encodeAppearance(a: TerminalAppearance): String = StoreJson.encode(
        JsonVal.Obj(
            linkedMapOf(
                "fontFamily" to JsonVal.Str(a.fontFamily.displayName),
                "fontSize" to JsonVal.DoubleNum(a.fontSize),
                "cursorStyle" to JsonVal.Str(a.cursorStyle.rawValue),
                "cursorBlink" to JsonVal.Bool(a.cursorBlink),
                "palette" to JsonVal.Str(a.palette.rawValue),
                "frameRateMode" to JsonVal.Str(a.frameRateMode.rawValue),
                "autoPalettePair" to JsonVal.Obj(
                    linkedMapOf(
                        "enabled" to JsonVal.Bool(a.autoPalettePair.enabled),
                        "light" to JsonVal.Str(a.autoPalettePair.light.rawValue),
                        "dark" to JsonVal.Str(a.autoPalettePair.dark.rawValue),
                    ),
                ),
            ),
        ),
    )

    private fun decodeKeyBarConfig(raw: String?): KeyBarConfig {
        val obj = StoreJson.parseOrNull(raw) as? JsonVal.Obj ?: return KeyBarConfig()
        val actions = obj.arr("actions")?.items?.mapNotNull {
            TerminalAccessoryAction.byName((it as? JsonVal.Str)?.value)
        } ?: TerminalAccessoryAction.defaultActions
        val pinned = obj.arr("pinnedActions")?.items?.mapNotNull {
            TerminalAccessoryAction.byName((it as? JsonVal.Str)?.value)
        } ?: TerminalAccessoryAction.defaultPinnedActions
        val custom = obj.arr("customActions")?.items?.mapNotNull { item ->
            val cObj = item as? JsonVal.Obj ?: return@mapNotNull null
            val id = cObj.str("id")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val kind = TerminalCustomActionKind.byName(cObj.str("kind")) ?: TerminalCustomActionKind.TEXT
            val modObj = cObj.obj("shortcutModifiers")
            TerminalCustomAction(
                id = id,
                label = cObj.str("label") ?: "",
                kind = kind,
                text = cObj.str("text") ?: "",
                appendEnter = cObj.bool("appendEnter") ?: false,
                shortcutKey = TerminalShortcutKey.byName(cObj.str("shortcutKey")) ?: TerminalShortcutKey.R,
                shortcutModifiers = TerminalShortcutModifiers(
                    control = modObj?.bool("control") ?: false,
                    alt = modObj?.bool("alt") ?: false,
                    shift = modObj?.bool("shift") ?: false,
                    meta = modObj?.bool("meta") ?: false,
                ),
            ).normalized()
        } ?: emptyList()
        return KeyBarConfig(
            actions = actions,
            pinnedActions = pinned,
            customActions = custom,
        ).withNormalized()
    }

    private fun encodeKeyBarConfig(c: KeyBarConfig): String = StoreJson.encode(
        JsonVal.Obj(
            linkedMapOf(
                "actions" to JsonVal.Arr(c.actions.map { JsonVal.Str(it.rawValue) }),
                "pinnedActions" to JsonVal.Arr(c.pinnedActions.map { JsonVal.Str(it.rawValue) }),
                "customActions" to JsonVal.Arr(
                    c.customActions.map { a ->
                        JsonVal.Obj(
                            linkedMapOf(
                                "id" to JsonVal.Str(a.id),
                                "label" to JsonVal.Str(a.label),
                                "kind" to JsonVal.Str(a.kind.rawValue),
                                "text" to JsonVal.Str(a.text),
                                "appendEnter" to JsonVal.Bool(a.appendEnter),
                                "shortcutKey" to JsonVal.Str(a.shortcutKey.rawValue),
                                "shortcutModifiers" to JsonVal.Obj(
                                    linkedMapOf(
                                        "control" to JsonVal.Bool(a.shortcutModifiers.control),
                                        "alt" to JsonVal.Bool(a.shortcutModifiers.alt),
                                        "shift" to JsonVal.Bool(a.shortcutModifiers.shift),
                                        "meta" to JsonVal.Bool(a.shortcutModifiers.meta),
                                    ),
                                ),
                            ),
                        )
                    },
                ),
            ),
        ),
    )

    companion object {
        const val APPEARANCE_KEY: String = "shinphony.terminalAppearance.v1"
        const val KEYBAR_KEY: String = "shinphony.keyBarConfig.v1"
    }
}
