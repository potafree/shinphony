#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// #913 PR 3 criterion 2 (spec §3.1 wire call 5-6, §4.2 B).
@MainActor
final class HerdrQuickSendUIKitTests: XCTestCase {
    private typealias F = HerdrHelpersFixtures
    private var retained: [UIViewController] = []

    private let allMethods: Set<String> = [
        "terminal.list", "terminal.read", "terminal.send", "terminal.interrupt", "terminal.kill", "terminal.rm"
    ]

    private func host(_ controller: UIViewController) {
        HostRender.host(controller, size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: .large)
        PageFixtures.settle(controller.view)
        retained.append(controller)
    }

    /// #941 PR B: `--flag` and quotes typed into Quick Send must never become em-dashes or curly quotes.
    func testQuickSendFieldDisablesSmartPunctuation() {
        let bar = HerdrQuickSendBarView(theme: .appDark, glassEnvironment: nil)
        let field = bar.inputField.textField
        XCTAssertEqual(field.smartQuotesType, .no)
        XCTAssertEqual(field.smartDashesType, .no)
        XCTAssertEqual(field.smartInsertDeleteType, .no)
    }

    func testQuickSendSubmitsWithoutWaitHandlesBlockedErrorAndConfirmationGatesKill() throws {
        let sheet = F.controller(initial: "t36k")
        host(sheet)
        XCTAssertEqual(sheet.selectedAddress, "t36k")

        // Capability gate: with no `hello` methods known, nothing mutating is offered (and Quick Send is closed).
        XCTAssertNil(sheet.actionBar.buttons[.send])
        XCTAssertTrue(sheet.actionBar.overflowActions.isEmpty == false, "Copy Output stays")
        XCTAssertFalse(sheet.actionBar.overflowActions.contains(.kill))
        XCTAssertTrue(sheet.quickSendBar.isHidden)

        sheet.capabilities = allMethods
        PageFixtures.settle(sheet.view)
        XCTAssertNotNil(sheet.actionBar.buttons[.send], "Send… appears with terminal.send")
        XCTAssertEqual(sheet.actionBar.overflowActions, [.copyOutput, .interrupt, .kill])

        // Send…: opens the inline bar; submit sends terminal.send with wait:false, force:false.
        var wire: [(String, [String: Any])] = []
        var answers: [HerdrHelperCommandResult] = [.blocked, .ok(nil)]
        var opened: [String] = []
        sheet.onOpenTerminal = { opened.append($0.address) }
        sheet.onSend = { address, text, force, done in
            wire.append(("terminal.send", (try? HcProvider.sendParams(address: address, text: text, force: force)) ?? [:]))
            done(answers.removeFirst())
        }
        sheet.actionBar.buttons[.send]?.tapForTesting()
        XCTAssertFalse(sheet.quickSendBar.isHidden)
        XCTAssertTrue(sheet.actionBar.isHidden, "the bar takes the action bar's place while composing")
        sheet.quickSendBar.inputField.textField.text = "Run review_lint.py too"
        sheet.quickSendBar.sendButton.tapForTesting()
        XCTAssertEqual(wire.count, 1)
        XCTAssertEqual(wire[0].1["terminal"] as? String, "t36k")
        XCTAssertEqual(wire[0].1["text"] as? String, "Run review_lint.py too")
        XCTAssertEqual(wire[0].1["wait"] as? Bool, false)
        XCTAssertEqual(wire[0].1["force"] as? Bool, false)

        // `blocked` RPC error: the prompt offers Open Terminal and Send Anyway; the text stays for the retry.
        XCTAssertFalse(sheet.quickSendBar.blockedPrompt.isHidden)
        XCTAssertEqual(sheet.quickSendBar.blockedLabel.text,
                       "This helper is waiting on a prompt. Open Terminal to respond, or send anyway.")
        XCTAssertEqual(sheet.quickSendBar.inputField.textField.text, "Run review_lint.py too")
        sheet.quickSendBar.sendAnywayButton.tapForTesting()
        XCTAssertEqual(wire.count, 2)
        XCTAssertEqual(wire[1].1["force"] as? Bool, true, "Send Anyway = force:true")
        XCTAssertEqual(wire[1].1["wait"] as? Bool, false)
        XCTAssertTrue(sheet.quickSendBar.isHidden, "a delivered message closes the bar")
        XCTAssertFalse(sheet.actionBar.isHidden)
        XCTAssertEqual(sheet.commandFeedbackLabel.text, "Sent to topbar-pill-909")

        // Open Terminal from the blocked prompt escalates to the helper's own tab.
        answers = [.blocked]
        sheet.actionBar.onAction?(.send)
        sheet.quickSendBar.inputField.textField.text = "hello"
        sheet.quickSendBar.sendButton.tapForTesting()
        sheet.quickSendBar.openTerminalButton.tapForTesting()
        XCTAssertEqual(opened, ["t36k"])

        XCTAssertEqual(wire.count, 3)

        // Empty text is never sent.
        sheet.quickSendBar.inputField.textField.text = "  "
        sheet.quickSendBar.sendButton.tapForTesting()
        XCTAssertEqual(wire.count, 3)
        sheet.quickSendBar.cancelButton.tapForTesting()
        XCTAssertTrue(sheet.quickSendBar.isHidden)

        // Interrupt: non-destructive, no alert, outcome shown as feedback.
        var interrupted: [String] = []
        sheet.onInterrupt = { address, done in
            interrupted.append(address)
            done(.ok("stopped"))
        }
        var alerts = 0
        sheet.confirmKill = { _, _ in alerts += 1 }
        sheet.actionBar.onAction?(.interrupt)
        XCTAssertEqual(interrupted, ["t36k"])
        XCTAssertEqual(alerts, 0, "Interrupt never asks")
        XCTAssertNil(sheet.presentedViewController)
        XCTAssertEqual(sheet.commandFeedbackLabel.text, "topbar-pill-909 stopped")

        // Kill: nothing is sent until the confirmation says yes.
        var killed: [String] = []
        sheet.onKill = { address, done in
            killed.append(address)
            done(.ok(nil))
        }
        var refreshes = 0
        sheet.onRefresh = { refreshes += 1 }
        var pending: ((Bool) -> Void)?
        sheet.confirmKill = { _, answer in
            alerts += 1
            pending = answer
        }
        sheet.actionBar.onAction?(.kill)
        XCTAssertEqual(alerts, 1)
        XCTAssertTrue(killed.isEmpty, "terminal.kill waits for the alert")
        pending?(false)
        XCTAssertTrue(killed.isEmpty, "Cancel does not kill")
        sheet.actionBar.onAction?(.kill)
        pending?(true)
        XCTAssertEqual(killed, ["t36k"])
        XCTAssertEqual(refreshes, 1, "terminal.list refresh after a kill")

        // The alert itself: destructive confirm + cancel, names the helper and its address.
        let node = try XCTUnwrap(sheet.selectedNode)
        let alert = sheet.killAlert(for: node) { _ in }
        XCTAssertEqual(alert.title, "Kill topbar-pill-909?")
        XCTAssertEqual(alert.message, "Running work in t36k will be terminated.")
        XCTAssertEqual(alert.actions.map(\.style), [.destructive, .cancel])
        XCTAssertEqual(alert.actions.map(\.title), ["Kill", "Cancel"])

        // Remove Record: only for a finished helper, only with terminal.rm.
        sheet.select("t3aa")
        PageFixtures.settle(sheet.view)
        XCTAssertEqual(sheet.actionBar.overflowActions, [.removeRecord])
        XCTAssertNil(sheet.actionBar.buttons[.send], "a finished helper takes no messages")
        var removed: [String] = []
        sheet.onRemove = { address, done in
            removed.append(address)
            done(.ok(nil))
        }
        sheet.actionBar.onAction?(.removeRecord)
        XCTAssertEqual(removed, ["t3aa"])
        sheet.capabilities = allMethods.subtracting(["terminal.rm"])
        XCTAssertTrue(sheet.actionBar.overflowActions.isEmpty)
    }
}
#endif
