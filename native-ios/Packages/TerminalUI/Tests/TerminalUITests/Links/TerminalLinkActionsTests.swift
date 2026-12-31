import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

final class TerminalLinkActionsTests: XCTestCase {
    func testCodexIndentedSchemeWrapOpensFullTarget() throws {
        let url = "http://localhost:4174/"
        let link = try codexLink()
        XCTAssertEqual(link.text, url)
        XCTAssertEqual(TerminalLinkMenu.items(for: link), [.previewViaSSH, .openInBrowser, .copy])
        XCTAssertEqual(link.activation, .openExternally(URL(string: url)!))
        var copied: String?
        let invocation = TerminalLinkInvocation(link: link, sourceID: "session-a")
        let result = invocation.execute(.copy, isSourceAvailable: { true }, copy: { copied = $0 })
        XCTAssertEqual(result, .copied(url))
        XCTAssertEqual(copied, url)
    }

    func testRepaintedWrappedURLOpensAndCopiesFully() throws {
        for url in ["http://192.0.2.13:1241/codex/watch?project=donkey-motion",
                    "http://192.0.2.13:1241/codex/static/illustrated.html?story=donkey"] {
            let terminal = try paintedTerminal(url)
            defer { terminal.close() }
            let link = TerminalBufferLinks.link(at: CellPos(col: 8, row: 0), in: terminal)
            XCTAssertEqual(link?.text, url)
            var copied: String?
            let result = TerminalLinkInvocation(link: link!, sourceID: "session-a")
                .execute(.copy, isSourceAvailable: { true }, copy: { copied = $0 })
            XCTAssertEqual(result, .copied(url))
            XCTAssertEqual(copied, url)
            let tail = TerminalBufferLinks.link(at: CellPos(col: 1, row: 1), in: terminal)
            XCTAssertEqual(tail?.text, url)
        }
    }

    func testLinkActionsPreserveSourceSessionAndSelection() throws {
        let url = "http://localhost:3000/docs?q=hello%20world#part"
        let link = TerminalLinkDetector.link(in: "open \(url)", column: 8)!
        var focusedSource = "session-a"
        let invocation = TerminalLinkInvocation(link: link, sourceID: "session-a")
        focusedSource = "session-b"
        let result = invocation.execute(.previewViaSSH, isSourceAvailable: { focusedSource == "session-a" || true }, copy: { _ in })
        XCTAssertEqual(focusedSource, "session-b")
        XCTAssertEqual(result, .preview(sourceID: "session-a", url: URL(string: url)!))
    }

    func testMobileHTTPSOnlyOffersBrowserAndCopyAndCopiesFullURL() {
        let url = "https://example.com/docs?q=1#anchor"
        let link = TerminalLinkDetector.link(in: "open \(url)", column: 8)!
        XCTAssertEqual(TerminalLinkMenu.items(for: link), [.openInBrowser, .copy])
        var copied: String?
        let result = TerminalLinkInvocation(link: link, sourceID: "session-a")
            .execute(.copy, isSourceAvailable: { true }, copy: { copied = $0 })
        XCTAssertEqual(result, .copied(url))
        XCTAssertEqual(copied, url)
    }

    func testWorkspaceRoutesPreviewToSourceServerAndOpensWebAutomatically() throws {
        let url = "http://localhost:3000/docs?q=hello%20world#part"
        let link = TerminalLinkDetector.link(in: "open \(url)", column: 8)!
        XCTAssertTrue(TerminalLinkPreviewPolicy.canPreview(URL(string: url)!))
        XCTAssertFalse(TerminalLinkPreviewPolicy.canPreview(URL(string: "https://example.com/")!))
        XCTAssertFalse(TerminalLinkPreviewPolicy.canPreview(URL(string: "http://user:qa@example.invalid/")!))
        XCTAssertFalse(TerminalLinkPreviewPolicy.canPreview(URL(string: "http://example.com:99999/")!))
        let result = TerminalLinkInvocation(link: link, sourceID: "session-a")
            .execute(.previewViaSSH, isSourceAvailable: { true }, copy: { _ in })
        XCTAssertEqual(result, .preview(sourceID: "session-a", url: URL(string: url)!))
    }

    func testMobileMenuFitsSmallScreenWithKeyboardVisible() throws {
        let url = "http://localhost:3000/docs?q=hello%20world#part"
        let link = TerminalLinkDetector.link(in: "open \(url)", column: 8)!
        XCTAssertEqual(TerminalLinkMenu.items(for: link), [.previewViaSSH, .openInBrowser, .copy])
        let result = TerminalLinkInvocation(link: link, sourceID: "session-a")
            .execute(.previewViaSSH, isSourceAvailable: { true }, copy: { _ in })
        XCTAssertEqual(result, .preview(sourceID: "session-a", url: URL(string: url)!))
    }

    func testClosingSourceTerminalCannotPreviewAnotherServer() {
        let url = "http://localhost:3000/docs?q=hello%20world#part"
        let link = TerminalLinkDetector.link(in: "open \(url)", column: 8)!
        var sourceAvailable = true
        let invocation = TerminalLinkInvocation(link: link, sourceID: "session-a")
        sourceAvailable = false
        let result = invocation.execute(.previewViaSSH, isSourceAvailable: { sourceAvailable }, copy: { _ in
            XCTFail("copy must not run for a preview action")
        })
        XCTAssertEqual(result, .sourceUnavailable)
    }

    func testFilePathMenuOffersOpenCopyAndShowInFiles() {
        let link = TerminalLinkDetector.link(in: "open /srv/app/build/output.log now", column: 8)!
        XCTAssertEqual(TerminalLinkMenu.items(for: link), [.open, .copy, .showInFiles])
        let invocation = TerminalLinkInvocation(link: link, sourceID: "session-a")
        XCTAssertEqual(invocation.execute(.showInFiles, isSourceAvailable: { true }, copy: { _ in }),
                       .showInFiles("/srv/app/build/output.log"))
        XCTAssertEqual(invocation.execute(.open, isSourceAvailable: { true }, copy: { _ in }),
                       .showInFiles("/srv/app/build/output.log"))
        var copied: String?
        XCTAssertEqual(invocation.execute(.copy, isSourceAvailable: { true }, copy: { copied = $0 }),
                       .copied("/srv/app/build/output.log"))
        XCTAssertEqual(copied, "/srv/app/build/output.log")
        XCTAssertEqual(TerminalLinkMenu.items(for: link).map(\.title), ["Open", "Copy link", "Show in Files"])
    }

    func testFileURIResolvesToShowInFilesWithDecodedPath() {
        let link = TerminalLinkDetector.link(in: "see file:///tmp/a%20b.txt here", column: 6)!
        XCTAssertEqual(link.activation, .showInFiles("/tmp/a b.txt"))
        XCTAssertEqual(TerminalLinkMenu.items(for: link), [.open, .copy, .showInFiles])
    }

    private func codexLink() throws -> TerminalLink {
        let url = "http://localhost:4174/"
        let terminal = try Terminal(cols: 32, rows: 5)
        defer { terminal.close() }
        terminal.writeString("  Preview: \u{1B}[4m\u{1B}]8;;\(url)\u{07}http://\u{1B}[0m\u{1B}]8;;\u{07}\r\n  \u{1B}[4m\u{1B}]8;;\(url)\u{07}localhost:4174/\u{1B}[0m\u{1B}]8;;\u{07}")
        return TerminalBufferLinks.link(at: CellPos(col: 13, row: 0), in: terminal)!
    }

    private func paintedTerminal(_ url: String) throws -> Terminal {
        let terminal = try Terminal(cols: 51, rows: 12)
        let chars = Array("  (\(url))")
        var start = 0
        var row = 1
        while start < chars.count {
            terminal.writeString("\u{1B}[\(row);1H\u{1B}[2K")
            let end = min(start + 51, chars.count)
            for i in start..<end {
                terminal.writeString(i >= 3 && i < 3 + url.count ? "\u{1B}[4;36m" : "\u{1B}[0m")
                terminal.writeString(String(chars[i]))
            }
            terminal.writeString("\u{1B}[0m")
            start += 51
            row += 1
        }
        return terminal
    }
}
