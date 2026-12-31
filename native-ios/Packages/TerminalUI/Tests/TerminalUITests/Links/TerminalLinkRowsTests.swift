import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

final class TerminalLinkRowsTests: XCTestCase {
    func testFindsTerminalLinksAtTappedColumn() {
        let link = TerminalLinkDetector.link(in: "open https://example.com/docs now", column: 12)
        XCTAssertEqual(link?.text, "https://example.com/docs")
        XCTAssertEqual(link?.uri?.absoluteString, "https://example.com/docs")
        XCTAssertEqual(link?.start, 5)
        XCTAssertEqual(link?.end, 29)
    }

    func testTrimsTerminalLinkPunctuationAndIgnoresNearbyText() {
        let line = "see (https://example.com/docs), then continue"
        XCTAssertEqual(TerminalLinkDetector.link(in: line, column: 6)?.text, "https://example.com/docs")
        XCTAssertNil(TerminalLinkDetector.link(in: line, column: 30))
        XCTAssertNil(TerminalLinkDetector.link(in: line, column: 0))
    }

    func testNormalizesWWWLinksToHTTPSURIs() {
        let link = TerminalLinkDetector.link(in: "visit WWW.example.com/app", column: 8)
        XCTAssertEqual(link?.text, "WWW.example.com/app")
        XCTAssertEqual(link?.uri?.absoluteString.lowercased(), "https://www.example.com/app")
    }

    func testKeepsBalancedURLParenthesesAndTrimsSentencePunctuation() {
        let line = "read https://en.wikipedia.org/wiki/Function_(mathematics), next"
        XCTAssertEqual(TerminalLinkDetector.link(in: line, column: 20)?.text,
                       "https://en.wikipedia.org/wiki/Function_(mathematics)")
    }

    func testFindsEveryValidLinkInLogicalLine() {
        let links = TerminalLinkDetector.links(in: "docs https://example.com and www.example.org/help.")
        XCTAssertEqual(links.map(\.text), ["https://example.com", "www.example.org/help"])
        XCTAssertEqual(links.last?.uri?.absoluteString, "https://www.example.org/help")
    }

    func testFilePathInLineIsDetectedAndTapResolvesShowInFiles() {
        let line = "open /srv/app/build/output.log now"
        let link = TerminalLinkDetector.link(in: line, column: 8)
        XCTAssertEqual(link?.kind, .filePath)
        XCTAssertEqual(link?.filePath, "/srv/app/build/output.log")
        XCTAssertEqual(link?.activation, .showInFiles("/srv/app/build/output.log"))
        XCTAssertNil(TerminalLinkDetector.link(in: line, column: 0))
    }

    func testFilePathDoesNotOverlapURL() {
        let links = TerminalLinkDetector.links(in: "see https://example.com/a/b.png and /tmp/x.txt")
        XCTAssertEqual(links.map(\.text), ["https://example.com/a/b.png", "/tmp/x.txt"])
        XCTAssertEqual(links.first?.kind, .url)
        XCTAssertEqual(links.last?.kind, .filePath)
    }

    func testFindsTerminalLinksFromBufferCoordinates() throws {
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        terminal.writeString("Logs: https://example.com/build/42")
        let link = TerminalBufferLinks.link(at: CellPos(col: 12, row: 0), in: terminal)
        XCTAssertEqual(link?.uri?.absoluteString, "https://example.com/build/42")
        XCTAssertEqual(link?.bufferStart, CellPos(col: 6, row: 0))
        XCTAssertEqual(link?.bufferEnd, CellPos(col: 34, row: 0))
    }

    func testMapsLinksAfterWideCharactersToCellCoordinates() throws {
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        try terminal.resize(cols: 48, rows: 2)
        terminal.writeString("中文 https://example.com/docs")
        let link = TerminalBufferLinks.link(at: CellPos(col: 12, row: 0), in: terminal)
        XCTAssertEqual(link?.text, "https://example.com/docs")
        XCTAssertEqual(link?.bufferStart, CellPos(col: 5, row: 0))
        XCTAssertEqual(link?.bufferEnd, CellPos(col: 29, row: 0))
    }

    func testFindsAndMapsURLAcrossWrappedTerminalRows() throws {
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        try terminal.resize(cols: 12, rows: 4)
        terminal.writeString("go https://example.com/path")
        XCTAssertTrue(terminal.rowIsWrapContinuation(1))
        let link = TerminalBufferLinks.link(at: CellPos(col: 3, row: 1), in: terminal)
        XCTAssertEqual(link?.text, "https://example.com/path")
        XCTAssertEqual(link?.bufferStart, CellPos(col: 3, row: 0))
        XCTAssertEqual(link?.bufferEnd, CellPos(col: 3, row: 2))
    }

    func testEnumeratesWrappedLinkForVisibleRowDecoration() throws {
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        try terminal.resize(cols: 12, rows: 4)
        terminal.writeString("go https://example.com/path")
        let links = TerminalBufferLinks.links(inRows: 1...1, in: terminal)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.text, "https://example.com/path")
        XCTAssertEqual(links.first?.bufferStart, CellPos(col: 3, row: 0))
        XCTAssertEqual(links.first?.bufferEnd, CellPos(col: 3, row: 2))
        let decoration = TerminalBufferLinks.decorationRanges(inRows: 1...1, in: terminal)
        XCTAssertEqual(decoration, [SelectionRange(start: CellPos(col: 0, row: 1), end: CellPos(col: 12, row: 1))])
    }

    /// NR-HITCH: a wrapped line that starts in the scanned rows and carries
    /// a link only on its rows below them trapped on `lower...upper` with
    /// lower > upper (an inverted ClosedRange).
    func testDecorationSkipsLinksOfAWrappedLineBelowTheScannedRows() throws {
        let terminal = try Terminal(cols: 12, rows: 6)
        defer { terminal.close() }
        terminal.writeString("plain words and more words https://example.com/p")
        let links = TerminalBufferLinks.links(inRows: 0...0, in: terminal)
        XCTAssertEqual(links.map(\.text), ["https://example.com/p"])
        XCTAssertGreaterThan(links.first?.bufferStart?.row ?? 0, 0, "precondition: the link is below the scanned row")
        XCTAssertEqual(TerminalBufferLinks.decorationRanges(inRows: 0...0, in: terminal), [])
        let start = try XCTUnwrap(links.first?.bufferStart?.row)
        let all = TerminalBufferLinks.decorationRanges(of: links, inRows: 0...5, in: terminal)
        XCTAssertFalse(all.isEmpty)
        XCTAssertTrue(all.allSatisfy { $0.start.row >= start }, "\(all)")
    }

    func testCodexSchemeOnlyHardWrapIsTappableOnBothIndentedRows() throws {
        let url = "http://localhost:4174/"
        let terminal = try Terminal(cols: 32, rows: 5)
        defer { terminal.close() }
        terminal.writeString("  Preview: \u{1B}[4m\u{1B}]8;;\(url)\u{07}http://\u{1B}[0m\u{1B}]8;;\u{07}\r\n  \u{1B}[4m\u{1B}]8;;\(url)\u{07}localhost:4174/\u{1B}[0m\u{1B}]8;;\u{07}")
        XCTAssertFalse(terminal.rowIsWrapContinuation(1))
        for point in [CellPos(col: 13, row: 0), CellPos(col: 5, row: 1)] {
            let link = TerminalBufferLinks.link(at: point, in: terminal)
            XCTAssertEqual(link?.uri?.absoluteString, url)
            XCTAssertEqual(link?.bufferStart, CellPos(col: 11, row: 0))
            XCTAssertEqual(link?.bufferEnd, CellPos(col: 17, row: 1))
            let selection = SelectionRange(start: link!.bufferStart!, end: link!.bufferEnd!)
            XCTAssertEqual(TerminalBufferLinks.link(forSelection: selection, in: terminal)?.text, url)
        }
        XCTAssertEqual(TerminalBufferLinks.links(inRows: 1...1, in: terminal).map(\.text), [url])
        XCTAssertEqual(TerminalBufferLinks.decorationRanges(inRows: 0...4, in: terminal).map { "\($0.start.col),\($0.start.row)-\($0.end.col),\($0.end.row)" },
                       ["11,0-18,0", "2,1-17,1"])
        XCTAssertEqual(TerminalBufferLinks.decorationRanges(inRows: 1...1, in: terminal).map { "\($0.start.col),\($0.start.row)-\($0.end.col),\($0.end.row)" },
                       ["2,1-17,1"])
        XCTAssertNil(TerminalBufferLinks.link(at: CellPos(col: 0, row: 1), in: terminal))
        XCTAssertNil(TerminalBufferLinks.link(at: CellPos(col: 7, row: 0), in: terminal))
    }

    func testSchemeContinuationValidatesStyleAndNeverExtendsHostname() throws {
        for tail in ["\u{1B}[0mlocalhost:4174/", "\u{1B}[4;31mlocalhost:4174/",
                     "\u{1B}[4mhttps://other.test/", "\u{1B}[4muser:secret@other.test/",
                     "\u{1B}[4mlocalhost:99999/", "\u{1B}[4m/path"] {
            let terminal = try Terminal(cols: 40, rows: 4)
            defer { terminal.close() }
            terminal.writeString("Preview: \u{1B}[4mhttp://\u{1B}[0m\r\n  \(tail)")
            XCTAssertNil(TerminalBufferLinks.link(at: CellPos(col: 12, row: 0), in: terminal), tail)
        }
    }

    func testHTTPSBareSchemeUsesLiteralHostnameQueryAndFragment() throws {
        let terminal = try Terminal(cols: 60, rows: 4)
        defer { terminal.close() }
        terminal.writeString("  Preview: \u{1B}[4mhttps://\u{1B}[0m\r\n  \u{1B}[4mexample.com:8443/a?q=a%20b#c\u{1B}[0m")
        XCTAssertEqual(TerminalBufferLinks.link(at: CellPos(col: 4, row: 1), in: terminal)?.text,
                       "https://example.com:8443/a?q=a%20b#c")
    }

    func testRecoversTmuxPaintedWrappedLinkFromEitherRow() throws {
        for url in ["http://192.0.2.13:1241/codex/watch?project=donkey-motion",
                    "http://192.0.2.13:1241/codex/static/illustrated.html?story=donkey"] {
            let terminal = try paintedLink(url)
            defer { terminal.close() }
            for point in [CellPos(col: 8, row: 0), CellPos(col: 2, row: 1)] {
                let link = TerminalBufferLinks.link(at: point, in: terminal)
                XCTAssertEqual(link?.text, url)
                XCTAssertEqual(link?.uri?.absoluteString, url)
                XCTAssertEqual(link?.bufferStart, CellPos(col: 3, row: 0))
                XCTAssertEqual(link?.bufferEnd, CellPos(col: url.count + 3 - 51, row: 1))
            }
            let tail = TerminalBufferLinks.links(inRows: 1...1, in: terminal)
            XCTAssertEqual(tail.map(\.text), [url])
            let link = tail[0]
            let whole = SelectionRange(start: link.bufferStart!, end: link.bufferEnd!)
            XCTAssertEqual(TerminalBufferLinks.link(forSelection: whole, in: terminal)?.text, url)
            let partial = SelectionRange(start: CellPos(col: 8, row: 0), end: link.bufferEnd!)
            XCTAssertNil(TerminalBufferLinks.link(forSelection: partial, in: terminal))
        }
    }

    func testPreservesQueryEscapesAndFragmentAcrossMultiplePaintedRows() throws {
        let url = "http://192.0.2.13:1241/codex/watch?project=donkey-motion&name=a%20b#part"
        for columns in stride(from: 31, through: 66, by: 1) {
            let terminal = try paintedLink(url, columns: columns)
            defer { terminal.close() }
            let end = CellPos(col: (3 + url.count) % columns, row: (3 + url.count) / columns)
            let first = TerminalBufferLinks.link(at: CellPos(col: 8, row: 0), in: terminal)
            XCTAssertEqual(first?.text, url, "width \(columns)")
            XCTAssertEqual(first?.uri?.absoluteString, url, "width \(columns)")
            XCTAssertEqual(first?.bufferEnd, end, "width \(columns)")
            for row in 1...(3 + url.count - 1) / columns {
                XCTAssertEqual(TerminalBufferLinks.link(at: CellPos(col: 0, row: row), in: terminal)?.text, url, "width \(columns) row \(row)")
            }
        }
    }

    func testDoesNotJoinNextRowWithDifferentStyle() throws {
        let url = "http://host/path/".padding(toLength: 32, withPad: "a", startingAt: 0)
        for style in ["\u{1B}[0;36m", "\u{1B}[4;31m", "\u{1B}[0m"] {
            let terminal = try Terminal(cols: 32, rows: 4)
            defer { terminal.close() }
            terminal.writeString("\u{1B}[4;36m\(url)\u{1B}[2;1H\(style)next")
            XCTAssertEqual(TerminalBufferLinks.link(at: CellPos(col: 8, row: 0), in: terminal)?.text, url)
        }
    }

    func testDoesNotJoinIndentedRowOrSecondURL() throws {
        let url = "http://host/path/".padding(toLength: 32, withPad: "a", startingAt: 0)
        for tail in [" next", "http://other/path", "https://other/path", "www.other.test"] {
            let terminal = try Terminal(cols: 32, rows: 4)
            defer { terminal.close() }
            terminal.writeString("\u{1B}[4;36m\(url)\u{1B}[2;1H\(tail)")
            XCTAssertEqual(TerminalBufferLinks.link(at: CellPos(col: 8, row: 0), in: terminal)?.text, url, tail)
        }
    }

    func testDoesNotInferNewHostnameFromHardBreak() throws {
        let terminal = try Terminal(cols: 18, rows: 4)
        defer { terminal.close() }
        terminal.writeString("\u{1B}[4;36mhttp://example.com\u{1B}[2;1H.evil.test/path")
        XCTAssertEqual(TerminalBufferLinks.link(at: CellPos(col: 8, row: 0), in: terminal)?.text, "http://example.com")
    }

    func testDoesNotJoinShortRowOrClosedParenthesizedLink() throws {
        for first in ["http://host/path", "(http://host/path)"] {
            let terminal = try Terminal(cols: 80, rows: 24)
            defer { terminal.close() }
            try terminal.resize(cols: first.count + (first.hasPrefix("(") ? 0 : 1), rows: 4)
            terminal.writeString("\u{1B}[4;36m\(first)\u{1B}[2;1Hnext")
            XCTAssertEqual(TerminalBufferLinks.link(at: CellPos(col: 8, row: 0), in: terminal)?.text, "http://host/path", first)
        }
    }

    func testOSC8SpanThroughCellHyperlinkWhenTextDiffersFromURI() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("\u{1B}]8;id=link1;https://x.test/doc\u{07}LINK\u{1B}]8;;\u{07}plain")
        let link = TerminalBufferLinks.link(at: CellPos(col: 1, row: 0), in: terminal)
        XCTAssertEqual(link?.kind, .osc8)
        XCTAssertEqual(link?.uri?.absoluteString, "https://x.test/doc")
        XCTAssertEqual(link?.text, "LINK")
        XCTAssertEqual(link?.bufferStart, CellPos(col: 0, row: 0))
        XCTAssertEqual(link?.bufferEnd, CellPos(col: 4, row: 0))
        XCTAssertEqual(link?.copyText, "https://x.test/doc")
        XCTAssertNil(TerminalBufferLinks.link(at: CellPos(col: 5, row: 0), in: terminal))
    }

    func testOSC8SameURITwoIDsJoinAsOneSpanByDesign() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("\u{1B}]8;id=one;https://x.test/doc\u{07}AAA\u{1B}]8;id=two;https://x.test/doc\u{07}BBB\u{1B}]8;;\u{07}")
        let link = TerminalBufferLinks.link(at: CellPos(col: 4, row: 0), in: terminal)
        XCTAssertEqual(link?.kind, .osc8)
        XCTAssertEqual(link?.text, "AAABBB")
        XCTAssertEqual(link?.bufferStart, CellPos(col: 0, row: 0))
        XCTAssertEqual(link?.bufferEnd, CellPos(col: 6, row: 0))
    }

    func testOSC8SpanAcrossSoftWrap() throws {
        let terminal = try Terminal(cols: 5, rows: 10)
        defer { terminal.close() }
        terminal.writeString("\u{1B}]8;;https://x.test/wrap\u{07}abcdefghij\u{1B}]8;;\u{07}")
        let link = TerminalBufferLinks.link(at: CellPos(col: 0, row: 1), in: terminal)
        XCTAssertEqual(link?.kind, .osc8)
        XCTAssertEqual(link?.uri?.absoluteString, "https://x.test/wrap")
        XCTAssertEqual(link?.bufferStart, CellPos(col: 0, row: 0))
        XCTAssertEqual(link?.bufferEnd, CellPos(col: 5, row: 1))
        XCTAssertNil(TerminalBufferLinks.link(at: CellPos(col: 0, row: 2), in: terminal))
    }

    func testProductionInitialScreenLinkSurvivesWidthOnlyRoundTrip() throws {
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        terminal.writeString("https://status.example.com/health\r\nsecond line\r\n")
        for (width, height) in [(80, 24), (44, 34), (38, 30), (80, 40), (44, 40), (80, 40)] {
            try terminal.resize(cols: width, rows: height)
            let lineCount = terminal.scrollbackRows + terminal.rows
            let ranges = TerminalBufferLinks.decorationRanges(inRows: 0...(lineCount - 1), in: terminal)
            XCTAssertFalse(ranges.isEmpty, "\(width)x\(height)")
            for range in ranges {
                XCTAssertTrue(try terminal.text(range).contains("https://status.example.com"), "\(width)x\(height)")
            }
        }
    }

    private func paintedLink(_ url: String, columns: Int = 51) throws -> Terminal {
        let terminal = try Terminal(cols: columns, rows: 12)
        let text = "  (\(url))"
        let chars = Array(text)
        var start = 0
        var row = 1
        while start < chars.count {
            terminal.writeString("\u{1B}[\(row);1H\u{1B}[2K")
            let end = min(start + columns, chars.count)
            for i in start..<end {
                terminal.writeString(i >= 3 && i < 3 + url.count ? "\u{1B}[4;36m" : "\u{1B}[0m")
                terminal.writeString(String(chars[i]))
            }
            terminal.writeString("\u{1B}[0m")
            start += columns
            row += 1
        }
        return terminal
    }
}
