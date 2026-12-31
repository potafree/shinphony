import FilesUI
import Foundation
import HomeUI
import Sessions
import ShinConnect
import ShinL10n
import ShinModels

/// A session New session created, waiting for the app to open it.
public struct CreatedSession: Equatable, Sendable {
    public var serverID: String
    public var target: RemoteSessionTarget
}

/// The created sessions by the reference the panel hands back; each opens once.
public actor CreatedSessions {
    private var byReference: [String: CreatedSession] = [:]

    public init() {}

    func keep(_ session: CreatedSession, as reference: String) {
        byReference[reference] = session
    }

    public func take(_ reference: String) -> CreatedSession? {
        byReference.removeValue(forKey: reference)
    }
}

/// The panel's `NewSessionCreating` (NR-48) over the computer's transports: tmux commands, the hc `terminal.run`
/// call (NR-31) and Rex `session.create` (NR-32). The reference it answers is the operation id.
public struct ChainNewSessionCreator: NewSessionCreating {
    public typealias HcCreate = @Sendable (RemoteSessionCreateRequest) async throws -> RemoteSessionTarget
    public typealias RexCreate = @Sendable (RexCreateRequest) async throws -> RexTarget

    public enum Unavailable: Error, Equatable, Sendable {
        case herdr, rex, request
    }

    private let serverID: String
    private let created: CreatedSessions
    private let tmux: TmuxCommandRunner
    private let hc: HcCreate?
    private let rex: RexCreate?

    public init(
        serverID: String, created: CreatedSessions, tmux: @escaping TmuxCommandRunner,
        hc: HcCreate? = nil, rex: RexCreate? = nil
    ) {
        self.serverID = serverID
        self.created = created
        self.tmux = tmux
        self.hc = hc
        self.rex = rex
    }

    public func create(_ request: NewSessionRequest) async throws -> String {
        let target: RemoteSessionTarget
        switch request.kind {
        case .tmux where request.tmuxWindow:
            guard let session = request.tmuxSession, let command = request.tmuxCommand else { throw Unavailable.request }
            let result = try await tmux(command)
            guard result.exitCode == 0 else {
                throw RemoteProviderException(failure: RemoteProviderFailure(
                    .unavailable, L10n.Wiring.tmuxWindowFailed(session, Int(result.exitCode))))
            }
            target = await listed(TmuxProvider.listWindowOperationsCommand, request.operationId)
                ?? RemoteSessionTarget(manager: .tmux, name: session)
        case .tmux:
            let name = try await TmuxProvider.createSession(
                name: request.name, directory: request.directory, operationId: request.operationId, run: tmux)
            target = await listed(TmuxProvider.listOperationsCommand, request.operationId)
                ?? RemoteSessionTarget(manager: .tmux, name: name)
        case .herdr:
            guard let hc, let remote = request.remote else { throw Unavailable.herdr }
            target = try await hc(remote)
        case .rex:
            guard let rex, let rexRequest = request.rex else { throw Unavailable.rex }
            target = try await rex(rexRequest).remoteSessionTarget
        }
        await created.keep(CreatedSession(serverID: serverID, target: target), as: request.operationId)
        return request.operationId
    }

    /// The created session as discovery lists it (its `$id`, server pid and start time), found by its operation,
    /// so the open tab and the listed session are one home row (Dart `ssh_service` create, then lookup). Nil when the
    /// lookup fails or is ambiguous; the caller keeps the bare name then.
    private func listed(_ command: String, _ operationId: String) async -> RemoteSessionTarget? {
        guard let result = try? await tmux(command), result.exitCode == 0 else { return nil }
        let found = TmuxProvider.findOperation(result.stdout, operationId)
        return found.count == 1 ? found[0] : nil
    }
}

/// What the New session panel offers on one computer, from its last discovery read.
public enum NewSessionProbes {
    public static func probe(
        managers: Set<RemoteSessionManager>, targets: [RemoteSessionTarget], picker: DirectoryPickerServer?
    ) -> NewSessionProbe {
        var kinds: Set<NewSessionKind> = []
        if managers.contains(.hc) { kinds.insert(.herdr) }
        if managers.contains(.rex) { kinds.insert(.rex) }
        if managers.contains(.tmux) { kinds.insert(.tmux) }
        let tmuxSessions = targets.filter { $0.manager == .tmux }.map(\.name)
        return NewSessionProbe(
            supportedKinds: kinds, herdrSpaces: HerdrSpaces.of(targets.filter { $0.manager == .hc }),
            tmuxSessions: Array(NSOrderedSet(array: tmuxSessions)) as? [String] ?? tmuxSessions, pickerServer: picker)
    }
}

/// The tmux runner over a signed-in chain (one exec per command).
public enum ChainTmux {
    public static func runner(_ connection: any ChainConnection) -> TmuxCommandRunner {
        { command in
            let result = try await ChainExec.run(command, on: connection, limit: 1024 * 1024)
            return TmuxCommandResult(exitCode: result.status ?? -1, stdout: result.output, stderr: "")
        }
    }
}
