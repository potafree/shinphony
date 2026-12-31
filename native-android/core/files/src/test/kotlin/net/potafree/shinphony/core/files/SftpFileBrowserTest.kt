package net.potafree.shinphony.core.files

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshSftpFileHandle
import net.potafree.shinphony.core.connect.SshSftpOpenMode
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

private class FakeSshSftpClient : SshSftpClient {
    data class Node(
        val isDirectory: Boolean,
        var data: ByteArray = ByteArray(0),
        var reportedSize: Long? = null,
        var permissions: Int = if (isDirectory) 0b111_101_101 else 0b110_100_100,
        var modifiedEpochSeconds: Long = 1_800_000_000L,
    )

    val nodes = linkedMapOf<String, Node>("/" to Node(isDirectory = true))
    val readCalls = mutableListOf<String>()
    val writeCalls = mutableListOf<String>()
    val removeCalls = mutableListOf<String>()

    fun putDir(path: String) {
        nodes[path] = Node(isDirectory = true)
    }

    fun putFile(path: String, bytes: ByteArray, reportedSize: Long? = null, permissions: Int = 0b110_100_100) {
        nodes[path] = Node(
            isDirectory = false,
            data = bytes,
            reportedSize = reportedSize,
            permissions = permissions,
        )
    }

    override suspend fun stat(path: String): SshSftpEntry {
        val node = nodes[path] ?: throw SshException.IoError("ENOENT: $path")
        val name = RemotePath.basename(path).ifEmpty { "/" }
        return SshSftpEntry(
            name = name,
            size = node.reportedSize ?: node.data.size.toLong(),
            isDirectory = node.isDirectory,
            permissions = node.permissions,
            modifiedEpochSeconds = node.modifiedEpochSeconds,
        )
    }

    override suspend fun listDir(path: String): List<SshSftpEntry> {
        val dir = nodes[path] ?: throw SshException.IoError("ENOENT: $path")
        if (!dir.isDirectory) throw SshException.IoError("ENOTDIR: $path")
        val prefix = if (path == "/") "/" else "$path/"
        val directChildren = nodes.entries
            .filter { (key, _) ->
                key != path && key.startsWith(prefix) && !key.removePrefix(prefix).contains('/')
            }
            .map { (key, node) ->
                SshSftpEntry(
                    name = key.removePrefix(prefix),
                    size = node.reportedSize ?: node.data.size.toLong(),
                    isDirectory = node.isDirectory,
                    permissions = node.permissions,
                    modifiedEpochSeconds = node.modifiedEpochSeconds,
                )
            }
        return listOf(
            SshSftpEntry(".", 0, true, 0b111_101_101, 0),
            SshSftpEntry("..", 0, true, 0b111_101_101, 0),
        ) + directChildren
    }

    override suspend fun readFile(path: String): ByteArray {
        readCalls += path
        val node = nodes[path] ?: throw SshException.IoError("ENOENT: $path")
        if (node.isDirectory) throw SshException.IoError("EISDIR: $path")
        return node.data.copyOf()
    }

    override suspend fun writeFile(path: String, data: ByteArray, mode: Int) {
        writeCalls += path
        nodes[path] = Node(isDirectory = false, data = data.copyOf(), permissions = mode)
    }

    override suspend fun mkdir(path: String, mode: Int) {
        if (nodes.containsKey(path)) throw SshException.IoError("EEXIST: $path")
        nodes[path] = Node(isDirectory = true, permissions = mode)
    }

    override suspend fun remove(path: String) {
        removeCalls += path
        if (nodes.remove(path) == null) throw SshException.IoError("ENOENT: $path")
    }

    override fun close() = Unit
}

class SftpFileBrowserTest {
    @Test
    fun `listDirectory sorts folders first alphabetically and filters hidden files by default`() = runTest {
        val sftp = FakeSshSftpClient()
        sftp.putDir("/srv")
        sftp.putDir("/srv/zebra")
        sftp.putDir("/srv/Alpha")
        sftp.putDir("/srv/.git")
        sftp.putFile("/srv/notes.txt", "hello".toByteArray())
        sftp.putFile("/srv/README.md", "# Title".toByteArray())
        sftp.putFile("/srv/.env", "SECRET=1".toByteArray())

        val browser = SftpFileBrowser(sftp)
        val visible = browser.listDirectory("/srv/")
        assertEquals(listOf("Alpha", "zebra", "notes.txt", "README.md"), visible.map { it.name })
        assertTrue(visible[0].isDirectory)
        assertTrue(visible[3].isMarkdown)
        assertEquals("/srv/README.md", visible[3].path)
        assertEquals("0644", visible[3].formattedPermissions)

        val all = browser.listDirectory("/srv", includeHidden = true)
        assertEquals(listOf(".git", "Alpha", "zebra", ".env", "notes.txt", "README.md"), all.map { it.name })
    }

    @Test
    fun `readFileBounded rejects oversized files via stat before reading to avoid OOM`() = runTest {
        val sftp = FakeSshSftpClient()
        sftp.putDir("/srv")
        sftp.putFile("/srv/small.md", "# Hi".toByteArray())
        sftp.putFile(
            path = "/srv/huge.bin",
            bytes = ByteArray(16),
            reportedSize = SftpFileBrowser.DEFAULT_PREVIEW_MAX_BYTES + 1,
        )
        // Simulates a file whose size grew past limit between stat() and readFile()
        sftp.putFile(
            path = "/srv/racy.bin",
            bytes = ByteArray(2048),
            reportedSize = 512,
        )

        val browser = SftpFileBrowser(sftp)
        assertEquals("# Hi", browser.readTextPreview("/srv/small.md"))

        val oversized = assertThrows(SftpBrowserException.FileTooLarge::class.java) {
            kotlinx.coroutines.runBlocking { browser.readFileBounded("/srv/huge.bin") }
        }
        assertEquals("/srv/huge.bin", oversized.path)
        assertEquals(SftpFileBrowser.DEFAULT_PREVIEW_MAX_BYTES + 1, oversized.actualBytes)
        assertFalse(sftp.readCalls.contains("/srv/huge.bin"), "stat must reject oversized file before readFile")

        assertThrows(SftpBrowserException.FileTooLarge::class.java) {
            kotlinx.coroutines.runBlocking { browser.readFileBounded("/srv/racy.bin", maxBytes = 1024) }
        }

        assertThrows(SftpBrowserException.NotRegularFile::class.java) {
            kotlinx.coroutines.runBlocking { browser.readFileBounded("/srv") }
        }
    }

    @Test
    fun `createDirectory deleteFileOrDir uploadBytes and downloadBytes validate paths and report progress`() = runTest {
        val sftp = FakeSshSftpClient()
        sftp.putDir("/srv")
        val browser = SftpFileBrowser(sftp)

        val created = browser.createDirectory("/srv", "docs")
        assertEquals("/srv/docs", created.path)
        assertTrue(created.isDirectory)

        assertThrows(EntryNameException::class.java) {
            kotlinx.coroutines.runBlocking { browser.createDirectory("/srv", "../evil") }
        }

        val payload = "hello shinphony sftp".toByteArray()
        val uploadProgress = mutableListOf<TransferProgress>()
        browser.uploadBytes("/srv/docs/plan.md", payload) { progress ->
            uploadProgress += progress
        }
        assertEquals(0L, uploadProgress.first().transferredBytes)
        assertEquals(payload.size.toLong(), uploadProgress.last().transferredBytes)
        assertEquals(payload.size.toLong(), uploadProgress.last().totalBytes)

        val downloadProgress = mutableListOf<TransferProgress>()
        val downloaded = browser.downloadBytes("/srv/docs/plan.md") { progress ->
            downloadProgress += progress
        }
        assertArrayEquals(payload, downloaded)
        assertEquals(payload.size.toLong(), downloadProgress.last().transferredBytes)

        browser.deleteFileOrDir("/srv/docs/plan.md")
        assertTrue(sftp.removeCalls.contains("/srv/docs/plan.md"))

        assertThrows(RemotePathException::class.java) {
            kotlinx.coroutines.runBlocking { browser.deleteFileOrDir("/") }
        }
        assertThrows(RemotePathException::class.java) {
            kotlinx.coroutines.runBlocking { browser.listDirectory("/srv/../etc") }
        }
    }

    @Test
    fun `round2 p0c saveTextFile preserves original file atomically when mid-write fails`() = runTest {
        val originalBytes = "original-precious-config = true\n".toByteArray(Charsets.UTF_8)
        val storage = linkedMapOf<String, ByteArray>("/srv/config.toml" to originalBytes.copyOf())
        val failingWriteSftp = object : SshSftpClient {
            override suspend fun stat(path: String): SshSftpEntry {
                val data = storage[path] ?: throw SshException.IoError("ENOENT: $path")
                return SshSftpEntry(RemotePath.basename(path), data.size.toLong(), false, 0b110_100_000, 0L)
            }

            override suspend fun listDir(path: String): List<SshSftpEntry> = emptyList()
            override suspend fun readFile(path: String): ByteArray = storage[path]?.copyOf() ?: throw SshException.IoError("ENOENT")
            override suspend fun writeFile(path: String, data: ByteArray, mode: Int) {
                storage[path] = data.copyOf()
            }

            override suspend fun mkdir(path: String, mode: Int) = Unit
            override suspend fun remove(path: String) {
                storage.remove(path)
            }

            override suspend fun openFile(
                path: String,
                mode: SshSftpOpenMode,
                permissions: Int,
            ): SshSftpFileHandle = object : SshSftpFileHandle {
                init {
                    if (mode == SshSftpOpenMode.WRITE_TRUNCATE) {
                        storage[path] = ByteArray(0)
                    }
                }

                override suspend fun readChunk(maxBytes: Int): ByteArray = ByteArray(0)
                override suspend fun writeChunk(data: ByteArray, offset: Int, length: Int) {
                    throw SshException.IoError("Simulated mid-write connection drop")
                }

                override fun close() = Unit
            }

            override fun close() = Unit
        }

        val browser = SftpFileBrowser(failingWriteSftp)
        assertThrows(SshException.IoError::class.java) {
            kotlinx.coroutines.runBlocking {
                browser.saveTextFile("/srv/config.toml", "updated-content = true\n")
            }
        }
        assertArrayEquals(
            originalBytes,
            storage["/srv/config.toml"],
            "Atomic save must never truncate or delete original file when mid-write fails",
        )
        assertEquals(setOf("/srv/config.toml"), storage.keys, "Temp file must be cleaned up on failure")
    }

    @Test
    fun `uploadBytes honours coroutine cancellation before writing`() = runTest {
        val sftp = FakeSshSftpClient()
        sftp.putDir("/srv")
        val browser = SftpFileBrowser(sftp)
        val cancelledJob = kotlinx.coroutines.Job().apply { cancel() }
        assertThrows(CancellationException::class.java) {
            kotlinx.coroutines.runBlocking(cancelledJob) {
                browser.uploadBytes("/srv/a.txt", "abc".toByteArray())
            }
        }
        assertTrue(sftp.writeCalls.isEmpty())
    }

    @Test
    fun `listDirectory skips invalid server entry names and protects OpenSSH Windows drive roots`() = runTest {
        val adversarialSftp = object : SshSftpClient {
            val removed = mutableListOf<String>()
            override suspend fun stat(path: String): SshSftpEntry =
                SshSftpEntry("C:", 0L, true, 0b111_101_101, 0L)

            override suspend fun listDir(path: String): List<SshSftpEntry> = listOf(
                SshSftpEntry(".", 0, true, 0b111_101_101, 0),
                SshSftpEntry("..", 0, true, 0b111_101_101, 0),
                SshSftpEntry("valid.txt", 10, false, 0b110_100_100, 0),
                SshSftpEntry("../escape.txt", 10, false, 0b110_100_100, 0),
                SshSftpEntry("D:\\evil.exe", 10, false, 0b110_100_100, 0),
                SshSftpEntry("bad\u0000name", 10, false, 0b110_100_100, 0),
            )

            override suspend fun readFile(path: String): ByteArray = ByteArray(0)
            override suspend fun writeFile(path: String, data: ByteArray, mode: Int) = Unit
            override suspend fun mkdir(path: String, mode: Int) = Unit
            override suspend fun remove(path: String) {
                removed += path
            }

            override fun close() = Unit
        }
        val browser = SftpFileBrowser(adversarialSftp)
        val listed = browser.listDirectory("C:\\repo")
        assertEquals(listOf("valid.txt"), listed.map { it.name })
        assertEquals("C:\\repo\\valid.txt", listed.single().path)

        val err1 = assertThrows(RemotePathException::class.java) {
            kotlinx.coroutines.runBlocking { browser.deleteFileOrDir("/C:") }
        }
        assertEquals(RemotePathErrorReason.PROTECTED_ROOT, err1.reason)
        val err2 = assertThrows(RemotePathException::class.java) {
            kotlinx.coroutines.runBlocking { browser.deleteFileOrDir("/C:/") }
        }
        assertEquals(RemotePathErrorReason.PROTECTED_ROOT, err2.reason)
        assertTrue(adversarialSftp.removed.isEmpty())
    }

    @Test
    fun `uploadStream and downloadStream stream over 64 MiB in chunks report incremental progress and clean up on cancel`() = runTest {
        val totalLogicalBytes = 70L * 1024L * 1024L // 70 MiB > legacy 64 MiB cap
        val chunkSize = 256 * 1024 // 256 KiB
        var writtenBytesTotal = 0L
        var writeChunksCount = 0
        val removedPaths = mutableListOf<String>()

        val streamingSftp = object : SshSftpClient {
            override suspend fun stat(path: String): SshSftpEntry =
                SshSftpEntry(RemotePath.basename(path), totalLogicalBytes, false, 0b110_100_100, 0L)

            override suspend fun listDir(path: String): List<SshSftpEntry> = emptyList()
            override suspend fun readFile(path: String): ByteArray = error("must use streaming openFile")
            override suspend fun writeFile(path: String, data: ByteArray, mode: Int) = error("must use streaming openFile")
            override suspend fun mkdir(path: String, mode: Int) = Unit
            override suspend fun remove(path: String) {
                removedPaths += path
            }

            override suspend fun openFile(
                path: String,
                mode: SshSftpOpenMode,
                permissions: Int,
            ): SshSftpFileHandle = object : SshSftpFileHandle {
                private var remainingRead = totalLogicalBytes
                override suspend fun readChunk(maxBytes: Int): ByteArray {
                    if (remainingRead <= 0L) return ByteArray(0)
                    val toRead = minOf(maxBytes.toLong(), remainingRead).toInt()
                    remainingRead -= toRead
                    return ByteArray(toRead) { 0x5A }
                }

                override suspend fun writeChunk(data: ByteArray, offset: Int, length: Int) {
                    writeChunksCount++
                    writtenBytesTotal += length
                }

                override fun close() = Unit
            }

            override fun close() = Unit
        }

        val browser = SftpFileBrowser(streamingSftp)
        var remainingUpload = totalLogicalBytes
        val uploadTicks = mutableListOf<Long>()
        browser.uploadStream(
            remotePath = "/srv/big-70m.bin",
            totalBytes = totalLogicalBytes,
            chunkSize = chunkSize,
            readChunk = { buf ->
                if (remainingUpload <= 0L) {
                    -1
                } else {
                    val n = minOf(buf.size.toLong(), remainingUpload).toInt()
                    remainingUpload -= n
                    n
                }
            },
            onProgress = { uploadTicks += it.transferredBytes },
        )
        assertEquals(totalLogicalBytes, writtenBytesTotal)
        assertTrue(writeChunksCount > 200, "Expected multi-chunk writes (> 200), got $writeChunksCount")
        assertTrue(uploadTicks.any { it in 1L until totalLogicalBytes }, "Expected intermediate progress ticks")
        assertEquals(totalLogicalBytes, uploadTicks.last())

        var downloadedBytesTotal = 0L
        val downloadTicks = mutableListOf<Long>()
        val downloaded = browser.downloadStream(
            remotePath = "/srv/big-70m.bin",
            chunkSize = chunkSize,
            writeChunk = { _, _, len -> downloadedBytesTotal += len },
            onProgress = { downloadTicks += it.transferredBytes },
        )
        assertEquals(totalLogicalBytes, downloaded)
        assertEquals(totalLogicalBytes, downloadedBytesTotal)
        assertTrue(downloadTicks.any { it in 1L until totalLogicalBytes }, "Expected intermediate download ticks")

        // Mid-stream cancellation must delete partial remote file!
        var chunksBeforeCancel = 0
        assertThrows(CancellationException::class.java) {
            kotlinx.coroutines.runBlocking {
                browser.uploadStream(
                    remotePath = "/srv/cancelled.bin",
                    totalBytes = 1024L * 1024L,
                    chunkSize = 64 * 1024,
                    readChunk = { buf ->
                        chunksBeforeCancel++
                        if (chunksBeforeCancel == 2) throw CancellationException("user cancelled")
                        buf.size
                    },
                )
            }
        }
        assertTrue(removedPaths.contains("/srv/cancelled.bin"), "Partial remote file must be removed on mid-stream cancel")
    }
}
