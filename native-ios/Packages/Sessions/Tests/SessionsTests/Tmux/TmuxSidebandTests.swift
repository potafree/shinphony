import Foundation
import XCTest
@testable import Sessions

final class TmuxSidebandTests: XCTestCase {
    func testSidebandScrollCommandsUseLineGranularCopyModeScrolling() {
        let up = TmuxSideband.scrollCommand(
            currentTty: "/dev/ttys001", statusContext: nil,
            scrollUp: true, steps: 4)
        let down = TmuxSideband.scrollCommand(
            currentTty: "/dev/ttys001", statusContext: nil,
            scrollUp: false, steps: 4)
        XCTAssertNotNil(up)
        XCTAssertNotNil(down)
        XCTAssertTrue(up!.contains("scroll-up"), up!)
        XCTAssertTrue(up!.contains("copy-mode -u"), up!)
        XCTAssertFalse(up!.contains("halfpage-up"), up!)
        XCTAssertTrue(down!.contains("scroll-down"), down!)
        XCTAssertFalse(down!.contains("page-down"), down!)
        XCTAssertNil(TmuxSideband.scrollCommand(
            currentTty: "/dev/ttys001", statusContext: nil,
            scrollUp: true, steps: 0))
        // No tty and no status context: the attached-client fallback is the
        // only lookup left, so a command is still produced (Dart parity).
        XCTAssertNotNil(TmuxSideband.scrollCommand(
            currentTty: nil, statusContext: nil, scrollUp: true, steps: 1))
    }

    func testSidebandScrollCanSkipRepeatedTmuxConfigAfterWarmup() {
        let warm = TmuxSideband.scrollCommand(
            currentTty: "/dev/ttys001", statusContext: nil,
            scrollUp: true, steps: 4)
        let warmed = TmuxSideband.scrollCommand(
            currentTty: "/dev/ttys001", statusContext: nil,
            scrollUp: true, steps: 4, configureTmux: false)
        let cancel = TmuxSideband.cancelCommand(
            currentTty: "/dev/ttys001", statusContext: nil, configureTmux: false)
        XCTAssertTrue(warm!.contains("tmux set -g mouse on"), warm!)
        XCTAssertTrue(warm!.contains("tmux set -g allow-passthrough on"), warm!)
        XCTAssertTrue(warm!.contains("bind-key -n WheelUpPane"), warm!)
        XCTAssertFalse(warmed!.contains("tmux set -g mouse on"), warmed!)
        XCTAssertTrue(
            warmed!.contains("tmux send-keys -t \"$pane_id\" -X -N \"$count\" scroll-up"),
            warmed!)
        XCTAssertTrue(warmed!.contains("before_pos="), warmed!)
        XCTAssertTrue(warmed!.contains("after_pos="), warmed!)
        XCTAssertTrue(warmed!.contains("copy-mode -u"), warmed!)
        XCTAssertFalse(warmed!.contains("halfpage-up"), warmed!)
        XCTAssertFalse(cancel!.contains("tmux set -g mouse on"), cancel!)
        XCTAssertTrue(cancel!.contains("send-keys -t \"$pane_id\" -X cancel"), cancel!)
    }

    func testSidebandScrollValidatesDownwardCopyModeProgress() {
        let down = TmuxSideband.scrollCommand(
            currentTty: "/dev/ttys001", statusContext: nil,
            scrollUp: false, steps: 3, configureTmux: false)
        XCTAssertNotNil(down)
        XCTAssertTrue(down!.contains(
            "if [ \"${before_pos:-0}\" -gt 0 ] && [ \"${after_pos:-0}\" -ge \"${before_pos:-0}\" ]; then exit 2; fi;"),
            down!)
    }

    func testSidebandPageUpOnEnterAndSelectionAndPathCommands() throws {
        let context = TmuxStatusContext(
            sessionPrefix: "shinphony", windowIndex: "0", windowName: "[tmux]")
        let paged = TmuxSideband.scrollCommand(
            currentTty: nil, statusContext: context,
            scrollUp: true, steps: 1, pageUpOnEnter: true)
        XCTAssertTrue(paged!.contains("tmux copy-mode -u -t \"$pane_id\""), paged!)
        XCTAssertTrue(paged!.contains("-v prefix='shinphony'"), paged!)
        XCTAssertTrue(paged!.contains("-v win_index='0'"), paged!)
        XCTAssertTrue(paged!.contains("-v name='[tmux]'"), paged!)
        XCTAssertTrue(paged!.contains("sort -rn | awk -F \"|\""), paged!)
        // Client-tty lookup is preferred over the status context (Dart order).
        let withTty = TmuxSideband.scrollCommand(
            currentTty: "/dev/ttys009", statusContext: context,
            scrollUp: true, steps: 1)
        let ttyCommand = try XCTUnwrap(withTty)
        XCTAssertLessThan(
            ttyCommand.range(of: "list-clients")!.lowerBound,
            ttyCommand.range(of: "session_name}|#{window_index}")!.lowerBound)

        let clear = TmuxSideband.clearSelectionCommand(currentTty: "/dev/ttys001")
        XCTAssertNotNil(clear)
        XCTAssertTrue(clear!.contains("clear-selection"), clear!)
        XCTAssertTrue(clear!.contains("__SHINPHONY_SELECTION_MODE__:"), clear!)
        XCTAssertNil(TmuxSideband.clearSelectionCommand(currentTty: nil))
        XCTAssertNil(TmuxSideband.clearSelectionCommand(currentTty: "  "))
        XCTAssertTrue(TmuxSideband.selectionDismissalStillInCopyMode(
            "noise\n__SHINPHONY_SELECTION_MODE__:copy-mode\n"))

        let pathCommand = TmuxSideband.currentPathCommand(
            currentTty: "/dev/ttys001", statusContext: nil)
        XCTAssertTrue(pathCommand!.contains("__SHINPHONY_PANE_PATH__"), pathCommand!)
        XCTAssertEqual(
            TmuxSideband.currentPath(fromOutput: "junk\n__SHINPHONY_PANE_PATH__\n/home/me/proj\n"),
            "/home/me/proj")
        XCTAssertNil(TmuxSideband.currentPath(fromOutput: "no marker here"))
    }

    func testNestedSidebandCommandWrapsRemoteCommandSafely() {
        let command = "PATH='/opt/homebrew/bin':$PATH; tmux display 'it\\'s ok'"
        let wrapped = TmuxSideband.nestedCommand(
            controlCommand: "ssh -T demo-host", command: command)
        XCTAssertTrue(wrapped.hasPrefix("ssh -T demo-host "), wrapped)
        XCTAssertTrue(wrapped.contains("'\"'\"'"), wrapped)
        XCTAssertFalse(wrapped.contains("; tmux display 'it\\'s ok'"), wrapped)
    }

    func testNestedSidebandCommandIsDirectWhenNoControlCommandIsSet() {
        XCTAssertEqual(
            TmuxSideband.nestedCommand(controlCommand: nil, command: "tmux list-panes"),
            "tmux list-panes")
        XCTAssertEqual(
            TmuxSideband.nestedCommand(controlCommand: "  ", command: "tmux list-panes"),
            "tmux list-panes")
    }

    func testRealTmuxSidebandScrollEntersCopyModeAndCancelLeavesIt() throws {
        let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
            .first { FileManager.default.fileExists(atPath: $0) }
        let script = "/usr/bin/script"
        try XCTSkipUnless(
            tmux != nil && FileManager.default.fileExists(atPath: script),
            "real tmux sideband test needs tmux and script")
        let tmuxPath = tmux!
        let base = FileManager.default.fileExists(atPath: "/Volumes/work/tmp")
            ? URL(fileURLWithPath: "/Volumes/work/tmp")
            : FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("nr34-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let conf = dir.appendingPathComponent("tmux.conf")
        try "set -g base-index 1\nset -g pane-base-index 1\n"
            .write(to: conf, atomically: true, encoding: .utf8)
        let session = "nr34sideband"
        let env = [
            "TMUX_TMPDIR": dir.path,
            "PATH": "\(URL(fileURLWithPath: tmuxPath).deletingLastPathComponent().path):/usr/bin:/bin",
            "TERM": "xterm-256color",
        ]
        func sh(_ command: String) throws -> (Int32, String) {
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
        // A fake attached client via `script`, like the Dart test.
        let client = Process()
        client.executableURL = URL(fileURLWithPath: script)
        client.arguments = [
            "-q", "/dev/null", tmuxPath, "-f", conf.path, "new-session", "-A", "-s", session,
        ]
        client.environment = env
        let clientInput = Pipe()
        client.standardInput = clientInput
        client.standardOutput = FileHandle.nullDevice
        client.standardError = FileHandle.nullDevice
        try client.run()
        _ = clientInput // keep the fake client's stdin open for the test
        defer {
            client.terminate()
            _ = try? sh("\(tmuxPath) kill-server")
            try? FileManager.default.removeItem(at: dir)
        }
        func waitFor(_ description: String, _ probe: () throws -> Bool) throws {
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline {
                if try probe() { return }
                Thread.sleep(forTimeInterval: 0.2)
            }
            XCTFail("timed out waiting for \(description)")
        }
        try waitFor("attached client", {
            let (_, out) = try sh("tmux list-clients -F '#{session_name}' 2>/dev/null")
            return out.split(separator: "\n").map(String.init).contains(session)
        })
        let (result, paneInfo) = try sh(
            "tmux display-message -p -t '\(session):' '#{pane_tty}|#{pane_id}|#{window_index}|#{window_name}'")
        XCTAssertEqual(result, 0, paneInfo)
        let parts = paneInfo.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { return XCTFail("Invalid pane info: \(paneInfo)") }
        let paneTty = parts[0]
        let paneId = parts[1]
        let context = TmuxStatusContext(
            sessionPrefix: session, windowIndex: parts[2], windowName: parts[3])
        let (emitStatus, emitOut) = try sh(
            "tmux send-keys -t '\(paneId)' 'clear; seq 1 220' Enter")
        XCTAssertEqual(emitStatus, 0, emitOut)
        try waitFor("history", {
            let (_, out) = try sh("tmux capture-pane -pt '\(paneId)'")
            return out.contains("\n220")
        })
        func paneState() throws -> String {
            let (status, out) = try sh(
                "tmux display-message -p -t '\(paneId)' '#{pane_in_mode}|#{scroll_position}'")
            XCTAssertEqual(status, 0, out)
            return out.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func run(_ command: String?) throws {
            let command = try XCTUnwrap(command)
            let (status, out) = try sh(command)
            XCTAssertEqual(status, 0, "sideband failed: \(out)\n\(command)")
        }
        func resetToPrompt() throws {
            try run(TmuxSideband.cancelCommand(
                currentTty: paneTty, statusContext: context))
            _ = try sh("tmux send-keys -t '\(paneId)' 'clear; seq 1 220' Enter")
            try waitFor("history again", {
                let (_, out) = try sh("tmux capture-pane -pt '\(paneId)'")
                return out.contains("\n220")
            })
        }
        try resetToPrompt()
        // Status-context lookup (no tty), scroll up 2 lines.
        try run(TmuxSideband.scrollCommand(
            currentTty: nil, statusContext: context, scrollUp: true, steps: 2))
        try waitFor("copy-mode scroll", {
            let fields = try paneState().split(separator: "|")
            return fields.first == "1" && (Int(fields.last ?? "0") ?? 0) > 0
        })
        // Cancel leaves copy mode.
        try run(TmuxSideband.cancelCommand(
            currentTty: paneTty, statusContext: context))
        try waitFor("copy-mode cancel", {
            try paneState().hasPrefix("0|")
        })
        // TTY lookup scrolls the attached pane too.
        try resetToPrompt()
        try run(TmuxSideband.scrollCommand(
            currentTty: paneTty, statusContext: context, scrollUp: true, steps: 3))
        try waitFor("tty copy-mode scroll", {
            let fields = try paneState().split(separator: "|")
            return fields.first == "1" && (Int(fields.last ?? "0") ?? 0) > 0
        })
    }

    // Audit #604 (2): every value interpolated into a built remote command
    // is POSIX single-quoted, so quotes/dashes/spaces cannot break out.
    func testSidebandQuotingKeepsHostileValuesInsideSingleQuotes() {
        XCTAssertEqual(TmuxSideband.shellSingleQuote("a'b"), "'a'\\''b'")
        XCTAssertEqual(TmuxSideband.shellQuote("a'b"), "'a'\"'\"'b'")
        XCTAssertEqual(TmuxSideband.shellSingleQuote("-evil"), "'-evil'")
        let hostileTty = "/dev/pts/0'; rm -rf ~; echo '"
        let command = TmuxSideband.scrollCommand(
            currentTty: hostileTty, statusContext: nil, scrollUp: true, steps: 1)
        let built = try! XCTUnwrap(command)
        XCTAssertTrue(built.contains(TmuxSideband.shellSingleQuote(hostileTty)))
        XCTAssertFalse(built.contains("tty=/dev/pts/0'"))
        let hostileContext = TmuxStatusContext(
            sessionPrefix: "-x", windowIndex: "0", windowName: "a'b $(reboot)")
        let lookup = TmuxSideband.activePaneLookupCommand(
            currentTty: nil, statusContext: hostileContext).map { $0 } ?? ""
        XCTAssertTrue(lookup.contains(TmuxSideband.shellSingleQuote("-x")))
        XCTAssertTrue(lookup.contains(TmuxSideband.shellSingleQuote("a'b $(reboot)")))
        // The nested control-command path quotes the whole remote command.
        let nested = TmuxSideband.nestedCommand(
            controlCommand: "ssh host", command: "echo '-hi'")
        XCTAssertEqual(nested, "ssh host \(TmuxSideband.shellQuote("echo '-hi'"))")
    }
}
