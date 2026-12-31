import Foundation

public struct RemotePathOption: Equatable, Sendable {
    public var label: String
    public var path: String

    public init(label: String, path: String) {
        self.label = label
        self.path = path
    }
}

public enum RemotePathProbe {
    public static func section(_ name: String, in text: String) -> String {
        let marker = "__SHINTERM_\(name)__"
        guard let markerRange = text.range(of: marker) else { return "" }
        let rest = String(text[markerRange.upperBound...])
        if let next = rest.range(of: "\n__SHINTERM_") {
            return String(rest[..<next.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return rest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func options(from output: String, workspacePath: String? = nil, terminalDirectory: String? = nil) -> [RemotePathOption] {
        var raw: [RemotePathOption?] = [
            makeOption("tmux", section("TMUXDIR", in: output)),
            makeOption("Terminal", terminalDirectory),
            makeOption("Current", section("PWD", in: output)),
            makeOption("Workspace", workspacePath),
            makeOption("Home", section("HOME", in: output)),
            makeOption("Root", section("ROOT", in: output))
        ]
        if section("ROOT", in: output).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            raw.append(RemotePathOption(label: "Root", path: "/"))
        }
        return merging(raw)
    }

    public static func merging(_ options: [RemotePathOption?]) -> [RemotePathOption] {
        var seen = Set<String>()
        var result: [RemotePathOption] = []
        for option in options.compactMap({ $0 }) {
            let normalized = RemotePath.normalize(option.path)
            if normalized.isEmpty || !seen.insert(normalized).inserted { continue }
            result.append(RemotePathOption(label: option.label, path: normalized))
        }
        return result
    }

    public static func hasProbeMarkers(_ output: String) -> Bool {
        output.contains("__SHINTERM_TMUXDIR__")
            || output.contains("__SHINTERM_PWD__")
            || output.contains("__SHINTERM_HOME__")
    }

    public static func preferMarkedOutput(_ primary: String, _ fallback: String) -> String {
        if hasProbeMarkers(primary) { return primary }
        return hasProbeMarkers(fallback) ? fallback : primary
    }

    public static var posixProbeCommand: String {
        """
        printf '__SHINTERM_TMUXDIR__\\n'
        tmux list-panes -a -F '#{session_last_attached}\\t#{pane_active}\\t#{pane_current_path}' 2>/dev/null | sort -rnk1,1 | awk -F '\\t' '$2 == "1" {print $3; exit}' || true
        printf '\\n__SHINTERM_PWD__\\n'
        pwd 2>/dev/null || true
        printf '\\n__SHINTERM_HOME__\\n'
        printf '%s\\n' "$HOME" 2>/dev/null || true
        printf '\\n__SHINTERM_ROOT__\\n'
        printf '/\\n'
        """
    }

    public static var windowsProbeCommand: String {
        "powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand \(powerShellEncodedCommand(windowsProbeScript))"
    }

    static let windowsProbeScript: String =
        "\n$ErrorActionPreference = 'SilentlyContinue'\n"
        + "function Out-ShintermSection([string]$Name, [object]$Value) {\n"
        + "  Write-Output \"__SHINTERM_${Name}__\"\n"
        + "  if ($null -eq $Value) { return }\n"
        + "  $Text = ($Value | Out-String).Trim()\n"
        + "  if ($Text.Length -gt 0) { Write-Output $Text }\n"
        + "}\n"
        + "$Current = (Get-Location).Path\n"
        + "Out-ShintermSection 'TMUXDIR' ''\n"
        + "Out-ShintermSection 'PWD' $Current\n"
        + "Out-ShintermSection 'HOME' ([System.Environment]::GetFolderPath('UserProfile'))\n"
        + "Out-ShintermSection 'ROOT' ([System.IO.Path]::GetPathRoot($Current))\n"

    static func powerShellEncodedCommand(_ script: String) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(script.utf16.count * 2)
        for unit in script.utf16 {
            bytes.append(UInt8(unit & 0xff))
            bytes.append(UInt8(unit >> 8))
        }
        return Data(bytes).base64EncodedString()
    }

    private static func makeOption(_ label: String, _ path: String?) -> RemotePathOption? {
        guard let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return RemotePathOption(label: label, path: trimmed)
    }
}
