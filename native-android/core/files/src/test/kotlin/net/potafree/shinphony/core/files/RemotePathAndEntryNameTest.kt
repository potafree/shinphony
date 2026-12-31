package net.potafree.shinphony.core.files

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class RemotePathAndEntryNameTest {
    @Test
    fun `normalizes posix paths and supports parent basename join and home expansion`() {
        assertEquals("/", RemotePath.normalize(""))
        assertEquals("/", RemotePath.normalize("."))
        assertEquals("/", RemotePath.normalize("/"))
        assertEquals("/", RemotePath.normalize("///"))
        assertEquals("/srv/app", RemotePath.normalize("/srv//app/"))
        assertEquals("/srv/app/README.md", RemotePath.normalize("/srv/./app/./README.md"))

        assertEquals("/srv/app/docs", RemotePath.join("/srv/app", "docs"))
        assertEquals("/srv/app/docs", RemotePath.join("/srv/app/", "docs"))
        assertEquals("/docs", RemotePath.join("/", "docs"))

        assertEquals("/srv", RemotePath.parent("/srv/app"))
        assertEquals("/", RemotePath.parent("/srv"))
        assertEquals("/", RemotePath.parent("/"))

        assertEquals("README.md", RemotePath.basename("/srv/app/README.md"))
        assertEquals("app", RemotePath.basename("/srv/app/"))
        assertEquals("", RemotePath.basename("/"))

        assertEquals("/home/dev", RemotePath.expandingHome("~", "/home/dev"))
        assertEquals("/home/dev/project", RemotePath.expandingHome("~/project", "/home/dev"))
        assertEquals("~other/project", RemotePath.expandingHome("~other/project", "/home/dev"))

        assertEquals("/srv/app/notes 2.md", RemotePath.numberedSibling("/srv/app/notes.md", 2))
        assertEquals("/srv/app/.env 2", RemotePath.numberedSibling("/srv/app/.env", 2))
    }

    @Test
    fun `normalizes windows drive and unc paths with openssh sftp candidates`() {
        assertTrue(RemotePath.isWindowsPath("C:\\repo\\sub"))
        assertTrue(RemotePath.isWindowsPath("C:/repo/sub"))
        assertTrue(RemotePath.isWindowsPath("\\\\host\\share\\dir"))
        assertFalse(RemotePath.isWindowsPath("/srv/app"))

        assertEquals("C:\\", RemotePath.normalize("C:\\"))
        assertEquals("C:\\repo\\sub", RemotePath.normalize("C:\\repo\\\\sub\\"))
        assertEquals("C:/repo/sub", RemotePath.normalize("C:/repo/sub/"))
        assertEquals("\\\\host\\share\\dir", RemotePath.normalize("\\\\host\\share\\dir\\"))

        assertEquals("C:\\repo\\sub\\file.txt", RemotePath.join("C:\\repo\\sub", "file.txt"))
        assertEquals("C:\\repo\\file.txt", RemotePath.join("C:\\repo\\", "file.txt"))
        assertEquals("C:\\file.txt", RemotePath.join("C:\\", "file.txt"))

        assertEquals("C:\\repo", RemotePath.parent("C:\\repo\\sub"))
        assertEquals("C:\\", RemotePath.parent("C:\\repo"))
        assertEquals("C:\\", RemotePath.parent("C:\\"))

        assertEquals("file.txt", RemotePath.basename("C:\\repo\\sub\\file.txt"))

        val candidates = RemotePath.sftpPathCandidates("C:\\repo\\sub\\")
        assertTrue(candidates.contains("C:\\repo\\sub"))
        assertTrue(candidates.contains("/C:/repo/sub"))

        // Windows OpenSSH SFTP drive roots (/C: and /C:/) are protected roots.
        assertTrue(RemotePath.isRootPath("/C:"))
        assertTrue(RemotePath.isRootPath("/C:/"))
        assertFalse(RemotePath.isRootPath("/C:/repo"))
        assertEquals("/C:/", RemotePath.parent("/C:/repo"))
        assertEquals("/C:/", RemotePath.parent("/C:/"))
        assertEquals("/C:", RemotePath.parent("/C:"))
    }

    @Test
    fun `strictly rejects nul bytes control characters and dot-dot traversal escapes`() {
        val nulErr = assertThrows(RemotePathException::class.java) {
            RemotePath.normalize("/srv/app/evil\u0000.txt")
        }
        assertEquals(RemotePathErrorReason.NULL_BYTE, nulErr.reason)

        val ctrlErr = assertThrows(RemotePathException::class.java) {
            RemotePath.normalize("/srv/app/line\nbreak")
        }
        assertEquals(RemotePathErrorReason.CONTROL_CHARACTER, ctrlErr.reason)

        val delErr = assertThrows(RemotePathException::class.java) {
            RemotePath.normalize("/srv/app/del\u007Fchar")
        }
        assertEquals(RemotePathErrorReason.CONTROL_CHARACTER, delErr.reason)

        val traversalSamples = listOf(
            "..",
            "../etc/passwd",
            "/srv/app/../secret",
            "/srv/app/../../etc/shadow",
            "C:\\repo\\..\\Windows\\System32",
            "C:/repo/sub/../../secret",
        )
        for (sample in traversalSamples) {
            val err = assertThrows(RemotePathException::class.java) {
                RemotePath.normalize(sample)
            }
            assertEquals(RemotePathErrorReason.TRAVERSAL_ESCAPE, err.reason, "Expected traversal error for $sample")
        }

        assertThrows(RemotePathException::class.java) {
            RemotePath.join("/srv/app", "../secret")
        }
        assertThrows(RemotePathException::class.java) {
            RemotePath.resolveWithin("/srv/app", "/etc/passwd")
        }
        assertThrows(RemotePathException::class.java) {
            RemotePath.resolveWithin("/srv/app", "../app2/file.txt")
        }
        assertEquals("/srv/app/sub/report..v2.md", RemotePath.resolveWithin("/srv/app", "sub/report..v2.md"))
        assertEquals("/srv/app/...", RemotePath.normalize("/srv/app/..."))
    }

    @Test
    fun `detects markdown extensions and formats human readable byte sizes`() {
        assertTrue(RemotePath.isMarkdownFile("README.md"))
        assertTrue(RemotePath.isMarkdownFile("/srv/docs/GUIDE.MD"))
        assertTrue(RemotePath.isMarkdownFile("C:\\repo\\notes.markdown"))
        assertTrue(RemotePath.isMarkdownFile("spec.mdown"))
        assertTrue(RemotePath.isMarkdownFile("plan.mkd"))
        assertTrue(RemotePath.isMarkdownFile("page.mdx"))
        assertFalse(RemotePath.isMarkdownFile("README"))
        assertFalse(RemotePath.isMarkdownFile("notes.md.bak"))
        assertFalse(RemotePath.isMarkdownFile("code.kt"))

        assertEquals("0 B", RemotePath.formatByteSize(0))
        assertEquals("0 B", RemotePath.formatByteSize(-10))
        assertEquals("512 B", RemotePath.formatByteSize(512))
        assertEquals("1.0 KB", RemotePath.formatByteSize(1024))
        assertEquals("1.5 KB", RemotePath.formatByteSize(1536))
        assertEquals("1.0 MB", RemotePath.formatByteSize(1_048_576))
        assertEquals("2.5 MB", RemotePath.formatByteSize(2_621_440))
        assertEquals("1.0 GB", RemotePath.formatByteSize(1_073_741_824))
    }

    @Test
    fun `validates single entry names against empty dots separators controls and 255 byte limit`() {
        assertTrue(EntryName.isValid("README.md"))
        assertTrue(EntryName.isValid("report..v2.md"))
        assertTrue(EntryName.isValid("日本語ファイル.txt"))

        assertEquals(
            EntryNameErrorReason.EMPTY,
            assertThrows(EntryNameException::class.java) { EntryName.validate("") }.reason,
        )
        assertEquals(
            EntryNameErrorReason.DOT,
            assertThrows(EntryNameException::class.java) { EntryName.validate(".") }.reason,
        )
        assertEquals(
            EntryNameErrorReason.DOT_DOT,
            assertThrows(EntryNameException::class.java) { EntryName.validate("..") }.reason,
        )
        assertEquals(
            EntryNameErrorReason.PATH_SEPARATOR,
            assertThrows(EntryNameException::class.java) { EntryName.validate("a/b") }.reason,
        )
        assertEquals(
            EntryNameErrorReason.PATH_SEPARATOR,
            assertThrows(EntryNameException::class.java) { EntryName.validate("a\\b") }.reason,
        )
        assertEquals(
            EntryNameErrorReason.CONTROL_CHARACTER,
            assertThrows(EntryNameException::class.java) { EntryName.validate("bad\u0000name") }.reason,
        )
        assertEquals(
            EntryNameErrorReason.CONTROL_CHARACTER,
            assertThrows(EntryNameException::class.java) { EntryName.validate("bad\tname") }.reason,
        )
        // 86 CJK chars * 3 UTF-8 bytes = 258 bytes > 255
        val tooLongCjk = "漢".repeat(86)
        assertEquals(
            EntryNameErrorReason.TOO_LONG,
            assertThrows(EntryNameException::class.java) { EntryName.validate(tooLongCjk) }.reason,
        )
        assertTrue(EntryName.isValid("a".repeat(255)))
    }
}
