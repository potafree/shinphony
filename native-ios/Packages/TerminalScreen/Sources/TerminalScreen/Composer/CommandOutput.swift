import Foundation
import TerminalCore

/// What a copy action did. No shell marks (no OSC 133 at all) is reported
/// separately so the caller can explain the setup instead of failing.
public enum TerminalCopyOutcome: Equatable, Sendable {
    case copiedLast(String)
    case copiedBuffer(String)
    case noCommandMarks
    case noCompletedOutput
    case emptyBuffer
}

/// Copies from a terminal through a clipboard seam: the page writes to the
/// real pasteboard, tests record the strings.
public struct TerminalCopyService {
    public var writeClipboard: (String) -> Void

    public init(writeClipboard: @escaping (String) -> Void) {
        self.writeClipboard = writeClipboard
    }

    public func copyLastOutput(from terminal: Terminal) -> TerminalCopyOutcome {
        let navigator = CommandOutputNavigator(terminal: terminal)
        guard navigator.hasCommandMarks else { return .noCommandMarks }
        guard let text = try? terminal.lastCommandOutputText() else {
            return .noCompletedOutput
        }
        writeClipboard(text)
        return .copiedLast(text)
    }

    public func copyWholeBuffer(from terminal: Terminal) -> TerminalCopyOutcome {
        let text = (try? terminal.text()) ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .emptyBuffer }
        writeClipboard(text)
        return .copiedBuffer(text)
    }
}

/// One completed command's output, as the terminal selects it.
public struct CommandOutputBlock: Equatable {
    public var range: SelectionRange
    public var text: String

    public init(range: SelectionRange, text: String) {
        self.range = range
        self.text = text
    }
}

/// Previous/next navigation over OSC 133 command outputs. Blocks come from
/// the terminal's own output selection (`outputAt`), deduplicated in
/// reading order; selecting one installs it as the terminal selection.
public final class CommandOutputNavigator {
    private let terminal: Terminal
    public private(set) var selectedIndex: Int?

    public init(terminal: Terminal) {
        self.terminal = terminal
    }

    /// Whether the shell has emitted any OSC 133 prompt marks.
    public var hasCommandMarks: Bool {
        (try? terminal.promptToPromptText(fromPrompt: 0)) != nil
            || (try? terminal.lastCommandOutputText()) != nil
    }

    public func blocks() -> [CommandOutputBlock] {
        var seen: [SelectionRange] = []
        var result: [CommandOutputBlock] = []
        for row in 0 ..< terminal.totalRows {
            guard let range = terminal.outputAt(col: 0, row: row) else { continue }
            let ordered = terminal.ordered(range)
            guard !seen.contains(ordered) else { continue }
            seen.append(ordered)
            let text = (try? terminal.text(ordered)) ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            result.append(CommandOutputBlock(range: ordered, text: text))
        }
        return result.sorted {
            ($0.range.start.row, $0.range.start.col) < ($1.range.start.row, $1.range.start.col)
        }
    }

    @discardableResult
    public func selectPrevious() -> (index: Int, count: Int)? {
        step(by: -1)
    }

    @discardableResult
    public func selectNext() -> (index: Int, count: Int)? {
        step(by: 1)
    }

    private func step(by direction: Int) -> (index: Int, count: Int)? {
        let blocks = blocks()
        guard !blocks.isEmpty else {
            selectedIndex = nil
            return nil
        }
        let target: Int
        if let selectedIndex {
            target = min(max(selectedIndex + direction, 0), blocks.count - 1)
        } else {
            target = direction < 0 ? blocks.count - 1 : 0
        }
        selectedIndex = target
        try? terminal.setSelection(blocks[target].range)
        return (target, blocks.count)
    }
}

/// OSC 133 shell setup snippets, offered when the shell emits no marks.
/// Ported from the Flutter copy-tools dialog (`lib/app/terminal/tools.dart`).
public enum Osc133Setup {
    public static let bash = #"""
    # Add to ~/.bashrc
    if [[ -z "${__SHINPHONY_OSC133_INSTALLED:-}" ]] &&
       (( BASH_VERSINFO[0] > 4 ||
          (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4) )); then
      __SHINPHONY_OSC133_INSTALLED=1
      if [[ -n "${TMUX:-}" ]]; then
        PS0='\[\ePtmux;\e\e]133;C\a\e\\\]'"${PS0:-}"
        PS1='\[\ePtmux;\e\e]133;D;$?\a\e\\\ePtmux;\e\e]133;A\a\e\\\]'"${PS1:-}"'\[\ePtmux;\e\e]133;B\a\e\\\]'
      else
        PS0='\[\e]133;C\a\]'"${PS0:-}"
        PS1='\[\e]133;D;$?\a\e]133;A\a\]'"${PS1:-}"'\[\e]133;B\a\]'
      fi
    fi
    """#

    public static let zsh = #"""
    # Add to ~/.zshrc
    if [[ -z "${__SHINPHONY_OSC133_INSTALLED:-}" ]]; then
      typeset -g __SHINPHONY_OSC133_INSTALLED=1
      autoload -Uz add-zsh-hook
      _shinphony_osc133() {
        if [[ -n "${TMUX:-}" ]]; then
          printf '\033Ptmux;\033\033]133;%s\007\033\\' "$1"
        else
          printf '\033]133;%s\007' "$1"
        fi
      }
      _shinphony_precmd() {
        local exit_code=$?
        _shinphony_osc133 "D;$exit_code"
        _shinphony_osc133 A
      }
      _shinphony_preexec() {
        _shinphony_osc133 B
        _shinphony_osc133 C
      }
      add-zsh-hook precmd _shinphony_precmd
      add-zsh-hook preexec _shinphony_preexec
    fi
    """#
}
