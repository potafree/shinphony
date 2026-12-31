package net.potafree.shinphony.feature.filesgit

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.core.files.SftpFileBrowser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

internal class FakeSshSftpClient : SshSftpClient {
    data class Node(
        val isDirectory: Boolean,
        var data: ByteArray = ByteArray(0),
        var reportedSize: Long? = null,
        var permissions: Int = if (isDirectory) 0b111_101_101 else 0b110_100_100,
        var modifiedEpochSeconds: Long = 1_800_000_000L,
    )

    val nodes = linkedMapOf<String, Node>("/" to Node(isDirectory = true))
    val removeCalls = mutableListOf<String>()
    val mkdirCalls = mutableListOf<String>()

    fun putDir(path: String) {
        nodes[path] = Node(isDirectory = true)
    }

    fun putFile(path: String, bytes: ByteArray, reportedSize: Long? = null) {
        nodes[path] = Node(
            isDirectory = false,
            data = bytes,
            reportedSize = reportedSize,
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
        val node = nodes[path] ?: throw SshException.IoError("ENOENT: $path")
        if (node.isDirectory) throw SshException.IoError("EISDIR: $path")
        return node.data.copyOf()
    }

    override suspend fun writeFile(path: String, data: ByteArray, mode: Int) {
        nodes[path] = Node(isDirectory = false, data = data.copyOf(), permissions = mode)
    }

    override suspend fun mkdir(path: String, mode: Int) {
        mkdirCalls += path
        if (nodes.containsKey(path)) throw SshException.IoError("EEXIST: $path")
        nodes[path] = Node(isDirectory = true, permissions = mode)
    }

    override suspend fun remove(path: String) {
        removeCalls += path
        if (nodes.remove(path) == null) throw SshException.IoError("ENOENT: $path")
    }

    override fun close() = Unit
}

class FilesBrowserControllerTest {

    @Test
    fun openDirectoryListsFoldersFirstComputesBreadcrumbsAndFiltersHidden() = runTest {
        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
            putDir("/srv/app")
            putDir("/srv/app/zebra")
            putDir("/srv/app/Alpha")
            putDir("/srv/app/.git")
            putFile("/srv/app/README.md", "# Hello".toByteArray())
            putFile("/srv/app/notes.txt", "plain".toByteArray())
            putFile("/srv/app/.env", "TOKEN=1".toByteArray())
        }
        val controller = FilesBrowserController(SftpFileBrowser(sftp), initialPath = "/srv/app")

        controller.refresh()

        val state = controller.state.value
        assertEquals("/srv/app", state.currentPath)
        assertEquals(listOf("/", "srv", "app"), state.breadcrumbs.map { it.label })
        assertEquals(listOf("/", "/srv", "/srv/app"), state.breadcrumbs.map { it.path })
        assertEquals(listOf("Alpha", "zebra", "notes.txt", "README.md"), state.entries.map { it.name })
        assertFalse(state.includeHidden)
        assertFalse(state.isLoading)
        assertNull(state.errorMessage)
    }

    @Test
    fun toggleIncludeHiddenReloadsHiddenEntries() = runTest {
        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
            putFile("/srv/.env", "A=1".toByteArray())
            putFile("/srv/main.kt", "fun main() {}".toByteArray())
        }
        val controller = FilesBrowserController(SftpFileBrowser(sftp), initialPath = "/srv")

        controller.refresh()
        assertEquals(listOf("main.kt"), controller.state.value.entries.map { it.name })

        controller.setIncludeHidden(true)
        assertTrue(controller.state.value.includeHidden)
        assertEquals(listOf(".env", "main.kt"), controller.state.value.entries.map { it.name })
    }

    @Test
    fun openParentNavigatesUpAndStopsAtRoot() = runTest {
        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
            putDir("/srv/logs")
        }
        val controller = FilesBrowserController(SftpFileBrowser(sftp), initialPath = "/srv/logs")

        controller.refresh()
        assertTrue(controller.state.value.canOpenParent)

        controller.openParent()
        assertEquals("/srv", controller.state.value.currentPath)

        controller.openParent()
        assertEquals("/", controller.state.value.currentPath)
        assertFalse(controller.state.value.canOpenParent)
    }

    @Test
    fun createFolderValidatesEntryNameCreatesDirectoryAndRefreshes() = runTest {
        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
        }
        val controller = FilesBrowserController(SftpFileBrowser(sftp), initialPath = "/srv")
        controller.refresh()

        controller.openNewFolderForm()
        controller.updateNewFolderName("../escape")
        controller.submitNewFolder()
        assertNotNull(controller.state.value.errorMessage)
        assertTrue(sftp.mkdirCalls.isEmpty())

        controller.updateNewFolderName("releases")
        controller.submitNewFolder()
        assertNull(controller.state.value.errorMessage)
        assertFalse(controller.state.value.isCreatingFolder)
        assertEquals(listOf("/srv/releases"), sftp.mkdirCalls)
        assertEquals(listOf("releases"), controller.state.value.entries.map { it.name })
    }

    @Test
    fun deleteUsesInlinePendingConfirmationAndRemovesEntryOnConfirm() = runTest {
        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
            putFile("/srv/old.log", "stale".toByteArray())
        }
        val controller = FilesBrowserController(SftpFileBrowser(sftp), initialPath = "/srv")
        controller.refresh()
        val target = controller.state.value.entries.single()

        controller.requestDelete(target)
        assertEquals(target, controller.state.value.pendingDeleteEntry)

        controller.cancelDelete()
        assertNull(controller.state.value.pendingDeleteEntry)
        assertTrue(sftp.removeCalls.isEmpty())

        controller.requestDelete(target)
        controller.confirmDelete()
        assertNull(controller.state.value.pendingDeleteEntry)
        assertEquals(listOf("/srv/old.log"), sftp.removeCalls)
        assertTrue(controller.state.value.entries.isEmpty())
    }

    @Test
    fun openPreviewLoadsMarkdownAndPlainTextWithBoundedRead() = runTest {
        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
            putFile("/srv/GUIDE.md", "# Release Guide\n\nAll offline.".toByteArray())
            putFile("/srv/config.toml", "port = 8080".toByteArray())
            putFile("/srv/huge.log", "x".toByteArray(), reportedSize = 10L * 1024L * 1024L)
        }
        val controller = FilesBrowserController(SftpFileBrowser(sftp), initialPath = "/srv")
        controller.refresh()

        val mdEntry = controller.state.value.entries.first { it.name == "GUIDE.md" }
        controller.openPreview(mdEntry)
        assertEquals("/srv/GUIDE.md", controller.state.value.previewPath)
        assertEquals("# Release Guide\n\nAll offline.", controller.state.value.previewText)
        assertTrue(controller.state.value.isMarkdownPreview)

        controller.closePreview()
        assertNull(controller.state.value.previewPath)
        assertNull(controller.state.value.previewText)

        val textEntry = controller.state.value.entries.first { it.name == "config.toml" }
        controller.openPreview(textEntry)
        assertEquals("/srv/config.toml", controller.state.value.previewPath)
        assertFalse(controller.state.value.isMarkdownPreview)

        val hugeEntry = controller.state.value.entries.first { it.name == "huge.log" }
        controller.openPreview(hugeEntry)
        assertNotNull(controller.state.value.errorMessage)
    }

    @Test
    fun round2_p1g_strictUtf8MarksInvalidFilesReadOnlyAndHoistsBackDiscardGuard() = runTest {
        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
            putFile("/srv/latin1.txt", byteArrayOf(0xFF.toByte(), 0xFE.toByte(), 0x41, 0x0A))
            putFile("/srv/app.kt", "fun main() {}\n".toByteArray())
        }
        val controller = FilesBrowserController(SftpFileBrowser(sftp), initialPath = "/srv")
        controller.refresh()

        val badEntry = controller.state.value.entries.first { it.name == "latin1.txt" }
        controller.openPreview(badEntry)
        assertFalse("Malformed UTF-8 must be read-only (isPreviewEditable=false)", controller.state.value.isPreviewEditable)
        controller.startEditingPreview()
        assertFalse(controller.state.value.isEditingPreview)

        val goodEntry = controller.state.value.entries.first { it.name == "app.kt" }
        controller.openPreview(goodEntry, targetLine = 1)
        assertTrue(controller.state.value.isPreviewEditable)
        assertEquals(1, controller.state.value.previewTargetLine)
        controller.startEditingPreview()
        controller.updateEditorDraft("fun main() { println(1) }\n")

        // System Back while dirty must open inline discard confirmation instead of closing immediately
        assertTrue(controller.requestClosePreview())
        assertTrue(controller.state.value.confirmingDiscardEdit)
        assertNotNull(controller.state.value.previewPath)

        controller.confirmDiscardEdit()
        assertNull(controller.state.value.previewPath)
    }
}
