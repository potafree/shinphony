import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class TmuxStartupTests: XCTestCase {
    func testStartupCommandAttachOnlyQuotedHostileName() throws {
        let hostileName = "ops'; touch /tmp/not-run; echo '"
        let target = RemoteSessionTarget(manager: .tmux, name: hostileName)
        let command = try TmuxProvider.startupCommand(
            target: target, workspacePath: "/srv/app", configureTmux: true)
        XCTAssertTrue(command.contains("mkdir -p ~/.shinphony"), command)
        XCTAssertTrue(command.contains("cd '/srv/app'"), command)
        XCTAssertTrue(command.contains("printf \"\\033]9;tty=%s\\007\" \"$(tty)\""), command)
        XCTAssertTrue(command.hasSuffix(
            "exec tmux -u -f ~/.shinphony/tmux.conf attach-session -t "
                + TmuxProvider.quote(hostileName)), command)
    }

    func testStartupCommandTmuxConfigStepCarriesPathPreamble() throws {
        let command = try TmuxProvider.startupCommand(
            target: RemoteSessionTarget(manager: .tmux, name: "work"),
            configureTmux: true)
        XCTAssertTrue(command.hasPrefix(TmuxProvider.pathPreamble), command)
        XCTAssertTrue(TmuxProvider.posixTmuxConfigCommand
            .hasPrefix(TmuxProvider.pathPreamble))
        XCTAssertTrue(TmuxProvider.posixTmuxConfigCommand.contains("set -g mouse on"))
    }

    func testNativeAttachCommandForTmuxUsesTmuxConfAndRejectsUnsafe() throws {
        let command = try TmuxProvider.attachCommand(
            for: RemoteSessionTarget(manager: .tmux, name: "work"))
        XCTAssertTrue(command.contains("tmux -u -f ~/.shinphony/tmux.conf"), command)
        XCTAssertTrue(command.contains("attach-session -t 'work'"), command)
        XCTAssertThrowsError(try TmuxProvider.attachCommand(
            for: RemoteSessionTarget(manager: .tmux, name: "-unsafe-option")))
    }

    func testUncertainWindowFindsItsGroupSessionByOperation() throws {
        let op = String(repeating: "c", count: 32)
        let request = RemoteSessionCreateRequest(
            manager: .tmux, operationId: op, name: "", directory: "/srv/app",
            inSession: "$3", groupLabel: "my work")
        XCTAssertTrue(request.isValid)
        let windowRow = ["my work", "0", "2", "$3", "100", "1794000000", "/srv/app", op]
            .joined(separator: TmuxProvider.fieldMarker)
        let found = TmuxProvider.findOperation(windowRow, op)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.name, "my work")
        XCTAssertEqual(found.first?.name, request.groupLabel)
        XCTAssertEqual(found.first?.sessionId, "$3")
    }
}
