import Foundation
import ShinModels

/// The small, credential-free setup journal on the host (notification_install_progress.dart). Each attempt owns
/// its snapshot file; only starting an attempt moves the latest pointer, so an older attempt can never overwrite
/// what the newest one says.
public actor HookInstallProgress {
    public static let labels: [String: String] = [
        "preparing": "Preparing installation",
        "downloading": "Downloading on the server",
        "phone_fallback": "Downloading through the phone fallback",
        "uploading": "Transferring over SSH",
        "verifying": "Verifying the downloaded service",
        "installing": "Installing and starting the service",
        "pairing": "Pairing this phone",
        "accepted": "Server accepted setup",
    ]

    private let shell: any HookShell
    private let platform: HookPlatform
    private let key: String
    public nonisolated let id: String
    public private(set) var phase = "preparing"
    private let now: @Sendable () -> Date

    public init(shell: any HookShell, platform: HookPlatform, key: String, now: @escaping @Sendable () -> Date = Date.init) {
        self.shell = shell
        self.platform = platform
        self.key = key
        self.now = now
        var generator = SystemRandomNumberGenerator()
        id = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }

    var pointer: String { "\(platform.directory)/setup-\(key).latest" }
    var path: String { "\(platform.directory)/setup-\(key)-\(id).json" }

    public func start() async throws {
        try await update("preparing")
        try await write(pointer, id)
        // Bounded diagnostics: only this host's snapshots match, and never the current one.
        let q = HookShellSyntax.quote, ps = HookShellSyntax.psQuote
        _ = try? await shell.run(platform.windows
            ? HookShellSyntax.powerShell("Get-ChildItem -LiteralPath \(ps(platform.directory)) -Filter \(ps("setup-\(key)-*.json")) -File | Sort-Object LastWriteTimeUtc -Descending | Select-Object -Skip 20 | Where-Object {$_.FullName -ne \(ps(path))} | Remove-Item -Force")
            : "cd \(q(platform.directory)) && ls -1t setup-\(key)-*.json 2>/dev/null | { n=0; while IFS= read -r f; do n=$((n+1)); if [ \"$n\" -gt 20 ] && [ \"$f\" != \(q("setup-\(key)-\(id).json")) ]; then rm -f -- \"$f\"; fi; done; }",
            input: nil)
    }

    public func update(_ value: String, state: String = "running") async throws {
        phase = value
        let millis = Int(now().timeIntervalSince1970 * 1000)
        let record: JSONValue = .object(["schema": .int(1), "jobId": .string(id), "phase": .string(value),
                                         "state": .string(state), "updated": .int(millis)])
        try await write(path, PairJSON.encode(record))
    }

    /// The latest attempt in words, or nil when there is none, it was accepted, or it cannot be read safely.
    public func read() async -> String? {
        let q = HookShellSyntax.quote, ps = HookShellSyntax.psQuote
        let prefix = "\(platform.directory)/setup-\(key)-"
        let command = platform.windows
            ? HookShellSyntax.powerShell("""
            $p=\(ps(pointer))
            if (!(Test-Path -LiteralPath $p -PathType Leaf)) {exit 0}
            if ((Get-Item -Force -LiteralPath $p).Length -gt 64) {exit 1}
            $id=[IO.File]::ReadAllText($p)
            if ($id -notmatch '^[a-f0-9]{32}$') {exit 1}
            $p=\(ps(prefix))+$id+'.json'
            if ((Get-Item -Force -LiteralPath $p).Length -gt 2048) {exit 1}
            [IO.File]::ReadAllText($p)

            """)
            : "p=\(q(pointer)); test -f \"$p\" || exit 0; i=$(head -c 65 \"$p\"); case \"$i\" in *[!a-f0-9]*|\"\") exit 1;; esac; test \"${#i}\" = 32 || exit 1; head -c 2049 \(q(prefix))\"$i\".json"
        guard let result = try? await shell.run(command, input: nil), result.code == 0,
              !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, result.output.utf8.count <= 2048,
              let value = try? JSONValue(parsingJSON: result.output)
        else { return nil }
        return Self.describe(value, now: now())
    }

    /// Words for one snapshot. Unknown phases or states are unreadable (nil), never shown.
    public static func describe(_ value: JSONValue, now: Date = Date()) -> String? {
        guard case let .object(record) = value, record["schema"] == .int(1),
              case let .string(phase)? = record["phase"], let label = labels[phase],
              case let .int(updated)? = record["updated"],
              case let .string(state)? = record["state"], ["running", "accepted", "failed", "unknown"].contains(state)
        else { return nil }
        if state == "accepted" { return nil }
        let age = Int(now.timeIntervalSince1970 * 1000) - updated
        if state == "failed" { return "Installation failed. Last stage: \(label). Check the host before retrying." }
        if state == "unknown" || age > 5 * 60 * 1000 || age < -60_000 {
            return "Installation status needs confirmation. Last recorded stage: \(label). Connection loss does not mean the server failed."
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return "Installation in progress: \(label). Last server record: \(formatter.string(from: Date(timeIntervalSince1970: Double(updated) / 1000)))"
    }

    private func write(_ destination: String, _ value: String) async throws {
        let temp = "\(destination).\(id).tmp"
        let q = HookShellSyntax.quote, ps = HookShellSyntax.psQuote
        let command = platform.windows
            ? HookShellSyntax.powerShell(WindowsPrivateACL.prelude(create: true) + """
            $f=shN \(ps(temp))
            try { $b=[Text.Encoding]::UTF8.GetBytes(\(ps(value))); $f.Write($b,0,$b.Length); $f.Flush() } finally { $f.Dispose() }
            if (Test-Path -LiteralPath \(ps(destination))) { [IO.File]::Replace(\(ps(temp)),\(ps(destination)),[NullString]::Value) } else { [IO.File]::Move(\(ps(temp)),\(ps(destination))) }

            """)
            : "umask 077; (set -C; printf %s \(q(value)) > \(q(temp))) && mv -f \(q(temp)) \(q(destination))"
        guard (try await shell.run(command, input: nil)).code == 0 else { throw HookInstallError("progress_write_failed") }
        if platform.windows,
           (try await shell.run(HookShellSyntax.powerShell(WindowsPrivateACL.sealFile(destination)), input: nil)).code != 0 {
            throw HookInstallError("progress_write_failed")
        }
    }
}
