import ShinL10n
import ShinModels
import Foundation

/// Errors corresponding to Dart's ArgumentError/FormatException in
/// `hc_provider.dart`.
public enum HcProviderError: Error, Equatable, Sendable {
    case invalidSocket
    case invalidSession
    case invalidAddress
    case invalidTarget
    case invalidName
    case unsupportedProtocol
    case invalidTerminalList
}

/// One `hc ls --json` row: the flattened display fields only.
public struct HcTerminalRow: Equatable, Sendable {
    public var address: String
    public var name: String?
    public var space: String?
    public var agent: String?
    public var activity: String?
    public var parent: String?
    public var turn: Int?
    public var state: String?

    public var isLive: Bool { state == nil || state == "live" }
}

/// `ReadResult` of `terminal.read`: herdr-core's server-side VT already evaluated every escape sequence.
public struct HcReadResult: Equatable, Sendable {
    public var text: String
    public var complete: Bool
    /// `screen`, `history` or `stitched`.
    public var how: String
    public var why: String?

    public init(text: String, complete: Bool, how: String, why: String?) {
        self.text = text
        self.complete = complete
        self.how = how
        self.why = why
    }

    /// A full-screen program is running: only its live screen came back, no stitched scrollback.
    public var isLiveScreenOnly: Bool { how == "screen" && why == "working" }
}

/// The OSC 7501 status object of a `Terminal` row.
public struct HcStatusDetail: Equatable, Sendable {
    public var app: String?
    /// working | idle | blocked | done | error.
    public var state: String?
    /// For `blocked`: permission | question | auth (any lowercase word is kept for newer cores).
    public var kind: String?
    public var msg: String?
    public var title: String?
    public var progress: Int?

    public init(app: String?, state: String?, kind: String?, msg: String?, title: String?, progress: Int?) {
        self.app = app
        self.state = state
        self.kind = kind
        self.msg = msg
        self.title = title
        self.progress = progress
    }
}

/// One federated peer from `ListResult.machines`.
/// One hc terminal's live foreground, read at tap time (#958 PR C): its `cwd` (`foreground.cwd`, else the row's),
/// the raw `foreground.name`, and the program (`argv[0]`'s basename, else that name).
public struct HcForegroundContext: Equatable, Sendable {
    public var address: String
    public var cwd: String?
    public var foregroundName: String?
    public var program: String?

    public init(address: String, cwd: String?, foregroundName: String?, program: String?) {
        self.address = address
        self.cwd = cwd
        self.foregroundName = foregroundName
        self.program = program
    }
}

public struct HcMachineView: Equatable, Sendable {
    public var name: String
    public var host: String?
    /// The peer's `core.id`.
    public var id: String?
    public var state: String?
    public var version: String?

    public init(name: String, host: String?, id: String?, state: String?, version: String?) {
        self.name = name
        self.host = host
        self.id = id
        self.state = state
        self.version = version
    }

    public var isConnected: Bool { state == "connected" }
}

/// One `terminal.list` row for the helper viewer.
public struct HcListEntry: Equatable, Sendable {
    public var target: RemoteSessionTarget
    public var status: HcStatusDetail?
    public var template: String?

    public init(target: RemoteSessionTarget, status: HcStatusDetail?, template: String?) {
        self.target = target
        self.status = status
        self.template = template
    }
}

/// `ListResult` of JSON-RPC `terminal.list`.
public struct HcListResult: Equatable, Sendable {
    public var entries: [HcListEntry]
    public var hiddenFinished: Int
    public var machines: [HcMachineView]

    public init(entries: [HcListEntry] = [], hiddenFinished: Int = 0, machines: [HcMachineView] = []) {
        self.entries = entries
        self.hiddenFinished = hiddenFinished
        self.machines = machines
    }

    public var targets: [RemoteSessionTarget] { entries.map(\.target) }
}

/// A JSON-RPC error from herdr-core as a user-facing provider failure
/// (M16: keep the core's own one-line message, bounded, plus the fix).
public func hcErrorFailure(_ error: [String: Any]) -> RemoteProviderFailure {
    let raw = JSONAny.string(error["message"]) ?? ""
    let text = raw
        .map { ($0.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f })
            ? " " : String($0) }
        .joined()
        .trimmingCharacters(in: .whitespaces)
    let reason: String
    if text.isEmpty {
        reason = L10n.Logic.herdrInternalError
    } else if text.count > 160 {
        reason = "\"\(text.prefix(159))…\""
    } else {
        reason = "\"\(text)\""
    }
    return RemoteProviderFailure(
        .unavailable,
        L10n.Logic.herdrReported(reason))
}

/// Generation-1 hc adapter. Port of `lib/src/hc_provider.dart` (SP-07):
/// command building (POSIX + PowerShell) and snapshot parsing only; the
/// line JSON-RPC client is `HcLineClient`.
public enum HcProvider {
    public static let maxResponseBytes = 2 * 1024 * 1024
    public static let requiredMethods: Set<String> = ["terminal.list", "terminal.attach"]
    public static let labelMethod = "terminal.label"
    public static let readMethod = "terminal.read"
    public static let maxHistoryLines = 100_000
    /// Default tail history lines for `hc attach` (~1–2 screens of context; #897, #898 pages the rest in).
    public static let defaultAttachHistoryLines = 60

    /// The `terminal.run` params for a New session request.
    public static func runParams(_ request: RemoteSessionCreateRequest) -> [String: Any] {
        var labels: [String: Any] = ["shinphony.operation": request.operationId]
        if let inSpace = request.inSpace { labels["herdr.space"] = inSpace }
        if let inTab = request.inTab { labels["herdr.tab"] = inTab }
        if let newSpace = request.newSpace { labels["where"] = "\(newSpace) / 1" }
        var params: [String: Any] = [
            "argv": [String](),
            "name": request.name,
            "labels": labels,
            "no_notify": true,
            "no_parent": true,
            "outlive_parent": true,
        ]
        if let directory = request.directory, !directory.isEmpty {
            params["cwd"] = directory
        }
        return params
    }

    public static func existingOperationParams(operationId: String) -> [String: Any] {
        [
            "all": true,
            "labels": ["shinphony.operation": operationId],
        ]
    }

    public static func renameParams(address: String, name: String) throws -> [String: Any] {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        guard let trimmed = safeMetadata(name, max: 256) else {
            throw HcProviderError.invalidName
        }
        return ["terminal": address, "name": trimmed]
    }

    /// `terminal.label` JSON-RPC params to pin (`herdr.pinned = "1"`) or unpin (`herdr.pinned = ""`).
    public static func pinParams(address: String, pinned: Bool) throws -> [String: Any] {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        return [
            "terminal": address,
            "labels": ["herdr.pinned": pinned ? "1" : ""],
        ]
    }

    /// `terminal.label` JSON-RPC params to mark `herdr.seen` up to `turn`.
    public static func seenParams(address: String, turn: Int) throws -> [String: Any] {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        return [
            "terminal": address,
            "labels": ["herdr.seen": "\(max(0, turn))"],
        ]
    }

    /// `terminal.read` JSON-RPC params for reading screen + `lines` of scrollback history.
    public static func readHistoryParams(address: String, lines: Int = 200) throws -> [String: Any] {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        guard (0...maxHistoryLines).contains(lines) else {
            throw HcProviderError.invalidTarget
        }
        return ["terminal": address, "lines": lines]
    }

    /// Most transcript lines a helper peek asks for (#913 §3.1).
    public static let maxPeekLines = 2_000
    /// Default transcript tail for a helper peek (~4–5 screens).
    public static let defaultPeekLines = 160

    /// `terminal.list` params for the helper viewer: finished helpers included.
    public static func listParams(all: Bool = true) -> [String: Any] {
        ["all": all]
    }

    /// `terminal.read` params for a human peek. Never carries `caller` (M-HC-CALLER): in herdr-core a caller
    /// tells the daemon that the parent has seen its child's news, which would race `hc wait --children`.
    public static func readParams(address: String, lines: Int = defaultPeekLines) throws -> [String: Any] {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        guard (0...maxPeekLines).contains(lines) else {
            throw HcProviderError.invalidTarget
        }
        return ["terminal": address, "lines": lines]
    }

    public static let sendMethod = "terminal.send"
    public static let interruptMethod = "terminal.interrupt"
    public static let killMethod = "terminal.kill"
    public static let rmMethod = "terminal.rm"
    /// Gentle-stop budget for `terminal.interrupt` (#913 §3.1 call 6).
    public static let interruptTimeout = 3.0

    /// `terminal.send` params for the helpers' Quick Send: always `wait: false` (herdr-core answers once it has
    /// delivered the text, not when the helper finishes). `force` overrides the core's blocked-on-a-prompt guard.
    public static func sendParams(address: String, text: String, force: Bool = false) throws -> [String: Any] {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf8.count <= maxSendBytes
        else {
            throw HcProviderError.invalidTarget
        }
        return ["terminal": address, "text": text, "force": force, "wait": false]
    }

    /// Longest Quick Send message (64 KiB, far under the 2 MiB reply cap and any paste guard).
    public static let maxSendBytes = 64 * 1024

    /// `terminal.interrupt` params: the core sends Esc or Ctrl+C and waits up to `timeout` s; never SIGKILL.
    public static func interruptParams(address: String, timeout: Double = interruptTimeout) throws -> [String: Any] {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        return ["terminal": address, "timeout": timeout]
    }

    /// `terminal.kill` params (the caller has already confirmed).
    public static func killParams(address: String) throws -> [String: Any] {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        return ["terminal": address]
    }

    /// `terminal.rm` params: removes a finished helper's record.
    public static func rmParams(address: String) throws -> [String: Any] {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        return ["terminal": address]
    }

    /// `InterruptResult.outcome`: stopped | exited | still_working | unknown (anything else reads as unknown).
    public static func interruptOutcome(_ result: [String: Any]) -> String {
        let outcome = JSONAny.string(result["outcome"]) ?? "unknown"
        return ["stopped", "exited", "still_working"].contains(outcome) ? outcome : "unknown"
    }

    /// `ReadResult` from `terminal.read`: pre-emulated UTF-8 (`how`: screen | history | stitched).
    public static func parseReadResult(_ result: [String: Any]) -> HcReadResult? {
        guard let text = JSONAny.string(result["text"]), text.utf8.count <= maxResponseBytes,
              let complete = result["complete"] as? Bool
        else { return nil }
        let how = safeMetadata(result["how"], max: 32) ?? "screen"
        return HcReadResult(text: text, complete: complete, how: how, why: cleanedLine(result["why"], max: 160))
    }

    /// The rich OSC 7501 status object of one `Terminal` row (dropped by the flattened `hc ls --json`).
    public static func parseStatusDetail(_ value: Any?) -> HcStatusDetail? {
        guard let status = JSONAny.dict(value) else { return nil }
        let activities: Set<String> = ["working", "idle", "blocked", "done", "error"]
        let state = safeMetadata(status["state"], max: 16).flatMap { activities.contains($0) ? $0 : nil }
        let kind = safeMetadata(status["kind"], max: 32).flatMap { matchesPattern($0, "^[a-z_]{1,32}$") ? $0 : nil }
        let progress = JSONAny.int(status["progress"]).flatMap { (0...100).contains($0) ? $0 : nil }
        return HcStatusDetail(
            app: appLabel(status["app"]),
            state: state,
            kind: kind,
            msg: cleanedLine(status["msg"], max: 2_000),
            title: cleanedLine(status["title"], max: 256),
            progress: progress)
    }

    /// The live foreground of `address` in a `terminal.list` result (or `hc ls --json`): the exact address only,
    /// so `t7` never matches `devbox/t7`. Unlike `targetFromRow`, the raw `foreground.name` is kept apart from
    /// the agent label, and no row state or identity is required.
    public static func parseForegroundContext(_ result: [String: Any], address: String) -> HcForegroundContext? {
        guard let rows = JSONAny.array(result["terminals"]), rows.count <= 10_000 else { return nil }
        for element in rows {
            guard let row = JSONAny.dict(element), JSONAny.string(row["address"]) == address else { continue }
            let foreground = JSONAny.dict(row["foreground"])
            return HcForegroundContext(
                address: address,
                cwd: foreground.flatMap { safePath($0["cwd"]) } ?? safePath(row["cwd"]),
                foregroundName: foreground.flatMap { safeMetadata($0["name"], max: 256) },
                program: programName(foreground))
        }
        return nil
    }

    /// The same from the text of `hc ls --json`.
    public static func parseForegroundContext(listJSON raw: String, address: String) -> HcForegroundContext? {
        guard Data(raw.utf8).count <= 2 * 1024 * 1024,
              let value = try? JSONSerialization.jsonObject(
                  with: Data(raw.trimmingCharacters(in: .whitespacesAndNewlines).utf8)),
              let dict = JSONAny.dict(value)
        else { return nil }
        return parseForegroundContext(dict, address: address)
    }

    /// The peer machines a hub's `terminal.list` names (federation).
    public static func parseMachines(_ value: Any?) -> [HcMachineView] {
        guard let rows = JSONAny.array(value), rows.count <= 256 else { return [] }
        return rows.compactMap { element in
            guard let row = JSONAny.dict(element), let name = safeMetadata(row["name"], max: 64),
                  matchesPattern(name, "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
            else { return nil }
            return HcMachineView(
                name: name,
                host: safeMetadata(row["host"], max: 256),
                id: safeMetadata(row["id"], max: 128).flatMap { matchesPattern($0, "^[A-Za-z0-9_-]{1,128}$") ? $0 : nil },
                state: safeMetadata(row["state"], max: 32),
                version: safeMetadata(row["version"], max: 64))
        }
    }

    /// `ListResult` from JSON-RPC `terminal.list` for the helper viewer: every valid local and federated row,
    /// finished included, with its status detail and template; `hidden_finished` and peer machines.
    public static func parseListResult(
        _ result: [String: Any],
        coreId: String,
        windows: Bool,
        session: String = "default",
        socket: String? = nil
    ) -> HcListResult {
        let rows = JSONAny.array(result["terminals"]).flatMap { $0.count <= 10_000 ? $0 : nil } ?? []
        var entries: [HcListEntry] = []
        var seen: Set<String> = []
        for element in rows {
            guard let row = JSONAny.dict(element),
                  let target = targetFromRow(
                      row, coreId: coreId, windows: windows, session: session, socket: socket, includeFinished: true),
                  seen.insert(target.identity).inserted
            else { continue }
            entries.append(HcListEntry(
                target: target,
                status: parseStatusDetail(row["status"]),
                template: safeMetadata(row["template"], max: 128)))
        }
        return HcListResult(
            entries: entries,
            hiddenFinished: max(0, JSONAny.int(result["hidden_finished"]) ?? 0),
            machines: parseMachines(result["machines"]))
    }

    public static func parseRunReply(
        _ result: [String: Any],
        coreId: String,
        windows: Bool,
        session: String = "default",
        socket: String? = nil
    ) -> RemoteSessionTarget? {
        targetFromRow(result, coreId: coreId, windows: windows, session: session, socket: socket, includeFinished: false)
    }

    public static func parseRenameReply(
        _ result: [String: Any],
        coreId: String,
        windows: Bool,
        session: String = "default",
        socket: String? = nil
    ) -> RemoteSessionTarget? {
        targetFromRow(result, coreId: coreId, windows: windows, session: session, socket: socket, includeFinished: false)
    }

    static func shQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    static func psQuote(_ value: String) -> String {
        PowerShellQuote.quote(value)
    }

    public static func powerShell(_ script: String, interactive: Bool = false) -> String {
        var bytes: [UInt8] = []
        for unit in script.utf16 {
            bytes.append(UInt8(unit & 0xff))
            bytes.append(UInt8(unit >> 8))
        }
        return "powershell.exe -NoLogo -NoProfile "
            + "\(interactive ? "-NoExit " : "")-EncodedCommand \(Data(bytes).base64EncodedString())"
    }

    // Fixed user install locations supplement non-interactive SSH PATH.
    static let posixResolve = """
    hc_bin=$(command -v hc 2>/dev/null)
    if [ -z "$hc_bin" ]; then
      for candidate in "$HOME/.local/bin/hc" "$HOME/.cargo/bin/hc"; do
        if [ -x "$candidate" ]; then hc_bin=$candidate; break; fi
      done
    fi
    """

    static let windowsResolve = """
    $hc = Get-Command hc -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $hcPath = if ($hc) { $hc.Source } else { $null }
    if (!$hcPath) {
      foreach ($candidate in @("$env:USERPROFILE\\.local\\bin\\hc.exe", "$env:USERPROFILE\\.cargo\\bin\\hc.exe")) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { $hcPath = $candidate; break }
      }
    }
    """

    static func validateSession(_ session: String) throws {
        guard matchesPattern(session, "^[A-Za-z0-9_.-]{1,64}$"),
              session != ".", session != ".."
        else { throw HcProviderError.invalidSession }
    }

    static func validateSocket(_ socket: String?) throws {
        guard RemoteSessionTarget.isValidHcSocket(socket) else {
            throw HcProviderError.invalidSocket
        }
    }

    public static func connectCommand(
        windows: Bool, session: String = "default", socket: String? = nil
    ) throws -> String {
        try validateSocket(socket)
        try validateSession(session)
        if windows {
            return powerShell(
                "\(windowsResolve)\n"
                + "\(socket == nil ? "" : "$env:HC_SOCKET = \(psQuote(socket!)); ")"
                + "$env:HC_SESSION = \(psQuote(session)); "
                + "if (!$hcPath) { exit 127 }; "
                + "& $hcPath server status --json *> $null; if ($LASTEXITCODE -ne 0) { exit 69 }; "
                + "& $hcPath connect --session \(psQuote(session))")
        }
        let sessionVar = session == "default" ? "\"${HC_SESSION:-default}\"" : shQuote(session)
        return "\(posixResolve)\n"
            + "\(socket == nil ? "" : "export HC_SOCKET=\(shQuote(socket!))\n")"
            + "[ -n \"$hc_bin\" ] || exit 127\n"
            // hc connect AND POSIX server status autostart in 0.1.16. Resolve only
            // existing endpoint evidence; never use either as an existence probe.
            + "sp_hc_session=\(sessionVar)\n"
            + """
            sp_hc_state="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-core/$sp_hc_session"
            sp_hc_socket=${HC_SOCKET:-}
            if [ -z "$sp_hc_socket" ] && [ -r "$sp_hc_state/core.lock" ]; then
              sp_hc_socket=$(cat "$sp_hc_state/core.lock")
            fi
            if [ -z "$sp_hc_socket" ]; then
              sp_hc_run=${XDG_RUNTIME_DIR:-}
              if [ -z "$sp_hc_run" ] && [ -d "/run/user/$(id -u)" ]; then sp_hc_run="/run/user/$(id -u)"; fi
              if [ -n "$sp_hc_run" ]; then sp_hc_socket="$sp_hc_run/herdr-core/$sp_hc_session.sock";
              else sp_hc_socket="$sp_hc_state/$sp_hc_session.sock"; fi
            fi
            [ -S "$sp_hc_socket" ] || exit 69
            export HC_SOCKET="$sp_hc_socket"
            """
            + "\nexec \"$hc_bin\" connect --session \(shQuote(session))"
    }

    public static func parseSnapshot(
        _ hello: [String: Any],
        _ result: [String: Any],
        windows: Bool,
        session: String = "default",
        socket: String? = nil,
        duplicateMachineCoreIds: Set<String>? = nil
    ) throws -> [RemoteSessionTarget] {
        let core = JSONAny.dict(hello["core"])
        let methods = JSONAny.array(hello["methods"])
        guard JSONAny.int(hello["generation"]) == 1,
              let core, JSONAny.string(core["id"]) != nil,
              let methods,
              requiredMethods.allSatisfy({ required in
                  methods.contains { JSONAny.string($0) == required }
              })
        else { throw HcProviderError.unsupportedProtocol }
        let rows = JSONAny.array(result["terminals"])
        guard let rows, rows.count <= 10000 else {
            throw HcProviderError.invalidTerminalList
        }
        var targets: [String: RemoteSessionTarget] = [:]
        for row in rows {
            guard let row = JSONAny.dict(row),
                  let target = targetFromRow(
                      row, coreId: JSONAny.string(core["id"])!,
                      windows: windows, session: session, socket: socket)
            else { continue }
            if let existing = targets[target.identity], !existing.isHcFinished, target.isHcFinished {
                continue
            }
            targets[target.identity] = target
        }
        let machines = parseMachines(result["machines"])
        return homeTargets(Array(targets.values), machines: machines, duplicateMachineCoreIds: duplicateMachineCoreIds)
            .sorted { $0.name < $1.name }
    }

    /// OD-5 (#913): Home lists a federated `machine/tN` terminal under this computer only when it folds
    /// under a local terminal (a cross-machine helper), or when its root's peer machine is known not to be
    /// another saved computer (`duplicateMachineCoreIds` lacks the peer's `core.id`). `nil` means "not known":
    /// federated roots stay off Home, as before #913, so no computer is ever listed twice.
    static func homeTargets(
        _ targets: [RemoteSessionTarget], machines: [HcMachineView], duplicateMachineCoreIds: Set<String>?
    ) -> [RemoteSessionTarget] {
        let byName = Dictionary(targets.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let machineIds = Dictionary(
            machines.compactMap { machine in machine.id.map { (machine.name, $0) } },
            uniquingKeysWith: { first, _ in first })
        return targets.filter { target in
            guard target.hcMachinePrefix != nil else { return true }
            var top = target
            var visited: Set<String> = [target.name]
            for _ in 0..<3 {
                guard let parent = top.hcParent, visited.insert(parent).inserted, let next = byName[parent] else { break }
                top = next
            }
            guard let machine = top.hcMachinePrefix else { return true }
            guard let duplicates = duplicateMachineCoreIds else { return false }
            guard let coreId = machineIds[machine] else { return true }
            return !duplicates.contains(coreId)
        }
    }

    /// One `hc get <address> --json` row (same Terminal schema).
    public static func parseTerminalJSON(
        _ raw: String,
        coreId: String,
        windows: Bool,
        session: String = "default",
        socket: String? = nil,
        includeFinished: Bool = false
    ) -> RemoteSessionTarget? {
        guard Data(raw.utf8).count <= 64 * 1024,
              let value = try? JSONSerialization.jsonObject(with: Data(raw.utf8)),
              let dict = JSONAny.dict(value)
        else { return nil }
        return targetFromRow(
            dict, coreId: coreId, windows: windows, session: session, socket: socket, includeFinished: includeFinished)
    }

    /// One terminal from `hc ls --json` (flattened display row).
    public static func parseListJSON(_ raw: String) -> [HcTerminalRow] {
        guard Data(raw.utf8).count <= 2 * 1024 * 1024,
              let value = try? JSONSerialization.jsonObject(
                  with: Data(raw.trimmingCharacters(in: .whitespacesAndNewlines).utf8)),
              let dict = JSONAny.dict(value),
              let rows = JSONAny.array(dict["terminals"]),
              rows.count <= 10000
        else { return [] }
        let activities: Set<String> = ["working", "idle", "blocked", "done", "error"]
        return rows.compactMap { element -> HcTerminalRow? in
            guard let row = JSONAny.dict(element),
                  let address = JSONAny.string(row["address"])
            else { return nil }
            let status = JSONAny.string(row["status"])
            return HcTerminalRow(
                address: address,
                name: safeMetadata(row["name"], max: 256),
                space: whereParts(safeMetadata(row["where"])).space,
                agent: appLabel(row["agent"]),
                activity: status.flatMap { activities.contains($0) ? $0 : nil },
                parent: safeMetadata(row["parent"]),
                turn: JSONAny.int(row["turn"]),
                state: safeMetadata(row["state"]))
        }
    }

    /// A negative attach decision requires every element to decode and every address to
    /// be valid and unique. A valid empty envelope is distinct from a lossy list.
    public static func parseCompleteListJSON(_ raw: String) -> [HcTerminalRow]? {
        guard raw.utf8.count <= 2 * 1024 * 1024,
              let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)),
              let dict = JSONAny.dict(object), let elements = JSONAny.array(dict["terminals"]),
              elements.count <= 10_000 else { return nil }
        let rows = parseListJSON(raw)
        guard rows.count == elements.count,
              rows.allSatisfy({ RemoteSessionTarget.isValidHcAddress($0.address) }),
              Set(rows.map(\.address)).count == rows.count else { return nil }
        return rows
    }

    static func cleanedLine(_ value: Any?, max: Int) -> String? {
        guard let raw = JSONAny.string(value) else { return nil }
        let cleaned = raw
            .map { ($0.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f })
                ? Character(" ") : $0 }
            .reduce(into: "") { $0.append($1) }
            .trimmingCharacters(in: .whitespaces)
        return safeMetadata(cleaned, max: max)
    }

    static func meaningfulWindowTitle(_ value: String?, foreground: [String: Any]?) -> String? {
        guard let value else { return nil }
        let lower = value.lowercased()
        if lower == "terminal" { return nil }
        if let prog = programName(foreground)?.lowercased(), lower == prog || lower == "-\(prog)" {
            return nil
        }
        return value
    }

    static func parseSeenTurn(_ value: Any?) -> Int? {
        if let intVal = JSONAny.int(value) { return intVal }
        if let text = JSONAny.string(value)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = Int(text) {
            return parsed
        }
        return nil
    }

    static func targetFromRow(
        _ row: [String: Any],
        coreId: String,
        windows: Bool,
        session: String,
        socket: String?,
        includeFinished: Bool = true
    ) -> RemoteSessionTarget? {
        guard let rowState = JSONAny.string(row["state"]),
              rowState == "live" || (includeFinished && rowState == "finished"),
              let address = JSONAny.string(row["address"]),
              let createdMs = JSONAny.int(row["created_ms"])
        else { return nil }
        if rowState == "live", !(row["reason"] == nil || row["reason"] is NSNull) {
            return nil
        }
        let label = JSONAny.dict(row["labels"]) ?? [:]
        let foreground = JSONAny.dict(row["foreground"])
        let status = JSONAny.dict(row["status"])
        let name = safeMetadata(row["name"])
        let whereLabel = safeMetadata(label["where"])
        let (space, tabIndex) = whereParts(whereLabel)
        let app = status.flatMap { appLabel($0["app"]) }
        let directory = (foreground.flatMap { safePath($0["cwd"]) }) ?? safePath(row["cwd"])
        let rowTitle = meaningfulWindowTitle(cleanedLine(row["title"], max: 256), foreground: foreground)
        let statusTitle = meaningfulWindowTitle(cleanedLine(status?["title"], max: 256), foreground: foreground)
        let oldTitle = name
            ?? statusTitle
            ?? rowTitle
            ?? appSpaceTitle(app: app, space: space)
            ?? programFolderTitle(foreground: foreground, directory: directory)
            ?? address
        let activities: Set<String> = ["working", "idle", "blocked", "done", "error"]
        let activity: String? = rowState == "finished" ? nil : status.flatMap { dict -> String? in
            let state = JSONAny.string(dict["state"])
            return state.flatMap { activities.contains($0) ? $0 : nil }
        }
        let parent = safeMetadata(row["parent"])
        let validParent = parent.flatMap {
            RemoteSessionTarget.isValidHcAddress($0) ? $0 : nil
        }
        let statusMsg = cleanedLine(status?["msg"], max: 160)
        let fallbackTitleNote = [statusTitle, rowTitle]
            .compactMap { $0 }
            .first { $0 != oldTitle }
            .flatMap { safeMetadata(String($0.prefix(160)), max: 160) }
        let messageText = statusMsg ?? fallbackTitleNote
        let statusMs = JSONAny.int(row["status_ms"])
        let finishedMs = JSONAny.int(row["finished_ms"])
        let exitCode = JSONAny.int(row["exit_code"])
        let reason = rowState == "finished" ? safeMetadata(row["reason"], max: 64) : nil
        let turn = JSONAny.int(row["turn"])
        let seenTurn = parseSeenTurn(label["herdr.seen"])
        let observedMs = rowState == "finished"
            ? (finishedMs ?? statusMs ?? createdMs)
            : (statusMs ?? createdMs)
        let observedAt = Date(timeIntervalSince1970: Double(observedMs) / 1000.0)
        var target = RemoteSessionTarget(
            manager: .hc,
            name: address,
            directory: directory,
            agent: app ?? foreground.flatMap { safeMetadata($0["name"]) },
            activity: activity,
            observedAt: observedAt,
            hcCoreId: coreId,
            hcCreatedMs: createdMs,
            hcPid: JSONAny.int(row["pid"]),
            hcSocket: socket,
            hcSession: session,
            hcWindows: windows,
            hcSpace: space,
            hcTabIndex: tabIndex,
            hcSpaceId: safeMetadata(label["herdr.space"]),
            hcTabId: safeMetadata(label["herdr.tab"]),
            hcPinned: JSONAny.string(label["herdr.pinned"]) == "1"
                || JSONAny.int(label["herdr.pinned"]) == 1,
            hcParent: validParent,
            hcMessage: messageText,
            hcState: rowState,
            hcStatusMs: statusMs,
            hcFinishedMs: finishedMs,
            hcExitCode: exitCode,
            hcReason: reason,
            hcTitle: [statusTitle, rowTitle].compactMap { $0 }.first {
                SessionDisplayTitle.generatedTask($0, agent: app, program: programName(foreground)) != nil
            },
            hcTurn: turn,
            hcSeenTurn: seenTurn,
            hcName: name, hcNameKnown: row["name"] != nil, hcRawTitle: oldTitle)
        target.displayName = SessionDisplayTitle.resolve(target: target).primary
        return target.isValid ? target : nil
    }

    public static func listCommand(
        windows: Bool = false, session: String = "default", socket: String? = nil
    ) throws -> String {
        try validateSocket(socket)
        if windows {
            return powerShell(
                "\(windowsResolve)\n"
                + "\(socket == nil ? "" : "$env:HC_SOCKET = \(psQuote(socket!)); ")"
                + "$env:HC_SESSION = \(psQuote(session)); "
                + "if (!$hcPath) { exit 127 }; "
                + "& $hcPath ls --json")
        }
        return "\(posixResolve)\n"
            + "[ -n \"$hc_bin\" ] || exit 127\n"
            + "HC_SESSION=\(shQuote(session)) "
            + "\(socket == nil ? "" : "HC_SOCKET=\(shQuote(socket!)) ")"
            + "\"$hc_bin\" ls --json"
    }

    /// `labels.where` is `"<space name> / <tab index>"`; split at the last separator.
    public static func whereParts(_ whereValue: String?) -> (space: String?, tabIndex: Int?) {
        guard let whereValue else { return (nil, nil) }
        guard let range = whereValue.range(of: " / ", options: .backwards),
              range.lowerBound > whereValue.startIndex
        else { return (safeMetadata(whereValue), nil) }
        let head = String(whereValue[..<range.lowerBound])
        let tail = String(whereValue[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        return (safeMetadata(head), Int(tail))
    }

    static func appLabel(_ value: Any?) -> String? {
        guard let label = safeMetadata(value, max: 128) else { return nil }
        switch label.lowercased() {
        case "claude-code", "claude": return "Claude Code"
        default: return label
        }
    }

    static func appSpaceTitle(app: String?, space: String?) -> String? {
        guard let app else { return nil }
        return space == nil ? app : "\(app) — \(space!)"
    }

    static func programFolderTitle(foreground: [String: Any]?, directory: String?) -> String? {
        let program = programName(foreground)
        let folder = folderLabel(directory)
        if let program { return folder == nil ? program : "\(program) · \(folder!)" }
        return folder
    }

    static func programName(_ foreground: [String: Any]?) -> String? {
        guard let foreground else { return nil }
        if let argv = JSONAny.array(foreground["argv"]), !argv.isEmpty,
           let first = JSONAny.string(argv[0])
        {
            let path = first.replacingOccurrences(of: "\\", with: "/")
            if let base = safeMetadata(String(path.split(separator: "/").last ?? ""), max: 80) {
                return base
            }
        }
        return safeMetadata(foreground["name"], max: 80)
    }

    static func folderLabel(_ directory: String?) -> String? {
        guard let directory else { return nil }
        let parts = directory.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return parts.isEmpty ? directory : String(parts.last!)
    }

    public static func getCommand(
        _ address: String,
        windows: Bool,
        session: String = "default",
        socket: String? = nil
    ) throws -> String {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        try validateSocket(socket)
        if windows {
            return powerShell(
                "\(windowsResolve)\n"
                + "\(socket == nil ? "" : "$env:HC_SOCKET = \(psQuote(socket!)); ")"
                + "$env:HC_SESSION = \(psQuote(session)); "
                + "if (!$hcPath) { exit 127 }; "
                + "& $hcPath get \(psQuote(address)) --json")
        }
        return "\(posixResolve)\n"
            + "[ -n \"$hc_bin\" ] || exit 127\n"
            + "HC_SESSION=\(shQuote(session)) "
            + "\(socket == nil ? "" : "HC_SOCKET=\(shQuote(socket!)) ")"
            + "\"$hc_bin\" get \(shQuote(address)) --json"
    }

    /// CLI command (`hc label <address> herdr.pinned=1` or `herdr.pinned=`) for Wave 2 pin/unpin wiring.
    public static func pinCommand(
        _ address: String,
        pinned: Bool,
        windows: Bool = false,
        session: String = "default",
        socket: String? = nil
    ) throws -> String {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        try validateSession(session)
        try validateSocket(socket)
        let labelArg = pinned ? "herdr.pinned=1" : "herdr.pinned="
        if windows {
            return powerShell(
                "\(windowsResolve)\n"
                + "\(socket == nil ? "" : "$env:HC_SOCKET = \(psQuote(socket!)); ")"
                + "$env:HC_SESSION = \(psQuote(session)); "
                + "if (!$hcPath) { exit 127 }; "
                + "& $hcPath label \(psQuote(address)) \(psQuote(labelArg)) --json")
        }
        return "\(posixResolve)\n"
            + "[ -n \"$hc_bin\" ] || exit 127\n"
            + "HC_SESSION=\(shQuote(session)) "
            + "\(socket == nil ? "" : "HC_SOCKET=\(shQuote(socket!)) ")"
            + "\"$hc_bin\" label \(shQuote(address)) \(shQuote(labelArg)) --json"
    }

    /// CLI command (`hc read --lines <N> <address>`) for Wave 2 History viewer wiring.
    public static func readHistoryCommand(
        _ address: String,
        lines: Int = 200,
        windows: Bool = false,
        session: String = "default",
        socket: String? = nil
    ) throws -> String {
        guard RemoteSessionTarget.isValidHcAddress(address) else {
            throw HcProviderError.invalidAddress
        }
        guard (0...maxHistoryLines).contains(lines) else {
            throw HcProviderError.invalidTarget
        }
        try validateSession(session)
        try validateSocket(socket)
        if windows {
            return powerShell(
                "\(windowsResolve)\n"
                + "\(socket == nil ? "" : "$env:HC_SOCKET = \(psQuote(socket!)); ")"
                + "$env:HC_SESSION = \(psQuote(session)); "
                + "if (!$hcPath) { exit 127 }; "
                + "& $hcPath read --lines \(lines) \(psQuote(address))")
        }
        return "\(posixResolve)\n"
            + "[ -n \"$hc_bin\" ] || exit 127\n"
            + "HC_SESSION=\(shQuote(session)) "
            + "\(socket == nil ? "" : "HC_SOCKET=\(shQuote(socket!)) ")"
            + "\"$hc_bin\" read --lines \(lines) \(shQuote(address))"
    }

    public static func safeMetadata(_ value: Any?, max: Int = 512) -> String? {
        guard let value = JSONAny.string(value) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, value.utf16.count <= max,
              !value.utf16.contains(where: {
                  $0 < 32 || $0 == 127 || (0x202a...0x202e).contains($0)
                      || (0x2066...0x2069).contains($0)
              })
        else { return nil }
        return trimmed
    }

    /// Paths are data: trimming a trailing space would select a different folder.
    public static func safePath(_ value: Any?) -> String? {
        guard let value = JSONAny.string(value) else { return nil }
        let windowsDrive = matchesPattern(value, "^[A-Za-z]:[\\\\/]")
        guard value.hasPrefix("/") || value.hasPrefix("\\\\") || windowsDrive,
              safeMetadata(value, max: 4096) != nil
        else { return nil }
        return value
    }

    /// Identity is revalidated over a separate control channel before this runs.
    public static func attachCommand(
        _ target: RemoteSessionTarget,
        detachMarker: String? = nil,
        strict: Bool = false
    ) throws -> String {
        guard target.isValid, target.hasHcIdentity, target.manager == .hc else {
            throw HcProviderError.invalidTarget
        }
        if strict {
            if target.hcWindows {
                return powerShell(
                    "\(windowsResolve)\n"
                    + "$env:HC_SESSION = \(psQuote(target.hcSession)); "
                    + "\(target.hcSocket == nil ? "" : "$env:HC_SOCKET = \(psQuote(target.hcSocket!)); ")"
                    + "if (!$hcPath) { exit 1 }; & $hcPath attach --history \(defaultAttachHistoryLines) \(psQuote(target.name)); exit $LASTEXITCODE")
            }
            return "\(posixResolve)\n"
                + "[ -n \"$hc_bin\" ] || exit 1\n"
                + "HC_SESSION=\(shQuote(target.hcSession)) "
                + "\(target.hcSocket == nil ? "" : "HC_SOCKET=\(shQuote(target.hcSocket!)) ")"
                + "exec \"$hc_bin\" attach --history \(defaultAttachHistoryLines) \(shQuote(target.name))"
        }
        if target.hcWindows {
            return powerShell(
                "\(windowsResolve)\n"
                + "$env:HC_SESSION = \(psQuote(target.hcSession)); "
                + "\(target.hcSocket == nil ? "" : "$env:HC_SOCKET = \(psQuote(target.hcSocket!)); ")"
                + "if ($hcPath) { & $hcPath attach --history \(defaultAttachHistoryLines) \(psQuote(target.name)) }; "
                + "\(detachMarker == nil ? "" : "[Console]::Write(\(psQuote(detachMarker!))); ")"
                + "Write-Host \"[hc detached or unavailable. SSH shell remains connected.]\"",
                interactive: true)
        }
        let markerPrint = detachMarker == nil ? "" : "printf %s \(shQuote(detachMarker!))\n"
        return "\(posixResolve)\n"
            + "if [ -n \"$hc_bin\" ]; then HC_SESSION=\(shQuote(target.hcSession)) "
            + "\(target.hcSocket == nil ? "" : "HC_SOCKET=\(shQuote(target.hcSocket!)) ")"
            + "\"$hc_bin\" attach --history \(defaultAttachHistoryLines) \(shQuote(target.name)); fi\n"
            + markerPrint
            + "printf \"\\r\\n[hc detached or unavailable. SSH shell remains connected.]\\r\\n\"\n"
            + "exec \"${SHELL:-/bin/sh}\" -l"
    }
}

/// hc-only slice of Dart's `RemoteShellStartupCommand` (mosh_bootstrap.dart):
/// for an hc target the startup ignores tmux configuration and workspace
/// path and goes straight to `hc attach`.
public enum RemoteShellStartupCommand {
    public static func build(
        remoteTarget: RemoteSessionTarget?,
        configureTmux: Bool = false,
        workspacePath: String? = nil,
        hcDetachMarker: String? = nil,
        strictTarget: Bool = false
    ) -> String {
        if let remoteTarget, remoteTarget.manager == .hc {
            // A notification hint carries no hc identity yet: the Hook's immutable route opens it
            // (Dart lib/src/mosh_bootstrap.dart:177-179 → attachCommand 214-236; NR-99c).
            if let event = remoteTarget.notificationEvent {
                return (try? hcEventAttachCommand(remoteTarget, event: event, detachMarker: hcDetachMarker)) ?? "false"
            }
            // Non-strict failure here would be a programming error (target was
            // validated by the caller); fall back to the strict command text.
            return (try? HcProvider.attachCommand(
                remoteTarget, detachMarker: hcDetachMarker, strict: strictTarget))
                ?? "false"
        }
        return "exec ${SHELL:-/bin/sh} -l"
    }

    /// Port of the hc branch of Dart `RemoteShellStartupCommand.attachCommand` for a notification event
    /// (lib/src/mosh_bootstrap.dart:214-236) with `NotificationHook.command` (lib/src/notification_hook.dart:6-24).
    /// The route outlives nothing: a stale route, a missing helper or a normal detach keeps a usable SSH shell.
    static func hcEventAttachCommand(_ target: RemoteSessionTarget, event: String, detachMarker: String?) throws -> String {
        guard target.isValid, let binary = target.notificationBinary,
              binary.utf8.count == 64, binary.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) })
        else { throw HcProviderError.invalidTarget }
        if target.hcWindows {
            let root = "$env:USERPROFILE/.shinphony-agent"
            let current = "\(root)/shinphony-hook-\(binary).exe"
            let legacy = "\(root)/agent-\(binary).exe"
            let hook = "& $(if (Test-Path -LiteralPath \"\(current)\" -PathType Leaf) { \"\(current)\" } else { \"\(legacy)\" }) attach-event \(event)"
            let marker = detachMarker.map { "[Console]::Write(\(HcProvider.psQuote($0))); " } ?? ""
            return HcProvider.powerShell(
                "\(hook); \(marker)Write-Host \"[hc target detached or unavailable. SSH shell remains connected.]\"",
                interactive: true)
        }
        let root = "$HOME/.shinphony-agent"
        let current = "\(root)/shinphony-hook-\(binary)"
        let legacy = "\(root)/agent-\(binary)"
        let hook = "\"$(if test -x \"\(current)\"; then printf %s \"\(current)\"; "
            + "else printf %s \"\(legacy)\"; fi)\" attach-event \(HcProvider.shQuote(event))"
        let marker = detachMarker.map { "printf %s \(HcProvider.shQuote($0)); " } ?? ""
        return "{ if \(hook); "
            + "then printf \"\\r\\n[Task session detached. SSH remains connected.]\\r\\n\"; "
            + "else printf \"\\r\\n[Cannot open the notification target. SSH remains connected. "
            + "Select an existing session from the session menu, or use this shell.]\\r\\n\"; "
            + "fi; \(marker)exec \"${SHELL:-/bin/sh}\" -l; }"
    }
}
