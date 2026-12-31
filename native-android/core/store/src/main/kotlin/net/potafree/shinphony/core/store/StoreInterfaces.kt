package net.potafree.shinphony.core.store

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

interface KeyValueStore {
    suspend fun getString(key: String): String?
    suspend fun setString(key: String, value: String)
    suspend fun remove(key: String)
    suspend fun allKeys(): Set<String>
    suspend fun clear()
    fun observeString(key: String): Flow<String?>
    fun observeKeys(): Flow<Set<String>>
}

interface SecretVault {
    suspend fun putSecret(key: String, value: ByteArray)
    suspend fun getSecret(key: String): ByteArray?
    suspend fun removeSecret(key: String)
    suspend fun hasSecret(key: String): Boolean
    suspend fun clearAll()

    suspend fun putSecretString(key: String, value: String) {
        putSecret(key, value.toByteArray(Charsets.UTF_8))
    }

    suspend fun getSecretString(key: String): String? =
        getSecret(key)?.toString(Charsets.UTF_8)
}

class InMemoryKeyValueStore : KeyValueStore {
    private val mutex = Mutex()
    private val state = MutableStateFlow<Map<String, String>>(emptyMap())

    var writeCount: Int = 0
        private set

    override suspend fun getString(key: String): String? = state.value[key]

    override suspend fun setString(key: String, value: String) {
        mutex.withLock {
            val next = LinkedHashMap(state.value)
            next[key] = value
            writeCount++
            state.value = next
        }
    }

    override suspend fun remove(key: String) {
        mutex.withLock {
            if (!state.value.containsKey(key)) return
            val next = LinkedHashMap(state.value)
            next.remove(key)
            writeCount++
            state.value = next
        }
    }

    override suspend fun allKeys(): Set<String> = state.value.keys.toSet()

    override suspend fun clear() {
        mutex.withLock {
            if (state.value.isEmpty()) return
            writeCount++
            state.value = emptyMap()
        }
    }

    override fun observeString(key: String): Flow<String?> =
        state.map { it[key] }.distinctUntilChanged()

    override fun observeKeys(): Flow<Set<String>> =
        state.map { it.keys.toSet() }.distinctUntilChanged()
}

class InMemorySecretVault : SecretVault {
    private val mutex = Mutex()
    private val secrets = LinkedHashMap<String, ByteArray>()

    override suspend fun putSecret(key: String, value: ByteArray) {
        mutex.withLock {
            secrets[key] = value.copyOf()
        }
    }

    override suspend fun getSecret(key: String): ByteArray? = mutex.withLock {
        secrets[key]?.copyOf()
    }

    override suspend fun removeSecret(key: String) {
        mutex.withLock {
            secrets.remove(key)?.fill(0)
        }
    }

    override suspend fun hasSecret(key: String): Boolean = mutex.withLock {
        secrets.containsKey(key)
    }

    override suspend fun clearAll() {
        mutex.withLock {
            secrets.values.forEach { it.fill(0) }
            secrets.clear()
        }
    }
}
