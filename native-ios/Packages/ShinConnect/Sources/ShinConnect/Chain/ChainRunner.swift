import Foundation
import ShinKit
import ShinModels

/// One signed-in or handshaken SSH session to one hop. `ShinConnectSSH` implements it over ShinSSH.
public protocol HopSession: Sendable {
    /// Signs in to `hop` with its own secret. Throws `ConnectFailure` scoped to `hop` or `CancellationError`.
    func authenticate(_ hop: Hop, with secret: HopSecret) async throws
    /// An interactive login shell with a PTY.
    func openShell(_ request: ShellRequest) async throws -> any ByteChannel
    /// One command, with a PTY when `pty` is given.
    func exec(_ command: String, pty: ShellRequest?) async throws -> any ByteChannel
    /// A `direct-tcpip` channel: this hop dials `host:port`.
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel
    /// The `sftp` subsystem of this hop as a byte stream.
    func openSFTPStream() async throws -> any ByteChannel
    /// The SSH SFTP client object, erased for callers outside this module (ShinSSH).
    func openSFTPClientObject() async throws -> any Sendable
    /// One local port forward object, erased for callers outside this module (ShinSSH LocalForward).
    func openLocalForwardObject(remoteHost: String, remotePort: UInt16, localPort: UInt16) async throws -> any Sendable
    /// The address this hop's own socket is connected to (`getpeername`), nil when it has none (a hop nested in another
    /// hop's `direct-tcpip` channel, a closed session, a fake). Default nil.
    var peerAddress: HopPeerAddress? { get async }
    func close() async
}

/// A socket peer address as plain bytes (4 for IPv4, 16 for IPv6) and the IPv6 scope id (0 for IPv4). ShinConnect stays
/// free of ShinSSH, so the SSH layer converts to and from its own address type.
public struct HopPeerAddress: Sendable, Hashable {
    public let bytes: [UInt8]
    public let scopeID: UInt32

    public init(bytes: [UInt8], scopeID: UInt32) {
        self.bytes = bytes
        self.scopeID = scopeID
    }
}

public extension HopSession {
    var peerAddress: HopPeerAddress? { get async { nil } }
}

/// Reaches one hop and runs its SSH handshake.
public protocol HopDialer: Sendable {
    /// Opens TCP (first hop) or a `direct-tcpip` channel through `previous`, then runs the handshake. `verify` decides
    /// the presented host key before anything else is sent; when it answers false the handshake fails. Throws
    /// `ConnectFailure` scoped to `hop` or `CancellationError`.
    func handshake(
        _ hop: Hop, via previous: (any HopSession)?, hostKeyAlgorithms: [String],
        verify: @escaping @Sendable (PresentedHostKey) async -> Bool
    ) async throws -> any HopSession
}

/// The `ChainConnector`: dials hops in order through a `HopDialer`. For each hop the host key is decided first, then
/// that hop's own secret is asked for and used; a hop never receives another hop's secret. With `.jumpHostSSH` the
/// target is not dialled: its commands run in `ssh` on the last jump host.
public struct ChainRunner: ChainConnector {
    private let dialer: any HopDialer
    private let clock: any AppClock

    public init(dialer: any HopDialer, clock: any AppClock) {
        self.dialer = dialer
        self.clock = clock
    }

    public func connect(_ plan: ConnectionPlan, hostKeys: any HopHostKeys, secrets: any HopSecrets) async -> ChainOutcome {
        var sessions: [any HopSession] = []
        let hops = plan.route == .jumpHostSSH ? plan.jumps : plan.hops
        for hop in hops {
            let step = await dial(hop, via: sessions.last, hostKeys: hostKeys, secrets: secrets)
            switch step {
            case .ready(let session):
                sessions.append(session)
            case .stopped(let outcome, let opened):
                if let opened { sessions.append(opened) }
                await Self.close(sessions)
                return outcome
            }
            if Task.isCancelled {
                await Self.close(sessions)
                return .cancelled
            }
        }
        return .connected(RunnerConnection(plan: plan, sessions: sessions, clock: clock))
    }

    private enum Step {
        case ready(any HopSession)
        case stopped(ChainOutcome, opened: (any HopSession)?)
    }

    private actor VerdictBox {
        var verdict: HostKeyVerdict?
        func set(_ value: HostKeyVerdict) { verdict = value }
    }

    private func dial(
        _ hop: Hop, via previous: (any HopSession)?, hostKeys: any HopHostKeys, secrets: any HopSecrets
    ) async -> Step {
        if Task.isCancelled { return .stopped(.cancelled, opened: nil) }
        let box = VerdictBox()
        let session: any HopSession
        let preferred = await hostKeys.hostKeyAlgorithms(for: hop)
        do {
            session = try await dialer.handshake(hop, via: previous, hostKeyAlgorithms: preferred) { key in
                let verdict = await hostKeys.verify(key, for: hop)
                await box.set(verdict)
                return verdict == .trusted
            }
        } catch {
            switch await box.verdict {
            case .needsUser?: return .stopped(.needsUser(hop.scope), opened: nil)
            case .rejected(let cause)?:
                return .stopped(.failed(ConnectFailure(hop: hop.scope, stage: .session, cause: cause)), opened: nil)
            case .trusted?, nil: return .stopped(Self.outcome(of: error, hop: hop), opened: nil)
            }
        }
        if Task.isCancelled { return .stopped(.cancelled, opened: session) }
        switch await secrets.secret(for: hop) {
        case .ready(let secret):
            do {
                try await session.authenticate(hop, with: secret)
            } catch {
                return .stopped(Self.outcome(of: error, hop: hop), opened: session)
            }
            return .ready(session)
        case .needsUser:
            return .stopped(.needsUser(hop.scope), opened: session)
        case .cancelled:
            return .stopped(.cancelled, opened: session)
        case .failed(let cause):
            return .stopped(.failed(ConnectFailure(hop: hop.scope, stage: .session, cause: cause)), opened: session)
        case .unusable(let cause, let detail):
            return .stopped(.failed(ConnectFailure(hop: hop.scope, stage: .session, cause: cause, detail: detail)),
                            opened: session)
        }
    }

    private static func outcome(of error: any Error, hop: Hop) -> ChainOutcome {
        if error is CancellationError { return .cancelled }
        if let failure = error as? ConnectFailure { return .failed(failure) }
        return .failed(ConnectFailure(hop: hop.scope, stage: .session, cause: .other))
    }

    static func close(_ sessions: [any HopSession]) async {
        for session in sessions.reversed() { await session.close() }
    }
}

private struct RunnerConnection: ChainConnection {
    let plan: ConnectionPlan
    let sessions: [any HopSession]
    let clock: any AppClock

    private static let forwardSettle: Duration = .milliseconds(300)

    private var last: any HopSession { sessions[sessions.count - 1] }

    private var jumpTarget: JumpHostTarget? {
        guard plan.route == .jumpHostSSH else { return nil }
        return JumpHostTarget(host: plan.target.host, port: plan.target.port, username: plan.target.username,
                              jumpName: "")
    }

    private var lastJumpIndex: Int { plan.jumps.count - 1 }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel {
        if let jumpTarget {
            return try await last.exec(jumpTarget.shellCommand(startupCommand: request.startupCommand), pty: request)
        }
        guard let command = request.startupCommand else { return try await last.openShell(request) }
        return try await last.exec(command, pty: request)
    }

    func exec(_ command: String) async throws -> any ByteChannel {
        guard let jumpTarget else { return try await last.exec(command, pty: nil) }
        return try await jumpStream(jumpTarget.sidebandCommand(command), settle: nil)
    }

    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel {
        guard let jumpTarget else { return try await last.openTCPStream(host: host, port: port) }
        return try await jumpStream(jumpTarget.forwardCommand(host: host, port: port), settle: Self.forwardSettle)
    }

    func openSFTPStream() async throws -> any ByteChannel {
        guard let jumpTarget else { return try await last.openSFTPStream() }
        return try await jumpStream(jumpTarget.sftpCommand(), settle: nil)
    }

    /// The target's own socket peer. With any jump host the target's transport is a tunnel through the bastion, so there
    /// is no socket of its own (and the last hop's peer would be the bastion): nil.
    var peerAddress: HopPeerAddress? {
        get async {
            guard plan.jumps.isEmpty, plan.route != .jumpHostSSH else { return nil }
            return await last.peerAddress
        }
    }

    func close() async {
        await ChainRunner.close(sessions)
    }

    private func jumpStream(_ command: String, settle: Duration?) async throws -> any ByteChannel {
        let session = last
        return try await JumpHostStream.open(command: command, jumpIndex: lastJumpIndex, clock: clock, settle: settle) {
            try await session.exec($0, pty: nil)
        }
    }
}


extension RunnerConnection: ChainToolConnection {
    func openSFTPClientObject() async throws -> any Sendable {
        guard jumpTarget == nil else { throw ChainToolError.unavailable }
        return try await last.openSFTPClientObject()
    }

    func openLocalForwardObject(remoteHost: String, remotePort: UInt16, localPort: UInt16) async throws -> any Sendable {
        guard jumpTarget == nil else { throw ChainToolError.unavailable }
        return try await last.openLocalForwardObject(remoteHost: remoteHost, remotePort: remotePort, localPort: localPort)
    }
}

extension RunnerConnection: LivenessControl {
    /// Every hop gets the class: the first hop's socket holds the NAT mapping and takes the drop time, the target's
    /// keepalive sees a dead link beyond a jump host.
    func applyLiveness(_ liveness: TransportLiveness) async {
        for case let hop as any LivenessControl in sessions { await hop.applyLiveness(liveness) }
    }

    /// A keepalive round trip on the target hop; a hop without one runs `true`.
    func probeLiveness() async throws {
        if let hop = last as? any LivenessControl {
            try await hop.probeLiveness()
            return
        }
        let channel = try await last.exec("true", pty: nil)
        let status = await channel.exitStatus()
        await channel.close()
        guard status == 0 else { throw ConnectFailure(hop: .target, stage: .channel, cause: .closed) }
    }
}
