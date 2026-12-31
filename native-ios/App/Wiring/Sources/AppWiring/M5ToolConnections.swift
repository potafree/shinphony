import AppCore
import Foundation
import Sessions
import ShinConnect
import ShinKit
import ShinModels
import ShinSSH

public enum M5ToolError: Error, Equatable, Sendable {
    case unavailable
    case needsUser
    case cancelled
}

/// Ensured connections for the workspace tools. PW-D2 (#979): tools take typed roles instead of one connection
/// each. Files and attachments (bulk SFTP) ride the computer's `.transfer` transport, every other tool its
/// `.service` transport, so repeated opens reuse the live transport and a tool never opens or closes a terminal
/// session. Long-lived tool objects (an SFTP client, a persistent shell) pin their transport; one-shot commands take
/// a lease and return it.
@MainActor public final class M5ToolConnections {
    private let ensurer: any ConnectionEnsurer
    private let catalog: any ServerCatalog

    public init(ensurer: any ConnectionEnsurer, catalog: any ServerCatalog) {
        self.ensurer = ensurer
        self.catalog = catalog
    }

    public func ensured(
        serverID: String, tool: String, intent: ConnectIntent = .interactive, entry: EnsureEntry = .tap
    ) async throws -> EnsuredConnection {
        try Self.connection(await ensurer.ensureConnected(
            try await target(serverID: serverID, tool: tool), intent: intent, entry: entry))
    }

    /// One command on the tool's transport under a lease (a poll's silent tick passes `.poll`: no pre-probe).
    public func echo(serverID: String, tool: String, command: String,
                     intent: ConnectIntent = .interactive, entry: EnsureEntry = .tap) async throws -> String {
        let leased = await ensurer.lease(try await target(serverID: serverID, tool: tool), intent: intent, entry: entry)
        guard let lease = leased.lease else {
            if case let .unavailable(outcome) = leased { _ = try Self.connection(outcome) }
            throw M5ToolError.unavailable
        }
        do {
            let output = try await ChainExec.run(command, on: lease.connection, limit: 1024 * 1024).output
            await lease.release()
            return output
        } catch {
            await lease.release()
            throw error
        }
    }

    public func execResult(serverID: String, tool: String, command: String, timeout: Double? = nil) async throws -> SidebandCommandResult {
        let leased = await ensurer.lease(try await target(serverID: serverID, tool: tool), intent: .interactive, entry: .tap)
        guard let lease = leased.lease else {
            if case let .unavailable(outcome) = leased { _ = try Self.connection(outcome) }
            throw M5ToolError.unavailable
        }
        do {
            let result = try await withThrowingTaskGroup(of: SidebandCommandResult.self) { group in
                group.addTask {
                    try await ChainExec.sidebandResult(command, on: lease.connection)
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout ?? 8))
                    throw SidebandError.timeout
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw SidebandError.closed }
                return result
            }
            await lease.release()
            return result
        } catch {
            await lease.release()
            throw error
        }
    }

    /// The transport role of a tool: bulk SFTP takes `.transfer` (D6), everything else `.service`.
    public nonisolated static func role(serverID: String, tool: String) -> EnsureRole {
        transferTools.contains(tool) ? .transfer(serverID: serverID) : .service(serverID: serverID)
    }

    nonisolated static let transferTools: Set<String> = ["files", "attachments"]

    /// The pool id of a tool's transport.
    public nonisolated static func targetID(serverID: String, tool: String) -> String {
        role(serverID: serverID, tool: tool).poolKey
    }

    private func target(serverID: String, tool: String) async throws -> EnsureTarget {
        guard let servers = await catalog.servers(),
              let server = servers.first(where: { $0.id == serverID }) else { throw M5ToolError.unavailable }
        let plan: ConnectionPlan
        do {
            plan = try ConnectionPlan(profile: server)
        } catch {
            throw M5ToolError.unavailable
        }
        let pins = await catalog.hostPins(serverID: serverID)
        return EnsureTarget(role: Self.role(serverID: serverID, tool: tool), plan: plan, attach: nil, hostPins: pins)
    }

    private nonisolated static func connection(_ outcome: EnsureOutcome) throws -> EnsuredConnection {
        switch outcome {
        case let .connected(connection):
            return connection
        case .needsUser:
            throw M5ToolError.needsUser
        case .cancelled:
            throw M5ToolError.cancelled
        case .held, .targetGone, .failed:
            throw M5ToolError.unavailable
        }
    }

    /// #960: drops the tool's pooled transport, so the next ensure dials a fresh one (a half-open transport after a
    /// roam or lock-screen wake otherwise stays cached and hands out dead channels). Every tool on that transport
    /// heals with it.
    public func evict(serverID: String, tool: String) async {
        await ensurer.connectionEnded(Self.targetID(serverID: serverID, tool: tool))
    }

    /// Opens a tool object (an SFTP client) on the tool's connection. `fresh` (a dead channel was seen) evicts the
    /// pooled connection first and re-ensures with `.retry`; an open that fails on the reused connection does the same
    /// once, so a stale connection is never the only one tried (#960).
    ///
    /// `pin` false (Files, PW-D2): the object is opened under a lease that is returned once it is open, so the transport
    /// closes after its idle time; each later call holds its own scoped lease (`transferHold`).
    public func toolObject<T: Sendable>(
        serverID: String, tool: String, fresh: Bool = false, pin: Bool = true,
        open: @Sendable (any ChainToolConnection) async throws -> T
    ) async throws -> T {
        if !pin { return try await leasedToolObject(serverID: serverID, tool: tool, fresh: fresh, open: open) }
        if fresh { await evict(serverID: serverID, tool: tool) }
        let first = try await ensured(serverID: serverID, tool: tool, entry: fresh ? .retry : .tap)
        do {
            guard let provider = first.connection as? any ChainToolConnection else { throw M5ToolError.unavailable }
            return try await open(provider)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard !fresh else { throw error }
            await evict(serverID: serverID, tool: tool)
            let again = try await ensured(serverID: serverID, tool: tool, entry: .retry)
            guard let provider = again.connection as? any ChainToolConnection else { throw M5ToolError.unavailable }
            return try await open(provider)
        }
    }

    private func leasedToolObject<T: Sendable>(
        serverID: String, tool: String, fresh: Bool,
        open: @Sendable (any ChainToolConnection) async throws -> T
    ) async throws -> T {
        if fresh { await evict(serverID: serverID, tool: tool) }
        let first = try await lease(serverID: serverID, tool: tool, entry: fresh ? .retry : .tap)
        do {
            guard let provider = first.connection as? any ChainToolConnection else { throw M5ToolError.unavailable }
            let object = try await open(provider)
            await first.release()
            return object
        } catch is CancellationError {
            await first.release()
            throw CancellationError()
        } catch {
            await first.release()
            guard !fresh else { throw error }
            await evict(serverID: serverID, tool: tool)
            let again = try await lease(serverID: serverID, tool: tool, entry: .retry)
            do {
                guard let provider = again.connection as? any ChainToolConnection else { throw M5ToolError.unavailable }
                let object = try await open(provider)
                await again.release()
                return object
            } catch {
                await again.release()
                throw error
            }
        }
    }

    private func lease(
        serverID: String, tool: String, intent: ConnectIntent = .interactive, entry: EnsureEntry
    ) async throws -> ServiceLease {
        let leased = await ensurer.lease(try await target(serverID: serverID, tool: tool), intent: intent, entry: entry)
        switch leased {
        case let .leased(lease): return lease
        case let .unavailable(outcome):
            _ = try Self.connection(outcome)
            throw M5ToolError.unavailable
        }
    }

    /// One scoped lease on the computer's `.transfer` transport (an SFTP call, an atomic save). Silent and a poll: the
    /// call itself proves the transport. Nil when it cannot connect without the person (the call then fails and heals).
    public func transferHold(serverID: String) async -> (reused: Bool, release: @Sendable () async -> Void)? {
        guard let lease = try? await lease(serverID: serverID, tool: "files", intent: .silent, entry: .poll) else {
            return nil
        }
        return (lease.reused, { await lease.release() })
    }

    public func sftp(serverID: String, tool: String, fresh: Bool = false, pin: Bool = true) async throws -> SFTPClient {
        try await toolObject(serverID: serverID, tool: tool, fresh: fresh, pin: pin) { provider in
            let object = try await provider.openSFTPClientObject()
            guard let client = object as? SFTPClient else { throw M5ToolError.unavailable }
            return client
        }
    }

    public func localForward(serverID: String, tool: String, host: String, port: Int) async throws -> LocalForward {
        guard let port = UInt16(exactly: port), port > 0 else { throw M5ToolError.unavailable }
        let ensured = try await ensured(serverID: serverID, tool: tool)
        guard let forwarder = ensured.connection as? any ChainToolConnection else { throw M5ToolError.unavailable }
        let object = try await forwarder.openLocalForwardObject(remoteHost: host, remotePort: port, localPort: 0)
        guard let forward = object as? LocalForward else { throw M5ToolError.unavailable }
        return forward
    }

    public func persistentShell(serverID: String, tool: String) async throws -> ChainPersistentShellChannel {
        let ensured = try await ensured(serverID: serverID, tool: tool)
        let channel = try await ensured.connection.exec("/bin/sh")
        return ChainPersistentShellChannel(channel: channel)
    }
}
