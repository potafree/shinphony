package net.potafree.shinphony.core.files

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class FilePreviewClassifierAndEditorIoTest {

    @Test
    fun `classifies markdown code plain text image pdf and binary files accurately`() {
        assertEquals(FilePreviewCategory.MARKDOWN, FilePreviewClassifier.classify("README.md"))
        assertEquals(FilePreviewCategory.CODE, FilePreviewClassifier.classify("App.kt"))
        assertEquals(FilePreviewCategory.CODE, FilePreviewClassifier.classify("Makefile"))
        assertEquals(FilePreviewCategory.PLAIN_TEXT, FilePreviewClassifier.classify("notes.txt"))
        assertEquals(FilePreviewCategory.IMAGE, FilePreviewClassifier.classify("diagram.PNG"))
        assertEquals(FilePreviewCategory.PDF, FilePreviewClassifier.classify("spec.pdf"))
        assertEquals(FilePreviewCategory.BINARY_UNSUPPORTED, FilePreviewClassifier.classify("bundle.tar.gz"))

        val binarySample = byteArrayOf(0x7F, 0x45, 0x4C, 0x46, 0x00, 0x01, 0x02)
        assertEquals(FilePreviewCategory.BINARY_UNSUPPORTED, FilePreviewClassifier.classify("unknown_blob", binarySample))

        val utf8Sample = "Hello 世界\nLine 2\n".toByteArray(Charsets.UTF_8)
        assertEquals(FilePreviewCategory.PLAIN_TEXT, FilePreviewClassifier.classify("README", utf8Sample))

        assertTrue(FilePreviewClassifier.isEditable(FilePreviewCategory.MARKDOWN))
        assertTrue(FilePreviewClassifier.isEditable(FilePreviewCategory.CODE))
        assertTrue(FilePreviewClassifier.isEditable(FilePreviewCategory.PLAIN_TEXT))
        assertFalse(FilePreviewClassifier.isEditable(FilePreviewCategory.IMAGE))
        assertFalse(FilePreviewClassifier.isEditable(FilePreviewCategory.PDF))
        assertFalse(FilePreviewClassifier.isEditable(FilePreviewCategory.BINARY_UNSUPPORTED))
    }

    @Test
    fun `detects and preserves line endings and creates and saves files via SftpFileBrowser`() = runTest {
        assertEquals("\r\n", FilePreviewClassifier.detectLineEnding("a\r\nb\r\n"))
        assertEquals("\n", FilePreviewClassifier.detectLineEnding("a\nb\n"))
        assertEquals("a\r\nb\r\nc", FilePreviewClassifier.normalizeLineEndings("a\nb\rc", "\r\n"))

        val storage = linkedMapOf<String, ByteArray>()
        val dirs = linkedSetOf("/", "/srv")
        val sftp = object : SshSftpClient {
            override suspend fun stat(path: String): SshSftpEntry {
                if (path in dirs) return SshSftpEntry(RemotePath.basename(path).ifEmpty { "/" }, 0, true, 0b111_101_101, 0)
                val data = storage[path] ?: throw SshException.IoError("ENOENT: $path")
                return SshSftpEntry(RemotePath.basename(path), data.size.toLong(), false, 0b110_100_100, 0)
            }

            override suspend fun listDir(path: String): List<SshSftpEntry> = emptyList()
            override suspend fun readFile(path: String): ByteArray = storage[path]?.copyOf() ?: throw SshException.IoError("ENOENT")
            override suspend fun writeFile(path: String, data: ByteArray, mode: Int) {
                storage[path] = data.copyOf()
            }

            override suspend fun mkdir(path: String, mode: Int) {
                dirs += path
            }

            override suspend fun remove(path: String) {
                storage.remove(path)
                dirs.remove(path)
            }

            override fun close() = Unit
        }

        val browser = SftpFileBrowser(sftp)
        val created = browser.createFile("/srv", "config.toml", initialContent = "port = 8080\n")
        assertEquals("/srv/config.toml", created.path)
        assertFalse(created.isDirectory)
        assertArrayEquals("port = 8080\n".toByteArray(Charsets.UTF_8), storage["/srv/config.toml"])

        assertThrows(EntryNameException::class.java) {
            kotlinx.coroutines.runBlocking { browser.createFile("/srv", "../evil.txt") }
        }

        browser.saveTextFile(
            remotePath = "/srv/config.toml",
            content = "port = 9090\nhost = \"localhost\"\n",
            preserveLineEnding = "\r\n",
        )
        assertArrayEquals(
            "port = 9090\r\nhost = \"localhost\"\r\n".toByteArray(Charsets.UTF_8),
            storage["/srv/config.toml"],
        )
    }
}
