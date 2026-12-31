package net.potafree.shinphony.core.connect

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertSame
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.util.concurrent.atomic.AtomicInteger

@OptIn(ExperimentalCoroutinesApi::class)
class ServiceLeasePoolTest {
    private class FakeSshSession(
        override val serverId: String,
        var alive: Boolean = true,
    ) : SshSession {
        val closeCount = AtomicInteger(0)
        override val isAlive: Boolean get() = alive && closeCount.get() == 0
        override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult =
            SshExecResult(0, ByteArray(0), ByteArray(0))
        override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel =
            throw UnsupportedOperationException()
        override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel =
            throw UnsupportedOperationException()
        override suspend fun openSftp(): SshSftpClient = throw UnsupportedOperationException()
        override fun close() {
            closeCount.incrementAndGet()
            alive = false
        }
    }

    private fun configFor(serverId: String): SshConnectConfig = SshConnectConfig(
        serverId = serverId,
        host = "203.0.113.20",
        port = 22,
        username = "ops",
        auth = SshAuthSpec.Password("pw"),
        hostKeyVerifier = SshHostKeyVerifier { HostKeyDecision.ACCEPT },
    )

    @Test
    fun singleFlightConnectCoalescesConcurrentAcquiresAndTearsDownAtZeroRefCount() = runTest {
        val connectGate = CompletableDeferred<Unit>()
        val connectCalls = AtomicInteger(0)
        val created = mutableListOf<FakeSshSession>()
        val client = object : SshClient {
            override suspend fun connect(config: SshConnectConfig): SshSession {
                connectCalls.incrementAndGet()
                connectGate.await()
                return FakeSshSession(config.serverId).also { created.add(it) }
            }
        }
        val pool = ServiceLeasePool(client)

        val d1 = async { pool.acquire(configFor("srv-1")) }
        val d2 = async { pool.acquire(configFor("srv-1")) }
        runCurrent()
        assertEquals(1, connectCalls.get())

        connectGate.complete(Unit)
        val lease1 = d1.await()
        val lease2 = d2.await()
        assertSame(lease1.session, lease2.session)
        assertEquals(2, pool.activeRefCount("srv-1"))
        assertEquals(setOf("srv-1"), pool.activeServerIds())

        // Closing lease1 twice is idempotent and keeps session alive for lease2
        lease1.close()
        lease1.close()
        assertTrue(lease1.isReleased)
        assertFalse(lease2.isReleased)
        assertEquals(1, pool.activeRefCount("srv-1"))
        assertEquals(0, created.single().closeCount.get())

        // Closing final lease tears down the underlying SSH session
        lease2.close()
        assertEquals(0, pool.activeRefCount("srv-1"))
        assertEquals(emptySet<String>(), pool.activeServerIds())
        assertEquals(1, created.single().closeCount.get())
    }

    @Test
    fun evictClosesPooledSessionAndForcesFreshConnect() = runTest {
        val created = mutableListOf<FakeSshSession>()
        val client = object : SshClient {
            override suspend fun connect(config: SshConnectConfig): SshSession =
                FakeSshSession(config.serverId).also { created.add(it) }
        }
        val pool = ServiceLeasePool(client)

        val lease1 = pool.acquire(configFor("srv-a"))
        assertEquals(1, created.size)
        pool.evict("srv-a")
        assertEquals(1, created[0].closeCount.get())
        assertEquals(0, pool.activeRefCount("srv-a"))

        // Subsequent acquire creates a fresh session
        val lease2 = pool.acquire(configFor("srv-a"))
        assertEquals(2, created.size)
        assertSame(created[1], lease2.session)

        // Releasing evicted lease1 must NOT decrement lease2's refcount
        lease1.close()
        assertEquals(1, pool.activeRefCount("srv-a"))
        assertEquals(0, created[1].closeCount.get())

        pool.evictAll()
        assertEquals(1, created[1].closeCount.get())
        assertEquals(emptySet<String>(), pool.activeServerIds())
    }

    @Test
    fun deadPooledSessionIsReplacedOnNextAcquire() = runTest {
        val created = mutableListOf<FakeSshSession>()
        val client = object : SshClient {
            override suspend fun connect(config: SshConnectConfig): SshSession =
                FakeSshSession(config.serverId).also { created.add(it) }
        }
        val pool = ServiceLeasePool(client)

        val lease1 = pool.acquire(configFor("srv-dead"))
        created[0].alive = false

        val lease2 = pool.acquire(configFor("srv-dead"))
        assertEquals(2, created.size)
        assertSame(created[1], lease2.session)
        assertEquals(1, created[0].closeCount.get())

        lease1.close()
        assertEquals(1, pool.activeRefCount("srv-dead"))
        lease2.close()
        assertEquals(0, pool.activeRefCount("srv-dead"))
    }
}
