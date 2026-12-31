import Foundation
import TerminalCore
@testable import TerminalUI
import XCTest

/// #958 PR C (F6): the two-confidence file-path grammar. `.high` links open on a single tap; `.low` links are
/// reachable only from the long-press menu; the negative corpus yields no `.high` link. The URL-only scan used by
/// the underline refresh never runs the file grammar.
final class TerminalLinkConfidenceTests: XCTestCase {
    private func fileLink(_ line: String, _ needle: String, file: StaticString = #filePath, line number: UInt = #line)
        -> TerminalLink? {
        guard let range = line.range(of: needle) else {
            XCTFail("needle \(needle) not in \(line)", file: file, line: number)
            return nil
        }
        let column = line.distance(from: line.startIndex, to: range.lowerBound) + needle.count / 2
        return TerminalLinkDetector.link(in: line, column: column)
    }

    private func highFileLinks(_ line: String) -> [TerminalLink] {
        TerminalLinkDetector.links(in: line).filter { $0.isFileLink && $0.confidence == .high }
    }

    // MARK: .high

    func testExplicitPrefixesAreHighConfidence() {
        for (line, path) in [
            ("see ./README.md now", "./README.md"),
            ("at /srv/app/build/output.log", "/srv/app/build/output.log"),
            ("in ~/notes/today.txt", "~/notes/today.txt"),
            ("run .\\scripts\\build.ps1", ".\\scripts\\build.ps1"),
            ("open C:\\Users\\me\\a.txt", "C:\\Users\\me\\a.txt"),
        ] {
            let link = fileLink(line, path)
            XCTAssertEqual(link?.filePath, path, line)
            XCTAssertEqual(link?.confidence, .high, line)
            XCTAssertEqual(link?.opensOnSingleTap, true, line)
        }
    }

    func testParentPrefixWithLineAndColumnKeepsTheAnchorApart() {
        let link = fileLink("error at ../x.swift:42:5 here", "../x.swift:42:5")
        XCTAssertEqual(link?.text, "../x.swift:42:5")
        XCTAssertEqual(link?.filePath, "../x.swift")
        XCTAssertEqual(link?.lineRange, TerminalLineRange(start: 42, end: nil, column: 5))
        XCTAssertEqual(link?.confidence, .high)
    }

    func testRelativePathWithAllowlistedExtensionIsHigh() {
        let link = fileLink("wrote docs/foo.md, done", "docs/foo.md")
        XCTAssertEqual(link?.text, "docs/foo.md")
        XCTAssertEqual(link?.filePath, "docs/foo.md")
        XCTAssertNil(link?.lineRange)
        XCTAssertEqual(link?.confidence, .high)
        XCTAssertEqual(link?.isDirectoryHint, false)
    }

    func testSingleSegmentNameWithLineAnchorIsHigh() {
        let link = fileLink("Edited AppM5.swift:589", "AppM5.swift:589")
        XCTAssertEqual(link?.filePath, "AppM5.swift")
        XCTAssertEqual(link?.lineRange, TerminalLineRange(start: 589, end: nil, column: nil))
        XCTAssertEqual(link?.confidence, .high)
    }

    func testHashLineRangeAnchorIsParsed() {
        let link = fileLink("see src/a.swift#L10-L20.", "src/a.swift#L10-L20")
        XCTAssertEqual(link?.filePath, "src/a.swift")
        XCTAssertEqual(link?.lineRange, TerminalLineRange(start: 10, end: 20, column: nil))
        XCTAssertEqual(link?.confidence, .high)
    }

    func testMarkdownLinkDestinationOpensFromItsText() {
        let line = "Read [spec](docs/foo.md#L10-L20) first"
        let link = TerminalLinkDetector.link(in: line, column: 7)
        XCTAssertEqual(link?.filePath, "docs/foo.md")
        XCTAssertEqual(link?.lineRange, TerminalLineRange(start: 10, end: 20, column: nil))
        XCTAssertEqual(link?.confidence, .high)
        XCTAssertEqual(link?.text, "[spec](docs/foo.md#L10-L20)")
        XCTAssertNil(TerminalLinkDetector.link(in: "[web](https://x.test/a)", column: 2)?.filePath)
    }

    func testRelativeOSC8HyperlinkIsAHighFileLink() throws {
        let terminal = try Terminal(cols: 60, rows: 4)
        defer { terminal.close() }
        terminal.writeString("see \u{1B}]8;;docs/foo.md#L12\u{07}the docs\u{1B}]8;;\u{07} now")
        let link = try XCTUnwrap(TerminalBufferLinks.link(at: CellPos(col: 6, row: 0), in: terminal))
        XCTAssertEqual(link.kind, .osc8)
        XCTAssertEqual(link.text, "the docs")
        XCTAssertEqual(link.filePath, "docs/foo.md")
        XCTAssertEqual(link.lineRange, TerminalLineRange(start: 12, end: nil, column: nil))
        XCTAssertEqual(link.confidence, .high)
        XCTAssertTrue(link.isFileLink)
    }

    func testTwoSlashFileURIRecoversTheRelativePathButKeepsHostForms() {
        let relative = fileLink("open file://docs/foo.md now", "file://docs/foo.md")
        XCTAssertEqual(relative?.showInFilesPath, "docs/foo.md")
        XCTAssertEqual(relative?.confidence, .high)
        let hosted = fileLink("ls file://demo-host/Users/me/a.txt", "file://demo-host/Users/me/a.txt")
        XCTAssertEqual(hosted?.showInFilesPath, "/Users/me/a.txt")
        let absolute = fileLink("see file:///tmp/a%20b.txt#L3", "file:///tmp/a%20b.txt#L3")
        XCTAssertEqual(absolute?.showInFilesPath, "/tmp/a b.txt")
        XCTAssertEqual(absolute?.lineRange, TerminalLineRange(start: 3, end: nil, column: nil))
    }

    func testDiffGitHeadersLinkThePathAfterTheSidePrefix() {
        let line = "diff --git a/src/a.swift b/src/a.swift"
        let links = TerminalLinkDetector.links(in: line).filter(\.isFileLink)
        XCTAssertEqual(links.map(\.filePath), ["src/a.swift", "src/a.swift"])
        XCTAssertEqual(links.map(\.start), [13, 27])
        XCTAssertTrue(links.allSatisfy { $0.confidence == .high })
        XCTAssertNil(TerminalLinkDetector.link(in: line, column: 11), "the a/ side prefix is not part of the link")
        XCTAssertEqual(TerminalLinkDetector.links(in: "--- a/lib/x.rs").first?.filePath, "lib/x.rs")
        XCTAssertEqual(TerminalLinkDetector.links(in: "+++ b/lib/x.rs").first?.filePath, "lib/x.rs")
    }

    func testWellKnownFileNamesAndImagePathsAreHigh() {
        for (line, path) in [
            ("edit docker/Dockerfile", "docker/Dockerfile"),
            ("see native-ios/AGENTS.md", "native-ios/AGENTS.md"),
            ("saved ./assets/banner.webp", "./assets/banner.webp"),
            ("saved build/out/screen.jpg", "build/out/screen.jpg"),
            ("saved ~/Pictures/shot.heic", "~/Pictures/shot.heic"),
            ("open .github/workflows/ci.yml", ".github/workflows/ci.yml"),
        ] {
            let link = fileLink(line, path)
            XCTAssertEqual(link?.filePath, path, line)
            XCTAssertEqual(link?.confidence, .high, line)
        }
    }

    // MARK: .low

    func testExtensionlessMultiSegmentPathIsLowAndMenuOnly() {
        let link = fileLink("cd native-ios/Packages/TerminalUI", "native-ios/Packages/TerminalUI")
        XCTAssertEqual(link?.filePath, "native-ios/Packages/TerminalUI")
        XCTAssertEqual(link?.confidence, .low)
        XCTAssertEqual(link?.opensOnSingleTap, false)
        XCTAssertEqual(link?.isDirectoryHint, false)
        XCTAssertEqual(link.map(TerminalLinkMenu.items(for:)), [.open, .copy, .showInFiles])
    }

    func testTrailingSlashDirectoryIsLowWithADirectoryHint() {
        let link = fileLink("ls docs/iterations/ now", "docs/iterations/")
        XCTAssertEqual(link?.text, "docs/iterations/")
        XCTAssertEqual(link?.filePath, "docs/iterations")
        XCTAssertEqual(link?.confidence, .low)
        XCTAssertEqual(link?.isDirectoryHint, true)
        let explicit = fileLink("ls /srv/app/ now", "/srv/app/")
        XCTAssertEqual(explicit?.filePath, "/srv/app")
        XCTAssertEqual(explicit?.isDirectoryHint, true)
        XCTAssertEqual(explicit?.confidence, .high)
    }

    func testQuotedSingleNamesAreLowAndBareNamesStayInert() {
        let quoted = fileLink("run `unknown.custom` now", "unknown.custom")
        XCTAssertEqual(quoted?.filePath, "unknown.custom")
        XCTAssertEqual(quoted?.confidence, .low)
        XCTAssertEqual(fileLink("open 'notes.md' later", "notes.md")?.confidence, .low)
        XCTAssertNil(fileLink("unknown.custom in prose", "unknown.custom"))
        XCTAssertNil(fileLink("see notes.md in prose", "notes.md"), "OD-3: a bare name stays inert")
    }

    // MARK: Negative corpus

    static let negativeCorpus = [
        "sed 's/old/new/g' file", "s/foo/bar/", "read/write/execute", "iOS/iPadOS/macOS",
        "vercel/next.js", "d3/d3.js", "docs.rs/tokio/latest", "bun.sh/install", "localhost:3000/api/users",
        "ghcr.io/org/img:1.25", "user@host:path/file.txt", "support@example.invalid:org/repo.git", "//todo/cleanup",
        "1.3.2", "14/14", "2026/12/23", "198.51.100.2/24", "MB/s", "I/O", "origin/main",
        "refs/heads/feat/x", "claude/codex/agy/pi/omp", "en/zh-Hans/zh-Hant", "feat/l10n/pr3",
        "src/**/*.ts", "a//b.txt", "notes.md", "AGENTS.md", "and/or",
    ]

    func testNegativeCorpusYieldsNoHighConfidenceLink() {
        for line in Self.negativeCorpus {
            XCTAssertEqual(highFileLinks(line).map(\.text), [], line)
            XCTAssertEqual(highFileLinks("  \(line)  ").map(\.text), [], "padded \(line)")
        }
    }

    /// Representative lines in the shape of `agy`, Claude Code, `git`, `cargo` and `xcodebuild` output (written for
    /// this test, not captured from a device): only the paths named on the right are high-confidence links.
    static let transcriptFixtures: [(String, [String])] = [
        ("⏺ Update(native-ios/App/AppM5.swift)", ["native-ios/App/AppM5.swift"]),
        ("  ⎿  Updated native-ios/App/AppM5.swift with 3 additions and 1 removal", ["native-ios/App/AppM5.swift"]),
        ("  Read 120 lines (ctrl+r to expand)", []),
        ("✦ I'll read/write the config and check iOS/iPadOS/macOS support.", []),
        ("  Tests: 14/14 passed in 1.3.2s", []),
        (" 3 files changed, 42 insertions(+), 7 deletions(-)", []),
        (" src/lib.rs | 12 ++++++------", ["src/lib.rs"]),
        ("Your branch is up to date with 'origin/main'.", []),
        ("   Compiling tokio v1.40.0", []),
        ("  --> src/main.rs:10:5", ["src/main.rs"]),
        ("warning: unused import: `std::io::Read`", []),
        ("/Users/me/repo/App/AppM5.swift:12:3: error: cannot find 'x' in scope", ["/Users/me/repo/App/AppM5.swift"]),
        ("** BUILD SUCCEEDED ** [12.3 sec]", []),
        ("npm i vercel/next.js && curl bun.sh/install | sh", []),
        ("docker pull ghcr.io/org/img:1.25 && open localhost:3000/api/users", []),
    ]

    func testTranscriptFixturesOnlyLinkRealPathsAsHigh() {
        for (line, expected) in Self.transcriptFixtures {
            XCTAssertEqual(highFileLinks(line).compactMap(\.filePath), expected, line)
        }
    }

    // MARK: Structure and scan split

    func testFileTargetCarriesThePathLineRangeHintAndConfidence() {
        let link = fileLink("at ../x.swift:42:5", "../x.swift:42:5")
        XCTAssertEqual(link?.fileTarget, TerminalFileLinkTarget(
            path: "../x.swift", lineRange: TerminalLineRange(start: 42, end: nil, column: 5),
            isDirectoryHint: false, confidence: .high))
        XCTAssertEqual(link?.fileTarget?.isRelative, true)
        XCTAssertEqual(fileLink("at /srv/a.txt", "/srv/a.txt")?.fileTarget?.isRelative, false)
        XCTAssertEqual(fileLink("at ~/a/b.txt", "~/a/b.txt")?.fileTarget?.isRelative, false)
        XCTAssertNil(TerminalLinkDetector.link(in: "https://example.com/a", column: 3)?.fileTarget)
    }

    func testURLOnlyScanRunsNoFileGrammarAndMatchesTheURLSubset() throws {
        let terminal = try Terminal(cols: 200, rows: 60)
        defer { terminal.close() }
        for row in 0 ..< 60 {
            terminal.writeString("\(row) see docs/foo_\(row).md and https://example.com/\(row) and /srv/app/a_\(row).log"
                + " plus \u{1B}]8;;https://osc8.example/\(row)\u{07}osc\u{1B}]8;;\u{07}"
                + " and \u{1B}]8;;file:///tmp/f\(row).txt\u{07}file\u{1B}]8;;\u{07}"
                + (row < 59 ? "\r\n" : ""))
        }
        let rows = 0 ... 59
        let full = TerminalBufferLinks.links(inRows: rows, in: terminal)
        TerminalLinkDetector.resetFileGrammarScans()
        let urls = TerminalBufferLinks.urlLinks(inRows: rows, in: terminal)
        XCTAssertEqual(TerminalLinkDetector.fileGrammarScans, 0, "the underline scan runs no file grammar")
        XCTAssertEqual(urls.map(\.text), full.filter { !$0.isFileLink }.map(\.text))
        XCTAssertEqual(urls.count, 120)
        XCTAssertTrue(urls.allSatisfy { !$0.isFileLink })

        func median(_ body: () -> Void) -> Double {
            var samples: [Double] = []
            for _ in 0 ..< 7 {
                let start = DispatchTime.now().uptimeNanoseconds
                body()
                samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            }
            return samples.sorted()[3]
        }
        let fullMs = median { _ = TerminalBufferLinks.links(inRows: rows, in: terminal) }
        let urlMs = median { _ = TerminalBufferLinks.urlLinks(inRows: rows, in: terminal) }
        print("link-scan 200x60: full \(String(format: "%.2f", fullMs)) ms, url-only \(String(format: "%.2f", urlMs)) ms")
        XCTAssertLessThanOrEqual(urlMs, fullMs * 1.10, "the url-only scan costs no more than the full scan")
    }
}
