package net.potafree.shinphony.core.git

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.kit.AppClock

sealed class HostMonitorException(
    message: String,
    cause: Throwable? = null,
) : Exception(message, cause) {
    class Transport(message: String, cause: Throwable? = null) : HostMonitorException(message, cause)
    class InvalidResponse(message: String = "Host monitor probe returned no __SHINMON_V1__ marker") :
        HostMonitorException(message)
}

/**
 * Event-driven, on-demand Host Monitor collector over `SshSession.exec`
 * (10s timeout, zero background polling loops). Remembers the shell that
 * answered and fires [onPlatformDetected] to self-heal cached server platforms.
 */
class HostMonitorCollector(
    private val knownPlatform: suspend () -> ServerPlatform? = { null },
    private val clock: AppClock = AppClock.System,
    private val timeoutMs: Long = DEFAULT_TIMEOUT_MS,
    private val onPlatformDetected: (suspend (ServerPlatform) -> Unit)? = null,
    private val exec: suspend (command: String, timeoutMs: Long) -> SshExecResult,
) {
    constructor(
        session: SshSession,
        knownPlatform: suspend () -> ServerPlatform? = { null },
        clock: AppClock = AppClock.System,
        timeoutMs: Long = DEFAULT_TIMEOUT_MS,
        onPlatformDetected: (suspend (ServerPlatform) -> Unit)? = null,
    ) : this(
        knownPlatform = knownPlatform,
        clock = clock,
        timeoutMs = timeoutMs,
        onPlatformDetected = onPlatformDetected,
        exec = { command, limit -> session.exec(command, timeoutMs = limit) },
    )

    private val lock = Any()
    private val refreshMutex = Mutex()
    private var detectedShell: RemoteGitShell? = null
    private val deltaEngine = HostMonitorDeltaEngine()

    val rememberedShell: RemoteGitShell?
        get() = synchronized(lock) { detectedShell }

    fun resetDeltas() {
        deltaEngine.reset()
    }

    suspend fun collectRawSample(): HostMonitorRawSample {
        val preferred = synchronized(lock) { detectedShell } ?: RemoteGitShell.fromPlatform(knownPlatform())
        val order = if (preferred == RemoteGitShell.WINDOWS) {
            listOf(RemoteGitShell.WINDOWS, RemoteGitShell.POSIX)
        } else {
            listOf(RemoteGitShell.POSIX, RemoteGitShell.WINDOWS)
        }
        for (candidate in order) {
            val command = if (candidate == RemoteGitShell.WINDOWS) {
                HostMonitorProbe.windowsCommand
            } else {
                HostMonitorProbe.posixCommand
            }
            val result = try {
                exec(command, timeoutMs)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                throw HostMonitorException.Transport(e.message ?: "Host monitor exec failed", e)
            }
            val receivedAtSeconds = clock.nowMillis().toDouble() / 1000.0
            val sample = HostMonitorParser.parse(result.stdoutText, receivedAtSeconds)
            if (sample != null) {
                synchronized(lock) { detectedShell = candidate }
                onPlatformDetected?.invoke(sample.platform.toServerPlatform())
                return sample
            }
        }
        throw HostMonitorException.InvalidResponse()
    }

    suspend fun refresh(): HostMonitorSnapshot = refreshMutex.withLock {
        deltaEngine.ingest(collectRawSample())
    }

    companion object {
        const val DEFAULT_TIMEOUT_MS: Long = 10_000L
    }
}
