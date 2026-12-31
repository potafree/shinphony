import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class TmuxAttachRefusedShellTests: XCTestCase {
    private let binary = String(repeating: "a", count: 64)
    private let event = "evt_0123456789"
    private var goneMarker: String { TmuxProvider.attachGoneMarker }
    private func refused(_ reason: String) -> String {
        "\(TmuxProvider.attachRefusedPrefix)\(reason)\u{7}"
    }

    private struct Run {
        var stdout: String
        var log: [String]
    }

    private func runScript(
        hookExit: Int32, tmuxExit: Int32, hookStdout: String? = nil,
        target: RemoteSessionTarget? = nil
    ) throws -> Run {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("nr33-b7-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin")
        let agent = root.appendingPathComponent(".shinphony-agent")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: agent, withIntermediateDirectories: true)
        let log = root.appendingPathComponent("log")
        func script(_ path: URL, _ body: String) throws {
            try ("#!/bin/sh\n" + body + "\n").write(to: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: path.path)
        }
        try script(
            agent.appendingPathComponent("shinphony-hook-\(binary)"),
            "echo \"hook $*\" >> \"\(log.path)\"\n"
                + (hookStdout.map { "printf '%b' '\($0)'\n" } ?? "")
                + "exit \(hookExit)")
        try script(
            bin.appendingPathComponent("tmux"),
            "echo \"tmux $*\" >> \"\(log.path)\"\nexit \(tmuxExit)")
        try script(bin.appendingPathComponent("login"), "echo \"login-shell\" >> \"\(log.path)\"")
        let resolvedTarget = target ?? RemoteSessionTarget(
            manager: .tmux, name: "work", notificationEvent: event,
            notificationBinary: binary)
        let command = try TmuxProvider.tmuxEventAttachCommand(target: resolvedTarget)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = [
            "HOME": root.path,
            "PATH": "\(bin.path):/usr/bin:/bin",
            "SHELL": bin.appendingPathComponent("login").path,
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        let stdout = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let lines = (try? String(contentsOf: log, encoding: .utf8))?
            .components(separatedBy: "\n") ?? []
        return Run(stdout: stdout, log: lines.filter { !$0.isEmpty })
    }

    func testRefusedOldHookExit1LiveSessionAttachesByNameNeverLoginShell() throws {
        let run = try runScript(hookExit: 1, tmuxExit: 0)
        XCTAssertFalse(run.log.contains("login-shell"))
        XCTAssertEqual(run.log.filter { $0.hasPrefix("tmux ") }.count, 1)
        XCTAssertTrue(run.log.first { $0.hasPrefix("tmux ") }?.contains("attach-session -t =work") == true, "\(run.log)")
        XCTAssertTrue(run.stdout.contains(refused("exit_1")), run.stdout)
        XCTAssertFalse(run.stdout.contains(goneMarker))
    }

    func testHookPaneGoneExit3GoneMarkerNoTmuxNoLoginShell() throws {
        let run = try runScript(
            hookExit: 3, tmuxExit: 0,
            hookStdout: "\\033]9;shinphony-attach-refused=pane_gone\\007")
        XCTAssertFalse(run.log.contains("login-shell"))
        XCTAssertTrue(run.log.filter { $0.hasPrefix("tmux ") }.isEmpty, "\(run.log)")
        XCTAssertTrue(run.stdout.contains(refused("pane_gone")))
        XCTAssertTrue(run.stdout.contains(goneMarker))
    }

    func testRefusedAndSessionMissingTooGoneMarkerNoLoginShell() throws {
        let run = try runScript(
            hookExit: 4, tmuxExit: 1,
            hookStdout: "\\033]9;shinphony-attach-refused=agent_exited\\007")
        XCTAssertFalse(run.log.contains("login-shell"))
        XCTAssertTrue(run.stdout.contains(refused("agent_exited")))
        XCTAssertTrue(run.stdout.contains(goneMarker))
    }

    func testNormalDetachEndsStartupCommandNoLoginShell() throws {
        let run = try runScript(hookExit: 0, tmuxExit: 0)
        XCTAssertFalse(run.log.contains("login-shell"))
        XCTAssertTrue(run.log.filter { $0.hasPrefix("tmux ") }.isEmpty, "\(run.log)")
        XCTAssertFalse(run.stdout.contains("shinphony-attach"))
    }

    func testRouteWithoutSessionNameGoneMarker() throws {
        let run = try runScript(
            hookExit: 1, tmuxExit: 0,
            target: RemoteSessionTarget(
                manager: .tmux, name: "Task session", notificationEvent: event,
                notificationBinary: binary))
        XCTAssertFalse(run.log.contains("login-shell"))
        XCTAssertTrue(run.log.filter { $0.hasPrefix("tmux ") }.isEmpty, "\(run.log)")
        XCTAssertTrue(run.stdout.contains(goneMarker))
    }

    func testSessionIdWinsOverNameWhenListGaveOne() throws {
        let run = try runScript(
            hookExit: 4, tmuxExit: 0,
            target: RemoteSessionTarget(
                manager: .tmux, name: "work", notificationEvent: event,
                notificationBinary: binary, sessionId: "$3"))
        XCTAssertFalse(run.log.contains("login-shell"))
        XCTAssertEqual(run.log.filter { $0.hasPrefix("tmux ") }.count, 1)
        XCTAssertTrue(run.log.first { $0.hasPrefix("tmux ") }?.contains("attach-session -t $3") == true, "\(run.log)")
    }
}
