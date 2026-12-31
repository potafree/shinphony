package net.potafree.shinphony.core.files

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshSftpFileHandle
import net.potafree.shinphony.core.connect.SshSftpOpenMode
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

private class FakeAttachmentUploadBackend(
    private val failOnFileIndex: Int? = null,
    private val failRemovalPaths: Set<String> = emptySet(),
    private val onBeforeWrite: ((Int, String) -> Unit)? = null,
) : AttachmentUploadBackend {
    val written = linkedMapOf<String, ByteArray>()
    val removed = mutableListOf<String>()
    private var writeIndex = 0

    override suspend fun write(
        remotePath: String,
        data: ByteArray,
        onProgress: (Long) -> Unit,
    ) {
        val idx = writeIndex++
        onBeforeWrite?.invoke(idx, remotePath)
        if (failOnFileIndex == idx) {
            throw IllegalStateException("disk full")
        }
        onProgress(data.size.toLong() / 2)
        written[remotePath] = data.copyOf()
        onProgress(data.size.toLong())
    }

    override suspend fun remove(remotePaths: List<String>): List<String> {
        removed += remotePaths
        val leftovers = mutableListOf<String>()
        for (path in remotePaths) {
            if (path in failRemovalPaths) {
                leftovers += path
            } else {
                written.remove(path)
            }
        }
        return leftovers
    }
}

class AttachmentUploadAndTransferSpecTest {
    @Test
    fun `UserInitiatedTransferSpec validates and normalizes descriptors for Android 14+ jobs`() {
        val spec = UserInitiatedTransferSpec(
            transferId = "tx-1001",
            serverId = "srv-prod",
            localUri = "content://media/picker/0/item/42",
            remotePath = "/srv/app//uploads/archive.tar.gz",
            totalBytes = 128L * 1024L * 1024L,
            direction = TransferDirection.UPLOAD,
        )
        assertEquals("/srv/app/uploads/archive.tar.gz", spec.remotePath)
        assertEquals("archive.tar.gz", spec.displayName)
        assertEquals(TransferDirection.UPLOAD, spec.direction)

        // FileTransferJobSpec typealias matches UserInitiatedTransferSpec
        val aliasSpec: FileTransferJobSpec = spec
        assertEquals("tx-1001", aliasSpec.transferId)

        assertThrows(IllegalArgumentException::class.java) {
            UserInitiatedTransferSpec(
                transferId = " ",
                serverId = "srv",
                localUri = "content://x",
                remotePath = "/srv/a",
                totalBytes = 10,
                direction = TransferDirection.DOWNLOAD,
            )
        }
        assertThrows(RemotePathException::class.java) {
            UserInitiatedTransferSpec(
                transferId = "tx-2",
                serverId = "srv",
                localUri = "content://x",
                remotePath = "/srv/../etc/passwd",
                totalBytes = 10,
                direction = TransferDirection.UPLOAD,
            )
        }
        assertThrows(IllegalArgumentException::class.java) {
            UserInitiatedTransferSpec(
                transferId = "tx-3",
                serverId = "srv",
                localUri = "content://x",
                remotePath = "/srv/ok",
                totalBytes = -1,
                direction = TransferDirection.DOWNLOAD,
            )
        }
    }

    @Test
    fun `AttachmentUploadBatch drives UploadCapsuleState progress and idempotent cancellation`() {
        val batch = AttachmentUploadBatch(fileNames = listOf("photo.png", "log.txt"))
        assertEquals(UploadPhase.PREPARING, batch.state.value.phase)
        assertNull(batch.state.value.fraction)
        assertTrue(batch.state.value.isActive)

        batch.markUploading(fileIndex = 1, fileName = "photo.png", sentBytes = 0L, totalBytes = 12L * 1024L * 1024L)
        batch.updateProgress(sentBytes = 5_033_165L) // ~4.8 MiB
        val uploading = batch.state.value
        assertEquals(UploadPhase.UPLOADING, uploading.phase)
        assertEquals(1, uploading.currentFileIndex)
        assertEquals("4.8 / 12 MB", uploading.progressLabel)
        assertTrue(uploading.fraction!! in 0.39..0.41)

        var cancelCallbacks = 0
        val unregister = batch.onCancel { cancelCallbacks += 1 }
        assertTrue(batch.cancel(UploadCancelReason.USER))
        assertFalse(batch.cancel(UploadCancelReason.TARGET_CHANGED))
        assertEquals(UploadCancelReason.USER, batch.cancelReason)
        assertEquals(1, cancelCallbacks)
        unregister()

        // Listener registered after cancel runs immediately once
        var lateCallback = 0
        batch.onCancel { lateCallback += 1 }
        assertEquals(1, lateCallback)
    }

    @Test
    fun `AttachmentUploadPipeline sanitizes names uploads files and inserts references once`() = runTest {
        assertEquals(
            "shinphony-20261228-1-a_b_c.png",
            AttachmentUploadPipeline.remoteFileName("a/b:c.png", stamp = "20261228", index = 0),
        )
        assertEquals(
            "shinphony-20261228-1-attachment",
            AttachmentUploadPipeline.remoteFileName("..", stamp = "20261228", index = 0),
        )
        val longName = "x".repeat(150) + ".markdown"
        val sanitized = AttachmentUploadPipeline.remoteFileName(longName, stamp = "20261228", index = 0)
        assertTrue(sanitized.endsWith(".markdown"))
        assertTrue(sanitized.removePrefix("shinphony-20261228-1-").length <= 120)

        val backend = FakeAttachmentUploadBackend()
        val batch = AttachmentUploadBatch(fileNames = listOf("screen.png"))
        val inserted = mutableListOf<Pair<String, List<String>>>()
        val pipeline = AttachmentUploadPipeline(
            root = "/srv/app",
            backend = backend,
            batch = batch,
            stamp = "20261228",
            items = listOf(AttachmentUploadItem(name = "screen.png", bytes = ByteArray(4096))),
            onInsert = { refs, paths -> inserted += refs to paths },
        )

        val result = pipeline.run()
        assertTrue(result is AttachmentUploadResult.Inserted)
        val insertedResult = result as AttachmentUploadResult.Inserted
        assertEquals(listOf("/srv/app/shinphony-20261228-1-screen.png"), insertedResult.remotePaths)
        assertTrue(insertedResult.references.startsWith("Please inspect this image: "))
        assertEquals(1, inserted.size)
        assertEquals(UploadPhase.COMPLETED, batch.state.value.phase)
        assertEquals(1.0, batch.state.value.fraction)
        assertFalse(batch.state.value.isActive)
    }

    @Test
    fun `AttachmentUploadPipeline cleans up remote files on cancel and reports partial failure cleanly`() = runTest {
        lateinit var batchToCancel: AttachmentUploadBatch
        val backend = FakeAttachmentUploadBackend(
            failRemovalPaths = setOf("/srv/app/shinphony-s1-1-first.txt"),
            onBeforeWrite = { idx, _ ->
                if (idx == 1) batchToCancel.cancel(UploadCancelReason.USER)
            },
        )
        batchToCancel = AttachmentUploadBatch(fileNames = listOf("first.txt", "second.txt"))
        var insertCount = 0
        val cancelPipeline = AttachmentUploadPipeline(
            root = "/srv/app",
            backend = backend,
            batch = batchToCancel,
            stamp = "s1",
            items = listOf(
                AttachmentUploadItem("first.txt", "111".toByteArray()),
                AttachmentUploadItem("second.txt", "222".toByteArray()),
            ),
            onInsert = { _, _ -> insertCount += 1 },
        )
        val cancelResult = cancelPipeline.run()
        assertEquals(
            AttachmentUploadResult.Cancelled(leftoverRemotePaths = listOf("/srv/app/shinphony-s1-1-first.txt")),
            cancelResult,
        )
        assertEquals(0, insertCount, "cancelled batch must insert nothing")
        assertEquals(UploadPhase.CANCELLED, batchToCancel.state.value.phase)

        // Partial failure: file 1 succeeds, file 2 fails -> insert reference for file 1 only
        val partialBackend = FakeAttachmentUploadBackend(failOnFileIndex = 1)
        val partialBatch = AttachmentUploadBatch(fileNames = listOf("one.txt", "two.txt"))
        val partialInserted = mutableListOf<String>()
        val partialPipeline = AttachmentUploadPipeline(
            root = "/srv/app",
            backend = partialBackend,
            batch = partialBatch,
            stamp = "s2",
            items = listOf(
                AttachmentUploadItem("one.txt", "aaa".toByteArray()),
                AttachmentUploadItem("two.txt", "bbb".toByteArray()),
            ),
            onInsert = { refs, _ -> partialInserted += refs },
        )
        val partialResult = partialPipeline.run()
        assertTrue(partialResult is AttachmentUploadResult.Partial)
        val partial = partialResult as AttachmentUploadResult.Partial
        assertEquals(listOf("/srv/app/shinphony-s2-1-one.txt"), partial.completedRemotePaths)
        assertEquals("two.txt", partial.failedName)
        assertEquals(1, partialInserted.size)
        assertEquals(UploadPhase.PARTIAL, partialBatch.state.value.phase)
    }

    @Test
    fun `SftpAttachmentUploadBackend creates Windows upload directory before writing and streams multi-chunk progress`() = runTest {
        val createdDirs = mutableListOf<String>()
        val openCalls = mutableListOf<String>()
        val writtenChunks = mutableListOf<Int>()
        val files = linkedMapOf<String, ByteArray>()

        // Strict Windows SFTP fake: opening inside ".shinphony-uploads/" fails unless mkdir(".shinphony-uploads") ran first!
        val windowsStreamingSftp = object : SshSftpClient {
            override suspend fun stat(path: String): SshSftpEntry =
                SshSftpEntry(RemotePath.basename(path), 0L, true, 0b111_101_101, 0L)

            override suspend fun listDir(path: String): List<SshSftpEntry> = emptyList()
            override suspend fun readFile(path: String): ByteArray = error("must use streaming openFile")
            override suspend fun writeFile(path: String, data: ByteArray, mode: Int) =
                error("SftpAttachmentUploadBackend must stream via uploadStream/openFile, not one-shot writeFile")

            override suspend fun mkdir(path: String, mode: Int) {
                createdDirs += path
            }

            override suspend fun remove(path: String) {
                files.remove(path)
            }

            override suspend fun openFile(
                path: String,
                mode: SshSftpOpenMode,
                permissions: Int,
            ): SshSftpFileHandle {
                val parent = RemotePath.parent(path)
                if (parent == ".shinphony-uploads" && ".shinphony-uploads" !in createdDirs) {
                    throw IllegalStateException("No such file or directory: $parent")
                }
                openCalls += path
                val out = java.io.ByteArrayOutputStream()
                return object : SshSftpFileHandle {
                    override suspend fun readChunk(maxBytes: Int): ByteArray = ByteArray(0)
                    override suspend fun writeChunk(data: ByteArray, offset: Int, length: Int) {
                        writtenChunks += length
                        out.write(data, offset, length)
                    }

                    override fun close() {
                        files[path] = out.toByteArray()
                    }
                }
            }

            override fun close() = Unit
        }

        val payload = ByteArray(300 * 1024) { (it % 251).toByte() } // 300 KiB > 128 KiB chunk size -> 3 chunks
        val backend = SftpAttachmentUploadBackend(windowsStreamingSftp)
        val progressTicks = mutableListOf<Long>()
        val batch = AttachmentUploadBatch(fileNames = listOf("capture.png", "second.txt"))
        val pipeline = AttachmentUploadPipeline(
            root = ".shinphony-uploads",
            backend = backend,
            batch = batch,
            stamp = "20261228",
            items = listOf(
                AttachmentUploadItem("capture.png", payload),
                AttachmentUploadItem("second.txt", "hello".toByteArray()),
            ),
        )
        // Also observe direct write progress ticks via backend.write.
        backend.write(".shinphony-uploads/direct.bin", payload) { progressTicks += it }

        assertEquals(listOf(".shinphony-uploads"), createdDirs, "mkdir('.shinphony-uploads') must be called once")
        assertTrue(writtenChunks.size >= 3, "Expected multi-chunk writes (>=3), got ${writtenChunks.size}")
        assertTrue(
            progressTicks.any { it in 1L until payload.size.toLong() },
            "Expected intermediate progress ticks between 0 and total, got $progressTicks",
        )
        assertArrayEquals(payload, files[".shinphony-uploads/direct.bin"])

        val result = pipeline.run()
        assertTrue(result is AttachmentUploadResult.Inserted, "Expected Windows pipeline upload to succeed, got $result")
        assertEquals(1, createdDirs.size, "mkdir should only be attempted once per directory per backend")
        assertArrayEquals(payload, files[".shinphony-uploads/shinphony-20261228-1-capture.png"])
        assertArrayEquals("hello".toByteArray(), files[".shinphony-uploads/shinphony-20261228-2-second.txt"])
    }
}
