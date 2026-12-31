package net.potafree.shinphony.core.git

import java.util.Locale
import kotlinx.coroutines.CancellationException

sealed class GitCommandException(
    override val message: String,
    cause: Throwable? = null,
) : Exception(message, cause) {
    class Failed(
        val exitCode: Int,
        val stdout: String,
        val stderr: String,
    ) : GitCommandException(
        stderr.trim().ifEmpty { stdout.trim().ifEmpty { "remote git command failed" } },
    )

    class Remote(
        message: String,
        cause: Throwable? = null,
    ) : GitCommandException(message, cause)
}

/**
 * POSIX + Windows Git client over a shared [PlatformGitChannel].
 * Implements iOS PR #1055 fallback rules:
 * - Known platform runs only its own shell form.
 * - Unknown platform runs POSIX first; falls back to PowerShell ONLY when POSIX
 *   failed as a shell (missing `/bin/sh`, latched `persistentShellUnavailable`,
 *   or localized `cmd.exe` single-quote / syntax failure) and NEVER after git
 *   returned its own error or after a timeout.
 * - Once Windows fallback succeeds, latches `PlatformGitChannel` so subsequent
 *   verbs go straight to Windows with 0 wasted POSIX attempts.
 */
class GitClient(
    private val channel: PlatformGitChannel,
    private val defaultTimeoutMs: Long? = null,
) {
    suspend fun status(root: String): GitStatusSummary {
        val output = run(
            root = root,
            posix = GitCommands.status(root),
            windows = GitCommands.windowsStatus(root),
            timeoutMs = defaultTimeoutMs,
        )
        return GitStatusParser.parsePorcelainV1BranchZ(output)
    }

    suspend fun diffRaw(root: String, path: String? = null): String =
        run(
            root = root,
            posix = GitCommands.diff(root, path),
            windows = GitCommands.windowsDiff(root, path),
            timeoutMs = defaultTimeoutMs,
        )

    suspend fun diff(root: String, path: String? = null): GitDiffDocument =
        GitDiffParser.parse(diffRaw(root, path))

    suspend fun branches(root: String): List<GitBranch> {
        val output = run(
            root = root,
            posix = GitCommands.branches(root),
            windows = GitCommands.windowsBranches(root),
            timeoutMs = defaultTimeoutMs,
        )
        return GitStatusParser.parseBranches(output)
    }

    suspend fun currentBranch(root: String): String =
        run(
            root = root,
            posix = GitCommands.remoteVerb(root, "rev-parse --abbrev-ref HEAD"),
            windows = GitCommands.windowsRemoteVerb(root, "rev-parse --abbrev-ref HEAD"),
            timeoutMs = defaultTimeoutMs,
        ).trim()

    suspend fun fetch(root: String): String =
        run(
            root = root,
            posix = GitCommands.remoteVerb(root, "fetch"),
            windows = GitCommands.windowsRemoteVerb(root, "fetch"),
            timeoutMs = REMOTE_TIMEOUT_MS,
        )

    suspend fun pull(root: String): String =
        run(
            root = root,
            posix = GitCommands.remoteVerb(root, "pull --ff-only"),
            windows = GitCommands.windowsRemoteVerb(root, "pull --ff-only"),
            timeoutMs = REMOTE_TIMEOUT_MS,
        )

    suspend fun push(root: String): String =
        run(
            root = root,
            posix = GitCommands.remoteVerb(root, "push"),
            windows = GitCommands.windowsRemoteVerb(root, "push"),
            timeoutMs = REMOTE_TIMEOUT_MS,
        )

    suspend fun recentCommits(root: String, limit: Int = 50, skip: Int = 0): List<GitCommit> {
        val output = run(
            root = root,
            posix = GitCommands.recentCommits(root, limit = limit, skip = skip),
            windows = GitCommands.windowsRecentCommits(root, limit = limit, skip = skip),
            timeoutMs = defaultTimeoutMs,
        )
        return GitLogParser.parse(output)
    }

    suspend fun showCommit(root: String, hash: String): String =
        run(
            root = root,
            posix = GitCommands.showCommit(root, hash),
            windows = GitCommands.windowsShowCommit(root, hash),
            timeoutMs = defaultTimeoutMs,
        )

    suspend fun stage(root: String, path: String) {
        run(
            root = root,
            posix = GitCommands.stage(root, path),
            windows = GitCommands.windowsStage(root, path),
            timeoutMs = defaultTimeoutMs,
        )
    }

    suspend fun unstage(root: String, path: String) {
        run(
            root = root,
            posix = GitCommands.unstage(root, path),
            windows = GitCommands.windowsUnstage(root, path),
            timeoutMs = defaultTimeoutMs,
        )
    }

    private suspend fun run(
        root: String,
        posix: String,
        windows: String,
        timeoutMs: Long?,
    ): String {
        return when (channel.effectiveShell()) {
            RemoteGitShell.WINDOWS -> {
                try {
                    channel.run(windows, timeoutMs).stdout
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    throw reported(e)
                }
            }
            RemoteGitShell.POSIX -> {
                try {
                    channel.run(posix, timeoutMs).stdout
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    throw reported(e)
                }
            }
            null -> {
                try {
                    channel.run(posix, timeoutMs).stdout
                } catch (e: CancellationException) {
                    throw e
                } catch (posixError: Throwable) {
                    // Never retry timeouts or transport errors in the other shell.
                    if (posixError !is GitChannelException.CommandFailed) {
                        throw reported(posixError)
                    }
                    val effectiveAfter = channel.effectiveShell()
                    val shouldFallback = isShellFailure(posixError, root) || effectiveAfter == RemoteGitShell.WINDOWS
                    if (!shouldFallback) {
                        throw reported(posixError)
                    }
                    try {
                        val output = channel.run(windows, timeoutMs).stdout
                        channel.latchWindowsShell()
                        output
                    } catch (e: CancellationException) {
                        throw e
                    } catch (windowsError: Throwable) {
                        throw reported(windowsError)
                    }
                }
            }
        }
    }

    companion object {
        const val REMOTE_TIMEOUT_MS: Long = 120_000L

        private val SHELL_FAILURE_MARKERS = listOf(
            // English POSIX / cmd.exe / PowerShell
            "is not recognized as",
            "is not a valid statement separator",
            "syntax error",
            "unexpected token",
            "the filename, directory name, or volume label syntax is incorrect",
            "the system cannot find the path specified",
            "the system cannot find the file specified",
            "/bin/sh",
            // German cmd.exe
            "die syntax für den dateinamen",
            "das system kann den angegebenen pfad nicht finden",
            "wird nicht als interner oder externer befehl",
            // Simplified Chinese cmd.exe
            "文件名、目录名或卷标语法不正确",
            "系统找不到指定的路径",
            "不是内部或外部命令",
            // Traditional Chinese cmd.exe
            "檔案名稱、目錄名稱或磁碟區標籤語法錯誤",
            "系統找不到指定的路徑",
            // Japanese cmd.exe
            "ファイル名、ディレクトリ名、またはボリューム ラベルの構文が間違っています",
            "指定されたパスが見つかりません",
            "内部コマンドまたは外部コマンド",
            // Korean cmd.exe
            "파일 이름, 디렉터리 이름 또는 볼륨 레이블 구문이 잘못되었습니다",
            "지정된 경로를 찾을 수 없습니다",
            "내부 또는 외부 명령",
            // French cmd.exe
            "la syntaxe du nom de fichier",
            "le chemin d'accès spécifié est introuvable",
            "n'est pas reconnu en tant que commande",
            // Spanish cmd.exe
            "el nombre de archivo, el nombre de directorio o la sintaxis",
            "el sistema no puede encontrar la ruta especificada",
            "no se reconoce como un comando interno o externo",
        )

        private val GIT_OUTPUT_MARKERS = listOf(
            "fatal:",
            "error:",
            "usage: git",
            "! [rejected]",
            "hint:",
        )

        fun isShellFailure(error: GitChannelException.CommandFailed, root: String = ""): Boolean {
            if (error.exitCode == 127 || error.exitCode == 9009) return true
            val combined = "${error.stderr}\n${error.stdout}".lowercase(Locale.ROOT)
            if (SHELL_FAILURE_MARKERS.any { combined.contains(it) }) return true
            // Windows drive path under unknown cmd.exe locale where git itself never ran
            if (error.exitCode == 1 && looksLikeWindowsDrivePath(root) && GIT_OUTPUT_MARKERS.none { combined.contains(it) }) {
                return true
            }
            return false
        }

        private fun looksLikeWindowsDrivePath(path: String): Boolean =
            path.length >= 2 &&
                ((path[0] in 'A'..'Z') || (path[0] in 'a'..'z')) &&
                path[1] == ':'

        private fun reported(error: Throwable): GitCommandException = when (error) {
            is GitCommandException -> error
            is GitChannelException.CommandFailed -> GitCommandException.Failed(
                exitCode = error.exitCode,
                stdout = error.stdout,
                stderr = error.stderr,
            )
            is GitChannelException.Timeout -> GitCommandException.Remote(error.message ?: "remote git timed out", error)
            else -> GitCommandException.Remote(error.message ?: error.javaClass.simpleName, error)
        }
    }
}
