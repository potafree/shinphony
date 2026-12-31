package net.potafree.shinphony.core.git

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class GitModelsAndDiffParserTest {
    @Test
    fun `parses porcelain v1 -b -z status with branch upstream ahead behind and renames`() {
        val raw = buildString {
            append("## main...origin/main [ahead 2, behind 1]\u0000")
            append("M  src/App.kt\u0000")
            append(" M README.md\u0000")
            append("MM src/Both.kt\u0000")
            append("R  src/NewName.kt\u0000src/OldName.kt\u0000")
            append("?? untracked.txt\u0000")
            append("!! build/out.log\u0000")
        }

        val summary = GitStatusParser.parsePorcelainV1BranchZ(raw)
        assertEquals("main", summary.branch)
        assertEquals("origin/main", summary.upstream)
        assertEquals(2, summary.ahead)
        assertEquals(1, summary.behind)
        assertFalse(summary.isDetached)
        assertFalse(summary.isClean)

        assertEquals(listOf("src/App.kt", "src/Both.kt", "src/NewName.kt"), summary.stagedFiles.map { it.path })
        assertEquals(listOf("README.md", "src/Both.kt"), summary.unstagedFiles.map { it.path })
        assertEquals(listOf("untracked.txt"), summary.untrackedFiles.map { it.path })

        val renamed = summary.files.first { it.path == "src/NewName.kt" }
        assertEquals("src/OldName.kt", renamed.originalPath)
        assertEquals(GitFileStatus.RENAMED, renamed.status)

        val detached = GitStatusParser.parsePorcelainV1BranchZ("## HEAD (no branch)\u0000")
        assertTrue(detached.isDetached)
        assertEquals("HEAD", detached.branch)
        assertNull(detached.upstream)
        assertTrue(detached.isClean)

        val initial = GitStatusParser.parsePorcelainV1BranchZ("## No commits yet on develop\u0000")
        assertEquals("develop", initial.branch)
        assertFalse(initial.isDetached)
    }

    @Test
    fun `parses unified diffs including line numbers quoted paths binary files and metadata`() {
        val unified = """
            diff --git a/src/Hello.kt b/src/Hello.kt
            index 1111111..2222222 100644
            --- a/src/Hello.kt
            +++ b/src/Hello.kt
            @@ -10,4 +10,5 @@ fun greet() {
             val a = 1
            -val b = 2
            +val b = 20
            +val c = 30
             println(a)
            \ No newline at end of file
            diff --git "a/docs/my notes.md" "b/docs/my notes.md"
            new file mode 100644
            --- /dev/null
            +++ "b/docs/my notes.md"
            @@ -0,0 +1,2 @@
            +# Notes
            +Hello
            diff --git a/assets/icon.png b/assets/icon.png
            Binary files a/assets/icon.png and b/assets/icon.png differ
        """.trimIndent() + "\n"

        val doc = GitDiffParser.parse(unified)
        assertFalse(doc.isEmpty)
        assertEquals(3, doc.files.size)

        val first = doc.files[0]
        assertEquals("src/Hello.kt", first.displayPath)
        assertEquals(2, first.additions)
        assertEquals(1, first.deletions)
        assertEquals(1, first.hunks.size)

        val hunk = first.hunks[0]
        assertEquals(10, hunk.oldStart)
        assertEquals(4, hunk.oldCount)
        assertEquals(10, hunk.newStart)
        assertEquals(5, hunk.newCount)
        assertEquals(6, hunk.lines.size)

        assertEquals(GitDiffLine(GitDiffLineKind.CONTEXT, "val a = 1", oldLine = 10, newLine = 10), hunk.lines[0])
        assertEquals(GitDiffLine(GitDiffLineKind.REMOVED, "val b = 2", oldLine = 11, newLine = null), hunk.lines[1])
        assertEquals(GitDiffLine(GitDiffLineKind.ADDED, "val b = 20", oldLine = null, newLine = 11), hunk.lines[2])
        assertEquals(GitDiffLine(GitDiffLineKind.ADDED, "val c = 30", oldLine = null, newLine = 12), hunk.lines[3])
        assertEquals(GitDiffLine(GitDiffLineKind.CONTEXT, "println(a)", oldLine = 12, newLine = 13), hunk.lines[4])
        assertEquals(
            GitDiffLine(GitDiffLineKind.METADATA, "\\ No newline at end of file", oldLine = null, newLine = null),
            hunk.lines[5],
        )

        val quoted = doc.files[1]
        assertEquals("/dev/null", quoted.oldPath)
        assertEquals("docs/my notes.md", quoted.newPath)
        assertEquals("docs/my notes.md", quoted.displayPath)

        val binary = doc.files[2]
        assertTrue(binary.isBinary)
        assertEquals("assets/icon.png", binary.displayPath)
    }

    @Test
    fun `parses branch listings and git log entries`() {
        val branchRaw = listOf(
            "*\u001fmain\u001forigin/main\u001f[ahead 1, behind 2]\u001frefs/heads/main",
            " \u001ffeat/git\u001f\u001f\u001frefs/heads/feat/git",
            " \u001forigin/main\u001f\u001f\u001frefs/remotes/origin/main",
        ).joinToString("\n")
        val branches = GitStatusParser.parseBranches(branchRaw)
        assertEquals(3, branches.size)
        assertTrue(branches[0].isCurrent)
        assertEquals("origin/main", branches[0].upstream)
        assertEquals(1, branches[0].ahead)
        assertEquals(2, branches[0].behind)
        assertFalse(branches[0].isRemote)
        assertTrue(branches[2].isRemote)

        val logRaw = "* \u001fabcdef1234567890\u001fabcdef12\u001fAlice\u001f2026-12-28\u001fHEAD -> main, origin/main\u001fAdd core git\n"
        val commits = GitLogParser.parse(logRaw)
        assertEquals(1, commits.size)
        assertEquals("abcdef12", commits[0].shortHash)
        assertEquals("Alice", commits[0].author)
        assertEquals(listOf("HEAD -> main", "origin/main"), commits[0].refs)
        assertEquals("Add core git", commits[0].subject)
    }

    @Test
    fun `quotes all five PowerShell single-quote scalars and round-trips EncodedCommand`() {
        val injection = "a\u2019; calc.exe; \u2018.txt"
        val quoted = GitQuoting.windowsQuote(injection)
        assertEquals("'a\u2019\u2019; calc.exe; \u2018\u2018.txt'", quoted)
        assertEquals(injection, GitQuoting.decodeWindowsQuoted(quoted))

        val script = "git -C 'C:\\repo' status"
        val encoded = GitQuoting.powerShellEncodedCommand(script)
        assertTrue(encoded.startsWith("powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand "))
        assertEquals(script, GitQuoting.decodePowerShell(encoded))
    }
}
