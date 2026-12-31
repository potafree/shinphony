package net.potafree.shinphony.core.git

import kotlinx.coroutines.CancellationException
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.models.server.ServerPlatform

enum class RemoteGitShell {
    POSIX,
    WINDOWS,
    ;

    companion object {
        fun fromPlatform(platform: ServerPlatform?): RemoteGitShell? = when (platform) {
            ServerPlatform.WINDOWS -> WINDOWS
            ServerPlatform.DARWIN, ServerPlatform.LINUX -> POSIX
            ServerPlatform.UNKNOWN, null -> null
        }
    }
}

data class GitCommandResult(
    val exitCode: Int,
    val stdout: String,
    val stderr: String,
)

sealed class GitChannelException(
    message: String,
    cause: Throwable? = null,
) : Exception(message, cause) {
    class OpenFailed(message: String, cause: Throwable? = null) : GitChannelException(message, cause)
    class ChannelDied(message: String, cause: Throwable? = null) : GitChannelException(message, cause)
    class CommandFailed(
        val exitCode: Int,
        val stdout: String,
        val stderr: String,
    ) : GitChannelException(
        stderr.trim().ifEmpty { stdout.trim().ifEmpty { "remote command failed with exit code $exitCode" } },
    )

    class Timeout(message: String, cause: Throwable? = null) : GitChannelException(message, cause)
    class Transport(message: String, cause: Throwable? = null) : GitChannelException(message, cause)
}

interface GitCommandChannel {
    suspend fun run(command: String, timeoutMs: Long? = null): GitCommandResult
}

/**
 * Port of iOS PR #1055 `M5PlatformGitChannel`:
 * chooses persistent POSIX shell vs direct one-shot exec by host platform,
 * and latches `persistentShellUnavailable = true` (synchronized) when an unknown
 * host fails to open `/bin/sh` or drops the persistent shell or hits localized
 * `cmd.exe` single-quote errors — never retrying timeouts.
 */
class PlatformGitChannel(
    private val persistent: GitCommandChannel? = null,
    private val knownPlatform: suspend () -> ServerPlatform? = { null },
    private val direct: suspend (command: String, timeoutMs: Long?) -> SshExecResult,
) : GitCommandChannel {
    constructor(
        session: SshSession,
        persistent: GitCommandChannel? = null,
        knownPlatform: suspend () -> ServerPlatform? = { null },
    ) : this(
        persistent = persistent,
        knownPlatform = knownPlatform,
        direct = { command, timeoutMs ->
            session.exec(command, timeoutMs = timeoutMs ?: SshSession.DEFAULT_EXEC_TIMEOUT_MS)
        },
    )

    private val lock = Any()
    private var persistentShellUnavailable = false

    suspend fun effectiveShell(): RemoteGitShell? {
        RemoteGitShell.fromPlatform(knownPlatform())?.let { return it }
        return synchronized(lock) {
            if (persistentShellUnavailable) RemoteGitShell.WINDOWS else null
        }
    }

    fun latchWindowsShell() {
        synchronized(lock) {
            persistentShellUnavailable = true
        }
    }

    val isPersistentShellUnavailable: Boolean
        get() = synchronized(lock) { persistentShellUnavailable }

    override suspend fun run(command: String, timeoutMs: Long?): GitCommandResult {
        val known = effectiveShell()
        if (known != RemoteGitShell.WINDOWS && persistent != null) {
            try {
                return persistent.run(command, timeoutMs)
            } catch (e: CancellationException) {
                throw e
            } catch (failure: GitChannelException) {
                if (known != null) throw failure
                when (failure) {
                    is GitChannelException.OpenFailed,
                    is GitChannelException.ChannelDied,
                    -> latchWindowsShell()
                    else -> throw failure
                }
            }
        }
        val result = direct(command, timeoutMs)
        if (result.exitCode != 0) {
            throw GitChannelException.CommandFailed(
                exitCode = result.exitCode,
                stdout = result.stdoutText,
                stderr = result.stderrText,
            )
        }
        return GitCommandResult(
            exitCode = result.exitCode,
            stdout = result.stdoutText,
            stderr = result.stderrText,
        )
    }
}
