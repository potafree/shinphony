import Foundation
import XCTest
@testable import Sessions

/// The three selection-dismissal cases that moved from NR-36 to NR-35: the
/// command may only act on the pane whose tty matches exactly, an unknown tty
/// is a no-op, and copy-mode is preserved (dismissal never cancels it).
final class TmuxHistorySelectionTests: XCTestCase {
    func testSelectionDismissalRefusesUnknownTTY() {
        XCTAssertNil(TmuxSideband.clearSelectionCommand(currentTty: nil))
        XCTAssertNil(TmuxSideband.clearSelectionCommand(currentTty: ""))
        XCTAssertNil(TmuxSideband.clearSelectionCommand(currentTty: "   "))
        XCTAssertNotNil(TmuxSideband.clearSelectionCommand(currentTty: "/dev/ttys001"))
    }

    func testSelectionDismissalUsesOnlyExactTTYMatchesAndPreservesMode() throws {
        let command = try XCTUnwrap(
            TmuxSideband.clearSelectionCommand(currentTty: "/dev/ttys001"))
        // Exact tty matches only, in both the client and the pane tables.
        XCTAssertEqual(
            command.components(separatedBy: "'$1==tty {print").count - 1, 2, command)
        XCTAssertFalse(command.contains("index("), command)
        // Never falls back to the last active client or tmux's own pane.
        XCTAssertFalse(command.contains("session_last_attached"), command)
        XCTAssertFalse(command.contains("client_activity"), command)
        XCTAssertTrue(command.contains("if [ -z \"$pane_id\" ]; then exit 0; fi;"), command)
        // Only a selection in copy-mode is cleared; the mode itself is kept.
        XCTAssertTrue(
            command.contains(
                "'#{&&:#{==:#{pane_mode},copy-mode},#{selection_present}}'"), command)
        XCTAssertTrue(command.contains("-X clear-selection"), command)
        XCTAssertFalse(command.contains("-X cancel"), command)
        XCTAssertFalse(command.contains("copy-mode -"), command)
        XCTAssertFalse(command.contains("set -g"), command)
        // The result is read back so the caller can tell whether we are still
        // in copy-mode (and keep the gesture away from the remote).
        XCTAssertTrue(
            command.contains(
                "'__SHINPHONY_SELECTION_MODE__:#{pane_mode}'"), command)
    }

    func testTTYIsShellQuotedAndModeResultRequiresExactMarker() throws {
        let hostile = "/dev/pts/0'; rm -rf ~; echo '"
        let command = try XCTUnwrap(
            TmuxSideband.clearSelectionCommand(currentTty: hostile))
        XCTAssertTrue(command.contains(TmuxProvider.quote(hostile)), command)
        XCTAssertFalse(command.contains("tty=\(hostile)"), command)

        XCTAssertTrue(TmuxSideband.selectionDismissalStillInCopyMode(
            "noise\n__SHINPHONY_SELECTION_MODE__:copy-mode\n"))
        XCTAssertFalse(TmuxSideband.selectionDismissalStillInCopyMode(
            "__SHINPHONY_SELECTION_MODE__:copy-mode-vi"))
        XCTAssertFalse(TmuxSideband.selectionDismissalStillInCopyMode(
            "__SHINPHONY_SELECTION_MODE__:copy-mode-x"))
        XCTAssertFalse(TmuxSideband.selectionDismissalStillInCopyMode(""))
    }
}
