import Foundation
import TerminalCore
import XCTest
@testable import TerminalScreen

final class ComposerModelTests: XCTestCase {
    private func string(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func testSendWithoutReturnSendsLiteralText() throws {
        let data = try ComposerEncoder.encode(
            text: "codex --no-daemon \"literal\" — “intentional Unicode”",
            appendReturn: false, bracketedPaste: false, hasMarkedText: false).get()
        XCTAssertEqual(string(data), "codex --no-daemon \"literal\" — “intentional Unicode”")
    }

    func testSendWithReturnAppendsCarriageReturn() throws {
        let data = try ComposerEncoder.encode(
            text: "ls", appendReturn: true, bracketedPaste: false, hasMarkedText: false).get()
        XCTAssertEqual(string(data), "ls\r")
    }

    func testBracketedPasteWrapsWhenEnabled() throws {
        let data = try ComposerEncoder.encode(
            text: "hello\nworld", appendReturn: false, bracketedPaste: true, hasMarkedText: false).get()
        XCTAssertEqual(string(data), "\u{1B}[200~hello\nworld\u{1B}[201~")
        let withReturn = try ComposerEncoder.encode(
            text: "hello\nworld", appendReturn: true, bracketedPaste: true, hasMarkedText: false).get()
        XCTAssertEqual(string(withReturn), "\u{1B}[200~hello\nworld\u{1B}[201~\r")
    }

    func testMarkedTextCannotBeSentAndStaysLocal() {
        let result = ComposerEncoder.encode(
            text: "ni hao", appendReturn: false, bracketedPaste: false, hasMarkedText: true)
        XCTAssertEqual(result, .failure(.markedText))
    }

    func testControlCharactersAreRejected() {
        XCTAssertEqual(
            ComposerEncoder.encode(text: "hello\u{1B}[201~", appendReturn: false, bracketedPaste: false, hasMarkedText: false),
            .failure(.controlCharacters))
    }

    func testEmptyTextCannotBeSent() {
        XCTAssertEqual(
            ComposerEncoder.encode(text: "", appendReturn: false, bracketedPaste: false, hasMarkedText: false),
            .failure(.empty))
    }

    func testDraftSurvivesDismissAndReopen() {
        let store = ComposerDraftStore()
        let model = ComposerModel(store: store, sessionID: "s1", connectionToken: "c1")
        model.text = "first draft"
        model.dismiss()
        let reopened = ComposerModel(store: store, sessionID: "s1", connectionToken: "c1")
        XCTAssertEqual(reopened.text, "first draft")
        XCTAssertEqual(store.draft(forSessionID: "s1"), "first draft")
    }

    func testDraftSurvivesSessionSwitchAndKeepsOtherDraft() {
        let store = ComposerDraftStore()
        let first = ComposerModel(store: store, sessionID: "s1", connectionToken: "c1")
        first.text = "first draft"
        first.dismiss()
        let second = ComposerModel(store: store, sessionID: "s2", connectionToken: "c2")
        XCTAssertEqual(second.text, "")
        second.text = "second draft"
        second.dismiss()
        XCTAssertEqual(ComposerModel(store: store, sessionID: "s1", connectionToken: "c1").text, "first draft")
        XCTAssertEqual(ComposerModel(store: store, sessionID: "s2", connectionToken: "c2").text, "second draft")
    }

    /// Port of the Dart `$outcome` cases: only a successful insert clears the
    /// draft of its own session; reconnect, unprotected multiline, escape
    /// characters and going back all keep ownership and draft.
    func testComposerOutcomePreservesOwnershipAndDraft() throws {
        func scenario(_ outcome: String) throws {
            let store = ComposerDraftStore()
            let model = ComposerModel(store: store, sessionID: "s1", connectionToken: "tok-1")
            let other = ComposerModel(store: store, sessionID: "s2", connectionToken: "tok-2")
            other.text = "other draft"
            other.dismiss()
            switch outcome {
            case "multiline": model.text = "hello\nworld"
            case "protected": model.text = "hello\nworld"
            case "escape": model.text = "hello\u{1B}[201~"
            default: model.text = "hello world"
            }
            var sent = ""
            switch outcome {
            case "insert":
                sent = string(try model.send(hasMarkedText: false, bracketedPaste: false,
                                             currentConnectionToken: "tok-1", isReadOnly: false).get())
                XCTAssertEqual(sent, "hello world")
                XCTAssertEqual(store.draft(forSessionID: "s1"), "")
            case "protected":
                sent = string(try model.send(hasMarkedText: false, bracketedPaste: true,
                                             currentConnectionToken: "tok-1", isReadOnly: false).get())
                XCTAssertEqual(sent, "\u{1B}[200~hello\nworld\u{1B}[201~")
                XCTAssertEqual(store.draft(forSessionID: "s1"), "")
            case "reconnect":
                XCTAssertEqual(model.send(hasMarkedText: false, bracketedPaste: false,
                                          currentConnectionToken: "tok-2", isReadOnly: false),
                               .failure(.connectionChanged))
                XCTAssertEqual(store.draft(forSessionID: "s1"), "hello world")
            case "multiline":
                XCTAssertEqual(model.send(hasMarkedText: false, bracketedPaste: false,
                                          currentConnectionToken: "tok-1", isReadOnly: false),
                               .failure(.unsafeMultiline))
                XCTAssertEqual(store.draft(forSessionID: "s1"), "hello\nworld")
            case "escape":
                XCTAssertEqual(model.send(hasMarkedText: false, bracketedPaste: false,
                                          currentConnectionToken: "tok-1", isReadOnly: false),
                               .failure(.controlCharacters))
                XCTAssertEqual(store.draft(forSessionID: "s1"), "hello\u{1B}[201~")
            case "back":
                model.dismiss()
                XCTAssertEqual(store.draft(forSessionID: "s1"), "hello world")
            default:
                XCTFail(outcome)
            }
            XCTAssertEqual(store.draft(forSessionID: "s2"), "other draft", outcome)
        }
        for outcome in ["insert", "reconnect", "multiline", "protected", "escape", "back"] {
            try scenario(outcome)
        }
    }

    func testCopyLastCommandOutput() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("\u{1B}]133;C\u{7}first line\r\n  keep indentation\r\n\u{1B}]133;D;0\u{7}")
        var clipboard: [String] = []
        let service = TerminalCopyService { clipboard.append($0) }
        let outcome = service.copyLastOutput(from: terminal)
        XCTAssertEqual(outcome, .copiedLast("first line\n  keep indentation"))
        XCTAssertEqual(clipboard, ["first line\n  keep indentation"])
    }

    func testCopyWholeBuffer() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("copy me\r\nsecond\r\n")
        var clipboard: [String] = []
        let service = TerminalCopyService { clipboard.append($0) }
        let outcome = service.copyWholeBuffer(from: terminal)
        XCTAssertEqual(outcome, .copiedBuffer("copy me\nsecond"))
        XCTAssertEqual(clipboard, ["copy me\nsecond"])
    }

    func testCopyLastWithoutOsc133MarksReportsSetupNeeded() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("plain output\r\n")
        var clipboard: [String] = []
        let service = TerminalCopyService { clipboard.append($0) }
        XCTAssertEqual(service.copyLastOutput(from: terminal), .noCommandMarks)
        XCTAssertTrue(clipboard.isEmpty)
    }

    func testNavigateBetweenCommandOutputsSelectsThem() throws {
        let terminal = try Terminal(cols: 40, rows: 12)
        defer { terminal.close() }
        terminal.writeString(
            "\u{1B}]133;A\u{7}$\u{1B}]133;B\u{7}older cmd\r\n\u{1B}]133;C\u{7}older output\r\n\u{1B}]133;D;0\u{7}"
            + "\u{1B}]133;A\u{7}$\u{1B}]133;B\u{7}newer cmd\r\n\u{1B}]133;C\u{7}newer output\r\n\u{1B}]133;D;1\u{7}")
        let navigator = CommandOutputNavigator(terminal: terminal)
        var position = navigator.selectPrevious()
        XCTAssertEqual(position?.index, 1)
        XCTAssertEqual(position?.count, 2)
        XCTAssertEqual(try terminal.selectedText().trimmingCharacters(in: .whitespacesAndNewlines), "newer output")
        position = navigator.selectPrevious()
        XCTAssertEqual(position?.index, 0)
        XCTAssertEqual(try terminal.selectedText().trimmingCharacters(in: .whitespacesAndNewlines), "older output")
        position = navigator.selectNext()
        XCTAssertEqual(position?.index, 1)
        XCTAssertEqual(try terminal.selectedText().trimmingCharacters(in: .whitespacesAndNewlines), "newer output")
    }

    /// TF237 PR-B: staged attachments block a send while they upload, and once
    /// ready their remote reference rides along with the draft. A ready
    /// attachment can be sent with an empty draft, and a successful send clears
    /// the tray.
    func testStagedReferencesAppendOnSendAndBlockWhileUploading() throws {
        let store = ComposerDraftStore()
        let model = ComposerModel(store: store, sessionID: "s1", connectionToken: "c1")
        model.text = "Look at this"
        model.stageAttachment(id: "a1", displayName: "shot.png", thumbnailData: Data([1, 2, 3]))
        XCTAssertEqual(model.stagedAttachments.first?.thumbnailData, Data([1, 2, 3]))

        // Still uploading: the send is refused and the draft survives.
        XCTAssertEqual(
            model.send(hasMarkedText: false, bracketedPaste: false,
                       currentConnectionToken: "c1", isReadOnly: false),
            .failure(.uploadInProgress))
        XCTAssertEqual(store.draft(forSessionID: "s1"), "Look at this")

        model.updateStagedAttachmentProgress(id: "a1", progress: 0.5)
        XCTAssertEqual(model.stagedAttachments.first?.state, .uploading(progress: 0.5))
        model.completeStagedAttachment(
            id: "a1", remoteReference: "Please inspect this image: `/home/a/shot.png`")
        XCTAssertEqual(model.stagedAttachments.first?.state,
                       .ready(remoteReference: "Please inspect this image: `/home/a/shot.png`"))

        let data = try model.send(hasMarkedText: false, bracketedPaste: false,
                                  currentConnectionToken: "c1", isReadOnly: false).get()
        XCTAssertEqual(string(data), "Look at this Please inspect this image: `/home/a/shot.png`")
        XCTAssertTrue(model.stagedAttachments.isEmpty)

        // A ready attachment sends on its own, with no draft text.
        model.stageAttachment(id: "a2", displayName: "two.png")
        model.completeStagedAttachment(
            id: "a2", remoteReference: "Please inspect this image: `/home/a/two.png`")
        let empty = try model.send(hasMarkedText: false, bracketedPaste: false,
                                   currentConnectionToken: "c1", isReadOnly: false).get()
        XCTAssertEqual(string(empty), "Please inspect this image: `/home/a/two.png`")
        XCTAssertTrue(model.stagedAttachments.isEmpty)

        // A failed chip never blocks a send; removing it drops it from the tray.
        model.stageAttachment(id: "a3", displayName: "three.png")
        model.failStagedAttachment(id: "a3", message: "disk full")
        XCTAssertEqual(model.stagedAttachments.last?.state, .failed(message: "disk full"))
        model.removeStagedAttachment(id: "a3")
        XCTAssertNil(model.stagedAttachments.first(where: { $0.id == "a3" }))
    }

    func testOsc133SetupSnippets() {
        XCTAssertTrue(Osc133Setup.bash.contains("# Add to ~/.bashrc"))
        XCTAssertTrue(Osc133Setup.bash.contains("133;C"))
        XCTAssertTrue(Osc133Setup.bash.contains("${TMUX:-}"))
        XCTAssertTrue(Osc133Setup.zsh.contains("# Add to ~/.zshrc"))
        XCTAssertTrue(Osc133Setup.zsh.contains("133;"))
        XCTAssertTrue(Osc133Setup.zsh.contains("add-zsh-hook"))
    }
}
