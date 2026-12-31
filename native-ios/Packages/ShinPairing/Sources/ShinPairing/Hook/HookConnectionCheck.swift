import Foundation
import ShinModels

/// The oldest Hook release that joins hook state into rows (`check-update --min-sequence`).
public enum HookInventory {
    public static let minimumSequence = 2_026_111_602

    public static func updateCommand(_ binary: String) throws -> String {
        try HookBinary.command(binary, "check-update --min-sequence \(minimumSequence)")
    }
}

/// What one connection found out about the Hook on its host (plan F1).
public struct HookConnectionState: Equatable, Sendable {
    /// The binary the host runs now (after an update, the renamed one).
    public let binary: String
    /// The release sequence `status` reported, when it said one.
    public let sequence: Int?
    /// Whether this connection installed a newer Hook.
    public let updated: Bool

    public init(binary: String, sequence: Int?, updated: Bool = false) {
        self.binary = binary
        self.sequence = sequence
        self.updated = updated
    }
}

/// The support-summary outcome of one Hook check (`hookChecks`).
public enum HookCheckOutcome: String, Equatable, Sendable {
    case noRegistry = "no-registry"
    case discovered
    case statusFailed = "status-failed"
    case current
    case updating
    case updated
    case updateFailed = "update-failed"
}

/// Hosts whose Hook is being updated right now, for every surface's "Updating Hook…" row, and the one-install-per-
/// host guard across connections.
public actor HookUpdateBoard {
    public static let shared = HookUpdateBoard()
    public private(set) var updating: Set<String> = []
    private var installing: Set<String> = []
    private var observers: [UUID: @Sendable (Set<String>) -> Void] = [:]

    public init() {}

    @discardableResult
    public func observe(_ observer: @escaping @Sendable (Set<String>) -> Void) -> UUID {
        let id = UUID()
        observers[id] = observer
        return id
    }

    public func stopObserving(_ id: UUID) {
        observers[id] = nil
    }

    func beginInstall(_ host: String) -> Bool {
        installing.insert(host).inserted
    }

    func endInstall(_ host: String) {
        installing.remove(host)
    }

    func setUpdating(_ host: String, _ value: Bool) {
        let changed = value ? updating.insert(host).inserted : updating.remove(host) != nil
        if changed { for observer in observers.values { observer(updating) } }
    }
}

/// Plan F1 (hook_connection_check.dart): on every connection the App asks the host which Hook it runs, adopts a
/// binary the registry did not know, and updates a Hook that predates `inventory` — once per connection, over the
/// connection that is already open (no new handshake, so never a Face ID prompt of its own). Every failure is quiet.
public actor HookConnectionCheck {
    public typealias Recorder = @Sendable (HookCheckOutcome) -> Void
    private let hostId: String
    private let shell: any HookShell
    private let registry: any HookRegistry
    private let board: HookUpdateBoard
    private let record: Recorder
    private let onUpdating: (@Sendable (Bool) -> Void)?
    private let installationProfile: (@Sendable () async throws -> String?)?
    private var inspected: Task<HookConnectionState?, Never>?
    private var install: Task<HookConnectionState?, Never>?

    public init(hostId: String, shell: any HookShell, registry: any HookRegistry, board: HookUpdateBoard = .shared,
                record: @escaping Recorder = { _ in }, onUpdating: (@Sendable (Bool) -> Void)? = nil,
                installationProfile: (@Sendable () async throws -> String?)? = nil) {
        self.hostId = hostId
        self.shell = shell
        self.registry = registry
        self.board = board
        self.record = record
        self.onUpdating = onUpdating
        self.installationProfile = installationProfile
    }

    /// The quick half, once per connection: `status`, adopting the binary it names before `inventory` is read.
    public func inspect() async -> HookConnectionState? {
        if let inspected { return await inspected.value }
        let task = Task { await self.inspectOnce() }
        inspected = task
        return await task.value
    }

    /// The whole check, for a connection nothing else reads from.
    public func run() async -> HookConnectionState? {
        guard let state = await inspect() else { return nil }
        return await updateIfOld(state)
    }

    /// Installs the inventory release when the host's Hook is older, at most once per connection; every caller on
    /// this connection awaits the same install. Another connection already installing leaves `state` as it is.
    public func updateIfOld(_ state: HookConnectionState) async -> HookConnectionState? {
        guard Self.isOld(state.sequence) else { return state }
        if let install { return await install.value }
        guard await board.beginInstall(hostId) else { return state }
        let task = Task { await self.installOnce(state) }
        install = task
        return await task.value
    }

    private func inspectOnce() async -> HookConnectionState? {
        let stored = await registry.read(hostId)
        // A Windows row and a revoked pairing are decisions, not omissions: the host is not asked.
        if let stored, stored.windows || stored.revoked { return nil }
        let binary: String
        var row: HookRegistryRow?
        if let stored, stored.usable {
            row = stored
            binary = stored.binary
        } else {
            guard let discovered = await discover() else {
                record(.noRegistry)
                return nil
            }
            record(.discovered)
            binary = discovered
        }
        guard let status = await status(binary) else {
            record(.statusFailed)
            return nil
        }
        let adopted = await adopt(status, row: row, fallback: binary)
        let sequence = Self.sequence(status)
        if !Self.isOld(sequence) { record(.current) }
        return HookConnectionState(binary: adopted, sequence: sequence)
    }

    private func installOnce(_ state: HookConnectionState) async -> HookConnectionState? {
        await board.setUpdating(hostId, true)
        onUpdating?(true)
        record(.updating)
        var next = state
        do {
            let result = try await shell.run(try HookInventory.updateCommand(state.binary), input: nil)
            if result.code != 0 {
                // A Hook that predates `--min-sequence` rejects it; its own cooldown still lets the plain check install.
                _ = try await shell.run(try HookBinary.command(state.binary, "check-update"), input: nil)
            }
            // The update renames the binary; `status` names the running one (E2). A refused install or a cooldown
            // that installed nothing leaves the same binary and release: not an update (E4).
            let target = await registry.read(hostId)
            let status = await status(state.binary)
            let adopted = status == nil ? state.binary
                : await adopt(status!, row: target?.usable == true ? target : nil, fallback: state.binary)
            let sequence = status.flatMap(Self.sequence) ?? state.sequence
            let updated = adopted != state.binary || sequence != state.sequence
            next = HookConnectionState(binary: adopted, sequence: sequence, updated: updated)
            inspected = Task { next }
            record(updated ? .updated : .updateFailed)
        } catch {
            record(.updateFailed)
        }
        await board.endInstall(hostId)
        await board.setUpdating(hostId, false)
        onUpdating?(false)
        return next
    }

    private func discover() async -> String? {
        guard let result = try? await withTimeout(.seconds(5), { [shell] in
            try await shell.run(HookBinary.discoveryCommand, input: nil)
        }), result.code == 0 else { return nil }
        let binary = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return HookRelease.isHash(binary) ? binary : nil
    }

    private func status(_ binary: String) async -> [String: JSONValue]? {
        guard let command = try? HookBinary.command(binary, "status"),
              let result = try? await withTimeout(.seconds(5), { [shell] in try await shell.run(command, input: nil) }),
              result.code == 0
        else { return nil }
        return (try? JSONValue(parsingJSON: result.output))?.objectValue
    }

    /// Adopts the binary `status.executable` names. A row the registry holds is updated; a discovered binary is
    /// saved only when the app can name this device's profile. A failed save keeps the old hash for this session.
    private func adopt(_ status: [String: JSONValue], row: HookRegistryRow?, fallback: String) async -> String {
        let current = row?.binary ?? fallback
        guard let executable = HookBinary.binary(fromPath: status["executable"]), executable != current else {
            return row?.binary ?? current
        }
        let profile: String?
        if let row {
            profile = row.profile
        } else {
            profile = (try? await installationProfile?()).flatMap { $0?.isEmpty == false ? $0 : nil }
        }
        guard let profile, !profile.isEmpty else { return executable }
        do {
            try await registry.save(hostId, HookRegistryRow(binary: executable, profile: profile,
                                                            platform: row?.platform ?? "posix", revoked: row?.revoked ?? false))
        } catch {
            return current
        }
        return executable
    }

    static func sequence(_ status: [String: JSONValue]) -> Int? {
        if case let .int(value)? = status["releaseSequence"] { return value }
        return nil
    }

    static func isOld(_ sequence: Int?) -> Bool {
        guard let sequence else { return false }
        return sequence > 0 && sequence < HookInventory.minimumSequence
    }
}
