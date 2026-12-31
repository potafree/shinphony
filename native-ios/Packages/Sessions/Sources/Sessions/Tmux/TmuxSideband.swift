import Foundation

/// tmux sideband (out-of-band SSH command channel) scroll commands.
/// Port of lib/src/terminal_tmux.dart: finger scrolling enters copy-mode and
/// scrolls by whole lines (`send-keys -X scroll-up/down`), validates the
/// scroll position moved, and leaves copy-mode at the bottom via
/// `scroll-down`'s own exit plus the explicit cancel command.
public enum TmuxSideband {
    public static let pathPreamble =
        "PATH=/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:/usr/bin:/bin:$PATH; export PATH; "

    public static let panePathMarker = "__SHINPHONY_PANE_PATH__"

    public static let mouseModeConfigCommand =
        "tmux set -g mouse on >/dev/null 2>&1 || true; "
        + "tmux set -g history-limit 10000 >/dev/null 2>&1 || true; "
        + "tmux set -g allow-passthrough on >/dev/null 2>&1 || true; "
        + "tmux bind-key -n WheelUpPane if -F '#{||:#{pane_in_mode},#{mouse_any_flag}}' "
        + "'send-keys -M' 'copy-mode -eH; send-keys -M' >/dev/null 2>&1 || true; "
        + "tmux bind-key -n WheelDownPane send-keys -M >/dev/null 2>&1 || true; "
        + "tmux bind-key -T copy-mode C-k send-keys -X scroll-up >/dev/null 2>&1 || true; "
        + "tmux bind-key -T copy-mode C-j send-keys -X scroll-down >/dev/null 2>&1 || true; "
        + "tmux bind-key -T copy-mode-vi C-k send-keys -X scroll-up >/dev/null 2>&1 || true; "
        + "tmux bind-key -T copy-mode-vi C-j send-keys -X scroll-down >/dev/null 2>&1 || true; "
        + "tmux bind-key -T copy-mode Up send-keys -X scroll-up >/dev/null 2>&1 || true; "
        + "tmux bind-key -T copy-mode Down send-keys -X scroll-down >/dev/null 2>&1 || true; "
        + "tmux bind-key -T copy-mode-vi Up send-keys -X scroll-up >/dev/null 2>&1 || true; "
        + "tmux bind-key -T copy-mode-vi Down send-keys -X scroll-down >/dev/null 2>&1 || true; "

    public static func shellSingleQuote(_ value: String) -> String {
        TmuxProvider.quote(value)
    }

    /// Resolves `$pane_id` / `$pane_mode`: attached client by TTY first, then
    /// the status-line context, then the most recently active attached
    /// client, then tmux's own current pane.
    public static func activePaneLookupCommand(
        currentTty: String?, statusContext: TmuxStatusContext?
    ) -> String? {
        var command = "pane=; "
        let tty = currentTty?.trimmingCharacters(in: .whitespaces)
        if let tty, !tty.isEmpty {
            command += "client_session=$(tmux list-clients -F \"#{client_activity}|#{client_tty}|#{session_name}\" 2>/dev/null "
                + "| sort -rn | awk -F \"|\" -v tty=\(shellSingleQuote(tty)) '$2==tty && $3!=\"\" {print $3; exit}'); "
                + "if [ -n \"$client_session\" ]; then "
                + "pane=$(tmux list-panes -t \"$client_session:\" -F \"#{session_last_attached}|#{window_active}|#{pane_active}|#{pane_id}|#{pane_in_mode}\" 2>/dev/null "
                + "| sort -rn | awk -F \"|\" '$2==1 && $3==1 {print $4 \"|\" $5; exit}'); "
                + "fi; "
            command += "if [ -z \"$pane\" ]; then "
                + "pane=$(tmux list-panes -a -F \"#{pane_tty}|#{pane_id}|#{pane_in_mode}\" "
                + "| awk -F \"|\" -v tty=\(shellSingleQuote(tty)) '$1==tty {print $2 \"|\" $3; exit}'); "
                + "fi; "
        }
        if let statusContext {
            command += "if [ -z \"$pane\" ]; then "
                + "pane=$(tmux list-panes -a -F \"#{session_name}|#{window_index}|#{window_name}|#{pane_active}|#{pane_id}|#{pane_in_mode}\" "
                + "| awk -F \"|\" -v session=\(shellSingleQuote(statusContext.sessionPrefix)) "
                + "-v win_index=\(shellSingleQuote(statusContext.windowIndex)) "
                + "-v name=\(shellSingleQuote(statusContext.windowName)) "
                + "'$1==session && $2==win_index && $3==name && $4==1 {print $5 \"|\" $6; exit}'); "
                + "fi; "
            command += "if [ -z \"$pane\" ]; then "
                + "pane=$(tmux list-panes -a -F \"#{session_name}|#{window_index}|#{window_name}|#{pane_active}|#{pane_id}|#{pane_in_mode}\" "
                + "| awk -F \"|\" -v prefix=\(shellSingleQuote(statusContext.sessionPrefix)) "
                + "-v win_index=\(shellSingleQuote(statusContext.windowIndex)) "
                + "-v name=\(shellSingleQuote(statusContext.windowName)) "
                + "'$2==win_index && $3==name && $4==1 && index($1, prefix)==1 {print $5 \"|\" $6; exit}'); "
                + "fi; "
            command += "if [ -z \"$pane\" ]; then "
                + "pane=$(tmux list-panes -a -F \"#{session_name}|#{window_index}|#{pane_active}|#{pane_id}|#{pane_in_mode}\" "
                + "| awk -F \"|\" -v prefix=\(shellSingleQuote(statusContext.sessionPrefix)) "
                + "-v win_index=\(shellSingleQuote(statusContext.windowIndex)) "
                + "'$2==win_index && $3==1 && index($1, prefix)==1 {print $4 \"|\" $5; exit}'); "
                + "fi; "
        }
        command += "if [ -z \"$pane\" ]; then "
            + "pane=$(tmux list-panes -a -F \"#{session_last_attached}|#{session_attached}|#{window_active}|#{pane_active}|#{pane_id}|#{pane_in_mode}\" 2>/dev/null "
            + "| sort -rn | awk -F \"|\" '$2>0 && $3==1 && $4==1 {print $5 \"|\" $6; exit}'); "
            + "fi; "
        command += "if [ -z \"$pane\" ]; then "
            + "client_session=$(tmux list-clients -F \"#{client_activity}|#{session_name}\" 2>/dev/null "
            + "| sort -rn | awk -F \"|\" 'NF>=2 && $2!=\"\" {print $2; exit}'); "
            + "if [ -n \"$client_session\" ]; then "
            + "pane=$(tmux list-panes -t \"$client_session:\" -F \"#{window_active}|#{pane_active}|#{pane_id}|#{pane_in_mode}\" 2>/dev/null "
            + "| awk -F \"|\" '$1==1 && $2==1 {print $3 \"|\" $4; exit}'); "
            + "fi; "
            + "fi; "
        command += "if [ -z \"$pane\" ]; then "
            + "pane=$(tmux display-message -p \"#{pane_id}|#{pane_in_mode}\" 2>/dev/null); "
            + "fi; "
        guard command != "pane=; " else { return nil }
        command += "pane_id=${pane%%|*}; pane_mode=${pane#*|}; "
        return command
    }

    public static func scrollCommand(
        currentTty: String?,
        statusContext: TmuxStatusContext?,
        scrollUp: Bool,
        steps: Int,
        configureTmux: Bool = true,
        pageUpOnEnter: Bool = false
    ) -> String? {
        guard steps > 0,
              let paneLookup = activePaneLookupCommand(
                currentTty: currentTty, statusContext: statusContext)
        else { return nil }
        let scrollCommand = scrollUp ? "scroll-up" : "scroll-down"
        let flag = scrollUp ? "true" : "false"
        return pathPreamble
            + (configureTmux ? mouseModeConfigCommand : "")
            + paneLookup
            + "if [ -z \"$pane_id\" ]; then exit 1; fi; "
            + "count=\(steps); "
            + "before_pos=$(tmux display-message -p -t \"$pane_id\" \"#{scroll_position}\" 2>/dev/null || printf 0); "
            + "if [ \"\(flag)\" = \"true\" ]; then "
            + "if [ \"$pane_mode\" != \"1\" ]; then "
            + "tmux copy-mode \(pageUpOnEnter ? "-u " : "")-t \"$pane_id\"; "
            + "sleep 0.05; "
            + "fi; "
            + "else "
            + "if [ \"$pane_mode\" != \"1\" ]; then exit 0; fi; "
            + "fi; "
            + "tmux send-keys -t \"$pane_id\" -X -N \"$count\" \(scrollCommand) 2>/dev/null "
            + "|| while [ \"$count\" -gt 0 ]; do "
            + "tmux send-keys -t \"$pane_id\" -X \(scrollCommand); "
            + "count=$((count - 1)); "
            + "done; "
            + "after_pos=$(tmux display-message -p -t \"$pane_id\" \"#{scroll_position}\" 2>/dev/null || printf 0); "
            + "if [ \"\(flag)\" = \"true\" ]; then "
            + "if [ \"${after_pos:-0}\" = \"0\" ]; then "
            // Never exit/re-enter a copy-mode the user already owned. Only undo the
            // zero-history mode entered by this command, including the retry below.
            + "if [ \"$pane_mode\" = \"1\" ]; then exit 2; fi; "
            + "tmux send-keys -t \"$pane_id\" -X cancel 2>/dev/null || true; "
            + "tmux copy-mode -u -t \"$pane_id\"; "
            + "after_pos=$(tmux display-message -p -t \"$pane_id\" \"#{scroll_position}\" 2>/dev/null || printf 0); "
            + "if [ \"${after_pos:-0}\" = \"0\" ]; then "
            + "tmux send-keys -t \"$pane_id\" -X cancel 2>/dev/null || true; "
            + "exit 2; fi; "
            + "fi; "
            + "else "
            + "if [ \"${before_pos:-0}\" -gt 0 ] && [ \"${after_pos:-0}\" -ge \"${before_pos:-0}\" ]; then exit 2; fi; "
            + "fi"
    }

    public static func cancelCommand(
        currentTty: String?,
        statusContext: TmuxStatusContext?,
        configureTmux: Bool = true
    ) -> String? {
        guard let paneLookup = activePaneLookupCommand(
            currentTty: currentTty, statusContext: statusContext)
        else { return nil }
        return pathPreamble
            + (configureTmux ? mouseModeConfigCommand : "")
            + paneLookup
            + "if [ \"$pane_mode\" = \"1\" ] && [ -n \"$pane_id\" ]; then "
            + "tmux send-keys -t \"$pane_id\" -X cancel; "
            + "fi"
    }

    /// Selection dismissal must never fall back to the last active tmux
    /// client; an unknown TTY is a no-op (Dart parity).
    public static func clearSelectionCommand(currentTty: String?) -> String? {
        let tty = currentTty?.trimmingCharacters(in: .whitespaces)
        guard let tty, !tty.isEmpty else { return nil }
        return pathPreamble
            + "pane_id=$(tmux list-clients -F \"#{client_tty}|#{pane_id}\" 2>/dev/null "
            + "| awk -F \"|\" -v tty=\(shellSingleQuote(tty)) '$1==tty {print $2; exit}'); "
            + "if [ -z \"$pane_id\" ]; then "
            + "pane_id=$(tmux list-panes -a -F \"#{pane_tty}|#{pane_id}\" 2>/dev/null "
            + "| awk -F \"|\" -v tty=\(shellSingleQuote(tty)) '$1==tty {print $2; exit}'); "
            + "fi; "
            + "if [ -z \"$pane_id\" ]; then exit 0; fi; "
            + "tmux if-shell -F -t \"$pane_id\" "
            + "'#{&&:#{==:#{pane_mode},copy-mode},#{selection_present}}' "
            + "\"send-keys -t $pane_id -X clear-selection\"; "
            + "tmux display-message -p -t \"$pane_id\" "
            + "'__SHINPHONY_SELECTION_MODE__:#{pane_mode}'"
    }

    public static func selectionDismissalStillInCopyMode(_ output: String) -> Bool {
        output.replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n")
            .contains("__SHINPHONY_SELECTION_MODE__:copy-mode")
    }

    public static func currentPathCommand(
        currentTty: String?, statusContext: TmuxStatusContext?
    ) -> String? {
        guard let paneLookup = activePaneLookupCommand(
            currentTty: currentTty, statusContext: statusContext),
              !paneLookup.isEmpty
        else { return nil }
        return pathPreamble
            + paneLookup
            + "if [ -z \"$pane_id\" ]; then exit 1; fi; "
            + "printf '\(panePathMarker)\\n'; "
            + "tmux display-message -p -t \"$pane_id\" \"#{pane_current_path}\""
    }

    public static func currentPath(fromOutput output: String) -> String? {
        guard let marker = output.range(of: panePathMarker) else { return nil }
        let remainder = output[marker.upperBound...]
        for rawLine in remainder.replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n") {
            let line = stripTerminalEscapes(rawLine)
                .trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { return line }
        }
        return nil
    }

    /// Wraps the sideband command in the profile's tmux control command
    /// (e.g. an ssh hop to the host that owns the tmux server).
    public static func nestedCommand(controlCommand: String?, command: String) -> String {
        let control = (controlCommand ?? "").trimmingCharacters(in: .whitespaces)
        guard !control.isEmpty else { return command }
        return "\(control) \(shellQuote(command))"
    }

    public static func shellQuote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        return "'\(value.replacingOccurrences(of: "'", with: "'\"'\"'"))'"
    }

    private static func stripTerminalEscapes(_ value: String) -> String {
        var result = ""
        var index = value.startIndex
        while index < value.endIndex {
            let char = value[index]
            if char == "\u{1b}" {
                let next = value.index(after: index)
                if next < value.endIndex, value[next] == "[" {
                    var cursor = value.index(after: next)
                    while cursor < value.endIndex {
                        let scalar = value[cursor].unicodeScalars.first?.value ?? 0
                        cursor = value.index(after: cursor)
                        if (0x40...0x7e).contains(scalar) { break }
                    }
                    index = cursor
                    continue
                }
                if next < value.endIndex, value[next] == "]" {
                    var cursor = value.index(after: next)
                    while cursor < value.endIndex {
                        if value[cursor] == "\u{07}" {
                            cursor = value.index(after: cursor)
                            break
                        }
                        if value[cursor] == "\u{1b}" {
                            let after = value.index(after: cursor)
                            if after < value.endIndex, value[after] == "\\" {
                                cursor = value.index(after: after)
                                break
                            }
                        }
                        cursor = value.index(after: cursor)
                    }
                    index = cursor
                    continue
                }
            }
            result.append(char)
            index = value.index(after: index)
        }
        return result
    }
}
