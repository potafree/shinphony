import XCTest
@testable import TerminalUI

final class CopyTextCleanupTests: XCTestCase {
    func testJoinsProseTrimsPaddingAndPreservesParagraphSeparators() throws {
        XCTAssertEqual(try CanvasCopy.tidy("Hello there  \r\nworld.   \r\n  \r\nNext\r\nparagraph."),
                       "Hello there world.\n\nNext paragraph.")
    }

    func testQuotePrefixesRequireExplicitOptIn() throws {
        let source = "  > a quoted\n  > message\n  >\n  > second paragraph"
        XCTAssertEqual(try CanvasCopy.tidy(source), source)
        XCTAssertEqual(try CanvasCopy.tidy(source, options: TerminalCopyOptions(removeQuotePrefix: true)),
                       "a quoted message\n\nsecond paragraph")
    }

    func testOnlyRemovesOneQuoteLevelAndPreservesNestedStructure() throws {
        XCTAssertEqual(try CanvasCopy.tidy("> > nested\n> > quote", options: TerminalCopyOptions(removeQuotePrefix: true)),
                       "> nested\n> quote")
    }

    func testBrokenURLNeverGetsSpaceInsertedRepairOptional() throws {
        let source = "PR:\nhttps://example.com/ii-infr\nas-mono/pull/444"
        XCTAssertEqual(try CanvasCopy.tidy(source),
                       "PR: https://example.com/ii-infr\nas-mono/pull/444")
        XCTAssertEqual(try CanvasCopy.tidy(source, options: TerminalCopyOptions(repairLinks: true)),
                       "PR: https://example.com/ii-infras-mono/pull/444")
    }

    func testRepairDoesNotAbsorbNextSentenceOrIndependentURL() throws {
        XCTAssertEqual(try CanvasCopy.tidy("https://example.com\nNext sentence.\nhttps://other.example/path",
                                           options: TerminalCopyOptions(repairLinks: true)),
                       "https://example.com Next sentence. https://other.example/path")
    }

    func testJoinsURLPathDigitsWithoutInsertingSpaces() throws {
        XCTAssertEqual(try CanvasCopy.tidy("https://example.com/pull/\n444", options: TerminalCopyOptions(repairLinks: true)),
                       "https://example.com/pull/444")
    }

    func testChineseAndJapaneseWrapDoesNotGainSpacesMixedTextRetainsSeparation() throws {
        XCTAssertEqual(try CanvasCopy.tidy("这是一个\n测试。\n\n日本語の\nテスト\n\n使用\nOpenAI"),
                       "这是一个测试。\n\n日本語のテスト\n\n使用 OpenAI")
    }

    func testPreservesStructuredBlocks() throws {
        for source in [
            "- first item\n  continued\n- second item",
            "1. one\n2. two",
            "    def run():  \n        return 1\n    run()",
            "```python\ndef foo():  \n    return 1\n\n```",
            "~~~\ntext  \n```\nmore text\n~~~",
            "[INFO] starting\n[ERROR] failed",
            "2026-09-14 10:00 first\n2026-09-14 10:01 second",
            "Traceback:\n    at main\n    at run",
            "{\n  \"hello\": \"world\"\n}",
            "A | B\n--|--\nC | D",
            "$ echo hello\nworld",
            "# heading\nbody",
            "git status\ngit diff",
            "NAME  STATUS\napi   ready",
            "import example\nfrom module import name"
        ] {
            XCTAssertEqual(try CanvasCopy.tidy(source), source, source)
        }
    }

    func testBlankLinesInsideFenceRemainByteForByteIntact() throws {
        let source = "Before\nparagraph\n\n````\nx  \n \n```\ny\n````\n\nAfter\nparagraph"
        XCTAssertEqual(try CanvasCopy.tidy(source),
                       "Before paragraph\n\n````\nx  \n \n```\ny\n````\n\nAfter paragraph")
    }

    func testJoinCanBeDisabledWithoutDiscardingLineBoundaries() throws {
        XCTAssertEqual(try CanvasCopy.tidy("One  \n  two  \n\nThree", options: TerminalCopyOptions(joinParagraphs: false)),
                       "One\n  two\n\nThree")
    }

    func testSizeGuardRejectsRatherThanTruncates() {
        XCTAssertThrowsError(try CanvasCopy.tidy(String(repeating: "x", count: CanvasCopy.previewLimit + 1))) { error in
            XCTAssertEqual(error as? CanvasCopyError, .tooLarge)
        }
        XCTAssertEqual(try? CanvasCopy.tidy(String(repeating: "x", count: CanvasCopy.previewLimit)).count, CanvasCopy.previewLimit)
    }

    func testEmptyTextAndLeadingTrailingBlankLinesRetained() throws {
        XCTAssertEqual(try CanvasCopy.tidy(""), "")
        XCTAssertEqual(try CanvasCopy.tidy("\nhello\nworld\n\n"), "\nhello world\n\n")
    }

    func testReportedTerminalProseBecomesReadableWithQuoteAndURLOptions() throws {
        let source = "E2B AWS-dev has been safely scaled down from 4 \n"
            + "  > client nodes to 2. We also reduced the sandbox \n"
            + "  > admission limit from 50 to 25. Both remaining  \n"
            + "  > nodes are healthy.\n  >  \n"
            + "  > This should save roughly $1.35k/month. E2B is  "
            + "\n  > still expected to cost around $4.1k–$4.3k/month"
            + "\n  > because storage holds 90.7 TiB.\n  > \n"
            + "  > PR: https://example.com/ii-infr\nas-mono/pull/444"
        let expected = "E2B AWS-dev has been safely scaled down from 4 client nodes to 2. "
            + "We also reduced the sandbox admission limit from 50 to 25. Both remaining nodes are healthy.\n\n"
            + "This should save roughly $1.35k/month. E2B is still expected to cost around $4.1k–$4.3k/month "
            + "because storage holds 90.7 TiB.\n\nPR: https://example.com/ii-infras-mono/pull/444"
        XCTAssertEqual(try CanvasCopy.tidy(source, options: TerminalCopyOptions(removeQuotePrefix: true, repairLinks: true)), expected)
    }

    func testOneLineTUIWrappedCommandCopiesAsCommand() {
        let command = "$e=[char]27; function S($s,$m){ $b=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($m)); [Console]::Write(\"$e]7501;state=${s}:app=build:msg=$b$e\\\") }; S working 'Building'; Start-Sleep 5; S 'blocked:kind=permission' 'Approve?'; Start-Sleep 20; S done 'Done'; Start-Sleep 5"
        let rows = [
            "  $e=[char]27; function S($s,$m){",
            "  $b=[Convert]::ToBase64String([Text.Encoding]::U",
            "  TF8.GetBytes($m)); [Console]::Write(\"$e]7501;st",
            "  ate=${s}:app=build:msg=$b$e\\\") }; S working",
            "  'Building'; Start-Sleep 5; S",
            "  'blocked:kind=permission' 'Approve?';",
            "  Start-Sleep 20; S done 'Done'; Start-Sleep 5"
        ]
        XCTAssertEqual(CanvasCopy.joinRows(rows.joined(separator: "\n")), command)
    }

    func testOneLineWordWrappedRowFillingWidthKeepsItsSpace() {
        XCTAssertEqual(CanvasCopy.joinRows("  hello world\n  foo bar"), "hello world foo bar")
    }

    func testOneLineBlankRowsAndTrailingPaddingGoAway() {
        XCTAssertEqual(CanvasCopy.joinRows("  one   \n\n  two  \n"), "one two")
    }

    func testOneLineWideCharactersCountTwoColumns() {
        XCTAssertEqual(CanvasCopy.joinRows("中文中文中文\n中文 x"), "中文中文中文中文 x")
    }
}
