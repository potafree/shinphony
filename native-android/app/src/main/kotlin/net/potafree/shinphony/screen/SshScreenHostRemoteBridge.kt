package net.potafree.shinphony.screen

import java.io.Closeable
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import net.potafree.shinphony.core.connect.ServiceLease
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.core.store.ServerPlatformStore
import net.potafree.shinphony.feature.screen.bridge.ScreenExecOutput
import net.potafree.shinphony.feature.screen.bridge.ScreenHostRemoteBridge
import net.potafree.shinphony.feature.screen.bridge.ScreenTcpChannel

/**
 * Concrete `:app` bridge implementing [ScreenHostRemoteBridge] over [ServiceLease] ([SshSession])
 * and [ServerPlatformStore].
 *
 * - Reuses the server's leased [SshSession] across Hook CLI exec and loopback TCP port-forwarding.
 * - Uses blocking reads (`timeoutMs = -1L`) on direct-tcpip channels (0 idle wakeups).
 * - Synchronizes host OS platform dynamically with [ServerPlatformStore] on both success and error paths
 *   (including Windows cmd.exe / PowerShell self-healing).
 */
class SshScreenHostRemoteBridge(
    private val serverId: String,
    private val remoteHost: String,
    private val platformStore: ServerPlatformStore,
    private val scope: CoroutineScope,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    initialPlatform: ScreenHostPlatform = ScreenHostPlatform.UNKNOWN,
    private val hasJumpChain: Boolean = false,
    private val leaseAcquirer: suspend () -> ServiceLease,
) : ScreenHostRemoteBridge, Closeable {

    private val leaseMutex = Mutex()
    private val stateLock = Any()
    private var isClosed: Boolean = false
    private var activeLease: ServiceLease? = null

    @Volatile
    private var cachedPlatform: ScreenHostPlatform = initialPlatform

    private val platformObserverJob: Job = scope.launch(start = CoroutineStart.UNDISPATCHED) {
        platformStore.observeAll().collect { map ->
            val stored = map[serverId]
            if (stored != null && stored != ServerPlatform.UNKNOWN) {
                cachedPlatform = ScreenHostPlatform.fromServerPlatform(stored)
            }
        }
    }

    override suspend fun exec(
        command: String,
        stdin: ByteArray?,
        timeoutMs: Long,
    ): ScreenExecOutput {
        refreshStoredPlatform()
        val session = acquireSession()
        val result = session.exec(command = command, stdin = stdin, timeoutMs = timeoutMs)
        val stdoutText = result.stdoutText
        val stderrText = result.stderrText
        if (!command.contains("-EncodedCommand ") && isWindowsShellError(stderrText)) {
            recordPlatform(ScreenHostPlatform.WINDOWS)
        }
        return ScreenExecOutput(
            stdout = stdoutText,
            stderr = stderrText,
            exitCode = result.exitCode,
        )
    }

    override suspend fun openLoopbackTcp(port: Int): ScreenTcpChannel {
        val session = acquireSession()
        val directChannel = session.openDirectTcpIp("127.0.0.1", port)
        return SshDirectTcpScreenChannel(directChannel)
    }

    override fun currentPlatform(): ScreenHostPlatform = cachedPlatform

    override fun recordPlatform(platform: ScreenHostPlatform) {
        if (platform == ScreenHostPlatform.UNKNOWN) return
        cachedPlatform = platform
        val mapped = platform.toServerPlatform()
        scope.launch(ioDispatcher, start = CoroutineStart.UNDISPATCHED) {
            runCatching { platformStore.record(serverId, mapped) }
        }
    }

    override fun remoteHostAddress(): String = remoteHost.trim().ifBlank { "127.0.0.1" }

    override fun shouldSkipUdpFastPath(): Boolean = hasJumpChain || isLoopbackHost(remoteHost)

    override fun close() {
        val leaseToClose: ServiceLease? = synchronized(stateLock) {
            if (isClosed) return
            isClosed = true
            val current = activeLease
            activeLease = null
            current
        }
        platformObserverJob.cancel()
        runCatching { leaseToClose?.close() }
    }

    private suspend fun refreshStoredPlatform() {
        val stored = runCatching { platformStore.read(serverId) }.getOrNull()
        if (stored != null && stored != ServerPlatform.UNKNOWN) {
            cachedPlatform = ScreenHostPlatform.fromServerPlatform(stored)
        }
    }

    private suspend fun acquireSession(): SshSession = leaseMutex.withLock {
        val staleToClose: ServiceLease? = synchronized(stateLock) {
            if (isClosed) throw CancellationException("Remote screen SSH bridge is closed")
            val existing = activeLease
            if (existing != null && !existing.isReleased && existing.session.isAlive) {
                return@withLock existing.session
            }
            activeLease = null
            existing
        }
        runCatching { staleToClose?.close() }

        val fresh = leaseAcquirer()
        val accepted = synchronized(stateLock) {
            if (isClosed) {
                false
            } else {
                activeLease = fresh
                true
            }
        }
        if (!accepted) {
            runCatching { fresh.close() }
            throw CancellationException("Remote screen SSH bridge is closed")
        }
        fresh.session
    }

    companion object {
        private fun isLoopbackHost(rawHost: String): Boolean {
            val trimmed = rawHost.trim().lowercase()
            if (trimmed.isEmpty()) return true
            val unwrapped = if (trimmed.length >= 2 && trimmed.startsWith('[') && trimmed.endsWith(']')) {
                trimmed.substring(1, trimmed.length - 1).trim()
            } else {
                trimmed
            }
            return unwrapped == "localhost" ||
                unwrapped == "::1" ||
                unwrapped == "0:0:0:0:0:0:0:1" ||
                unwrapped.startsWith("127.")
        }

        private fun ScreenHostPlatform.toServerPlatform(): ServerPlatform = when (this) {
            ScreenHostPlatform.MACOS -> ServerPlatform.DARWIN
            ScreenHostPlatform.LINUX -> ServerPlatform.LINUX
            ScreenHostPlatform.WINDOWS -> ServerPlatform.WINDOWS
            ScreenHostPlatform.UNKNOWN -> ServerPlatform.UNKNOWN
        }

        private fun isWindowsShellError(stderr: String): Boolean {
            if (stderr.isBlank()) return false
            val lower = stderr.lowercase()
            return lower.contains("is not recognized as an internal or external command") ||
                lower.contains("is not recognized as the name of a cmdlet") ||
                lower.contains("the syntax of the command is incorrect")
        }
    }
}

private class SshDirectTcpScreenChannel(
    private val channel: SshDirectTcpIpChannel,
) : ScreenTcpChannel {
    private val closed = AtomicBoolean(false)

    override suspend fun read(buffer: ByteArray): Int {
        if (closed.get() || buffer.isEmpty()) return -1
        val chunk = try {
            channel.read(maxBytes = buffer.size, timeoutMs = BLOCKING_READ_TIMEOUT_MS)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            return -1
        }
        if (chunk.isEmpty()) return -1
        val count = minOf(chunk.size, buffer.size)
        chunk.copyInto(buffer, destinationOffset = 0, startIndex = 0, endIndex = count)
        return count
    }

    override suspend fun write(data: ByteArray) {
        if (data.isEmpty()) return
        if (closed.get()) throw IOException("Screen TCP channel is closed")
        var offset = 0
        while (offset < data.size) {
            val slice = if (offset == 0) data else data.copyOfRange(offset, data.size)
            val written = channel.write(slice)
            if (written <= 0) {
                throw IOException("Direct-tcpip channel accepted 0 bytes")
            }
            offset += written
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        runCatching { channel.close() }
    }

    companion object {
        private const val BLOCKING_READ_TIMEOUT_MS: Long = -1L
    }
}
