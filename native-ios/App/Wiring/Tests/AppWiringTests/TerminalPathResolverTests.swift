import AppWiring
import Foundation
import Sessions
import ShinModels
import XCTest

/// #958 PR C (F5, F8): the tap-time working directory of a terminal, the remote-jump guard, path normalisation with
/// line anchors, the 400 ms foreground probe that never cancels the shared stream's call, and federated routing by
/// exact `core.id` only.
final class TerminalPathResolverTests: XCTestCase {
    private let hcTarget = RemoteSessionTarget(manager: .hc, name: "t1", directory: "/cached")
    private let tmuxTarget = RemoteSessionTarget(manager: .tmux, name: "main", directory: "/cached-tmux")

    private func inputs(
        target: RemoteSessionTarget? = nil, live: TerminalForegroundSnapshot? = nil, osc7: String? = nil,
        mismatch: Bool = false, filesRoot: String? = nil, workspace: String? = nil
    ) -> TerminalCwdInputs {
        TerminalCwdInputs(target: target, liveForeground: live, osc7Directory: osc7, osc7HostMismatch: mismatch,
                          sessionFilesRoot: filesRoot, workspacePath: workspace)
    }

    // MARK: cwd precedence

    func testMuxNonShellForegroundCwdWinsOverAStaleOSC7() {
        // `cd /b && agy` typed at a prompt in /a: OSC 7 still says /a, the agent runs in /b.
        let live = TerminalForegroundSnapshot(cwd: "/b", program: "agy")
        XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(target: hcTarget, live: live, osc7: "/a")),
                       .directory("/b", source: .muxForeground))
        XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(target: tmuxTarget, live: live, osc7: "/a")),
                       .directory("/b", source: .muxForeground))
    }

    func testAShellInTheForegroundUsesItsOSC7Directory() {
        for shell in ["zsh", "-zsh", "/bin/bash", "fish", "pwsh.exe", "nu"] {
            let live = TerminalForegroundSnapshot(cwd: "/live", program: shell)
            XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(target: hcTarget, live: live, osc7: "/osc")),
                           .directory("/osc", source: .osc7), shell)
        }
    }

    func testWithoutAMultiplexerOSC7IsUsedEvenIfAProgramIsKnown() {
        let live = TerminalForegroundSnapshot(cwd: "/live", program: "agy")
        XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(live: live, osc7: "/osc")),
                       .directory("/osc", source: .osc7))
    }

    func testAShellWithoutOSC7FallsBackToTheLiveCwdThenTheCachedTarget() {
        let live = TerminalForegroundSnapshot(cwd: "/live", program: "zsh")
        XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(target: hcTarget, live: live)),
                       .directory("/live", source: .muxTarget))
        XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(target: hcTarget)),
                       .directory("/cached", source: .muxTarget), "the probe timed out")
    }

    func testFilesRootThenWorkspaceThenHome() {
        let bare = RemoteSessionTarget(manager: .hc, name: "t2")
        XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(target: bare, filesRoot: "/files", workspace: "/ws")),
                       .directory("/files", source: .filesRoot))
        XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(workspace: "/ws")), .directory("/ws", source: .workspace))
        XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(workspace: "  ")), .directory("~", source: .home))
    }

    // MARK: Remote-jump guard

    func testRemoteForegroundProgramsAreAnUnknownRemoteJump() {
        for program in ["ssh", "/usr/bin/ssh", "ssh.exe", "slogin", "mosh", "mosh-client", "docker", "podman",
                        "kubectl", "devcontainer", "vagrant", "limactl"] {
            let live = TerminalForegroundSnapshot(cwd: "/local", program: program)
            XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(target: hcTarget, live: live, osc7: "/osc")),
                           .unknownRemoteJump(program: program), program)
        }
    }

    func testAnOSC7HostChangeIsAnUnknownRemoteJump() {
        XCTAssertEqual(TerminalPathResolver.resolveCwd(inputs(osc7: "/home/me", mismatch: true, workspace: "/ws")),
                       .unknownRemoteJump(program: nil))
    }

    func testARemoteJumpNeverResolvesAPathEvenAnAbsoluteOne() {
        let jump = TerminalCwdResolution.unknownRemoteJump(program: "ssh")
        XCTAssertEqual(TerminalPathResolver.resolve("docs/foo.md:3", cwd: jump),
                       .unknownRemoteJump(program: "ssh", printed: "docs/foo.md:3"))
        XCTAssertEqual(TerminalPathResolver.resolve("/etc/hosts", cwd: jump),
                       .unknownRemoteJump(program: "ssh", printed: "/etc/hosts"))
    }

    // MARK: Normalisation

    func testRelativePathsAreNormalisedAgainstTheCwd() {
        let cwd = TerminalCwdResolution.directory("/srv/app/sub", source: .osc7)
        func path(_ raw: String) -> String? {
            guard case let .resolved(resolved) = TerminalPathResolver.resolve(raw, cwd: cwd) else { return nil }
            return resolved.path
        }
        XCTAssertEqual(path("docs/foo.md"), "/srv/app/sub/docs/foo.md")
        XCTAssertEqual(path("./README.md"), "/srv/app/sub/README.md")
        XCTAssertEqual(path("../x.swift"), "/srv/app/x.swift")
        XCTAssertEqual(path("../../../../etc/x"), "/etc/x")
        XCTAssertEqual(path("a/./b/../c.txt"), "/srv/app/sub/a/c.txt")
        let home = TerminalCwdResolution.directory("~", source: .home)
        guard case let .resolved(fromHome) = TerminalPathResolver.resolve("notes/a.md", cwd: home) else {
            return XCTFail("home")
        }
        XCTAssertEqual(fromHome.path, "~/notes/a.md", "~ stays for SFTP home resolution")
    }

    func testLineAnchorsAreStrippedAndKept() {
        let cwd = TerminalCwdResolution.directory("/r", source: .osc7)
        let cases: [(String, String, TerminalPathLineRange?)] = [
            ("a.swift:42", "/r/a.swift", TerminalPathLineRange(start: 42, end: nil, column: nil)),
            ("../b/x.swift:42:5", "/b/x.swift", TerminalPathLineRange(start: 42, end: nil, column: 5)),
            ("docs/foo.md#L10-L20", "/r/docs/foo.md", TerminalPathLineRange(start: 10, end: 20, column: nil)),
            ("docs/foo.md#L7", "/r/docs/foo.md", TerminalPathLineRange(start: 7, end: nil, column: nil)),
            ("docs/plain.md", "/r/docs/plain.md", nil),
        ]
        for (raw, path, range) in cases {
            XCTAssertEqual(TerminalPathResolver.resolve(raw, cwd: cwd),
                           .resolved(TerminalResolvedPath(path: path, lineRange: range, isDirectoryHint: false)), raw)
        }
    }

    func testTildeAndAbsolutePathsKeepTheirRootAndTrailingSlashIsAHint() {
        let cwd = TerminalCwdResolution.directory("/r", source: .osc7)
        XCTAssertEqual(TerminalPathResolver.resolve("~/a/../b.txt", cwd: cwd),
                       .resolved(TerminalResolvedPath(path: "~/b.txt", lineRange: nil, isDirectoryHint: false)))
        XCTAssertEqual(TerminalPathResolver.resolve("/a/./b/../c", cwd: cwd),
                       .resolved(TerminalResolvedPath(path: "/a/c", lineRange: nil, isDirectoryHint: false)))
        XCTAssertEqual(TerminalPathResolver.resolve("docs/iterations/", cwd: cwd),
                       .resolved(TerminalResolvedPath(path: "/r/docs/iterations", lineRange: nil, isDirectoryHint: true)))
    }

    // MARK: Foreground probe

    func testTheProbeGivesUpAfterItsBudgetWithoutCancellingTheCall() async {
        let flags = ProbeFlags()
        let started = ContinuousClock.now
        let result = await TerminalForegroundProbe.probe {
            try? await Task.sleep(for: .milliseconds(1200))
            await flags.finish(cancelled: Task.isCancelled)
            return TerminalForegroundSnapshot(cwd: "/late", program: "agy")
        }
        let elapsed = ContinuousClock.now - started
        XCTAssertNil(result, "a late answer falls back to the cached target")
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(390))
        XCTAssertLessThan(elapsed, .milliseconds(1000), "the 400 ms budget does not wait for the call")
        XCTAssertEqual(TerminalForegroundProbe.budget, .milliseconds(400))
        await flags.waitFinished()
        let cancelled = await flags.cancelled
        XCTAssertEqual(cancelled, false, "the stream's call is never cancelled or reset by the budget")
    }

    func testAFastProbeAnswerIsUsed() async {
        let result = await TerminalForegroundProbe.probe { TerminalForegroundSnapshot(cwd: "/b", program: "agy") }
        XCTAssertEqual(result, TerminalForegroundSnapshot(cwd: "/b", program: "agy"))
    }

    func testAnHcListAnswerBecomesTheForegroundSnapshot() {
        let result: [String: Any] = ["terminals": [
            ["address": "t1", "state": "live", "foreground": ["argv": ["/usr/bin/ssh", "box"], "name": "ssh",
                                                              "cwd": "/srv/app"]],
        ]]
        XCTAssertEqual(TerminalForegroundProbe.snapshot(fromList: result, address: "t1"),
                       TerminalForegroundSnapshot(cwd: "/srv/app", program: "ssh"))
        XCTAssertNil(TerminalForegroundProbe.snapshot(fromList: result, address: "t2"))
    }

    // MARK: Federated routing

    private let hub = ServerProfile(id: "hub", name: "Mac mini", host: "192.0.2.2", port: 22, username: "me")
    private let lab = ServerProfile(id: "lab", name: "devbox", host: "192.0.2.9", port: 22, username: "me")
    private let other = ServerProfile(id: "other", name: "Other", host: "192.0.2.7", port: 22, username: "me")
    private let machines = [HcMachineView(name: "devbox", host: "192.0.2.9", id: "core-lab", state: "connected",
                                          version: nil)]

    func testALocalTargetStaysOnItsServer() {
        XCTAssertEqual(FederatedServerResolver.resolve(
            target: hcTarget, sessionServerID: "hub", hubMachines: machines, knownCoreIds: [:], servers: [hub]),
            .local(serverID: "hub"))
        XCTAssertEqual(FederatedServerResolver.resolve(
            target: nil, sessionServerID: "hub", hubMachines: [], knownCoreIds: [:], servers: [hub]),
            .local(serverID: "hub"))
    }

    func testAFederatedTargetRoutesOnlyOnAnExactCoreIdMatch() {
        let target = RemoteSessionTarget(manager: .hc, name: "devbox/t7")
        XCTAssertEqual(FederatedServerResolver.resolve(
            target: target, sessionServerID: "hub", hubMachines: machines,
            knownCoreIds: ["hub": "core-hub", "lab": "core-lab", "other": "core-other"], servers: [hub, lab, other]),
            .peer(serverID: "lab", machine: "devbox"))
    }

    func testHostAndNameMatchesAreNeverUsed() {
        let target = RemoteSessionTarget(manager: .hc, name: "devbox/t7")
        // `lab` has the machine's host and name, but its core id differs: it is not the same computer.
        XCTAssertEqual(FederatedServerResolver.resolve(
            target: target, sessionServerID: "hub", hubMachines: machines,
            knownCoreIds: ["hub": "core-hub", "lab": "core-elsewhere", "other": "core-other"],
            servers: [hub, lab, other]),
            .unpaired(machine: "devbox", hubServerID: "hub"))
        // A peer without an id, or missing from the hub's machines, is never guessed either.
        let noID = [HcMachineView(name: "devbox", host: "192.0.2.9", id: nil, state: nil, version: nil)]
        XCTAssertEqual(FederatedServerResolver.resolve(
            target: target, sessionServerID: "hub", hubMachines: noID,
            knownCoreIds: ["hub": "core-hub", "lab": "core-lab"], servers: [hub, lab]),
            .unpaired(machine: "devbox", hubServerID: "hub"))
        XCTAssertEqual(FederatedServerResolver.resolve(
            target: target, sessionServerID: "hub", hubMachines: [],
            knownCoreIds: ["hub": "core-hub", "lab": "core-lab"], servers: [hub, lab]),
            .unpaired(machine: "devbox", hubServerID: "hub"))
    }

    func testUnreadSavedComputersAskForOneSilentRead() {
        let target = RemoteSessionTarget(manager: .hc, name: "devbox/t7")
        XCTAssertEqual(FederatedServerResolver.resolve(
            target: target, sessionServerID: "hub", hubMachines: machines,
            knownCoreIds: ["hub": "core-hub"], servers: [hub, lab, other]),
            .needsCoreIdRead(machine: "devbox", hubServerID: "hub", unread: ["lab", "other"]))
    }
}

private actor ProbeFlags {
    private(set) var cancelled: Bool?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func finish(cancelled: Bool) {
        self.cancelled = cancelled
        for waiter in waiters { waiter.resume() }
        waiters = []
    }

    func waitFinished() async {
        if cancelled != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}
