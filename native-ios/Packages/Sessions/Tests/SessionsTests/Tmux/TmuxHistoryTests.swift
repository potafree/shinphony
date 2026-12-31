import Foundation
import XCTest
@testable import Sessions

/// Port of flutter_test/terminal_tmux_history_test.dart: the pure layer (sync
/// command, parser, snapshot and the gesture entry gate). No tmux, no widget
/// tree. The sync/merge protocol and a real tmux run are covered by
/// TmuxHistorySyncTests.
final class TmuxHistoryTests: XCTestCase {
    private func sync(
        _ info: String, _ history: [String], screen: [String]? = nil
    ) -> String {
        "\(TmuxHistory.infoMarker) \(info)\r\n"
            + "\(TmuxHistory.rowsMarker) \(history.count) full\r\n"
            + history.map { $0 + "\r\n" }.joined()
            + TmuxHistory.screenMarker + "\r\n"
            + (screen ?? ["screen"]).map { $0 + "\r\n" }.joined()
    }

    // MARK: - sync command

    func testCapturesHistoryRowsThenTheVisibleScreen() throws {
        let command = try XCTUnwrap(TmuxHistory.syncCommand(
            currentTty: "/dev/pts/7", statusContext: nil, sinceHistorySize: nil))
        XCTAssertTrue(command.contains("capture-pane -p -e -J -t \"$pane_id\""), command)
        XCTAssertTrue(command.contains("-S -$start -E -1"), command)
        XCTAssertTrue(command.contains("-S 0"), command)
        XCTAssertTrue(command.contains("pane_id="), command)
        XCTAssertTrue(command.contains("tty='/dev/pts/7'"), command)
        XCTAssertTrue(command.contains("#{history_size}"), command)
        XCTAssertTrue(command.contains("#{window_panes}"), command)
        XCTAssertTrue(command.contains("#{window_zoomed_flag}"), command)
        // Never enters copy-mode and never changes server settings.
        XCTAssertFalse(command.contains("copy-mode "), command)
        XCTAssertFalse(command.contains("set -g"), command)
        XCTAssertFalse(command.contains("send-keys"), command)
        // M109: no variable shadows zsh's $history array.
        XCTAssertNil(command.range(of: #"[ ;']history="#, options: .regularExpression), command)
    }

    func testTTYIsShellQuotedNeverInterpolated() throws {
        let command = try XCTUnwrap(TmuxHistory.syncCommand(
            currentTty: "/dev/pts/1' ; rm -rf ~", statusContext: nil,
            sinceHistorySize: nil))
        XCTAssertTrue(
            command.contains("tty='/dev/pts/1'\\'' ; rm -rf ~'"), command)
    }

    func testUnknownTTYStillFallsBackToTheActivePane() throws {
        let command = try XCTUnwrap(TmuxHistory.syncCommand(
            currentTty: nil, statusContext: nil, sinceHistorySize: nil))
        XCTAssertTrue(
            command.contains("tmux display-message -p \"#{pane_id}|#{pane_in_mode}\""),
            command)
        XCTAssertTrue(command.contains("capture-pane"), command)
    }

    func testStatusContextIsUsedWhenTheTTYIsUnknown() throws {
        let command = try XCTUnwrap(TmuxHistory.syncCommand(
            currentTty: nil,
            statusContext: TmuxStatusContext(
                sessionPrefix: "work", windowIndex: "2", windowName: "logs"),
            sinceHistorySize: nil))
        XCTAssertTrue(command.contains("session='work'"), command)
        XCTAssertTrue(command.contains("capture-pane"), command)
    }

    // MARK: - sync parser

    func testKeepsSGRAndDropsEveryOtherEscape() throws {
        let parsed = try XCTUnwrap(TmuxHistory.parseSync(sync(
            "1 0 0 400 24",
            [
                "\u{1b}[31mred\u{1b}[0m \u{1b}[1;38;5;208mbold\u{1b}[m",
                "\u{1b}]0;title\u{07}\u{1b}[2Kplain \u{1b}[?25ltext\u{1b}[?25h",
            ])))
        XCTAssertNil(parsed.skipReason)
        XCTAssertEqual(parsed.historySize, 400)
        XCTAssertEqual(parsed.paneRows, 24)
        XCTAssertEqual(parsed.history, [
            "\u{1b}[31mred\u{1b}[0m \u{1b}[1;38;5;208mbold\u{1b}[m",
            "plain text",
        ])
    }

    func testWideCharactersAndJoinedLinesSurvive() throws {
        let parsed = try XCTUnwrap(TmuxHistory.parseSync(sync(
            "1 1 0 12 8", ["日本語のテキスト  中", "a joined line"])))
        XCTAssertEqual(parsed.history, ["日本語のテキスト  中", "a joined line"])
        XCTAssertTrue(parsed.zoomed)
    }

    func testTabsStayLayoutAndStrayControlBytesDoNot() {
        XCTAssertEqual(TmuxHistory.stripNonSGR("a\tb"), "a        b")
        XCTAssertEqual(TmuxHistory.stripNonSGR("a\u{07}b\u{00}c"), "abc")
        XCTAssertEqual(TmuxHistory.stripNonSGR("plain"), "plain")
    }

    func testSkipMarkerNamesTheReasonAndCarriesNoLines() throws {
        let parsed = try XCTUnwrap(TmuxHistory.parseSync(
            "\(TmuxHistory.infoMarker) 2 0 0 900 20\n\(TmuxHistory.skipMarker) panes\n"))
        XCTAssertEqual(parsed.skipReason, "panes")
        XCTAssertFalse(parsed.eligible)
        XCTAssertTrue(parsed.history.isEmpty)
    }

    func testCopyModeAndEmptyHistoryAreNotEligible() throws {
        let copyMode = try XCTUnwrap(TmuxHistory.parseSync(sync("1 0 1 900 20", ["line"])))
        XCTAssertFalse(copyMode.eligible)
        let empty = try XCTUnwrap(TmuxHistory.parseSync(sync("1 0 0 0 20", [])))
        XCTAssertEqual(empty.skipReason, "no-history")
        XCTAssertFalse(empty.eligible)
    }

    func testSinglePaneOrZoomedOneIsEligible() throws {
        XCTAssertTrue(try XCTUnwrap(
            TmuxHistory.parseSync(sync("1 0 0 2000 20", ["line"]))).eligible)
        XCTAssertTrue(try XCTUnwrap(
            TmuxHistory.parseSync(sync("3 1 0 2000 20", ["line"]))).eligible)
        XCTAssertFalse(try XCTUnwrap(
            TmuxHistory.parseSync(sync("3 0 0 2000 20", ["line"]))).eligible)
    }

    func testNoInfoMarkerIsAFailedFetch() {
        XCTAssertNil(TmuxHistory.parseSync(""))
        XCTAssertNil(TmuxHistory.parseSync("\n\n"))
        XCTAssertNil(TmuxHistory.parseSync("old line\nolder line\n"))
    }

    // MARK: - snapshot

    func testDocumentPutsHistoryFirstThenTheScreen() {
        let snapshot = TmuxHistorySnapshot(
            history: ["old-1", "old-2"], screen: ["screen-1"],
            historySize: 2, coveredRows: 2)
        XCTAssertEqual(snapshot.document(), "old-1\r\nold-2\r\nscreen-1")
        XCTAssertFalse(snapshot.hasMore, "all history is loaded")
        XCTAssertEqual(snapshot.lineCount, 3)
    }

    func testCapStopsPagingEvenWithMoreHistory() {
        let snapshot = TmuxHistorySnapshot(
            history: Array(repeating: "x", count: TmuxHistory.maxLines),
            screen: [], historySize: 200_000, coveredRows: TmuxHistory.maxLines)
        XCTAssertFalse(snapshot.hasMore)
    }

    // MARK: - entry gate

    private func eligible(_ transform: (inout TmuxHistoryEnvironment) -> Void = { _ in })
        -> Bool {
        var environment = TmuxHistoryEnvironment()
        transform(&environment)
        return TmuxHistory.gestureEligible(environment)
    }

    func testSidebandAndNativeWheelPathsMayEnter() {
        XCTAssertTrue(eligible())
        XCTAssertTrue(eligible {
            $0.usesSideband = false
            $0.usesNativeWheel = true
        })
    }

    func testPlainLocalShellPathNeverFetches() {
        XCTAssertFalse(eligible {
            $0.usesSideband = false
            $0.usesNativeWheel = false
        })
    }

    func testMissingSidebandCooldownAndFailuresFallBack() {
        XCTAssertFalse(eligible { $0.sidebandAvailable = false })
        XCTAssertFalse(eligible { $0.sidebandCoolingDown = true })
        XCTAssertFalse(eligible { $0.connected = false })
        XCTAssertFalse(eligible { $0.tmuxDetected = false })
        XCTAssertFalse(eligible { $0.ineligibleCoolingDown = true })
    }

    func testMouseAwareFullScreenAppKeepsTheNativeWheel() {
        XCTAssertFalse(eligible {
            $0.alternateScreen = true
            $0.mouseReportScroll = true
        })
        XCTAssertFalse(eligible {
            $0.alternateScreen = true
            $0.mouseReportScroll = true
            $0.usesSideband = false
            $0.usesNativeWheel = true
        })
        // A plain shell in the alternate buffer (less, man) has no history to
        // show but a normal screen has; only the mouse case is excluded.
        XCTAssertTrue(eligible {
            $0.alternateScreen = true
            $0.mouseReportScroll = false
        })
    }

    func testActiveSelectionNeverStartsAFetch() {
        XCTAssertFalse(eligible { $0.selectionActive = true })
    }
}
