import Foundation
import Sessions
import ShinModels

// #958 PR C (F5, F8): where a path printed in a terminal lives. The working directory is resolved at tap time
// (a live multiplexer read, then the shell's OSC 7, then cached state), a jump to another machine inside the
// session is never resolved against this computer, and a federated hc terminal routes only to the saved
// computer whose `core.id` matches its machine. Pure decisions here; `AppM5` (PR D) feeds them.

/// A terminal's foreground program and its `cwd`, as a multiplexer reports them now.
public struct TerminalForegroundSnapshot: Equatable, Sendable {
    public var cwd: String?
    public var program: String?

    public init(cwd: String?, program: String?) {
        self.cwd = cwd
        self.program = program
    }
}

/// Everything the tap-time `cwd` is chosen from.
public struct TerminalCwdInputs: Equatable, Sendable {
    /// The session's multiplexer target (`.hc` / `.tmux` read live; others carry a cached directory only).
    public var target: RemoteSessionTarget?
    /// The live foreground read at tap time; nil when it timed out or there is no multiplexer.
    public var liveForeground: TerminalForegroundSnapshot?
    /// `TerminalSessionBridge.currentDirectory` (the shell's last OSC 7).
    public var osc7Directory: String?
    /// `TerminalSessionBridge.hasOsc7HostMismatch`.
    public var osc7HostMismatch: Bool
    /// The folder the Files tool last showed for this session.
    public var sessionFilesRoot: String?
    /// `ServerProfile.workspacePath`.
    public var workspacePath: String?

    public init(target: RemoteSessionTarget?, liveForeground: TerminalForegroundSnapshot?, osc7Directory: String?,
                osc7HostMismatch: Bool, sessionFilesRoot: String?, workspacePath: String?) {
        self.target = target
        self.liveForeground = liveForeground
        self.osc7Directory = osc7Directory
        self.osc7HostMismatch = osc7HostMismatch
        self.sessionFilesRoot = sessionFilesRoot
        self.workspacePath = workspacePath
    }
}

/// Which input the `cwd` came from.
public enum TerminalCwdSource: Equatable, Sendable {
    case muxForeground
    case osc7
    case muxTarget
    case filesRoot
    case workspace
    case home
}

public enum TerminalCwdResolution: Equatable, Sendable {
    case directory(String, source: TerminalCwdSource)
    /// The session is inside `ssh` / `mosh` / a container (or its OSC 7 host changed): paths printed there are
    /// another machine's, so none is resolved against this computer.
    case unknownRemoteJump(program: String?)
}

/// A printed line anchor (1-based).
public struct TerminalPathLineRange: Equatable, Sendable {
    public var start: Int
    public var end: Int?
    public var column: Int?

    public init(start: Int, end: Int? = nil, column: Int? = nil) {
        self.start = start
        self.end = end
        self.column = column
    }
}

public struct TerminalResolvedPath: Equatable, Sendable {
    /// Absolute, or `~` / `~/…` for the SFTP home.
    public var path: String
    public var lineRange: TerminalPathLineRange?
    public var isDirectoryHint: Bool

    public init(path: String, lineRange: TerminalPathLineRange?, isDirectoryHint: Bool) {
        self.path = path
        self.lineRange = lineRange
        self.isDirectoryHint = isDirectoryHint
    }
}

public enum TerminalPathOutcome: Equatable, Sendable {
    case resolved(TerminalResolvedPath)
    /// Not resolved: offer Copy (of `printed`) and browsing instead of opening a same-named local file.
    case unknownRemoteJump(program: String?, printed: String)
}

public enum TerminalPathResolver {
    /// Interactive shells: with one in the foreground, its OSC 7 is the live directory.
    public static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "dash", "nu", "pwsh", "powershell", "cmd",
                                             "ksh", "tcsh", "csh", "elvish", "xonsh"]
    /// Programs that put the session on another machine or in a container.
    public static let remotePrograms: Set<String> = ["ssh", "slogin", "mosh", "mosh-client", "docker", "podman",
                                                     "kubectl", "devcontainer", "vagrant", "limactl"]

    /// `/usr/bin/ssh`, `ssh.exe`, `-zsh` → `ssh`, `ssh`, `zsh`.
    public static func programBase(_ program: String) -> String {
        var base = program.replacingOccurrences(of: "\\", with: "/")
        if let slash = base.lastIndex(of: "/") { base = String(base[base.index(after: slash)...]) }
        base = base.lowercased()
        if base.hasPrefix("-") { base.removeFirst() }
        if base.hasSuffix(".exe") { base.removeLast(4) }
        return base
    }

    /// The tap-time working directory: a remote jump first (no directory), then the multiplexer's live `cwd` when a
    /// program other than a shell runs (`cd /b && agy` from `/a` leaves OSC 7 at `/a`), then the shell's OSC 7,
    /// then the live or cached multiplexer directory, the Files root, the workspace, and `~`.
    public static func resolveCwd(_ inputs: TerminalCwdInputs) -> TerminalCwdResolution {
        let program = inputs.liveForeground?.program.flatMap(nonEmpty)
        let base = program.map(programBase)
        if let base, remotePrograms.contains(base) { return .unknownRemoteJump(program: program) }
        if inputs.osc7HostMismatch { return .unknownRemoteJump(program: program) }
        let isMux = inputs.target.map { $0.manager == .hc || $0.manager == .tmux } ?? false
        let liveCwd = inputs.liveForeground?.cwd.flatMap(nonEmpty)
        if isMux, let base, !shells.contains(base), let liveCwd {
            return .directory(liveCwd, source: .muxForeground)
        }
        if let osc7 = inputs.osc7Directory.flatMap(nonEmpty) { return .directory(osc7, source: .osc7) }
        if isMux, let directory = liveCwd ?? inputs.target?.directory.flatMap(nonEmpty) {
            return .directory(directory, source: .muxTarget)
        }
        if !isMux, let directory = inputs.target?.directory.flatMap(nonEmpty) {
            return .directory(directory, source: .muxTarget)
        }
        if let root = inputs.sessionFilesRoot.flatMap(nonEmpty) { return .directory(root, source: .filesRoot) }
        if let workspace = inputs.workspacePath.flatMap(nonEmpty) { return .directory(workspace, source: .workspace) }
        return .directory("~", source: .home)
    }

    /// Resolves a printed path (`./`, `../`, `:line[:col]`, `#Lstart[-end]`, a trailing `/`) against `cwd`.
    public static func resolve(_ printed: String, cwd: TerminalCwdResolution) -> TerminalPathOutcome {
        let directory: String
        switch cwd {
        case let .unknownRemoteJump(program):
            return .unknownRemoteJump(program: program, printed: printed)
        case let .directory(value, _):
            directory = value
        }
        let (raw, range) = splitAnchor(printed.trimmingCharacters(in: .whitespaces))
        let isDirectory = raw.count > 1 && (raw.hasSuffix("/") || raw.hasSuffix("\\"))
        let path = join(raw, onto: directory)
        return .resolved(TerminalResolvedPath(path: path, lineRange: range, isDirectoryHint: isDirectory))
    }

    /// Splits `:42`, `:42:5`, `#L10`, `#L10-L20` off a printed path.
    public static func splitAnchor(_ printed: String) -> (path: String, lineRange: TerminalPathLineRange?) {
        if let hash = printed.lastIndex(of: "#"), hash > printed.startIndex {
            let fragment = printed[printed.index(after: hash)...]
            if let range = fragmentRange(fragment) { return (String(printed[..<hash]), range) }
        }
        var numbers: [Int] = []
        var end = printed.endIndex
        while numbers.count < 2, let colon = printed[..<end].lastIndex(of: ":"), colon > printed.startIndex {
            let digits = printed[printed.index(after: colon) ..< end]
            guard !digits.isEmpty, digits.count <= 9, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(digits), value > 0 else { break }
            numbers.insert(value, at: 0)
            end = colon
        }
        guard let line = numbers.first else { return (printed, nil) }
        return (String(printed[..<end]),
                TerminalPathLineRange(start: line, end: nil, column: numbers.count > 1 ? numbers[1] : nil))
    }

    private static func fragmentRange(_ fragment: Substring) -> TerminalPathLineRange? {
        guard fragment.first == "L" else { return nil }
        let body = fragment.dropFirst()
        let parts = body.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first, let start = Int(first), start > 0 else { return nil }
        guard parts.count == 2 else { return TerminalPathLineRange(start: start) }
        let second = parts[1].hasPrefix("L") ? parts[1].dropFirst() : parts[1]
        guard let end = Int(second) else { return nil }
        return TerminalPathLineRange(start: start, end: end)
    }

    private static func isAbsolute(_ path: String) -> Bool {
        if path.hasPrefix("/") || path.hasPrefix("\\\\") { return true }
        let chars = Array(path)
        return chars.count >= 3 && chars[0].isASCII && chars[0].isLetter && chars[1] == ":"
            && (chars[2] == "/" || chars[2] == "\\")
    }

    /// Joins and normalises; `..` never climbs above `/`, a drive, or `~` (kept for SFTP home resolution).
    static func join(_ raw: String, onto directory: String) -> String {
        let path = raw.replacingOccurrences(of: "\\", with: "/")
        let base: String
        if path == "~" || path.hasPrefix("~/") || isAbsolute(raw) {
            base = path
        } else {
            let dir = directory.replacingOccurrences(of: "\\", with: "/")
            base = dir.hasSuffix("/") ? dir + path : dir + "/" + path
        }
        let root: String
        var rest: Substring
        if base == "~" || base.hasPrefix("~/") {
            root = "~"
            rest = base.dropFirst(1)
        } else if base.hasPrefix("/") {
            root = ""
            rest = Substring(base)
        } else if isAbsolute(base) {
            root = String(base.prefix(2))
            rest = base.dropFirst(2)
        } else {
            root = "~"
            rest = Substring("/" + base)
        }
        var stack: [Substring] = []
        for component in rest.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." {
                if !stack.isEmpty { stack.removeLast() }
                continue
            }
            stack.append(component)
        }
        let joined = stack.joined(separator: "/")
        if root == "~" { return joined.isEmpty ? "~" : "~/" + joined }
        return root + "/" + joined
    }

    private static func nonEmpty(_ value: String) -> String? {
        value.trimmingCharacters(in: .whitespaces).isEmpty ? nil : value
    }
}

/// The tap-time foreground read: one `terminal.list` (or tmux query) raced against a 400 ms budget.
public enum TerminalForegroundProbe {
    public static let budget: Duration = .milliseconds(400)

    /// The fetch's answer if it comes within `budget`, else nil. The fetch runs in its own task and is never
    /// cancelled: an hc call on the shared `HerdrHelpersStream` keeps its own 10 s timeout, so a slow answer never
    /// resets the multiplexed channel (`HerdrHelpersStream.call` resets the client when its timeout fires).
    public static func probe(
        budget: Duration = TerminalForegroundProbe.budget,
        _ fetch: @escaping @Sendable () async -> TerminalForegroundSnapshot?
    ) async -> TerminalForegroundSnapshot? {
        let gate = FirstAnswer()
        return await withCheckedContinuation { continuation in
            gate.arm(continuation)
            Task.detached { gate.answer(await fetch()) }
            Task.detached {
                try? await Task.sleep(for: budget)
                gate.answer(nil)
            }
        }
    }

    /// `(cwd, program)` of `address` from a `terminal.list` result.
    public static func snapshot(fromList result: [String: Any], address: String) -> TerminalForegroundSnapshot? {
        guard let context = HcProvider.parseForegroundContext(result, address: address) else { return nil }
        return TerminalForegroundSnapshot(cwd: context.cwd, program: context.program ?? context.foregroundName)
    }

    /// The hc fetch for `address` on the session's shared stream, at the stream's own timeout.
    public static func hc(stream: HerdrHelpersStream, address: String)
        -> @Sendable () async -> TerminalForegroundSnapshot? {
        { [stream] in
            guard let reply = try? await stream.exchange(
                "terminal.list", HerdrRPCPayload(HcProvider.listParams(all: false))) else { return nil }
            return snapshot(fromList: reply.value, address: address)
        }
    }

    private final class FirstAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<TerminalForegroundSnapshot?, Never>?
        private var pending: TerminalForegroundSnapshot??

        func arm(_ continuation: CheckedContinuation<TerminalForegroundSnapshot?, Never>) {
            let ready: TerminalForegroundSnapshot?? = lock.withLock {
                if let pending { return pending }
                self.continuation = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }

        func answer(_ value: TerminalForegroundSnapshot?) {
            let waiting: CheckedContinuation<TerminalForegroundSnapshot?, Never>? = lock.withLock {
                guard pending == nil else { return nil }
                pending = .some(value)
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(returning: value)
        }
    }
}

public enum FederatedServerResolution: Equatable, Sendable {
    /// Not federated: the session's own computer.
    case local(serverID: String)
    /// The saved computer whose `core.id` is the peer machine's.
    case peer(serverID: String, machine: String)
    /// Some saved computers were never read, so their core ids are unknown: one silent read may find the peer.
    case needsCoreIdRead(machine: String, hubServerID: String, unread: [String])
    /// No saved computer is that machine: say so, offer Copy, and make no SFTP call to the hub.
    case unpaired(machine: String, hubServerID: String)
}

/// F8: a federated hc terminal (`devbox/t7`) routes to a saved computer only on an exact `core.id` match.
/// Hosts and names are never compared: a host string is how one machine reaches another, and a name is chosen by
/// the peer, so either could steer preview and Edit to the wrong computer.
public enum FederatedServerResolver {
    public static func resolve(
        target: RemoteSessionTarget?, sessionServerID: String, hubMachines: [HcMachineView],
        knownCoreIds: [String: String], servers: [ServerProfile]
    ) -> FederatedServerResolution {
        guard let target, let machine = target.hcMachinePrefix else { return .local(serverID: sessionServerID) }
        guard let peerCoreId = hubMachines.first(where: { $0.name == machine })?.id, !peerCoreId.isEmpty else {
            return .unpaired(machine: machine, hubServerID: sessionServerID)
        }
        if let match = servers.first(where: { knownCoreIds[$0.id] == peerCoreId }) {
            return .peer(serverID: match.id, machine: machine)
        }
        let unread = servers.map(\.id).filter { $0 != sessionServerID && knownCoreIds[$0] == nil }
        if !unread.isEmpty {
            return .needsCoreIdRead(machine: machine, hubServerID: sessionServerID, unread: unread)
        }
        return .unpaired(machine: machine, hubServerID: sessionServerID)
    }
}
