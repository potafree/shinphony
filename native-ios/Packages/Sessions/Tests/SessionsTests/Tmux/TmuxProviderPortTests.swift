import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class TmuxProviderPortTests: XCTestCase {
    private func runSh(_ command: String, env: [String: String]) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func testCommandsCarryPathPreambleAndFindHomebrewTmux() throws {
        let op = String(repeating: "d", count: 32)
        let commands = [
            RemoteSessionDiscovery.posixCommand,
            TmuxProvider.versionCommand,
            TmuxProvider.listSessionsCommand,
            try TmuxProvider.createCommand(RemoteSessionCreateRequest(
                manager: .tmux, operationId: op, name: "x")),
            TmuxProvider.listWindowsCommand,
            TmuxProvider.treeCommand,
        ]
        for command in commands {
            XCTAssertTrue(command.trimmingCharacters(in: .whitespaces)
                .hasPrefix(TmuxProvider.pathPreamble), command)
        }
        XCTAssertEqual(
            TmuxProvider.pathPreamble,
            "PATH=\"${PATH:-/usr/bin:/bin}:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin\"; export PATH; ")
        let (status, path) = try runSh(
            TmuxProvider.pathPreamble + "printf %s \"$PATH\"",
            env: ["PATH": "/usr/bin:/bin"])
        XCTAssertEqual(status, 0)
        XCTAssertEqual(path, "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin")
    }

    func testHookFirstUsesHookAnswerWhenItHasHeader() throws {
        let output = try hookFirstOutput(script: """
            [ "$1" = sessions ] || exit 2
            printf "%s\\n" __SHINPHONY_HOOK_SESSIONS_V1__ __SHINPHONY_REMOTE_TMUX__ __SHINPHONY_AVAILABLE__ "w__SHINPHONY_FIELD__0__SHINPHONY_FIELD__1__SHINPHONY_FIELD__\\$4__SHINPHONY_FIELD__9__SHINPHONY_FIELD__5__SHINPHONY_FIELD__/tmp"
            """)
        XCTAssertTrue(output.hasPrefix(RemoteSessionDiscovery.hookSessionsHeader))
        let parsed = RemoteSessionDiscovery.parse(output)
        XCTAssertEqual(parsed.availableManagers, [.tmux])
        XCTAssertEqual(parsed.sessions.first?.sessionId, "$4")
    }

    func testHookFirstFallsBackToClientScript() throws {
        let scripts = [
            "echo unknown_command >&2; exit 1\n",
            "echo something-else\n",
        ]
        for script in scripts {
            let output = try hookFirstOutput(script: script)
            XCTAssertFalse(output.contains(RemoteSessionDiscovery.hookSessionsHeader))
            XCTAssertTrue(output.contains("__SHINPHONY_REMOTE_BYOBU__"), output)
        }
        let noHook = try hookFirstOutput(script: nil)
        XCTAssertFalse(noHook.contains(RemoteSessionDiscovery.hookSessionsHeader))
        XCTAssertTrue(noHook.contains("__SHINPHONY_REMOTE_BYOBU__"), noHook)
    }

    func testInvalidHookIdentityNeverBuildsHookCommand() {
        XCTAssertEqual(
            RemoteSessionDiscovery.hookFirstCommand(hookBinary: nil),
            RemoteSessionDiscovery.posixCommand)
        XCTAssertEqual(
            RemoteSessionDiscovery.hookFirstCommand(hookBinary: "../x"),
            RemoteSessionDiscovery.posixCommand)
    }

    func testRealTmuxOnPrivateSocketListsCreatesAndFindsOperation() throws {
        let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
            .first { FileManager.default.fileExists(atPath: $0) }
        let tmuxPath = try XCTUnwrap(tmux)
        let base = FileManager.default.fileExists(atPath: "/Volumes/work/tmp")
            ? URL(fileURLWithPath: "/Volumes/work/tmp")
            : FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent(
            "nr33-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            // The full path: tmux is not in /usr/bin, and a failed kill-server leaked one
            // server (five PTYs) per run until the host ran out of PTYs (2026-12-12).
            _ = try? runSh("\(TmuxProvider.quote(tmuxPath)) kill-server",
                           env: ["TMUX_TMPDIR": dir.path, "PATH": "/usr/bin:/bin"])
            try? FileManager.default.removeItem(at: dir)
        }
        let env = ["TMUX_TMPDIR": dir.path, "PATH": "\(URL(fileURLWithPath: tmuxPath).deletingLastPathComponent().path):/usr/bin:/bin"]
        func sh(_ command: String) throws -> (Int32, String) {
            try runSh(command, env: env)
        }
        for name in ["my work", "it's", "a:b"] {
            let (status, output) = try sh("tmux new-session -d -s \(TmuxProvider.quote(name))")
            XCTAssertEqual(status, 0, output)
        }
        let (_, listing) = try sh("tmux list-sessions -F '#{session_name}'")
        let names = listing.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n")
        XCTAssertTrue(names.contains("my work"))
        XCTAssertTrue(names.contains("it's"))
        XCTAssertTrue(names.contains("a_b"))
        let op = "0123456789abcdef0123456789abcdef"
        for name in ["my work", "it's"] {
            let command = try TmuxProvider.createWindowCommand(
                session: name, directory: dir.path, operationId: op)
            let (status, stderr) = try sh(command)
            XCTAssertEqual(status, 0, stderr)
        }
        let (_, rows) = try sh(TmuxProvider.listWindowOperationsCommand)
        let found = TmuxProvider.findOperation(rows, op)
        XCTAssertEqual(Set(found.map(\.name)), ["my work", "it's"])
        let missing = try sh(TmuxProvider.createWindowCommand(
            session: "nope", directory: nil, operationId: op))
        XCTAssertNotEqual(missing.0, 0)
    }

    private func hookFirstOutput(script: String?) throws -> String {
        let hash = String(repeating: "e", count: 64)
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("nr33-hook-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        if let script {
            let agent = home.appendingPathComponent(".shinphony-agent")
            try FileManager.default.createDirectory(at: agent, withIntermediateDirectories: true)
            let hook = agent.appendingPathComponent("shinphony-hook-\(hash)")
            try ("#!/bin/sh\n" + script).write(to: hook, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: hook.path)
        }
        let (status, output) = try runSh(
            RemoteSessionDiscovery.hookFirstCommand(hookBinary: hash),
            env: ["PATH": "/usr/bin:/bin", "HOME": home.path])
        XCTAssertEqual(status, 0)
        return output
    }
}
