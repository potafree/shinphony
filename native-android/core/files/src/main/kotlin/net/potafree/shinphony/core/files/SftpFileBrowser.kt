package net.potafree.shinphony.core.files

import java.security.SecureRandom
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshSftpFileHandle
import net.potafree.shinphony.core.connect.SshSftpOpenMode

sealed class SftpBrowserException(
    message: String,
    cause: Throwable? = null,
) : Exception(message, cause) {
    class FileTooLarge(
        val path: String,
        val actualBytes: Long,
        val maxBytes: Long,
    ) : SftpBrowserException(
        "File '$path' is $actualBytes bytes, exceeding limit of $maxBytes bytes",
    )

    class NotRegularFile(
        val path: String,
    ) : SftpBrowserException("Path '$path' is not a regular file")
}

class SftpFileBrowser(
    private val sftp: SshSftpClient,
) {
    suspend fun listDirectory(
        path: String,
        includeHidden: Boolean = false,
    ): List<RemoteFileEntry> {
        val normalized = RemotePath.normalize(path)
        coroutineContext.ensureActive()
        val raw = sftp.listDir(normalized)
        val mapped = raw.asSequence()
            .filter { EntryName.isValid(it.name) }
            .filter { includeHidden || !it.name.startsWith(".") }
            .map { entry -> toRemoteFileEntry(entry, RemotePath.joinChild(normalized, entry.name)) }
            .toList()
        return RemoteFileEntry.sortFoldersFirst(mapped)
    }

    suspend fun stat(path: String): RemoteFileEntry {
        val normalized = RemotePath.normalize(path)
        coroutineContext.ensureActive()
        val entry = sftp.stat(normalized)
        return toRemoteFileEntry(entry, normalized)
    }

    suspend fun readFileBounded(
        path: String,
        maxBytes: Long = DEFAULT_PREVIEW_MAX_BYTES,
    ): ByteArray {
        require(maxBytes >= 0L) { "maxBytes must be non-negative" }
        val normalized = RemotePath.normalize(path)
        coroutineContext.ensureActive()
        val meta = sftp.stat(normalized)
        if (meta.isDirectory) {
            throw SftpBrowserException.NotRegularFile(normalized)
        }
        if (meta.size > maxBytes) {
            throw SftpBrowserException.FileTooLarge(normalized, meta.size, maxBytes)
        }
        coroutineContext.ensureActive()
        val data = sftp.readFile(normalized)
        if (data.size.toLong() > maxBytes) {
            throw SftpBrowserException.FileTooLarge(normalized, data.size.toLong(), maxBytes)
        }
        return data
    }

    suspend fun readTextPreview(
        path: String,
        maxBytes: Long = DEFAULT_PREVIEW_MAX_BYTES,
    ): String = readFileBounded(path, maxBytes).toString(Charsets.UTF_8)

    suspend fun createDirectory(
        parentPath: String,
        name: String,
        mode: Int = SshSftpClient.DEFAULT_DIR_MODE,
    ): RemoteFileEntry {
        val validName = EntryName.validate(name)
        val fullPath = RemotePath.join(parentPath, validName)
        coroutineContext.ensureActive()
        sftp.mkdir(fullPath, mode)
        return stat(fullPath)
    }

    suspend fun createFile(
        parentPath: String,
        name: String,
        initialContent: String = "",
        mode: Int = SshSftpClient.DEFAULT_FILE_MODE,
    ): RemoteFileEntry {
        val validName = EntryName.validate(name)
        val fullPath = RemotePath.join(parentPath, validName)
        saveTextFile(
            remotePath = fullPath,
            content = initialContent,
            preserveLineEnding = null,
            mode = mode,
        )
        return stat(fullPath)
    }

    suspend fun saveTextFile(
        remotePath: String,
        content: String,
        preserveLineEnding: String? = null,
        mode: Int = SshSftpClient.DEFAULT_FILE_MODE,
        onProgress: (TransferProgress) -> Unit = {},
    ) {
        val normalized = RemotePath.normalize(remotePath)
        if (RemotePath.isRootPath(normalized)) {
            throw RemotePathException(
                reason = RemotePathErrorReason.PROTECTED_ROOT,
                offendingPath = normalized,
                message = "Cannot save directly to root path '$normalized'",
            )
        }
        val parentDir = RemotePath.parent(normalized)
        val baseName = RemotePath.basename(normalized).ifEmpty {
            throw RemotePathException(
                reason = RemotePathErrorReason.PROTECTED_ROOT,
                offendingPath = normalized,
                message = "Invalid target filename '$normalized'",
            )
        }
        val normalizedContent = if (preserveLineEnding != null) {
            FilePreviewClassifier.normalizeLineEndings(content, preserveLineEnding)
        } else {
            content
        }
        val bytes = normalizedContent.toByteArray(Charsets.UTF_8)
        coroutineContext.ensureActive()

        val effectiveMode = runCatching {
            val existing = sftp.stat(normalized)
            if (existing.isDirectory) {
                throw SftpBrowserException.NotRegularFile(normalized)
            }
            val perms = existing.permissions and 0x1FF
            if (perms != 0) perms else mode
        }.getOrElse { err ->
            if (err is SftpBrowserException) throw err
            mode
        }

        val tempName = ".${baseName}.shinphony-${randomTempToken()}.tmp"
        val tempPath = RemotePath.joinChild(parentDir, tempName)

        var offset = 0
        try {
            uploadStream(
                remotePath = tempPath,
                totalBytes = bytes.size.toLong(),
                readChunk = { buffer ->
                    if (offset >= bytes.size) {
                        -1
                    } else {
                        val count = minOf(buffer.size, bytes.size - offset)
                        System.arraycopy(bytes, offset, buffer, 0, count)
                        offset += count
                        count
                    }
                },
                mode = effectiveMode,
                onProgress = onProgress,
            )
            withContext(NonCancellable) {
                sftp.rename(tempPath, normalized)
            }
        } catch (t: Throwable) {
            withContext(NonCancellable) {
                runCatching { sftp.remove(tempPath) }
            }
            throw t
        }
    }

    suspend fun deleteFileOrDir(path: String) {
        val normalized = RemotePath.normalize(path)
        if (RemotePath.isRootPath(normalized)) {
            throw RemotePathException(
                reason = RemotePathErrorReason.PROTECTED_ROOT,
                offendingPath = normalized,
                message = "Refusing to delete root path '$normalized'",
            )
        }
        coroutineContext.ensureActive()
        sftp.remove(normalized)
    }

    suspend fun uploadStream(
        remotePath: String,
        totalBytes: Long,
        readChunk: suspend (ByteArray) -> Int,
        mode: Int = SshSftpClient.DEFAULT_FILE_MODE,
        chunkSize: Int = SshSftpFileHandle.DEFAULT_CHUNK_BYTES,
        onProgress: (TransferProgress) -> Unit = {},
    ) {
        require(chunkSize > 0) { "chunkSize must be positive" }
        val normalized = RemotePath.normalize(remotePath)
        coroutineContext.ensureActive()
        val expectedTotal = totalBytes.coerceAtLeast(0L)
        onProgress(TransferProgress(transferredBytes = 0L, totalBytes = expectedTotal))

        val handle = sftp.openFile(normalized, SshSftpOpenMode.WRITE_TRUNCATE, mode)
        var transferred = 0L
        var failed = false
        try {
            val buffer = ByteArray(chunkSize)
            while (true) {
                coroutineContext.ensureActive()
                val read = readChunk(buffer)
                if (read <= 0) break
                coroutineContext.ensureActive()
                handle.writeChunk(buffer, 0, read)
                transferred += read.toLong()
                onProgress(
                    TransferProgress(
                        transferredBytes = transferred,
                        totalBytes = maxOf(expectedTotal, transferred),
                    ),
                )
            }
            coroutineContext.ensureActive()
        } catch (t: Throwable) {
            failed = true
            throw t
        } finally {
            runCatching { handle.close() }
            if (failed) {
                runCatching { sftp.remove(normalized) }
            }
        }
    }

    suspend fun downloadStream(
        remotePath: String,
        writeChunk: suspend (ByteArray, Int, Int) -> Unit,
        maxBytes: Long? = null,
        chunkSize: Int = SshSftpFileHandle.DEFAULT_CHUNK_BYTES,
        onProgress: (TransferProgress) -> Unit = {},
    ): Long {
        require(chunkSize > 0) { "chunkSize must be positive" }
        val normalized = RemotePath.normalize(remotePath)
        coroutineContext.ensureActive()
        val meta = sftp.stat(normalized)
        if (meta.isDirectory) {
            throw SftpBrowserException.NotRegularFile(normalized)
        }
        if (maxBytes != null && meta.size > maxBytes) {
            throw SftpBrowserException.FileTooLarge(normalized, meta.size, maxBytes)
        }
        val expectedTotal = meta.size.coerceAtLeast(0L)
        onProgress(TransferProgress(transferredBytes = 0L, totalBytes = expectedTotal))

        val handle = sftp.openFile(normalized, SshSftpOpenMode.READ)
        var transferred = 0L
        try {
            while (true) {
                coroutineContext.ensureActive()
                val chunk = handle.readChunk(chunkSize)
                if (chunk.isEmpty()) break
                transferred += chunk.size.toLong()
                if (maxBytes != null && transferred > maxBytes) {
                    throw SftpBrowserException.FileTooLarge(normalized, transferred, maxBytes)
                }
                writeChunk(chunk, 0, chunk.size)
                onProgress(
                    TransferProgress(
                        transferredBytes = transferred,
                        totalBytes = maxOf(expectedTotal, transferred),
                    ),
                )
            }
            return transferred
        } finally {
            runCatching { handle.close() }
        }
    }

    suspend fun uploadBytes(
        remotePath: String,
        data: ByteArray,
        mode: Int = SshSftpClient.DEFAULT_FILE_MODE,
        onProgress: (TransferProgress) -> Unit = {},
    ) {
        val normalized = RemotePath.normalize(remotePath)
        coroutineContext.ensureActive()
        val total = data.size.toLong()
        onProgress(TransferProgress(transferredBytes = 0L, totalBytes = total))
        sftp.writeFile(normalized, data, mode)
        coroutineContext.ensureActive()
        onProgress(TransferProgress(transferredBytes = total, totalBytes = total))
    }

    suspend fun downloadBytes(
        remotePath: String,
        maxBytes: Long? = null,
        onProgress: (TransferProgress) -> Unit = {},
    ): ByteArray {
        val normalized = RemotePath.normalize(remotePath)
        coroutineContext.ensureActive()
        val meta = sftp.stat(normalized)
        if (meta.isDirectory) {
            throw SftpBrowserException.NotRegularFile(normalized)
        }
        if (maxBytes != null && meta.size > maxBytes) {
            throw SftpBrowserException.FileTooLarge(normalized, meta.size, maxBytes)
        }
        val expectedTotal = meta.size.coerceAtLeast(0L)
        onProgress(TransferProgress(transferredBytes = 0L, totalBytes = expectedTotal))
        coroutineContext.ensureActive()
        val bytes = sftp.readFile(normalized)
        if (maxBytes != null && bytes.size.toLong() > maxBytes) {
            throw SftpBrowserException.FileTooLarge(normalized, bytes.size.toLong(), maxBytes)
        }
        val actual = bytes.size.toLong()
        onProgress(TransferProgress(transferredBytes = actual, totalBytes = maxOf(expectedTotal, actual)))
        return bytes
    }

    private fun toRemoteFileEntry(entry: SshSftpEntry, fullPath: String): RemoteFileEntry =
        RemoteFileEntry(
            name = entry.name,
            path = fullPath,
            kind = if (entry.isDirectory) RemoteEntryKind.DIRECTORY else RemoteEntryKind.FILE,
            sizeBytes = entry.size,
            permissions = entry.permissions,
            modifiedEpochSeconds = entry.modifiedEpochSeconds,
        )

    companion object {
        const val DEFAULT_PREVIEW_MAX_BYTES: Long = 2L * 1024L * 1024L
        private val tempRandom = SecureRandom()

        private fun randomTempToken(): String {
            val bytes = ByteArray(8)
            tempRandom.nextBytes(bytes)
            val sb = StringBuilder(16)
            for (b in bytes) {
                sb.append("%02x".format(b.toInt() and 0xFF))
            }
            return sb.toString()
        }
    }
}
