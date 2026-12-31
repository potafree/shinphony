import Foundation

/// Rex read-only CLI discovery over a sideband (port of the Dart
/// `RexProvider.cliDiscoveryCommand` / `parseCliDiscovery`). The command
/// never autostarts a server and is bounded (`head -n 32` sessions).
public enum RexSideband {
    public static let statusMarker = "__SHINPHONY_REX_STATUS__"
    public static let viewMarker = "__SHINPHONY_REX_VIEW__"

    public static let discoveryCommand = """
    rex_bin=$(command -v rex 2>/dev/null)
    if [ -z "$rex_bin" ] && [ -x "$HOME/.local/bin/rex" ]; then rex_bin="$HOME/.local/bin/rex"; fi
    [ -n "$rex_bin" ] || exit 0
    r() { "$rex_bin" --autostart=false --timeout 3s "$@" 2>/dev/null; }
    s=$(r server status --json) || exit 0
    printf '%s %s\\n' __SHINPHONY_REX_STATUS__ "$(printf %s "$s" | tr -d '\\n')"
    for id in $(r ls --json | grep -o 'session:[0-9a-f-]\\{36\\}' | head -n 32); do
      v=$(r api call session.view "{\\"session_id\\":\\"$id\\"}") && printf '%s %s\\n' __SHINPHONY_REX_VIEW__ "$(printf %s "$v" | tr -d '\\n')"
    done
    """

    /// Parse marked status/view lines into Rex targets. A view line that is
    /// not valid JSON is skipped (the host may print noise); a missing
    /// status is `RexFailure("unavailable")`, an old revision is
    /// `RexFailure("update_required")` via `RexProvider.serverStatus`.
    public static func parseCliDiscovery(_ output: String) throws -> [RexTarget] {
        var status: RexServerStatus?
        var views: [String] = []
        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.hasPrefix(statusMarker + " ") {
                let json = String(line.dropFirst(statusMarker.count + 1))
                let value = try? JSONSerialization.jsonObject(with: Data(json.utf8))
                status = try RexProvider.serverStatus(value)
            } else if line.hasPrefix(viewMarker + " ") {
                views.append(String(line.dropFirst(viewMarker.count + 1)))
            }
        }
        guard let status else { throw RexFailure("unavailable") }
        var result: [RexTarget] = []
        for raw in views {
            guard let value = try? JSONSerialization.jsonObject(with: Data(raw.utf8)),
                  let view = value as? [String: Any] else { continue }
            result += try RexProvider.targets(view: view, socket: status.socket,
                                              instance: status.instance, host: status.host)
            if result.count > 256 { throw RexFailure("block_limit") }
        }
        return result
    }
}
