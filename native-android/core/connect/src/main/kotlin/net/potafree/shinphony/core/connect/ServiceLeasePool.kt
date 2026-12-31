package net.potafree.shinphony.core.connect

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import java.util.concurrent.atomic.AtomicBoolean

interface ServiceLease : AutoCloseable {
    val serverId: String
    val session: SshSession
    val isReleased: Boolean
    override fun close()
}

class ServiceLeasePool(
    private val client: SshClient,
) {
    private class PooledEntry(
        val serverId: String,
        val session: SshSession,
        var refCount: Int,
        var evicted: Boolean = false,
    )

    private class InFlightConnect(
        val deferred: CompletableDeferred<PooledEntry> = CompletableDeferred(),
        var activeWaiters: Int = 1,
        var evicted: Boolean = false,
        var settledEntry: PooledEntry? = null,
    )

    private val lock = Any()
    private val activeEntries = HashMap<String, PooledEntry>()
    private val inFlight = HashMap<String, InFlightConnect>()

    suspend fun acquire(config: SshConnectConfig): ServiceLease {
        val serverId = config.serverId
        var staleToClose: SshSession? = null
        var leader: InFlightConnect? = null
        var joined: InFlightConnect? = null
        var reusedEntry: PooledEntry? = null

        synchronized(lock) {
            val existing = activeEntries[serverId]
            if (existing != null) {
                if (existing.session.isAlive) {
                    existing.refCount += 1
                    reusedEntry = existing
                } else {
                    existing.evicted = true
                    activeEntries.remove(serverId)
                    staleToClose = existing.session
                }
            }
            if (reusedEntry == null) {
                val pending = inFlight[serverId]
                if (pending != null) {
                    pending.activeWaiters += 1
                    joined = pending
                } else {
                    val created = InFlightConnect()
                    inFlight[serverId] = created
                    leader = created
                }
            }
        }

        staleToClose?.let { runCatching { it.close() } }
        reusedEntry?.let { return LeaseHandle(it) }

        val ownLeader = leader
        if (ownLeader != null) {
            val connected: SshSession = try {
                client.connect(config)
            } catch (t: Throwable) {
                synchronized(lock) {
                    if (inFlight[serverId] === ownLeader) {
                        inFlight.remove(serverId)
                    }
                    ownLeader.activeWaiters = (ownLeader.activeWaiters - 1).coerceAtLeast(0)
                }
                ownLeader.deferred.completeExceptionally(t)
                throw t
            }

            var rejectReason: Throwable? = null
            var createdEntry: PooledEntry? = null
            synchronized(lock) {
                if (inFlight[serverId] === ownLeader) {
                    inFlight.remove(serverId)
                }
                if (ownLeader.evicted || ownLeader.activeWaiters <= 0) {
                    rejectReason = SshException.IoError("SSH session evicted before connect completed")
                } else {
                    val entry = PooledEntry(
                        serverId = serverId,
                        session = connected,
                        refCount = ownLeader.activeWaiters,
                    )
                    ownLeader.settledEntry = entry
                    activeEntries[serverId] = entry
                    createdEntry = entry
                }
            }

            val failure = rejectReason
            if (failure != null) {
                runCatching { connected.close() }
                ownLeader.deferred.completeExceptionally(failure)
                throw failure
            }
            val entry = createdEntry!!
            ownLeader.deferred.complete(entry)
            return LeaseHandle(entry)
        }

        val pending = joined!!
        val entry = try {
            pending.deferred.await()
        } catch (ce: CancellationException) {
            var sessionToClose: SshSession? = null
            synchronized(lock) {
                val settled = pending.settledEntry
                if (settled == null) {
                    pending.activeWaiters = (pending.activeWaiters - 1).coerceAtLeast(0)
                } else {
                    sessionToClose = decrementLocked(settled)
                }
            }
            sessionToClose?.let { runCatching { it.close() } }
            throw ce
        }
        return LeaseHandle(entry)
    }

    suspend fun evict(serverId: String) {
        var sessionToClose: SshSession? = null
        synchronized(lock) {
            inFlight.remove(serverId)?.let { pending ->
                pending.evicted = true
            }
            activeEntries.remove(serverId)?.let { entry ->
                entry.evicted = true
                entry.refCount = 0
                sessionToClose = entry.session
            }
        }
        sessionToClose?.let { runCatching { it.close() } }
    }

    suspend fun evictAll() {
        val sessionsToClose = mutableListOf<SshSession>()
        synchronized(lock) {
            inFlight.values.forEach { it.evicted = true }
            inFlight.clear()
            activeEntries.values.forEach { entry ->
                entry.evicted = true
                entry.refCount = 0
                sessionsToClose.add(entry.session)
            }
            activeEntries.clear()
        }
        sessionsToClose.forEach { runCatching { it.close() } }
    }

    suspend fun activeRefCount(serverId: String): Int = synchronized(lock) {
        activeEntries[serverId]?.refCount ?: 0
    }

    suspend fun activeServerIds(): Set<String> = synchronized(lock) {
        activeEntries.keys.toSet()
    }

    private fun decrementLocked(entry: PooledEntry): SshSession? {
        if (entry.evicted) return null
        entry.refCount = (entry.refCount - 1).coerceAtLeast(0)
        if (entry.refCount == 0) {
            if (activeEntries[entry.serverId] === entry) {
                activeEntries.remove(entry.serverId)
            }
            entry.evicted = true
            return entry.session
        }
        return null
    }

    private inner class LeaseHandle(
        private val entry: PooledEntry,
    ) : ServiceLease {
        private val released = AtomicBoolean(false)

        override val serverId: String get() = entry.serverId
        override val session: SshSession get() = entry.session
        override val isReleased: Boolean get() = released.get()

        override fun close() {
            if (!released.compareAndSet(false, true)) return
            val sessionToClose = synchronized(lock) {
                decrementLocked(entry)
            }
            sessionToClose?.let { runCatching { it.close() } }
        }
    }
}
