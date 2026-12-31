import Foundation
import XCTest
@testable import ShinGit

final class GitParserTests: XCTestCase {
    func testPorcelainZStatusIncludesRenameCopiedAndNulPaths() {
        let raw = " M README.md\u{0}R  src/new name.swift\u{0}src/old name.swift\u{0}"
            + "C  copied.txt\u{0}source.txt\u{0}?? notes.txt\u{0}!! ignored.log\u{0}"
            + "UU conflicted.txt\u{0}"
        let changes = GitStatusParser.parsePorcelainZ(raw)
        XCTAssertEqual(changes.count, 6)
        XCTAssertEqual(changes[0].path, "README.md")
        XCTAssertEqual(changes[0].index, " ")
        XCTAssertEqual(changes[0].worktree, "M")
        XCTAssertEqual(changes[1].path, "src/new name.swift")
        XCTAssertEqual(changes[1].originalPath, "src/old name.swift")
        XCTAssertEqual(changes[2].originalPath, "source.txt")
        XCTAssertEqual(changes[3].status, .untracked)
        XCTAssertEqual(changes[4].status, .ignored)
        XCTAssertEqual(changes[5].status, .unmerged)
    }

    func testFileStatusClassificationMatchesWorkspace() {
        func status(_ index: String, _ worktree: String) -> GitFileStatus {
            GitFileChange(path: "f", index: index, worktree: worktree).status
        }
        XCTAssertEqual(status(" ", "M"), .modified)
        XCTAssertEqual(status("M", " "), .modified)
        XCTAssertEqual(status("A", " "), .added)
        XCTAssertEqual(status("D", " "), .deleted)
        XCTAssertEqual(status("R", " "), .renamed)
        XCTAssertEqual(status("C", " "), .copied)
        XCTAssertEqual(status("U", "U"), .unmerged)
        XCTAssertEqual(status("?", "?"), .untracked)
        XCTAssertEqual(status("!", "!"), .ignored)
        XCTAssertEqual(status(" ", " "), .unknown)
        let staged = GitFileChange(path: "f", index: "M", worktree: " ")
        XCTAssertTrue(staged.isStaged)
        XCTAssertEqual(staged.displayStatus, "M")
        XCTAssertEqual(staged.statusLine, "M  f")
        XCTAssertFalse(GitFileChange(path: "f", index: "?", worktree: "?").isStaged)
    }

    func testGraphLogParsingKeepsRefsAndSeparatorsInSubject() {
        let line = "* \u{1f}abcdef1234567890\u{1f}abcdef12\u{1f}Tester\u{1f}2026-05-28"
            + "\u{1f}HEAD -> main, tag: v1.0\u{1f}Add \u{1f} detail"
        let commits = GitLogParser.parse(line)
        XCTAssertEqual(commits.count, 1)
        XCTAssertEqual(commits[0].hash, "abcdef1234567890")
        XCTAssertEqual(commits[0].shortHash, "abcdef12")
        XCTAssertEqual(commits[0].graph, "* ")
        XCTAssertEqual(commits[0].refs, ["HEAD -> main", "tag: v1.0"])
        XCTAssertEqual(commits[0].subject, "Add \u{1f} detail")
        XCTAssertEqual(commits[0].graphDisplay, "*")
        XCTAssertEqual(GitLogParser.parse("\nnot a commit\n").count, 0)
    }

    func testUnifiedDiffParsesFilesHunksAndLineNumbers() {
        let text = """
        diff --git a/README.md b/README.md
        index 1111111..2222222 100644
        --- a/README.md
        +++ b/README.md
        @@ -1,2 +1,3 @@
         # Shinphony
        -old
        +new
        +extra
        """
        let document = DiffParser.parse(text)
        XCTAssertFalse(document.isEmpty)
        XCTAssertEqual(document.files.count, 1)
        let file = document.files[0]
        XCTAssertEqual(file.oldPath, "README.md")
        XCTAssertEqual(file.newPath, "README.md")
        XCTAssertEqual(file.displayPath, "README.md")
        XCTAssertEqual(file.hunks.count, 1)
        let hunk = file.hunks[0]
        XCTAssertEqual(hunk.oldStart, 1)
        XCTAssertEqual(hunk.oldCount, 2)
        XCTAssertEqual(hunk.newStart, 1)
        XCTAssertEqual(hunk.newCount, 3)
        XCTAssertEqual(hunk.lines.map(\.kind), [.context, .removed, .added, .added])
        XCTAssertEqual(hunk.lines[1].oldLine, 2)
        XCTAssertEqual(hunk.lines[2].newLine, 2)
    }

    func testModeOnlyDiffMapsToEmptyDocumentLikeCore() {
        let text = """
        diff --git a/script.sh b/script.sh
        old mode 100644
        new mode 100755
        """
        let document = DiffParser.parse(text)
        XCTAssertTrue(document.isEmpty)
        XCTAssertEqual(DiffDocument(files: []).isEmpty, true)
        let change = GitFileChange(path: "script.sh", index: "M", worktree: " ", diff: text)
        XCTAssertEqual(change.additions, 0)
        XCTAssertEqual(change.deletions, 0)
        XCTAssertEqual(change.changeSummary, "+0 -0")
        XCTAssertTrue(change.noUnifiedDiffMessage.contains("M  script.sh"))
    }

    func testQuotedBinaryDiffPathsWithSpaces() {
        let text = """
        diff --git "a/my file.bin" "b/my file.bin"
        index 1111111..2222222 100644
        Binary files "a/my file.bin" and "b/my file.bin" differ
        """
        let document = DiffParser.parse(text)
        XCTAssertEqual(document.files.count, 1)
        XCTAssertEqual(document.files[0].displayPath, "my file.bin")
        XCTAssertTrue(document.files[0].isBinary)
    }

    func testWindowsNoIndexDiffWithTemporaryEmptyFile() {
        let text = """
        diff --git a/C:/Users/tester/AppData/Local/Temp/tmp123 b/notes.txt
        new file mode 100644
        index 0000000..2222222
        --- a/C:/Users/tester/AppData/Local/Temp/tmp123
        +++ b/notes.txt
        @@ -0,0 +1 @@
        +new note
        """
        let document = DiffParser.parse(text)
        XCTAssertEqual(document.files.count, 1)
        XCTAssertEqual(document.files[0].displayPath, "notes.txt")
        XCTAssertEqual(document.files[0].hunks[0].lines.first?.content, "new note")
    }

    func testDiffHeaderPathsWithUnquotedSpaces() {
        let text = """
        diff --git a/src/new file.swift b/src/new file.swift
        index 1111111..2222222 100644
        --- a/src/new file.swift
        +++ b/src/new file.swift
        @@ -1 +1 @@
        -old
        +new
        """
        let document = DiffParser.parse(text)
        XCTAssertEqual(document.files.count, 1)
        XCTAssertEqual(document.files[0].oldPath, "src/new file.swift")
        XCTAssertEqual(document.files[0].newPath, "src/new file.swift")
    }

    func testSummarizesGitFileChangeAdditionsAndDeletions() {
        let diff = """
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1,2 +1,2 @@
        -one
        -two
        +one
        +two
        +three
        """
        let change = GitFileChange(path: "f", index: "M", worktree: " ", diff: diff)
        XCTAssertEqual(change.additions, 3)
        XCTAssertEqual(change.deletions, 2)
        XCTAssertEqual(change.changeSummary, "+3 -2")
    }

    func testCommitDetailLinesMatchWorkspaceKinds() {
        let text = """
        commit abcdef1234567890
        Author: Tester <carol@example.invalid>
        AuthorDate: 2026-05-28

            Add commit detail

         README.md | 2 ++
         1 file changed, 2 insertions(+)

        diff --git a/README.md b/README.md
        index 1111111..2222222 100644
        --- a/README.md
        +++ b/README.md
        @@ -1 +1,2 @@
         # Shinphony
        +extra
        """
        let lines = GitCommitDetailLine.parse(text)
        XCTAssertEqual(lines.first?.kind, .commit)
        XCTAssertEqual(lines[1].kind, .commitMetadata)
        XCTAssertEqual(lines.first { $0.text.contains("Add commit detail") && $0.kind == .message }?.kind, .message)
        XCTAssertEqual(lines.first { $0.text.contains("|") }?.kind, .stat)
        XCTAssertEqual(lines.first { $0.text.hasPrefix("@@") }?.kind, .hunk)
        XCTAssertEqual(lines.first { $0.text == "+extra" }?.kind, .added)
        XCTAssertEqual(GitCommitDetailLineKind.commit.marker, "c")
        XCTAssertEqual(GitCommitDetailLineKind.added.startsDiffSection, true)
        XCTAssertEqual(GitCommitDetailLineKind.message.startsDiffSection, false)
    }

    func testLegacyLogUsesRecordSeparator() {
        let text = "abc\u{1f}Tester\u{1f}2026-05-28\u{1f}Subject\u{1e}"
            + "def\u{1f}Tester\u{1f}2026-05-27\u{1f}Other\u{1e}"
        let commits = GitLogParser.parse(text)
        XCTAssertEqual(commits.map(\.hash), ["abc", "def"])
        XCTAssertEqual(commits[1].subject, "Other")
    }
}
