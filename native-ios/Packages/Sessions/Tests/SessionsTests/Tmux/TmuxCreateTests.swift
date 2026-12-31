import Foundation
import ShinModels
import XCTest
@testable import Sessions

private final class CommandBox: @unchecked Sendable {
    var commands: [String] = []
}

final class TmuxCreateTests: XCTestCase {
    private let op = "0123456789abcdef0123456789abcdef"

    func testSupportsCreateVersionGate() {
        XCTAssertTrue(TmuxProvider.supportsCreate("tmux 3.5a"))
        XCTAssertTrue(TmuxProvider.supportsCreate("tmux 3.2"))
        XCTAssertFalse(TmuxProvider.supportsCreate("tmux 3.1c"))
        XCTAssertFalse(TmuxProvider.supportsCreate("tmux 2.9"))
        XCTAssertFalse(TmuxProvider.supportsCreate("unknown"))
    }

    func testCreateCommandRequiresAtomicEnvAndNoSetOption() throws {
        let request = RemoteSessionCreateRequest(
            manager: .tmux, operationId: String(repeating: "a", count: 32),
            name: "test", directory: "/tmp/space ' $(touch should-not-exist)")
        let command = try TmuxProvider.createCommand(request)
        XCTAssertTrue(command.contains("'\\''"), command)
        XCTAssertTrue(command.contains("SHINPHONY_CREATE_OPERATION="), command)
        XCTAssertFalse(command.contains("set-option"), command)
        XCTAssertTrue(command.hasPrefix(TmuxProvider.pathPreamble), command)
    }

    func testCreateSessionDirectoryWithSpacesStaysOneArgument() throws {
        let command = try TmuxProvider.createSessionCommand(
            name: "work", directory: "/srv/my projects/app", operationId: op)
        XCTAssertTrue(command.contains("-c '/srv/my projects/app'"), command)
        XCTAssertTrue(command.contains("-s 'work'"), command)
        XCTAssertTrue(command.contains("-d"), command)
    }

    func testCreateSessionNameCollisionGetsNumericSuffix() async throws {
        let box = CommandBox()
        let f = TmuxProvider.fieldMarker
        let listing = ["work", "work-2"].map { name in
            [name, "0", "1", "$3", "9", "5", "/srv"].joined(separator: f)
        }.joined(separator: "\n")
        let created = try await TmuxProvider.createSession(
            name: "work", directory: "/srv/my projects", operationId: op,
            run: { command in
                box.commands.append(command)
                if command.contains("list-sessions") {
                    return TmuxCommandResult(exitCode: 0, stdout: listing, stderr: "")
                }
                return TmuxCommandResult(exitCode: 0, stdout: "", stderr: "")
            })
        XCTAssertEqual(created, "work-3")
        let create = try XCTUnwrap(box.commands.last)
        XCTAssertTrue(create.contains("new-session -d -s 'work-3'"), create)
        XCTAssertTrue(create.contains("-c '/srv/my projects'"), create)
        XCTAssertEqual(TmuxProvider.uniqueSessionName("free", existing: ["work"]), "free")
        XCTAssertEqual(TmuxProvider.uniqueSessionName("work", existing: ["work"]), "work-2")
    }

    /// NR-98d: with no tmux server, `list-sessions` exits 1 (its stderr goes to /dev/null), and New session showed
    /// "tmux failed." instead of starting the first session.
    func testCreateSessionStartsTheFirstSessionWhenNoServerRuns() async throws {
        let box = CommandBox()
        let created = try await TmuxProvider.createSession(
            name: "work", directory: nil, operationId: op,
            run: { command in
                box.commands.append(command)
                if command.contains("list-sessions") { return TmuxCommandResult(exitCode: 1, stdout: "", stderr: "") }
                return TmuxCommandResult(exitCode: 0, stdout: "", stderr: "")
            })
        XCTAssertEqual(created, "work")
        XCTAssertTrue(box.commands.last?.contains("new-session -d -s 'work'") == true)
    }

    func testListSessionsViaRunnerUsesExplicitFormat() async throws {
        let box = CommandBox()
        let sessions = try await TmuxProvider.listSessions(run: { command in
            box.commands.append(command)
            return TmuxCommandResult(
                exitCode: 0,
                stdout: "my work\(TmuxProvider.fieldMarker)0\(TmuxProvider.fieldMarker)2"
                    + "\(TmuxProvider.fieldMarker)$8\(TmuxProvider.fieldMarker)7"
                    + "\(TmuxProvider.fieldMarker)5\(TmuxProvider.fieldMarker)/srv",
                stderr: "")
        })
        XCTAssertEqual(sessions.map(\.name), ["my work"])
        let command = try XCTUnwrap(box.commands.first)
        XCTAssertTrue(command.contains("list-sessions -F '#{session_name}"), command)
        XCTAssertTrue(command.contains("#{session_id}"), command)
        XCTAssertTrue(command.hasPrefix(TmuxProvider.pathPreamble), command)
        let windowsListing = TmuxProvider.listWindowsCommand
        XCTAssertTrue(windowsListing.contains("list-windows -a -F '#{session_name}"), windowsListing)
        XCTAssertTrue(TmuxProvider.listSessionsCommand.contains("#{session_windows}"))
    }

    func testCreateWindowCommandTargetsSessionIdAsIs() throws {
        let request = RemoteSessionCreateRequest(
            manager: .tmux, operationId: op, name: "", directory: "/srv/app",
            inSession: "$3")
        let command = try TmuxProvider.createWindowCommand(request)
        XCTAssertTrue(command.hasSuffix(
            "tmux new-window -t '$3:' -c '/srv/app' \\; set-option -w @shinphony_operation '\(op)'"),
            command)
        XCTAssertTrue(command.hasPrefix(TmuxProvider.pathPreamble), command)
    }

    func testCreateWindowCommandNameExactQuoted() throws {
        let spaced = try TmuxProvider.createWindowCommand(
            session: "my work", directory: nil, operationId: op)
        XCTAssertTrue(spaced.contains("new-window -t '=my work:' \\; "), spaced)
        let quoted = try TmuxProvider.createWindowCommand(
            session: "w", directory: "/srv/it's here", operationId: op)
        XCTAssertTrue(quoted.contains("-c '/srv/it'\\''s here' "), quoted)
    }

    func testCreateWindowRejectsInvalidRequest() {
        XCTAssertThrowsError(try TmuxProvider.createWindowCommand(
            RemoteSessionCreateRequest(manager: .tmux, operationId: op, name: "plain")))
        XCTAssertThrowsError(try TmuxProvider.createWindowCommand(
            session: "bad\nname", directory: nil, operationId: op))
        XCTAssertThrowsError(try TmuxProvider.createSessionCommand(
            name: "", directory: nil, operationId: nil))
        XCTAssertThrowsError(try TmuxProvider.createSessionCommand(
            name: "bad\nname", directory: nil, operationId: nil))
    }

    func testSpaceIdOnlyForHerdrPlainId() {
        func space(_ id: String, manager: RemoteSessionManager = .hc) -> RemoteSessionCreateRequest {
            RemoteSessionCreateRequest(
                manager: manager, operationId: op, name: "shell-1", inSpace: id)
        }
        XCTAssertTrue(space("sp0128808a207f07ef5f886c6ea30bc477").isValid)
        XCTAssertFalse(space("sp 1").isValid)
        XCTAssertFalse(space("sp1", manager: .tmux).isValid)
    }

    func testWindowRequestNeedsNoSessionStyleName() {
        let window = RemoteSessionCreateRequest(
            manager: .tmux, operationId: op, name: "", inSession: "my work")
        XCTAssertTrue(window.isValid)
        XCTAssertFalse(RemoteSessionCreateRequest(
            manager: .tmux, operationId: op, name: "", inSession: "").isValid)
    }
}
