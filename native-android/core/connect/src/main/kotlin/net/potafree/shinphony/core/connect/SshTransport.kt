package net.potafree.shinphony.core.connect

interface SshShellChannel : AutoCloseable {
    suspend fun read(maxBytes: Int = DEFAULT_READ_BYTES, timeoutMs: Long = DEFAULT_READ_TIMEOUT_MS): ByteArray
    suspend fun write(data: ByteArray): Int
    suspend fun resize(cols: Int, rows: Int)
    suspend fun sendEof()
    val isEof: Boolean
    override fun close()

    companion object {
        const val DEFAULT_READ_BYTES: Int = 16_384
        const val DEFAULT_READ_TIMEOUT_MS: Long = 100L
    }
}

interface SshDirectTcpIpChannel : AutoCloseable {
    suspend fun read(maxBytes: Int = DEFAULT_READ_BYTES, timeoutMs: Long = DEFAULT_READ_TIMEOUT_MS): ByteArray
    suspend fun write(data: ByteArray): Int
    override fun close()

    companion object {
        const val DEFAULT_READ_BYTES: Int = 16_384
        const val DEFAULT_READ_TIMEOUT_MS: Long = 100L
    }
}

enum class SshSftpOpenMode {
    READ,
    WRITE_TRUNCATE,
}

interface SshSftpFileHandle : AutoCloseable {
    /** Reads up to [maxBytes] from the remote file; returns an empty array at EOF. */
    suspend fun readChunk(maxBytes: Int = DEFAULT_CHUNK_BYTES): ByteArray

    /** Writes [length] bytes starting at [offset] from [data] to the remote file. */
    suspend fun writeChunk(data: ByteArray, offset: Int = 0, length: Int = data.size)

    override fun close()

    companion object {
        const val DEFAULT_CHUNK_BYTES: Int = 128 * 1024
        const val MAX_CHUNK_BYTES: Int = 256 * 1024
    }
}

interface SshSftpClient : AutoCloseable {
    suspend fun stat(path: String): SshSftpEntry
    suspend fun listDir(path: String): List<SshSftpEntry>
    suspend fun readFile(path: String): ByteArray
    suspend fun writeFile(path: String, data: ByteArray, mode: Int = DEFAULT_FILE_MODE)
    suspend fun mkdir(path: String, mode: Int = DEFAULT_DIR_MODE)
    suspend fun remove(path: String)

    /**
     * Atomically renames [oldPath] over [newPath] (POSIX overwrite semantics).
     * Concrete transports (e.g. `Libssh2SftpClient`) override this with native `libssh2_sftp_rename_ex`.
     */
    suspend fun rename(oldPath: String, newPath: String) {
        val bytes = readFile(oldPath)
        val permissions = runCatching { stat(oldPath).permissions and 0x1FF }
            .getOrDefault(DEFAULT_FILE_MODE)
            .let { if (it == 0) DEFAULT_FILE_MODE else it }
        writeFile(newPath, bytes, permissions)
        runCatching { remove(oldPath) }
    }

    /**
     * Opens a streaming file handle for chunked SFTP read/write with per-chunk deadlines.
     * Concrete transports (e.g. `Libssh2SftpClient`) override this with native streaming handles.
     */
    suspend fun openFile(
        path: String,
        mode: SshSftpOpenMode,
        permissions: Int = DEFAULT_FILE_MODE,
    ): SshSftpFileHandle = when (mode) {
        SshSftpOpenMode.READ -> {
            val all = readFile(path)
            object : SshSftpFileHandle {
                private var offset = 0
                override suspend fun readChunk(maxBytes: Int): ByteArray {
                    if (offset >= all.size) return ByteArray(0)
                    val len = minOf(maxBytes.coerceAtLeast(1), all.size - offset)
                    val out = all.copyOfRange(offset, offset + len)
                    offset += len
                    return out
                }

                override suspend fun writeChunk(data: ByteArray, offset: Int, length: Int) {
                    throw UnsupportedOperationException("Handle opened for READ")
                }

                override fun close() = Unit
            }
        }
        SshSftpOpenMode.WRITE_TRUNCATE -> {
            val buffer = java.io.ByteArrayOutputStream()
            object : SshSftpFileHandle {
                private var closed = false
                override suspend fun readChunk(maxBytes: Int): ByteArray =
                    throw UnsupportedOperationException("Handle opened for WRITE_TRUNCATE")

                override suspend fun writeChunk(data: ByteArray, offset: Int, length: Int) {
                    if (length > 0) buffer.write(data, offset, length)
                }

                override fun close() {
                    if (!closed) {
                        closed = true
                        kotlinx.coroutines.runBlocking {
                            writeFile(path, buffer.toByteArray(), permissions)
                        }
                    }
                }
            }
        }
    }

    override fun close()

    companion object {
        const val DEFAULT_FILE_MODE: Int = 0b110_100_100 // 0644
        const val DEFAULT_DIR_MODE: Int = 0b111_101_101 // 0755
    }
}

interface SshSession : AutoCloseable {
    val serverId: String
    val isAlive: Boolean
    suspend fun exec(
        command: String,
        stdin: ByteArray? = null,
        timeoutMs: Long = DEFAULT_EXEC_TIMEOUT_MS,
    ): SshExecResult

    suspend fun openShell(
        cols: Int = 80,
        rows: Int = 24,
        term: String = "xterm-256color",
    ): SshShellChannel

    suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel
    suspend fun openSftp(): SshSftpClient
    override fun close()

    companion object {
        const val DEFAULT_EXEC_TIMEOUT_MS: Long = 30_000L
    }
}

interface SshClient {
    suspend fun connect(config: SshConnectConfig): SshSession
}
