import Foundation
import XCTest
@testable import Sessions

/// NR-34 r2: window selection uses indexes read from tmux (list-windows and
/// the status line), never an assumed base-index. Runs a private tmux server
/// per base-index (own TMUX_TMPDIR, own config) and kills it afterwards.
final class TmuxBaseIndexTests: XCTestCase {
    func testRealTmuxWindowSelectionWithBaseIndexZero() throws {
        try assertWindowSelection(baseIndex: 0)
    }

    func testRealTmuxWindowSelectionWithBaseIndexOne() throws {
        try assertWindowSelection(baseIndex: 1)
    }

    private func assertWindowSelection(
        baseIndex: Int, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
            .first { FileManager.default.fileExists(atPath: $0) }
        try XCTSkipUnless(tmux != nil, "real tmux base-index test needs tmux")
        let tmuxPath = try XCTUnwrap(tmux)
        let tmuxDir = URL(fileURLWithPath: tmuxPath).deletingLastPathComponent().path
        let base = FileManager.default.fileExists(atPath: "/Volumes/work/tmp")
            ? URL(fileURLWithPath: "/Volumes/work/tmp")
            : FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("nr34b\(baseIndex)-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let conf = dir.appendingPathComponent("tmux.conf")
        try "set -g base-index \(baseIndex)\nset -g pane-base-index \(baseIndex)\n"
            .write(to: conf, atomically: true, encoding: .utf8)
        let env = [
            "TMUX_TMPDIR": dir.path,
            "PATH": "\(tmuxDir):/usr/bin:/bin",
            "TERM": "xterm-256color",
            "HOME": dir.path,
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
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }
        defer {
            _ = try? sh("\(tmuxPath) kill-server")
            try? FileManager.default.removeItem(at: dir)
        }
        let session = "nr34base\(baseIndex)"
        let (created, createOut) = try sh(
            "\(tmuxPath) -f '\(conf.path)' new-session -d -s \(session) -x 80 -y 24 "
                + "&& tmux new-window -d -t \(session): -n second")
        XCTAssertEqual(created, 0, createOut, file: file, line: line)

        // 1. Provider listing reports tmux's own indexes.
        let (listed, listOut) = try sh(TmuxProvider.listWindowsCommand)
        XCTAssertEqual(listed, 0, listOut, file: file, line: line)
        let windows = TmuxProvider.parseWindows(listOut).filter { $0.sessionName == session }
        XCTAssertEqual(windows.map(\.index), [baseIndex, baseIndex + 1], listOut,
                       file: file, line: line)
        XCTAssertEqual(windows.first { $0.active }?.index, baseIndex, file: file, line: line)

        // 2. A status line rendered from tmux's window list; tapping the second
        //    token yields the index tmux printed for it.
        let (_, tokensOut) = try sh(
            "tmux list-windows -t \(session): -F '#{window_index}:#{window_name}#{window_flags}'")
        let statusLine = "[\(session)] " + tokensOut
            .split(separator: "\n").map(String.init).joined(separator: " ")
        let secondColumn = try XCTUnwrap(
            statusLine.range(of: " \(baseIndex + 1):second")).lowerBound.utf16Offset(in: statusLine) + 1
        let tap = try XCTUnwrap(TmuxStatusLine.tap(
            lines: ["$ ", statusLine], tappedRow: 1, column: secondColumn,
            bottomRow: 1, prefix: nil), statusLine, file: file, line: line)
        XCTAssertEqual(tap.windowIndex, "\(baseIndex + 1)", statusLine, file: file, line: line)
        XCTAssertEqual(tap.sequence, "\u{02}\(baseIndex + 1)", file: file, line: line)

        // 3. Selecting by that index works on this server and makes it active.
        let (selected, selectOut) = try sh(
            "tmux select-window -t '\(session):\(tap.windowIndex)'")
        XCTAssertEqual(selected, 0, selectOut, file: file, line: line)
        let (_, activeOut) = try sh("tmux display-message -p -t \(session): '#{window_index}'")
        XCTAssertEqual(
            activeOut.trimmingCharacters(in: .whitespacesAndNewlines), tap.windowIndex,
            file: file, line: line)
    }
}
