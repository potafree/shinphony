import Foundation
import ShinKit
import ShinModels

/// The bounds of shared transports (PW-D2, D6).
public struct LeasePolicy: Sendable, Hashable {
    /// Leases one shared transport carries before the next lease opens a second transport (under OpenSSH's
    /// `MaxSessions` 10, M7/M93: a refused channel must never be the answer).
    public var channelBudget: Int
    /// How long an idle `.service` transport stays open in the foreground after its last lease.
    public var serviceIdleForeground: Duration
    /// How long an idle `.transfer` transport stays open in the foreground after its last lease.
    public var transferIdleForeground: Duration
    /// The idle time of every shared transport while the app is in the background, and of `.screen` always.
    public var idleBackground: Duration
    /// How long a computer whose shared transports were closed on purpose shows as resuming (D7).
    public var resumingBound: Duration
    /// How long the visible tab has to answer the probe after a network path change (#860).
    public var pathProbeBound: Duration

    public init(
        channelBudget: Int = 6, serviceIdleForeground: Duration = .seconds(30),
        transferIdleForeground: Duration = .seconds(15), idleBackground: Duration = .zero,
        resumingBound: Duration = .seconds(90), pathProbeBound: Duration = .seconds(5)
    ) {
        self.channelBudget = max(1, channelBudget)
        self.serviceIdleForeground = serviceIdleForeground
        self.transferIdleForeground = transferIdleForeground
        self.idleBackground = idleBackground
        self.resumingBound = resumingBound
        self.pathProbeBound = pathProbeBound
    }

    func idle(_ role: EnsureRole, phase: LifecyclePhase) -> Duration {
        if phase == .background { return idleBackground }
        switch role.transportClass {
        case .service: return serviceIdleForeground
        case .transfer: return transferIdleForeground
        case .screen, .interactive: return .zero
        }
    }
}

/// One counted use of a shared transport. Release it when the work is done (a read, a write, a screen session);
/// releasing twice does nothing.
public final class ServiceLease: @unchecked Sendable {
    public let role: EnsureRole
    public let connection: any ChainConnection
    public let attach: RemoteSessionTarget?
    /// The transport was already open and answered, so nothing was dialled.
    public let reused: Bool
    private let lock = NSLock()
    private var released = false
    private let onRelease: @Sendable () async -> Void

    public init(role: EnsureRole, ensured: EnsuredConnection, release: @escaping @Sendable () async -> Void) {
        self.role = role
        connection = ensured.connection
        attach = ensured.attach
        reused = ensured.reused
        onRelease = release
    }

    public var ensured: EnsuredConnection { EnsuredConnection(connection: connection, attach: attach, reused: reused) }

    public func release() async {
        let first = lock.withLock { () -> Bool in
            defer { released = true }
            return !released
        }
        if first { await onRelease() }
    }
}

/// How `lease` ended.
public enum LeaseOutcome: Sendable {
    case leased(ServiceLease)
    /// No lease: the ensure's own answer (needs the person, held, failed, cancelled).
    case unavailable(EnsureOutcome)

    public var lease: ServiceLease? {
        if case .leased(let lease) = self { return lease }
        return nil
    }
}

/// What Home's header may say about a computer (#732, D7), from its shared transports.
public enum ServerReachability: Sendable, Equatable {
    /// A shared transport to it is open.
    case live
    /// Its transports were closed on purpose (Home hidden, the app in the background) at `since`. The header keeps
    /// its last state for at most `LeasePolicy.resumingBound`, or until the network path changes.
    case resuming(since: Date)
    /// The last dial failed with `cause`.
    case down(cause: ConnectFailure)
}

/// A transport whose liveness can be tuned and probed (PW-D2). `ShinConnectSSH` implements it over ShinSSH.
public protocol LivenessControl: Sendable {
    func applyLiveness(_ liveness: TransportLiveness) async
    /// One keepalive round trip now. Throws when the transport is dead (it is torn down).
    func probeLiveness() async throws
}

/// A shared transport as its users see it: every channel open that fails tells the pool, which drops the transport
/// so the next ensure redials (a poll's read is its own probe, M3).
final class ReportingConnection: ChainConnection, ChainToolConnection, @unchecked Sendable {
    let base: any ChainConnection
    private let failed: @Sendable () async -> Void

    init(base: any ChainConnection, failed: @escaping @Sendable () async -> Void) {
        self.base = base
        self.failed = failed
    }

    var plan: ConnectionPlan { base.plan }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel {
        try await reporting { try await base.openShell(request) }
    }

    func exec(_ command: String) async throws -> any ByteChannel {
        try await reporting { try await base.exec(command) }
    }

    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel {
        try await reporting { try await base.openTCPStream(host: host, port: port) }
    }

    func openSFTPStream() async throws -> any ByteChannel {
        try await reporting { try await base.openSFTPStream() }
    }

    var peerAddress: HopPeerAddress? { get async { await base.peerAddress } }

    func close() async { await base.close() }

    func openSFTPClientObject() async throws -> any Sendable {
        guard let tools = base as? any ChainToolConnection else { throw ChainToolError.unavailable }
        return try await reporting { try await tools.openSFTPClientObject() }
    }

    func openLocalForwardObject(remoteHost: String, remotePort: UInt16, localPort: UInt16) async throws -> any Sendable {
        guard let tools = base as? any ChainToolConnection else { throw ChainToolError.unavailable }
        return try await reporting {
            try await tools.openLocalForwardObject(remoteHost: remoteHost, remotePort: remotePort, localPort: localPort)
        }
    }

    private func reporting<T>(_ open: () async throws -> T) async throws -> T {
        do {
            return try await open()
        } catch {
            if !(error is CancellationError), (error as? ChainToolError) != .unavailable { await failed() }
            throw error
        }
    }
}
