import AppCore
import Foundation
import Sessions
import ShinConnect
import ShinModels
import ShinMosh

/// Why a session's source could not be built on its connection.
public enum SessionSourceUnavailable: Error, Equatable, Sendable {
    case rex
    case manager(RemoteSessionManager)
}

/// Builds a session's source on its signed-in connection: a login shell, an hc attach, a tmux attach, a Rex block
/// through `rex`, or a Mosh session bootstrapped over SSH when `ServerProfile.moshSettings` is configured.
/// A session with a target or Mosh configuration never falls back silently to a plain SSH shell (M93, NR-86).
public struct ChainSessionSources: SessionSourceFactory {
    public typealias RexMaker = @Sendable (EnsuredConnection, OpenSession, TerminalSize) async throws -> SessionSource
    public typealias ServerLookup = @Sendable (String) async -> ServerProfile?

    private let delivery: DispatchQueue
    private let detachMarker: @Sendable () -> String
    private let rex: RexMaker?
    private let serverLookup: ServerLookup?
    private let moshConfig: MoshClientConfig
    private let moshEndpointFactory: MoshEndpointFactory?
    private let moshFailures: MoshFailureBoard?
    private let sideband: TabSidebandBook?

    public init(
        delivery: DispatchQueue,
        detachMarker: @escaping @Sendable () -> String = {
            HcAttachSource.makeDetachMarker { (0..<24).map { _ in UInt8.random(in: 0...255) } }
        },
        rex: RexMaker? = nil,
        serverLookup: ServerLookup? = nil,
        moshConfig: MoshClientConfig = MoshClientConfig(),
        moshEndpointFactory: MoshEndpointFactory? = nil,
        moshFailures: MoshFailureBoard? = nil,
        sideband: TabSidebandBook? = nil
    ) {
        self.delivery = delivery
        self.detachMarker = detachMarker
        self.rex = rex
        self.serverLookup = serverLookup
        self.moshConfig = moshConfig
        self.moshEndpointFactory = moshEndpointFactory
        self.moshFailures = moshFailures
        self.sideband = sideband
    }

    public func makeSource(
        on connection: EnsuredConnection, for session: OpenSession, size: TerminalSize
    ) async throws -> sending SessionSource {
        let target = connection.attach ?? session.target
        let chain = connection.connection
        let delivery = delivery

        if let server = await serverLookup?(session.serverID), server.moshSettings != nil {
            return try await makeMoshSource(
                server: server,
                target: target,
                chain: chain,
                session: session,
                size: size
            )
        }

        moshFailures?.clear(for: session.id)
        await sideband?.register(sessionID: session.id, serverID: session.serverID, connection: chain)
        switch target?.manager {
        case nil:
            let channel = try await chain.openShell(ShellRequest(
                columns: size.columns, rows: size.rows, startupCommand: RemoteShellStartupCommand.build(remoteTarget: nil)))
            let transport = ByteChannelTransport(channel: channel, delivery: delivery)
            let source = PTYSource(transport: transport)
            return SessionSource(source: source, resize: { source.resize(columns: $0, rows: $1) })
        case .hc?:
            let marker = detachMarker()
            let command = RemoteShellStartupCommand.build(remoteTarget: target, hcDetachMarker: marker)
            let source = HcAttachSource(detachMarker: marker, delivery: delivery) { columns, rows in
                let channel = try await chain.openShell(ShellRequest(columns: columns, rows: rows, startupCommand: command))
                return ByteChannelTransport(channel: channel, delivery: delivery)
            }
            return SessionSource(source: source, resize: { source.resize(columns: $0, rows: $1) })
        case .tmux?:
            // Writes and sources the shared tmux settings first: a fresh host has no ~/.shinphony/tmux.conf (NR-98d B1).
            guard let target else { throw SessionSourceUnavailable.manager(.tmux) }
            let command = try TmuxProvider.startupCommand(target: target, configureTmux: true)
            let channel = try await chain.openShell(ShellRequest(columns: size.columns, rows: size.rows, startupCommand: command))
            let transport = ByteChannelTransport(channel: channel, delivery: delivery)
            let source = PTYSource(transport: transport)
            return SessionSource(source: source, resize: { source.resize(columns: $0, rows: $1) })
        case .rex?:
            guard let rex else { throw SessionSourceUnavailable.rex }
            return try await rex(connection, session, size)
        case let manager?:
            throw SessionSourceUnavailable.manager(manager)
        }
    }

    private func makeMoshSource(
        server: ServerProfile,
        target: RemoteSessionTarget?,
        chain: any ChainConnection,
        session: OpenSession,
        size: TerminalSize
    ) async throws -> sending SessionSource {
        if let jumpTarget = server.jumpHostTarget {
            let error = MoshSourceError.jumpHostUnsupported(jumpTarget.jumpName)
            moshFailures?.record(error.providerFailure, for: session.id)
            throw error
        }

        let startup: String
        switch target?.manager {
        case nil:
            startup = MoshBootstrapCommand.defaultStartup
        case .tmux?:
            guard let target else {
                let error = MoshSourceError.unsupportedTarget(.tmux)
                moshFailures?.record(error.providerFailure, for: session.id)
                throw error
            }
            startup = try TmuxProvider.startupCommand(target: target, configureTmux: true)
        case let manager?:
            let error = MoshSourceError.unsupportedTarget(manager)
            moshFailures?.record(error.providerFailure, for: session.id)
            throw error
        }

        do {
            let result = try await ChainMoshBootstrap.bootstrap(
                profile: server,
                startup: startup,
                on: chain
            )
            moshFailures?.clear(for: session.id)
            let source = MoshTerminalSource(
                bootstrap: result,
                config: moshConfig,
                initialSize: (columns: size.columns, rows: size.rows),
                endpointFactory: moshEndpointFactory,
                delivery: delivery
            )
            return SessionSource(source: source, resize: { source.resize(columns: $0, rows: $1) })
        } catch {
            if let failure = MoshFailureMapper.providerFailure(for: error) {
                moshFailures?.record(failure, for: session.id)
            }
            throw error
        }
    }
}
