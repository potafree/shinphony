import Foundation
import XCTest
@testable import Sessions

/// Port of flutter_test/terminal_tmux_history_sync_test.dart: the sync/page
/// protocol, its parser, the snapshot merge, and one real private tmux server
/// round trip (never the user's server: `TMUX_TMPDIR` points at a temp dir).
final class TmuxHistorySyncTests: XCTestCase {
    private let context = HistoryFixture.context

    private func answer(
        history: Int, rows: Int, kind: String, lines: [String],
        screen: [String]? = nil
    ) -> String {
        HistoryFixture.answer(
            history: history, rows: rows, kind: kind, lines: lines, screen: screen)
    }

    // MARK: - commands

    func testColdSyncSaysSinceMinusOneAndCarriesTheGuards() throws {
        let command = try XCTUnwrap(TmuxHistory.syncCommand(
            currentTty: nil, statusContext: context, sinceHistorySize: nil))
        XCTAssertTrue(command.contains(TmuxHistory.syncMarker), command)
        XCTAssertTrue(command.contains("since=-1;"), command)
        XCTAssertTrue(command.contains("overlap=\(TmuxHistory.syncOverlap);"), command)
        XCTAssertTrue(command.contains("copy-mode"), command)
        XCTAssertTrue(command.contains("gzip -c | base64"), command)
        XCTAssertFalse(command.contains("copy-mode -"), command)
        XCTAssertFalse(command.contains("send-keys"), command)
    }

    func testIncrementalSyncNamesTheCachedHistorySize() throws {
        let command = try XCTUnwrap(TmuxHistory.syncCommand(
            currentTty: nil, statusContext: context, sinceHistorySize: 4321,
            compress: false))
        XCTAssertTrue(command.contains("since=4321;"), command)
        XCTAssertFalse(command.contains("gzip"), command)
    }

    func testPageNamesWhereTheSnapshotEnds() throws {
        let command = try XCTUnwrap(TmuxHistory.pageCommand(
            currentTty: nil, statusContext: context, sinceHistorySize: 5000,
            coveredRows: 1000))
        XCTAssertTrue(command.contains(TmuxHistory.pageMarker), command)
        XCTAssertTrue(command.contains("since=5000; covered=1000;"), command)
    }

    // MARK: - parser

    func testPlainAndGzipAnswersParseTheSame() throws {
        let plain = answer(
            history: 50, rows: 2, kind: "full",
            lines: ["\u{1b}[31mred\u{1b}[0m", "two"], screen: ["s0", "s1"])
        let zipped = HistoryFixture.gzipAnswer(plain)
        let a = try XCTUnwrap(TmuxHistory.parseSync(plain))
        let b = try XCTUnwrap(TmuxHistory.parseSync(zipped))
        XCTAssertEqual(a.history, ["\u{1b}[31mred\u{1b}[0m", "two"])
        XCTAssertEqual(a.screen, ["s0", "s1"])
        XCTAssertEqual(b.history, a.history)
        XCTAssertEqual(b.screen, a.screen)
        XCTAssertTrue(b.compressed)
        XCTAssertEqual(a.kind, "full")
        XCTAssertEqual(a.rows, 2)
        XCTAssertEqual(a.historySize, 50)
        XCTAssertGreaterThan(b.wireBytes, a.wireBytes)
    }

    func testSkipAnswerIsIneligible() throws {
        let sync = try XCTUnwrap(TmuxHistory.parseSync(
            "\(TmuxHistory.infoMarker) 2 0 0 50 3\n\(TmuxHistory.skipMarker) panes\n"))
        XCTAssertFalse(sync.eligible)
        XCTAssertEqual(sync.skipReason, "panes")
    }

    func testGarbageAndBrokenGzipStreamAreFailures() {
        XCTAssertNil(TmuxHistory.parseSync(""))
        XCTAssertNil(TmuxHistory.parseSync("zsh: command not found"))
        XCTAssertNil(TmuxHistory.parseSync("\(TmuxHistory.gzipMarker)\n!!!\n"))
    }

    func testCorruptDeflateAndABombAreRejectedWithoutGrowth() {
        // Not a stream at all: raw DEFLATE with the reserved block type.
        let garbage = [UInt8](repeating: 0xff, count: 4096)
        let first = Date()
        XCTAssertNil(TmuxHistoryGzip.inflate(garbage))
        XCTAssertLessThan(Date().timeIntervalSince(first), 0.5)

        // A well-formed gzip wrapper around the same corrupt body.
        var wrapped: [UInt8] = [0x1f, 0x8b, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0x03]
        wrapped += [UInt8](repeating: 0xff, count: 1024)
        wrapped += [0, 0, 0, 0, 0, 0, 0, 0]
        let second = Date()
        XCTAssertNil(TmuxHistoryGzip.inflate(wrapped))
        XCTAssertLessThan(Date().timeIntervalSince(second), 0.5)

        // A bomb over the limit is a failure; under the default it decodes,
        // so the limit is what rejected it.
        let bomb = HistoryFixture.gzip([UInt8](repeating: 0, count: 256 * 1024))
        XCTAssertNil(TmuxHistoryGzip.inflate(bomb, limit: 64 * 1024))
        XCTAssertEqual(TmuxHistoryGzip.inflate(bomb)?.count, 256 * 1024)
    }

    // MARK: - merge

    private func base() throws -> TmuxHistorySnapshot {
        let sync = try XCTUnwrap(TmuxHistory.parseSync(answer(
            history: 100, rows: 100, kind: "full",
            lines: HistoryFixture.labels(0, 100), screen: ["s"])))
        return try XCTUnwrap(TmuxHistory.merge(previous: nil, sync: sync)).snapshot
    }

    func testIncrementalAppendsOnlyTheNewRows() throws {
        let previous = try base()
        let sync = try XCTUnwrap(TmuxHistory.parseSync(answer(
            history: 105, rows: 5 + TmuxHistory.syncOverlap, kind: "incr",
            lines: HistoryFixture.labels(100 - TmuxHistory.syncOverlap, 105),
            screen: ["s2"])))
        let merged = try XCTUnwrap(TmuxHistory.merge(previous: previous, sync: sync))
        XCTAssertEqual(merged.kind, .appended)
        XCTAssertEqual(merged.snapshot.history, HistoryFixture.labels(0, 105))
        XCTAssertEqual(merged.snapshot.screen, ["s2"])
        XCTAssertEqual(merged.snapshot.coveredRows, 105)
        XCTAssertEqual(merged.snapshot.historySize, 105)
    }

    func testSpinnerRedrawChangesOnlyTheScreen() throws {
        let previous = try base()
        let sync = try XCTUnwrap(TmuxHistory.parseSync(answer(
            history: 100, rows: TmuxHistory.syncOverlap, kind: "incr",
            lines: HistoryFixture.labels(100 - TmuxHistory.syncOverlap, 100),
            screen: ["spinner"])))
        let merged = try XCTUnwrap(TmuxHistory.merge(previous: previous, sync: sync))
        XCTAssertEqual(merged.kind, .unchanged)
        XCTAssertEqual(merged.snapshot.history, HistoryFixture.labels(0, 100))
        XCTAssertEqual(merged.snapshot.screen, ["spinner"])
    }

    func testFullHistoryStillAlignsByContent() throws {
        // history_size stays at its limit while 3 rows scroll in.
        let previous = try base()
        let sync = try XCTUnwrap(TmuxHistory.parseSync(answer(
            history: 100, rows: TmuxHistory.syncOverlap, kind: "incr",
            lines: HistoryFixture.labels(103 - TmuxHistory.syncOverlap, 103),
            screen: ["s"])))
        let merged = try XCTUnwrap(TmuxHistory.merge(previous: previous, sync: sync))
        XCTAssertEqual(merged.snapshot.history.last, "row 102")
        XCTAssertEqual(merged.snapshot.history, HistoryFixture.labels(0, 103))
    }

    func testUnalignableRowsAskForAFullPage() throws {
        let previous = try base()
        let sync = try XCTUnwrap(TmuxHistory.parseSync(answer(
            history: 100, rows: TmuxHistory.syncOverlap, kind: "incr",
            lines: HistoryFixture.labels(500, 500 + TmuxHistory.syncOverlap),
            screen: ["s"])))
        XCTAssertNil(TmuxHistory.merge(previous: previous, sync: sync))
    }

    func testPageGoesAboveAndEmptyPageCaps() throws {
        let snapshot = try base()
        let paged = TmuxHistory.prepend(snapshot, page: try XCTUnwrap(
            TmuxHistory.parseSync(answer(
                history: 100, rows: 2, kind: "page", lines: ["old a", "old b"]))))
        XCTAssertEqual(Array(paged.history.prefix(3)), ["old a", "old b", "row 0"])
        XCTAssertEqual(paged.coveredRows, 102)
        let capped = TmuxHistory.prepend(paged, page: try XCTUnwrap(
            TmuxHistory.parseSync(answer(
                history: 100, rows: 0, kind: "page", lines: []))))
        XCTAssertFalse(capped.hasMore)
    }

    // MARK: - real tmux (private server)

    func testColdIncrementalAndPageRoundTrips() throws {
        let candidates = [
            "/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux",
        ]
        guard let tmux = candidates.first(where: {
            FileManager.default.isExecutableFile(atPath: $0)
        }) else {
            throw XCTSkip("no tmux on this host")
        }
        // A tmux socket is a unix socket path (~104 bytes), so the private
        // server's directory has to be short: the default TMPDIR can be too
        // deep ("File name too long").
        let shortBase = ProcessInfo.processInfo.environment["TMPDIR"]
            .flatMap { $0.count + 32 < 90 ? $0 : nil } ?? "/tmp"
        let dir = URL(fileURLWithPath: shortBase)
            .appendingPathComponent("nr35-tmux-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        environment["TMUX_TMPDIR"] = dir.path
        environment.removeValue(forKey: "TMUX")
        environment["PATH"] = "\(URL(fileURLWithPath: tmux).deletingLastPathComponent().path)"
            + ":/usr/bin:/bin"

        func shell(_ command: String) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", command]
            process.environment = environment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self)
        }

        let session = "lh"
        let paneName = "pane"
        let server = Process()
        server.executableURL = URL(fileURLWithPath: tmux)
        server.arguments = [
            "-f", "/dev/null", "new-session", "-d", "-s", session, "-n", paneName,
            "-x", "80", "-y", "10",
            "/bin/sh -c 'i=0; while [ $i -lt 300 ]; do "
                + "printf \"\\033[32mrow %d\\033[0m\\n\" $i; i=$((i+1)); done; sleep 30'",
        ]
        server.environment = environment
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try server.run()
        server.waitUntilExit()
        defer {
            _ = try? shell("tmux kill-server")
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
        func run(_ command: String) throws -> String {
            let output = try shell(command)
            return output
        }
        try waitFor("pane history") {
            try shell("tmux display-message -p -t '\(session):' '#{window_index} #{window_name}'")
                .trimmingCharacters(in: .whitespacesAndNewlines) == "0 \(paneName)"
                && shell("tmux capture-pane -pt '\(session):' ").contains("row 299")
        }

        let cold = try XCTUnwrap(TmuxHistory.parseSync(try run(try XCTUnwrap(
            TmuxHistory.syncCommand(
                currentTty: nil, statusContext: context, sinceHistorySize: nil)))))
        XCTAssertTrue(cold.compressed)
        XCTAssertTrue(cold.eligible, cold.skipReason ?? "no reason")
        XCTAssertEqual(cold.kind, "full")
        XCTAssertTrue(cold.history.first?.contains("row 0") == true, cold.history.first ?? "")
        XCTAssertTrue(cold.history.first?.contains("\u{1b}[") == true, "SGR survives")
        let merged = try XCTUnwrap(TmuxHistory.merge(previous: nil, sync: cold)).snapshot

        // Same pane, nothing new: only the overlap comes back.
        let again = try XCTUnwrap(TmuxHistory.parseSync(try run(try XCTUnwrap(
            TmuxHistory.syncCommand(
                currentTty: nil, statusContext: context,
                sinceHistorySize: merged.historySize)))))
        XCTAssertEqual(again.kind, "incr")
        XCTAssertEqual(again.rows, TmuxHistory.syncOverlap)
        let next = try XCTUnwrap(TmuxHistory.merge(previous: merged, sync: again))
        XCTAssertEqual(next.kind, .unchanged)
        XCTAssertEqual(next.snapshot.history, merged.history)

        // Ask for a page above a pretend-partial snapshot.
        let page = try XCTUnwrap(TmuxHistory.parseSync(try run(try XCTUnwrap(
            TmuxHistory.pageCommand(
                currentTty: nil, statusContext: context,
                sinceHistorySize: merged.historySize,
                coveredRows: merged.historySize - 5)))))
        XCTAssertEqual(page.kind, "page")
        XCTAssertEqual(page.rows, 5)
        XCTAssertTrue(page.history.last?.contains("row 4") == true, page.history.last ?? "")
    }
}
