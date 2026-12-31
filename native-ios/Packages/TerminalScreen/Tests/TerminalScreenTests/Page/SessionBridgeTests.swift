import AppCore
import AppCoreTesting
import Foundation
import Sessions
import ShinModels
import TerminalCore
import TerminalUI
import XCTest
@testable import TerminalScreen

private final class AnsweringSource: RemoteTerminalSource {
    var onOutput: ((Data) -> Void)?
    var onStateChange: ((SourceState) -> Void)?
    var state: SourceState = .running
    func start() {}
    func send(_ data: Data) {}
    func stop() {}
    var answersTerminalQueries: Bool { true }
    var ownsScreen: Bool { true }
}

@MainActor
final class SessionBridgeTests: XCTestCase {
    private func bridge(_ traits: TerminalSourceTraits) async throws -> (TerminalSessionBridge, RecordingSessionTerminal) {
        let bridge = TerminalSessionBridge(controller: try makeController(), traits: traits)
        let terminal = RecordingSessionTerminal()
        bridge.attach(terminal) { _ in }
        await bridge.flush()
        return (bridge, terminal)
    }

    func testQueryRepliesGoOutOnlyWhenTheSourceDoesNotAnswerThemItself() async throws {
        let answering = TerminalSourceTraits(source: AnsweringSource(), manager: .rex)
        XCTAssertFalse(answering.viewConfiguration.forwardsQueryReplies)
        let (rex, rexTerminal) = try await bridge(answering)
        rex.controller.feed(Data("\u{1B}[6n".utf8))
        await rex.flush()
        let rexReplies = await rexTerminal.replies
        let rexSent = await rexTerminal.sent
        let rexControls = await rexTerminal.controls
        XCTAssertEqual(rexReplies, [])
        XCTAssertEqual(rexSent, [])
        XCTAssertEqual(rexControls, [])

        let plain = TerminalSourceTraits(source: EchoSource(), manager: nil)
        XCTAssertTrue(plain.viewConfiguration.forwardsQueryReplies)
        let (shell, shellTerminal) = try await bridge(plain)
        shell.controller.feed(Data("\u{1B}[6n".utf8))
        await shell.flush()
        let shellReplies = await shellTerminal.replies
        XCTAssertEqual(shellReplies, [Data("\u{1B}[1;1R".utf8)])
    }

    func testWhileReadOnlyKeysAndTypingSendNothingAndTypingResumesAfter() async throws {
        let (bridge, terminal) = try await bridge(TerminalSourceTraits(manager: .tmux))
        bridge.isReadOnly = true
        bridge.keys.press(.action(.enter))
        bridge.keys.press(.action(.arrowUp))
        bridge.controller.insertText("ls")
        await bridge.flush()
        let quietSent = await terminal.sent
        let quietControls = await terminal.controls
        XCTAssertEqual(quietSent, [])
        XCTAssertEqual(quietControls, [])

        bridge.isReadOnly = false
        bridge.controller.insertText("x")
        await bridge.flush()
        let sent = await terminal.sent
        XCTAssertEqual(sent, ["x"])
    }

    func testOSC7DirectoriesBecomeTheCurrentDirectory() async throws {
        let (bridge, _) = try await bridge(TerminalSourceTraits(manager: nil))
        bridge.controller.feed(Data("\u{1B}]7;file://host/srv/app%20one/\u{7}".utf8))
        XCTAssertEqual(bridge.currentDirectory, "/srv/app one")
    }

    func testWindowsOSC7DirectoriesKeepTheirDriveAndSeparators() async throws {
        let (bridge, _) = try await bridge(TerminalSourceTraits(manager: nil))
        bridge.controller.feed(Data("\u{1B}]7;file://winhost/C:/Users/tester/repo%20one/\u{7}".utf8))
        XCTAssertEqual(bridge.currentDirectory, "C:/Users/tester/repo one")
        bridge.controller.feed(Data("\u{1B}]7;file://winhost/C%3A%5CUsers%5Ctester%5Crepo%20two\u{7}".utf8))
        XCTAssertEqual(bridge.currentDirectory, "C:\\Users\\tester\\repo two")
    }

    func testOSC52WritesReachTheClipboardOnceAndReadsAndBadPayloadsDoNot() async throws {
        let (bridge, terminal) = try await bridge(TerminalSourceTraits(manager: nil))
        var clipboard: [String] = []
        bridge.writeClipboard = { clipboard.append($0) }
        bridge.controller.feed(Data("\u{1B}]52;c;SGVsbG8gZnJvbSBPU0MgNTI=\u{7}".utf8))
        bridge.controller.feed(Data("\u{1B}]52;c;?\u{7}".utf8))
        bridge.controller.feed(Data("\u{1B}]52;c;not base64\u{7}".utf8))
        await bridge.flush()
        XCTAssertEqual(clipboard, ["Hello from OSC 52"])
        let replies = await terminal.replies
        XCTAssertEqual(replies, [Data("\u{1B}]52;c;\u{7}".utf8)])
    }

    func testAHeldControlAppliesToTheNextTypedCharacterOnly() async throws {
        let (bridge, terminal) = try await bridge(TerminalSourceTraits(manager: .tmux))
        bridge.keys.press(.modifier(.control))
        bridge.controller.insertText("c")
        bridge.controller.insertText("c")
        await bridge.flush()
        let controls = await terminal.controls
        let sent = await terminal.sent
        XCTAssertEqual(controls, [Data([0x03])])
        XCTAssertEqual(sent, ["c"])
        XCTAssertEqual(bridge.keys.lock.hold(of: .control), .off)
    }

    func testALockedControlStaysForEveryTypedCharacter() async throws {
        let (bridge, terminal) = try await bridge(TerminalSourceTraits(manager: .hc))
        var now: TimeInterval = 50
        bridge.keys.clock = { now }
        bridge.keys.press(.modifier(.control))
        now += 0.1
        bridge.keys.press(.modifier(.control))
        bridge.controller.insertText("c")
        bridge.controller.insertText("d")
        await bridge.flush()
        let controls = await terminal.controls
        XCTAssertEqual(controls, [Data([0x03]), Data([0x04])])
        XCTAssertEqual(bridge.keys.lock.hold(of: .control), .locked)
    }

    func testTheGridSizeGoesToTheSessionWhenItAttachesAndOnEveryResize() async throws {
        let (bridge, terminal) = try await bridge(TerminalSourceTraits(manager: nil))
        _ = bridge.controller.layout(viewSize: CGSize(width: 30 * 8, height: 7 * 17))
        await bridge.flush()
        let sizes = await terminal.sizes
        XCTAssertEqual(sizes, [TerminalSize(columns: 20, rows: 5), TerminalSize(columns: 30, rows: 7)])
    }
}
