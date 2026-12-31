import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class RemoteDiscoveryTests: XCTestCase {
    func testLivePOSIXDiscoveryCommandFindsTemporaryTmuxSession() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHINPHONY_REAL_REMOTE_SESSION_TEST"] == "true")
        let name = "shinphony-discovery-\(Int(Date().timeIntervalSince1970 * 1_000_000))"
        let created = try runProcess(["tmux", "new-session", "-d", "-s", name])
        XCTAssertEqual(created.exitCode, 0, created.stderr)
        defer { _ = try? runProcess(["tmux", "kill-session", "-t", name]) }
        let probe = try runProcess(["/bin/sh", "-c", RemoteSessionDiscovery.posixCommand])
        XCTAssertEqual(probe.exitCode, 0, probe.stderr)
        let result = RemoteSessionDiscovery.parse(probe.stdout)
        let session = try XCTUnwrap(result.sessions.first {
            $0.manager == .tmux && $0.name == name
        })
        XCTAssertEqual(session.isAttached, false)
        XCTAssertEqual(session.windowCount, 1)
    }

    func testDiscoversActiveTmuxZellijScreenAndByobuSessions() {
        let result = RemoteSessionDiscovery.parse("""
        __SHINPHONY_REMOTE_TMUX__
        __SHINPHONY_AVAILABLE__
        api__SHINPHONY_FIELD__1__SHINPHONY_FIELD__3
        worker__SHINPHONY_FIELD__0__SHINPHONY_FIELD__1
        __SHINPHONY_REMOTE_ZELLIJ__
        __SHINPHONY_AVAILABLE__
        \u{1b}[32meditor (current)\u{1b}[0m
        old-session EXITED
        __SHINPHONY_REMOTE_SCREEN__
        __SHINPHONY_AVAILABLE__
        There are screens on:
          3181.logs (Detached)
          4412.ops (Attached)
        2 Sockets in /run/screen/S-test.
        __SHINPHONY_REMOTE_BYOBU__
        __SHINPHONY_AVAILABLE__
        deploy__SHINPHONY_FIELD__0__SHINPHONY_FIELD__2
        """)
        XCTAssertEqual(
            result.availableManagers,
            Set(RemoteSessionManager.allCases.filter { $0 != .hc && $0 != .rex }))
        XCTAssertEqual(result.sessions.map(\.identity), [
            "tmux:api", "tmux:worker", "zellij:editor",
            "screen:logs", "screen:ops", "byobu:deploy",
        ])
        XCTAssertEqual(result.sessions[0].isAttached, true)
        XCTAssertEqual(result.sessions[0].windowCount, 3)
        XCTAssertEqual(result.sessions[1].isAttached, false)
        XCTAssertEqual(result.sessions[3].statusLabel, "GNU Screen · Detached")
        XCTAssertEqual(result.sessions[4].isAttached, true)
    }

    func testIgnoresDuplicateExitedMalformedAndUnsafeSessionNames() {
        let result = RemoteSessionDiscovery.parse("""
        __SHINPHONY_REMOTE_TMUX__
        __SHINPHONY_AVAILABLE__
        safe__SHINPHONY_FIELD__0__SHINPHONY_FIELD__1
        safe__SHINPHONY_FIELD__1__SHINPHONY_FIELD__2
        -option__SHINPHONY_FIELD__0__SHINPHONY_FIELD__1
        missing-fields
        __SHINPHONY_REMOTE_ZELLIJ__
        __SHINPHONY_AVAILABLE__
        stopped EXITED
        No active zellij sessions found.
        """)
        XCTAssertEqual(result.sessions.map(\.identity), ["tmux:safe"])
        XCTAssertEqual(result.sessions.single.windowCount, 1)
    }

    func testRemoteSessionTargetSurvivesWorkspaceJSONRoundTrip() throws {
        let target = RemoteSessionTarget(
            manager: .tmux, name: "release", isAttached: true, windowCount: 4)
        let layout = TerminalWorkspaceLayout(
            tabs: [TerminalWorkspaceTabState(
                id: "tab-1", serverId: "production", title: "release",
                remoteTarget: target)],
            activeSessionId: "tab-1")
        let restored = try JSONDecoder().decode(
            TerminalWorkspaceLayout.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(restored.tabs.single.remoteTarget?.identity, "tmux:release")
        XCTAssertEqual(restored.tabs.single.remoteTarget?.isAttached, true)
        XCTAssertEqual(restored.tabs.single.remoteTarget?.windowCount, 4)
    }

    func testDiscoveryCommandCarriesLoginPATHPreamble() {
        XCTAssertTrue(RemoteSessionDiscovery.posixCommand.hasPrefix(RemoteSessionDiscovery.loginPathPreamble))
        XCTAssertTrue(RemoteSessionDiscovery.loginPathPreamble.contains("/opt/homebrew/bin"))
    }

    func testHookFirstCommandPrefersHookSessionsThenFallsBackToScript() {
        let binary = String(repeating: "a", count: 64)
        let command = RemoteSessionDiscovery.hookFirstCommand(hookBinary: binary)
        XCTAssertTrue(command.contains("shinphony-hook-\(binary)"))
        XCTAssertTrue(command.contains("__SHINPHONY_HOOK_SESSIONS_V1__"))
        XCTAssertTrue(command.hasSuffix(RemoteSessionDiscovery.posixCommand))
        XCTAssertEqual(RemoteSessionDiscovery.hookFirstCommand(hookBinary: nil), RemoteSessionDiscovery.posixCommand)
        XCTAssertEqual(RemoteSessionDiscovery.hookFirstCommand(hookBinary: "bad"), RemoteSessionDiscovery.posixCommand)
    }

    func testProbeTimeoutInCollectReportsTimeoutNotUnsupported() async {
        let result = await RemoteSessionDiscovery.collect(
            capabilities: RemoteShellCapabilities(usesPowerShell: false, supportsPosix: true),
            loadLegacy: { throw RemoteProbeTimeout() },
            loadHc: { _ in [] })
        XCTAssertEqual(result.failures[.tmux]?.kind, .timeout)
        XCTAssertEqual(result.failures[.hc], nil)
    }

    private func runProcess(_ arguments: [String]) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = Array(arguments.dropFirst())
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
            String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
    }
}

private extension Array {
    var single: Element { self[0] }
}
