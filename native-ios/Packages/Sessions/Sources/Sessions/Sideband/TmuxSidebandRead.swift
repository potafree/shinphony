import Foundation

/// The pane facts `tmux display-message` prints first for a sideband read
/// (port of the fields Dart's tmux history/sync commands parse).
public struct TmuxPaneInfo: Equatable, Sendable {
    public var windowPanes: Int
    public var windowZoomed: Bool
    public var inCopyMode: Bool
    public var historySize: Int
    public var paneHeight: Int

    public init(windowPanes: Int, windowZoomed: Bool, inCopyMode: Bool, historySize: Int, paneHeight: Int) {
        self.windowPanes = windowPanes
        self.windowZoomed = windowZoomed
        self.inCopyMode = inCopyMode
        self.historySize = historySize
        self.paneHeight = paneHeight
    }
}

/// Typed tmux sideband reads: `capture-pane` and `display-message` command
/// builders plus result parsing. These run beside an attached session and
/// never disturb its PTY. (History pagination over these reads is NR-35.)
public enum TmuxSidebandRead {
    /// `#{window_panes} #{window_zoomed_flag} #{pane_in_mode} #{history_size} #{pane_height}`
    public static let displayMessageFormat =
        "#{window_panes} #{window_zoomed_flag} #{pane_in_mode} #{history_size} #{pane_height}"

    static func validPaneId(_ paneId: String) -> Bool {
        paneId.range(of: "^%[0-9]+$", options: .regularExpression) != nil
            || paneId.range(of: "^[A-Za-z0-9_.:-]+$", options: .regularExpression) != nil
    }

    public static func displayMessageCommand(paneId: String) -> String {
        "\(TmuxProvider.pathPreamble)pane_id=\(TmuxProvider.quote(paneId)); "
            + "tmux display-message -p -t \"$pane_id\" '\(displayMessageFormat)'"
    }

    /// One `capture-pane` round trip. `startLine`/`endLine` are tmux line
    /// numbers (`-N` counts back from the visible screen); nil when the
    /// pane id is not a plausible tmux target.
    public static func capturePaneCommand(paneId: String, startLine: Int, endLine: Int) -> String? {
        guard validPaneId(paneId) else { return nil }
        return "\(TmuxProvider.pathPreamble)pane_id=\(TmuxProvider.quote(paneId)); "
            + "tmux capture-pane -p -e -J -t \"$pane_id\" -S \(startLine) -E \(endLine)"
    }

    public static func parseDisplayMessage(_ output: String) -> TmuxPaneInfo? {
        let fields = output.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        guard fields.count == 5,
              let panes = Int(fields[0]), let zoomed = Int(fields[1]),
              let mode = Int(fields[2]), let history = Int(fields[3]),
              let height = Int(fields[4]) else { return nil }
        return TmuxPaneInfo(windowPanes: panes, windowZoomed: zoomed == 1,
                            inCopyMode: mode == 1, historySize: history, paneHeight: height)
    }
}

/// Runs tmux sideband reads over a `PersistentCommandRunner`.
public struct SidebandReader: Sendable {
    public let runner: PersistentCommandRunner

    public init(runner: PersistentCommandRunner) {
        self.runner = runner
    }

    public func capturePane(paneId: String, startLine: Int, endLine: Int) async throws -> String {
        guard let command = TmuxSidebandRead.capturePaneCommand(paneId: paneId, startLine: startLine, endLine: endLine) else {
            throw SidebandError.channelDied("invalid pane id")
        }
        return try await runner.run(command).output
    }

    public func paneInfo(paneId: String) async throws -> TmuxPaneInfo {
        let output = try await runner.run(TmuxSidebandRead.displayMessageCommand(paneId: paneId)).output
        guard let info = TmuxSidebandRead.parseDisplayMessage(output) else {
            throw SidebandError.channelDied("unparsable display-message output")
        }
        return info
    }
}
