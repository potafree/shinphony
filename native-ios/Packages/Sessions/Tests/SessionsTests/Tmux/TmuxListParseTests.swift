import Foundation
import XCTest
@testable import Sessions

final class TmuxListParseTests: XCTestCase {
    private let f = "__SHINPHONY_FIELD__"

    private func sessionRow(
        _ name: String, attached: Int = 0, windows: Int = 1,
        id: String = "$3", pid: Int = 4242, created: Int = 1794000000,
        dir: String = "/srv/app"
    ) -> String {
        [name, "\(attached)", "\(windows)", id, "\(pid)", "\(created)", dir]
            .joined(separator: f)
    }

    func testParseSessionsEmptyOutputIsEmpty() {
        XCTAssertTrue(TmuxProvider.parseSessions("").isEmpty)
        XCTAssertTrue(TmuxProvider.parseSessions("\n\n").isEmpty)
    }

    func testParseSessionsNoServerOutputIsEmpty() {
        XCTAssertTrue(
            TmuxProvider.parseSessions("no server running on /tmp/tmux-501/default\n").isEmpty)
    }

    func testParseSessionsKeepsSpacesColonAndUnicodeNamesVerbatim() {
        let output = [
            sessionRow("my work", attached: 1, windows: 3),
            sessionRow("a:b:c", id: "$4"),
            sessionRow("日本語 セッション 🎉", id: "$5", dir: "/tmp/with space"),
            sessionRow("it's $HOME; rm -rf /", id: "$6"),
        ].joined(separator: "\n")
        let sessions = TmuxProvider.parseSessions(output)
        XCTAssertEqual(sessions.map(\.name),
                       ["my work", "a:b:c", "日本語 セッション 🎉", "it's $HOME; rm -rf /"])
        XCTAssertEqual(sessions.first?.isAttached, true)
        XCTAssertEqual(sessions.first?.windowCount, 3)
        XCTAssertEqual(sessions.first?.sessionId, "$3")
        XCTAssertEqual(sessions.first?.serverPid, 4242)
        XCTAssertEqual(sessions.first?.sessionCreated, 1794000000)
        XCTAssertEqual(sessions.first?.directory, "/srv/app")
        XCTAssertEqual(sessions[2].directory, "/tmp/with space")
        XCTAssertTrue(sessions.allSatisfy { $0.manager == .tmux })
    }

    func testParseSessionsMalformedRowsDropped() {
        let output = [
            "garbage line",
            sessionRow("", id: "$9"),
            "x\(f)notanumber",
            sessionRow("good", id: "$10"),
        ].joined(separator: "\n")
        XCTAssertEqual(TmuxProvider.parseSessions(output).map(\.name), ["good"])
    }

    func testParseWindowsManyWindowsGroupedBySession() {
        var rows: [String] = []
        for session in ["alpha", "beta session"] {
            for index in 0..<12 {
                rows.append([session, "\(index)", "win \(index)", index == 0 ? "1" : "0", "2"]
                    .joined(separator: f))
            }
        }
        let windows = TmuxProvider.parseWindows(rows.joined(separator: "\n"))
        XCTAssertEqual(windows.count, 24)
        XCTAssertEqual(windows.filter { $0.sessionName == "alpha" }.count, 12)
        XCTAssertEqual(windows.filter { $0.sessionName == "beta session" }.map(\.index),
                       Array(0..<12))
        XCTAssertEqual(windows.first?.name, "win 0")
        XCTAssertEqual(windows.first?.active, true)
        XCTAssertEqual(windows.first?.paneCount, 2)
    }

    func testParseTreeAttachesPanesAndSorts() {
        let windowRows = [
            ["zeta", "1", "editor", "0", "2"].joined(separator: f),
            ["alpha", "0", "shell", "1", "1"].joined(separator: f),
            ["zeta", "0", "shell", "1", "2"].joined(separator: f),
        ]
        let paneRows = [
            ["zeta", "1", "0", "nvim", "/srv/app", "1", "2"].joined(separator: f),
            ["zeta", "1", "1", "zsh", "/srv/app/src", "0", "2"].joined(separator: f),
            ["zeta", "0", "0", "zsh", "/srv", "1", "2"].joined(separator: f),
            ["malformed", "pane"].joined(separator: f),
        ]
        let output = (windowRows + [TmuxProvider.treePanesMarker] + paneRows)
            .joined(separator: "\n")
        let windows = TmuxProvider.parseTree(output)
        XCTAssertEqual(windows.map { "\($0.sessionName):\($0.index)" },
                       ["alpha:0", "zeta:0", "zeta:1"])
        let split = windows.first { $0.sessionName == "zeta" && $0.index == 1 }
        XCTAssertEqual(split?.panes.map(\.command), ["nvim", "zsh"])
        XCTAssertEqual(split?.panes.first?.directory, "/srv/app")
        XCTAssertEqual(split?.panes.first?.active, true)
        XCTAssertEqual(
            windows.first { $0.sessionName == "zeta" && $0.index == 0 }?.panes.count, 1)
    }

    func testFindOperationOverWindowRowsReturnsSession() {
        let op = "0123456789abcdef0123456789abcdef"
        let row = ["my work", "0", "2", "$3", "100", "1794000000", "/srv", op]
            .joined(separator: f)
        let found = TmuxProvider.findOperation(row, op)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.name, "my work")
        XCTAssertEqual(found.first?.sessionId, "$3")
        XCTAssertEqual(found.first?.directory, "/srv")
    }

    func testOperationLookupExactMarkerAndStableIdentity() {
        let id = String(repeating: "b", count: 32)
        let output = "work\(f)0\(f)1\(f)$3\(f)42\(f)100\(f)/srv\(f)\(id)\n"
        let result = TmuxProvider.findOperation(output, id)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.sessionId, "$3")
        XCTAssertEqual(result.first?.serverPid, 42)
        XCTAssertTrue(TmuxProvider.findOperation(
            output, String(repeating: "c", count: 32)).isEmpty)
    }

    func testParsing500SessionsP95Within5ms() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1"
                && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
            "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d (M114)")
        let output = (0..<500).map { i in
            sessionRow("session \(i) 日本語", windows: 2, id: "$\(i + 1)")
        }.joined(separator: "\n")
        XCTAssertEqual(TmuxProvider.parseSessions(output).count, 500)
        var samples: [Double] = []
        for _ in 0..<50 {
            let start = Date()
            _ = TmuxProvider.parseSessions(output)
            samples.append(Date().timeIntervalSince(start) * 1000)
        }
        samples.sort()
        let p95 = samples[Int(Double(samples.count) * 0.95) - 1]
        print(String(format: "PERF_BUDGET name=tmux-parse-500-sessions p95_ms=%.3f min_ms=%.3f median_ms=%.3f budget_ms=5", p95, samples.first ?? 0, samples[samples.count / 2]))
        XCTAssertLessThanOrEqual(p95, 5)
    }
}
