import Foundation
import ShinConnect
import ShinModels
@testable import ShinPairing

/// One host with a Hook daemon, as the installer sees it over SSH (the Dart `FakeNotificationRemote` and
/// `StatusRemote`). Commands are recorded decoded (PowerShell `-EncodedCommand` scripts as their text).
final class FakeHookDaemonHost: HookShell, @unchecked Sendable {
    struct State {
        var downloadFails = false
        var downloadCorrupt = false
        var commands: [String] = []
        var inputs: [String] = []
        var paired = false
        var windows = false
        var rejectE2E = false
        var statusPrivate: Bool?
        var statusLines: Bool?
        var statusE2eSupported: Bool?
        var statusPhoneTagged: Bool?
        var running = false
        var jobState = "succeeded"
        var jobCode = "restart_agent_required"
        var failAt: String?
        var uploads = 0
        var validFiles: Set<String> = []
        var uploadedPaths: [String] = []
        var uploadCorrupt = false
        var updatesConfigured: Bool?
        var configureFails = false
        var configures = 0
        var releaseSequence: Int?
        var executable: String?
        /// The commands as they leave a jump host (`ssh … -- '<command>'`), when `jump` is set.
        var sidebandCommands: [String] = []
    }

    private let lock = NSLock()
    private var state = State()
    let jump: JumpHostTarget?

    init(jump: JumpHostTarget? = nil, _ configure: (inout State) -> Void = { _ in }) {
        self.jump = jump
        configure(&state)
    }

    func with<T>(_ body: (inout State) -> T) -> T { lock.withLock { body(&state) } }
    var commands: [String] { with { $0.commands } }
    var inputs: [String] { with { $0.inputs } }
    var joined: String { commands.joined(separator: "\n") }

    func inputObjects() -> [[String: JSONValue]] {
        inputs.compactMap { (try? JSONValue(parsingJSON: $0))?.objectValue }
    }

    func run(_ command: String, input: String?) async throws -> HookShellResult {
        lock.withLock { handle(command, input) }
    }

    func upload(_ path: String, _ bytes: Data) async throws {
        lock.withLock {
            state.uploads += 1
            state.uploadedPaths.append(path)
            if !state.uploadCorrupt { state.validFiles.insert(path) }
        }
    }

    private func handle(_ command: String, _ input: String?) -> HookShellResult {
        let c = HookShellSyntax.decodePowerShell(command)
        state.commands.append(c)
        if let jump { state.sidebandCommands.append(try! jump.sidebandCommand(command)) }
        if let input { state.inputs.append(input) }
        if c.hasPrefix("uname") {
            return state.windows ? fail() : ok("Linux\naarch64\n/home/test user\n")
        }
        if c.contains("OSArchitecture") { return ok("Windows\r\nX64\r\nC:\\Users\\test user\r\n") }
        if let failAt = state.failAt, c.contains(failAt) { return fail(1, "existing_codex_notify") }
        if c.contains("--output") {
            if state.downloadFails { return fail(7) }
            if let match = c.range(of: "--output '([^']+)'", options: .regularExpression) {
                let path = String(c[match].dropFirst("--output '".count).dropLast())
                if !state.downloadCorrupt { state.validFiles.insert(path) }
            }
            return ok()
        }
        if c.contains("sha256sum") || c.contains("shasum -a 256") || c.contains("Get-FileHash") {
            return state.validFiles.contains { c.contains("'\($0)'") } ? ok() : fail()
        }
        if c.hasPrefix("mv -n ") || c.contains("[IO.File]::Move") {
            let published = state.validFiles.filter { $0.hasSuffix(".part") && c.contains("'\($0)'") }.map { String($0.dropLast(5)) }
            state.validFiles.formUnion(published)
            return ok("{}")
        }
        if c.contains("'configure-updates'") {
            state.configures += 1
            if state.configureFails { return fail(1, "update_busy") }
            state.updatesConfigured = true
            return ok(#"{"configured":true}"#)
        }
        if c.contains("'reset-profile'") {
            state.paired = false
            return ok(#"{"reset":true}"#)
        }
        if c.contains("'status'") {
            guard state.running else { return fail(1, "service_unavailable") }
            var status: [String: JSONValue] = ["apiVersion": .int(2), "setupJobs": .bool(true)]
            if let configured = state.updatesConfigured { status["updatesConfigured"] = .bool(configured) }
            if let sequence = state.releaseSequence { status["releaseSequence"] = .int(sequence) }
            if let executable = state.executable { status["executable"] = .string(executable) }
            return ok(PairJSON.encode(.object(status)))
        }
        if c.contains("'install-service'") || c.contains("'ensure-service'") {
            state.running = true
            return ok(#"{"installed":true}"#)
        }
        if c.contains("'pairing-status'") {
            var status: [String: JSONValue] = ["paired": .bool(state.paired)]
            if let value = state.statusE2eSupported { status["e2eSupported"] = .bool(value) }
            if let value = state.statusPhoneTagged { status["phoneTagged"] = .bool(value) }
            if state.paired, let value = state.statusPrivate { status["private"] = .bool(value) }
            if state.paired, let value = state.statusLines { status["liveActivityLines"] = .bool(value) }
            return ok(PairJSON.encode(.object(status)))
        }
        if c.contains("'pairings'") {
            return ok(#"{"schema":"shinphony.pairings.v1","pairings":[]}"#)
        }
        if c.contains("'pair'") {
            if state.rejectE2E, let input, input.contains("\"e2e\"") { return fail(1, "invalid_pairing") }
            let body = input.flatMap { (try? JSONValue(parsingJSON: $0))?.objectValue }
            if let body, body["code"] == nil {
                if case .object? = body["e2e"] { state.statusPrivate = true }
                if body["e2e"] == .null { state.statusPrivate = false }
                if case let .bool(lines)? = body["liveActivityLines"] { state.statusLines = lines }
                var out: [String: JSONValue] = ["paired": .bool(true), "private": .bool(state.statusPrivate == true)]
                if let lines = state.statusLines { out["liveActivityLines"] = .bool(lines) }
                out["updated"] = .array(["e2e", "liveActivityLines"].filter { body[$0] != nil }.map(JSONValue.string))
                return ok(PairJSON.encode(.object(out)))
            }
            state.paired = true
            return ok(#"{"paired":true}"#)
        }
        if c.contains("'setup'") {
            var job = (input.flatMap { (try? JSONValue(parsingJSON: $0))?.objectValue }) ?? [:]
            job["state"] = .string("queued")
            return ok(PairJSON.encode(.object(job)))
        }
        if c.contains("'setup-latest'") {
            return ok(PairJSON.encode(.object(["state": .string(state.jobState), "code": .string(state.jobCode)])))
        }
        return ok("{}")
    }
}
