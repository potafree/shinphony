import Foundation
import ShinModels

/// Quoting and command builders for remote git (port of
/// `lib/src/git_commands.dart`). POSIX hosts use `/bin/sh` single-quoting;
/// Windows hosts use PowerShell `-EncodedCommand` and the shared
/// `PowerShellQuote.quote` (all five single-quote characters, audit #604 F-P0-4).
public enum GitQuoting {
    public static func posixQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    public static func windowsQuote(_ value: String) -> String {
        PowerShellQuote.quote(value)
    }

    /// Inverse of `windowsQuote` for tests and diagnostics.
    public static func decodeWindowsQuoted(_ value: String) -> String {
        guard value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") else { return value }
        let scalars = Array(value.unicodeScalars.dropFirst().dropLast())
        var out = String.UnicodeScalarView()
        var i = 0
        while i < scalars.count {
            let scalar = scalars[i]
            if PowerShellQuote.isSingleQuote(scalar), i + 1 < scalars.count,
               PowerShellQuote.isSingleQuote(scalars[i + 1]) {
                out.append(scalar)
                i += 2
                continue
            }
            out.append(scalar)
            i += 1
        }
        return String(out)
    }

    /// `powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand <base64 UTF-16LE>`.
    public static func powerShellEncodedCommand(_ script: String) -> String {
        var bytes = Data(capacity: script.utf16.count * 2)
        for unit in script.utf16 {
            bytes.append(UInt8(unit & 0xff))
            bytes.append(UInt8(unit >> 8))
        }
        return "powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand "
            + bytes.base64EncodedString()
    }

    /// The script inside an `-EncodedCommand`, or the command itself.
    public static func decodePowerShell(_ command: String) -> String {
        guard command.contains("-EncodedCommand "),
              let last = command.split(separator: " ").last,
              let data = Data(base64Encoded: String(last)),
              data.count >= 2 else { return command }
        var units: [UInt16] = []
        units.reserveCapacity(data.count / 2)
        for index in stride(from: 0, to: data.count - 1, by: 2) {
            units.append(UInt16(data[index]) | (UInt16(data[index + 1]) << 8))
        }
        return String(decoding: units, as: UTF16.self)
    }
}

public enum GitCommands {
    public static func inRoot(_ root: String, _ body: String) -> String {
        "cd \(GitQuoting.posixQuote(root)) && "
            + "export GIT_CEILING_DIRECTORIES=\"${HOME:-/}\" && "
            + body
    }

    public static func status(root: String) -> String {
        inRoot(root, "git status --porcelain=v1 -z --ignored")
    }

    public static func windowsStatus(root: String) -> String {
        GitQuoting.powerShellEncodedCommand(
            "$ErrorActionPreference = 'Stop'\n"
                + "git -C \(GitQuoting.windowsQuote(root)) status --porcelain=v1 -z --ignored\n"
                + "exit $LASTEXITCODE\n"
        )
    }

    public static func diff(root: String, path: String) -> String {
        let quotedPath = GitQuoting.posixQuote(path)
        return inRoot(
            root,
            "if git ls-files --error-unmatch -- \(quotedPath) >/dev/null 2>&1; then "
                + "git diff --no-ext-diff --find-renames -- \(quotedPath); "
                + "else "
                + "git diff --no-ext-diff --no-index -- /dev/null \(quotedPath) || true; "
                + "fi"
        )
    }

    public static func windowsDiff(root: String, path: String) -> String {
        let quotedRoot = GitQuoting.windowsQuote(root)
        let quotedPath = GitQuoting.windowsQuote(path)
        return GitQuoting.powerShellEncodedCommand(
            "$ErrorActionPreference = 'Stop'\n"
                + "$Path = \(quotedPath)\n"
                + "$PreviousErrorActionPreference = $ErrorActionPreference\n"
                + "$ErrorActionPreference = 'Continue'\n"
                + "try {\n"
                + "  git -C \(quotedRoot) ls-files --error-unmatch -- $Path *> $null\n"
                + "  $LsFilesExitCode = $LASTEXITCODE\n"
                + "} finally {\n"
                + "  $ErrorActionPreference = $PreviousErrorActionPreference\n"
                + "}\n"
                + "if ($LsFilesExitCode -eq 0) {\n"
                + "  git -C \(quotedRoot) diff --no-ext-diff --find-renames -- $Path\n"
                + "  exit $LASTEXITCODE\n"
                + "}\n"
                + "$Empty = New-TemporaryFile\n"
                + "try {\n"
                + "  git -C \(quotedRoot) diff --no-ext-diff --no-index -- $Empty.FullName $Path\n"
                + "  if ($LASTEXITCODE -eq 1) { exit 0 }\n"
                + "  exit $LASTEXITCODE\n"
                + "} finally {\n"
                + "  Remove-Item -LiteralPath $Empty.FullName -Force -ErrorAction SilentlyContinue\n"
                + "}\n"
        )
    }

    public static func history(root: String, page: Int, pageSize: Int = 80) -> String {
        let skip = page * pageSize
        let requestCount = pageSize + 1
        return inRoot(
            root,
            "git log --graph --decorate=short --date=short --all "
                + "--skip \(skip) -n \(requestCount) "
                + "--pretty=format:'%x1f%H%x1f%h%x1f%an%x1f%ad%x1f%D%x1f%s'"
        )
    }

    public static func windowsHistory(root: String, page: Int, pageSize: Int = 80) -> String {
        let skip = page * pageSize
        let requestCount = pageSize + 1
        return GitQuoting.powerShellEncodedCommand(
            "$ErrorActionPreference = 'Stop'\n"
                + "git -C \(GitQuoting.windowsQuote(root)) log --graph --decorate=short --date=short --all "
                + "--skip \(skip) -n \(requestCount) "
                + "--pretty=format:'%x1f%H%x1f%h%x1f%an%x1f%ad%x1f%D%x1f%s'\n"
                + "exit $LASTEXITCODE\n"
        )
    }

    public static func showCommit(root: String, hash: String) -> String {
        inRoot(
            root,
            "git show --stat --patch --find-renames --date=short --pretty=fuller "
                + "--no-ext-diff -- \(GitQuoting.posixQuote(hash))"
        )
    }

    public static func windowsShowCommit(root: String, hash: String) -> String {
        GitQuoting.powerShellEncodedCommand(
            "$ErrorActionPreference = 'Stop'\n"
                + "git -C \(GitQuoting.windowsQuote(root)) show --stat --patch --find-renames "
                + "--date=short --pretty=fuller --no-ext-diff -- \(GitQuoting.windowsQuote(hash))\n"
                + "exit $LASTEXITCODE\n"
        )
    }

    public static func stage(root: String, path: String) -> String {
        inRoot(root, "git add -f -- \(GitQuoting.posixQuote(path))")
    }

    public static func windowsStage(root: String, path: String) -> String {
        GitQuoting.powerShellEncodedCommand(
            "$ErrorActionPreference = 'Stop'\n"
                + "git -C \(GitQuoting.windowsQuote(root)) add -f -- \(GitQuoting.windowsQuote(path))\n"
                + "exit $LASTEXITCODE\n"
        )
    }

    public static func unstage(root: String, path: String) -> String {
        let quotedPath = GitQuoting.posixQuote(path)
        return inRoot(
            root,
            "if git rev-parse --verify HEAD >/dev/null 2>&1; then "
                + "git reset -q HEAD -- \(quotedPath); "
                + "else "
                + "git rm --cached -q -- \(quotedPath); "
                + "fi"
        )
    }

    public static func windowsUnstage(root: String, path: String) -> String {
        let quotedRoot = GitQuoting.windowsQuote(root)
        let quotedPath = GitQuoting.windowsQuote(path)
        return GitQuoting.powerShellEncodedCommand(
            "$ErrorActionPreference = 'Stop'\n"
                + "$Path = \(quotedPath)\n"
                + "$PreviousErrorActionPreference = $ErrorActionPreference\n"
                + "$ErrorActionPreference = 'Continue'\n"
                + "try {\n"
                + "  git -C \(quotedRoot) rev-parse --verify HEAD *> $null\n"
                + "  $HasHeadExitCode = $LASTEXITCODE\n"
                + "} finally {\n"
                + "  $ErrorActionPreference = $PreviousErrorActionPreference\n"
                + "}\n"
                + "if ($HasHeadExitCode -eq 0) {\n"
                + "  git -C \(quotedRoot) reset -q HEAD -- $Path\n"
                + "  exit $LASTEXITCODE\n"
                + "}\n"
                + "git -C \(quotedRoot) rm --cached -q -- $Path\n"
                + "exit $LASTEXITCODE\n"
        )
    }
}
