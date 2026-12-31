import CryptoKit
import Foundation
import ShinModels

/// A stream tool on the target that connects stdin/stdout to a Unix socket.
public enum UnixForwardTool: Sendable, Hashable, CaseIterable {
    case netcat
    case socat

    /// Reads the answer of `JumpHostTarget.unixForwardToolCommand`; nil when the target has neither.
    public init?(probeOutput: String) {
        switch probeOutput.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "nc": self = .netcat
        case "socat": self = .socat
        default: return nil
        }
    }
}

/// A host or user that cannot go on the jump host's `ssh` command line (jump_host_target.dart).
public struct JumpHostTargetUnsupported: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

extension JumpHostTarget {
    /// One ControlMaster per target, so the sideband, SFTP and forwarded streams reuse one login on the jump host.
    public static let controlPath = "~/.ssh/shinphony-cm-%C"

    /// Asks the target which stream tool it has; answers `nc`, `socat` or nothing.
    public static let unixForwardToolCommand =
        "command -v nc >/dev/null 2>&1 && echo nc || { command -v socat >/dev/null 2>&1 && echo socat; }"

    /// Why `host` and `username` cannot go on the jump host's `ssh` command line, or nil. A value starting with `-`
    /// would be read as an option (`-oProxyCommand=…`) and control characters split or hide words; a host never
    /// contains whitespace. A user may contain a plain space: Windows accounts such as `First Last` exist and the
    /// user is quoted as one word (TF 161). Audit #604 F-P0-5.
    public static func destinationProblem(host: String, username: String?) -> String? {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.isEmpty { return "The host is empty." }
        if h.hasPrefix("-") { return "The host cannot start with \"-\"." }
        if h.unicodeScalars.contains(where: { isControl($0) || isSpace($0) }) {
            return "The host cannot contain spaces or control characters."
        }
        let u = username?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if u.hasPrefix("-") { return "The user name cannot start with \"-\"." }
        if u.unicodeScalars.contains(where: isControl) { return "The user name cannot contain control characters." }
        return nil
    }

    private static func isControl(_ s: Unicode.Scalar) -> Bool {
        s.value < 0x20 || (0x7f...0x9f).contains(s.value) || s.value == 0x2028 || s.value == 0x2029
    }

    private static func isSpace(_ s: Unicode.Scalar) -> Bool {
        [0x20, 0xa0, 0x1680, 0x202f, 0x205f, 0x3000, 0xfeff].contains(s.value) || (0x2000...0x200a).contains(s.value)
    }

    private func checkDestination() throws {
        if let problem = Self.destinationProblem(host: host, username: username) {
            throw JumpHostTargetUnsupported(problem)
        }
    }

    /// `destination` as one word on the jump host's command line, user and host quoted separately.
    public var shellDestination: String {
        let user = username?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let host = PosixShell.word(Self.formatHost(self.host))
        return user.isEmpty ? host : "\(PosixShell.word(user))@\(host)"
    }

    /// Interactive shell: `ssh -tt` on a PTY of the jump host. `--` ends ssh's options before the destination;
    /// OpenSSH then stops reading options, so everything after the destination is the remote command.
    public func shellCommand(startupCommand: String? = nil) throws -> String {
        try checkDestination()
        var words = ["ssh", "-tt", "-o", "BatchMode=yes", "-o", "ServerAliveInterval=30"] + portOption
        words += ["--", shellDestination]
        if let command = startupCommand?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty {
            words.append(PosixShell.quote(command))
        }
        return words.joined(separator: " ")
    }

    /// One command on the target. The ControlPath stays unquoted: `~` expands on the jump host, `%C` is an ssh token.
    public func sidebandCommand(_ command: String) throws -> String {
        try checkDestination()
        return (["ssh"] + controlOptions + portOption + ["--", shellDestination, PosixShell.quote(command)])
            .joined(separator: " ")
    }

    /// The target's SFTP subsystem as a byte stream through the jump host.
    public func sftpCommand() throws -> String {
        try checkDestination()
        return (["ssh"] + controlOptions + portOption + ["-s", "--", shellDestination, "sftp"]).joined(separator: " ")
    }

    /// One TCP stream to `host:port` as the target resolves and dials it.
    public func forwardCommand(host: String, port: Int) throws -> String {
        try checkDestination()
        return (["ssh"] + controlOptions + portOption + ["-W", PosixShell.word("\(Self.formatHost(host)):\(port)"),
                                                         "--", shellDestination]).joined(separator: " ")
    }

    /// A Unix socket on the target through one of its own stream tools (`-W` forwards TCP only).
    public func unixForwardCommand(path: String, tool: UnixForwardTool) throws -> String {
        switch tool {
        case .netcat: try sidebandCommand("nc -U \(PosixShell.quote(path))")
        case .socat: try sidebandCommand("socat - UNIX-CONNECT:\(PosixShell.quote(path))")
        }
    }

    /// What the target presents to the jump host, for the connection log.
    public func keyscanCommand() throws -> String {
        try checkDestination()
        return (["ssh-keyscan", "-T", "5"] + portOption + ["--", PosixShell.word(Self.formatHost(host)), "2>/dev/null"])
            .joined(separator: " ")
    }

    /// `SHA256:…` of the first key in `ssh-keyscan` output, or nil. Informational: the jump host's known_hosts decides.
    public static func fingerprint(keyscanOutput: String) -> String? {
        for raw in keyscanOutput.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 3, let blob = Data(base64Encoded: String(parts[2])) else { continue }
            var encoded = Data(SHA256.hash(data: blob)).base64EncodedString()
            while encoded.hasSuffix("=") { encoded.removeLast() }
            return "SHA256:" + encoded
        }
        return nil
    }

    private var portOption: [String] { port == 22 ? [] : ["-p", "\(port)"] }

    private var controlOptions: [String] {
        ["-o", "BatchMode=yes", "-o", "ControlMaster=auto", "-o", "ControlPath=\(Self.controlPath)",
         "-o", "ControlPersist=120"]
    }

    private static func formatHost(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") { return trimmed }
        return trimmed.contains(":") ? "[\(trimmed)]" : trimmed
    }
}
