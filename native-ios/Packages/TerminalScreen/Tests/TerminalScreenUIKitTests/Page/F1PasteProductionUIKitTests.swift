#if canImport(UIKit)
import AppCore
import AppCoreTesting
import HostRender
import ShinModels
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen

/// F1 (#751): every paste entry reaches the session through the production wiring. The page owns a real
/// `TerminalSessionBridge` attached to a session terminal, and nothing sets `TerminalView.onSend` (the app never
/// does): the bytes must arrive at the session, not at a test closure.
@MainActor
final class F1PasteProductionUIKitTests: XCTestCase {
    private final class Clipboard {
        var text: String?
        var asks: [String] = []
        var decide: ((Bool) -> Void)?
    }

    private struct Rig {
        let page: TerminalPageViewController
        let terminal: RecordingSessionTerminal
        let clipboard: Clipboard
    }

    private static let custom = TerminalCustomAction(id: "paste-token", label: "Paste token", kind: .paste)
    private let threeLines = "echo one\necho two\necho three"

    private func rig(_ status: SessionStatus = .connected, clipboard text: String?) async throws -> Rig {
        let page = PageFixtures.host(
            try PageFixtures.page(session: PageFixtures.session(status), customActions: [Self.custom]), device: .iPhone)
        let clipboard = Clipboard()
        clipboard.text = text
        var services = page.terminalView.services
        services.readPasteboard = { clipboard.text }
        services.pasteboardHasStrings = { clipboard.text != nil }
        services.confirmPaste = { text, _, decide in
            clipboard.asks.append(text)
            clipboard.decide = decide
        }
        page.terminalView.services = services
        let terminal = RecordingSessionTerminal()
        page.attach(terminal)
        await page.bridge.flush()
        return Rig(page: page, terminal: terminal, clipboard: clipboard)
    }

    /// The four entries of the done criteria, each driven through the control a person uses.
    private var entries: [(name: String, paste: (TerminalPageViewController) throws -> Void)] {
        [
            ("key bar", { page in
                try XCTUnwrap(page.keyBar.key(.action(.paste)), "the bar has a paste key").sendActions(for: .touchUpInside)
            }),
            ("edit menu", { page in
                let view = page.terminalView
                let interaction = try XCTUnwrap(view.interactions.compactMap { $0 as? UIEditMenuInteraction }.first)
                let menu = try XCTUnwrap(view.editMenuInteraction(
                    interaction, menuFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero), suggestedActions: []))
                let paste = try XCTUnwrap(menu.children.compactMap { $0 as? UIAction }.first { $0.title == "Paste" },
                                          "the edit menu offers Paste")
                paste.performWithSender(nil, target: nil)
            }),
            ("command V", { page in
                let view = page.terminalView
                let command = try XCTUnwrap(view.keyCommands?.first { $0.input == "v" && $0.modifierFlags == .command })
                let action = try XCTUnwrap(command.action)
                // UIKit only sends a key command its responder accepts.
                guard view.canPerformAction(action, withSender: command) else { return }
                view.perform(action, with: command)
            }),
            ("custom action", { page in
                let key = KeyBarItem.custom(id: Self.custom.id, label: Self.custom.label)
                try XCTUnwrap(page.keyBar.key(key), "the bar has the custom paste key").sendActions(for: .touchUpInside)
            })
        ]
    }

    func testEveryPasteEntrySendsASingleLineToTheSession() async throws {
        for entry in entries {
            let rig = try await rig(clipboard: "ls -la")
            XCTAssertNil(rig.page.terminalView.onSend, "production never sets the view's onSend")
            try entry.paste(rig.page)
            await rig.page.bridge.flush()
            let sent = await rig.terminal.sent
            let controls = await rig.terminal.controls
            XCTAssertEqual(sent, ["ls -la"], entry.name)
            XCTAssertEqual(controls, [], entry.name)
            XCTAssertEqual(rig.clipboard.asks, [], "\(entry.name): one line needs no question")
        }
    }

    func testEveryPasteEntryAsksBeforeManyLinesAndSendsThemOnceAfterConfirm() async throws {
        for entry in entries {
            let rig = try await rig(clipboard: threeLines)
            try entry.paste(rig.page)
            await rig.page.bridge.flush()
            XCTAssertEqual(rig.clipboard.asks, [threeLines], entry.name)
            let before = await rig.terminal.controls
            XCTAssertEqual(before, [], "\(entry.name): nothing goes out before the answer")
            rig.clipboard.decide?(true)
            rig.clipboard.decide?(true)
            await rig.page.bridge.flush()
            let controls = await rig.terminal.controls
            let sent = await rig.terminal.sent
            XCTAssertEqual(controls, [Data("echo one\recho two\recho three".utf8)], entry.name)
            XCTAssertEqual(sent, [], entry.name)
        }
    }

    func testEveryPasteEntrySendsNothingAfterCancel() async throws {
        for entry in entries {
            let rig = try await rig(clipboard: threeLines)
            try entry.paste(rig.page)
            XCTAssertEqual(rig.clipboard.asks, [threeLines], entry.name)
            rig.clipboard.decide?(false)
            await rig.page.bridge.flush()
            let controls = await rig.terminal.controls
            let sent = await rig.terminal.sent
            XCTAssertEqual(controls, [], entry.name)
            XCTAssertEqual(sent, [], entry.name)
        }
    }

    /// A session that is not connected takes no paste and asks no question (B1: the view follows the bridge).
    func testNoPasteEntryAsksOrSendsWhileTheSessionIsNotConnected() async throws {
        for entry in entries where entry.name != "edit menu" {
            let rig = try await rig(.disconnected, clipboard: threeLines)
            try? entry.paste(rig.page)
            await rig.page.bridge.flush()
            let controls = await rig.terminal.controls
            let sent = await rig.terminal.sent
            XCTAssertEqual(rig.clipboard.asks, [], entry.name)
            XCTAssertEqual(controls, [], entry.name)
            XCTAssertEqual(sent, [], entry.name)
        }
        // The edit menu does not offer Paste at all.
        let rig = try await rig(.disconnected, clipboard: threeLines)
        let view = rig.page.terminalView
        let interaction = try XCTUnwrap(view.interactions.compactMap { $0 as? UIEditMenuInteraction }.first)
        let menu = view.editMenuInteraction(
            interaction, menuFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero), suggestedActions: [])
        XCTAssertFalse((menu?.children ?? []).contains { $0.title == "Paste" })
        XCTAssertFalse(view.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))

        // Reconnected: paste works again.
        rig.page.apply(session: PageFixtures.session(.connected))
        rig.clipboard.text = "pwd"
        view.paste(nil)
        await rig.page.bridge.flush()
        let sent = await rig.terminal.sent
        XCTAssertEqual(sent, ["pwd"])
    }
}
#endif
