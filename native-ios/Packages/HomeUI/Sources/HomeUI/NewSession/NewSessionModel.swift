import FilesUI
import Foundation
import Sessions
import ShinL10n
import ShinModels

public enum NewSessionKind: String, CaseIterable, Equatable, Sendable {
    case herdr
    case rex
    case tmux

    public var title: String {
        switch self {
        case .herdr: return "herdr"
        case .rex: return "Rex"
        case .tmux: return "tmux"
        }
    }

    public var manager: RemoteSessionManager {
        switch self {
        case .herdr: return .hc
        case .rex: return .rex
        case .tmux: return .tmux
        }
    }
}

public enum TmuxTargetMode: Equatable, Sendable {
    case newSession
    case newWindow
}

public struct NewSessionProbe: Sendable {
    public var supportedKinds: Set<NewSessionKind>
    public var herdrSpaces: [HerdrSpace]
    public var tmuxSessions: [String]
    public var pickerServer: DirectoryPickerServer?

    public init(
        supportedKinds: Set<NewSessionKind>,
        herdrSpaces: [HerdrSpace] = [],
        tmuxSessions: [String] = [],
        pickerServer: DirectoryPickerServer? = nil
    ) {
        self.supportedKinds = supportedKinds
        self.herdrSpaces = herdrSpaces
        self.tmuxSessions = tmuxSessions
        self.pickerServer = pickerServer
    }
}

public struct NewSessionRequest: Sendable {
    public var kind: NewSessionKind
    public var name: String
    public var directory: String?
    public var operationId: String
    public var remote: RemoteSessionCreateRequest?
    public var rex: RexCreateRequest?
    public var tmuxCommand: String?
    public var tmuxWindow: Bool
    public var tmuxSession: String?

    public init(
        kind: NewSessionKind,
        name: String,
        directory: String?,
        operationId: String,
        remote: RemoteSessionCreateRequest? = nil,
        rex: RexCreateRequest? = nil,
        tmuxCommand: String? = nil,
        tmuxWindow: Bool = false,
        tmuxSession: String? = nil
    ) {
        self.kind = kind
        self.name = name
        self.directory = directory
        self.operationId = operationId
        self.remote = remote
        self.rex = rex
        self.tmuxCommand = tmuxCommand
        self.tmuxWindow = tmuxWindow
        self.tmuxSession = tmuxSession
    }
}

public protocol NewSessionCreating: Sendable {
    func create(_ request: NewSessionRequest) async throws -> String
}

public final class NewSessionModel {
    public let probe: NewSessionProbe
    public let operationId: String

    public var kind: NewSessionKind {
        didSet {
            if !offeredKinds.contains(kind) { kind = oldValue }
        }
    }
    public var typedName = ""
    public var folder = "~"
    public var herdrChoice: HerdrSpaceChoice?
    public var tmuxMode: TmuxTargetMode = .newSession
    public var tmuxSession: String?

    private let nowMillis: () -> Int
    private let randomBytes: (Int) -> [UInt8]

    public init(
        probe: NewSessionProbe,
        operationId: String? = nil,
        nowMillis: @escaping () -> Int = { Int(Date().timeIntervalSince1970 * 1000) },
        randomBytes: @escaping (Int) -> [UInt8] = { count in (0..<count).map { _ in UInt8.random(in: 0...255) } }
    ) {
        self.probe = probe
        self.operationId = operationId ?? Self.makeOperationId()
        self.nowMillis = nowMillis
        self.randomBytes = randomBytes
        self.kind = Self.allKinds.first { probe.supportedKinds.contains($0) } ?? .herdr
        self.tmuxSession = probe.tmuxSessions.first
    }

    public static let allKinds: [NewSessionKind] = [.herdr, .rex, .tmux]

    public var offeredKinds: [NewSessionKind] {
        Self.allKinds.filter { probe.supportedKinds.contains($0) }
    }

    public static func makeOperationId() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    public func resolvedName() -> String {
        let trimmed = typedName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return "shell-" + String(nowMillis(), radix: 36)
    }

    public var directoryForRequest: String? {
        let trimmed = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "~" { return nil }
        return trimmed
    }

    public var spaceFolderName: String {
        HerdrSpaces.folderName(folder, typedName.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public var canOfferNewSpace: Bool {
        HerdrSpaces.offersNewSpace(probe.herdrSpaces, spaceFolderName)
    }

    public var resolvedHerdrChoice: HerdrSpaceChoice {
        if let herdrChoice {
            if case .create = herdrChoice.kind, !canOfferNewSpace {
                return HerdrSpaces.defaultFor(probe.herdrSpaces, spaceFolderName)
            }
            return herdrChoice
        }
        return HerdrSpaces.defaultFor(probe.herdrSpaces, spaceFolderName)
    }

    public var herdrChoiceTitle: String {
        switch resolvedHerdrChoice.kind {
        case .existing:
            return resolvedHerdrChoice.space?.name ?? L10n.Common.none
        case .create:
            return L10n.Home.newSpace
        case .none:
            return L10n.Common.none
        }
    }

    public func buildRequest() throws -> NewSessionRequest {
        let name = resolvedName()
        let directory = directoryForRequest
        switch kind {
        case .herdr:
            let choice = resolvedHerdrChoice
            var inSpace: String?
            var newSpace: String?
            switch choice.kind {
            case .existing:
                inSpace = choice.space?.id
            case .create:
                inSpace = HerdrSpaces.newId("sp", randomBytes: randomBytes)
                newSpace = spaceFolderName
            case .none:
                break
            }
            let remote = RemoteSessionCreateRequest(
                manager: .hc,
                operationId: operationId,
                name: name,
                directory: directory,
                inSpace: inSpace,
                newSpace: newSpace
            )
            return NewSessionRequest(kind: .herdr, name: name, directory: directory, operationId: operationId, remote: remote)
        case .rex:
            let rex = RexCreateRequest(name: name, operationId: operationId, directory: directory)
            return NewSessionRequest(kind: .rex, name: name, directory: directory, operationId: operationId, rex: rex)
        case .tmux:
            if tmuxMode == .newWindow {
                let session = tmuxSession ?? probe.tmuxSessions.first ?? ""
                let command = try TmuxProvider.createWindowCommand(session: session, directory: directory, operationId: operationId)
                let remote = RemoteSessionCreateRequest(
                    manager: .tmux,
                    operationId: operationId,
                    name: name,
                    directory: directory,
                    inSession: session
                )
                return NewSessionRequest(kind: .tmux, name: name, directory: directory, operationId: operationId, remote: remote, tmuxCommand: command, tmuxWindow: true, tmuxSession: session)
            }
            let command = try TmuxProvider.createSessionCommand(name: name, directory: directory, operationId: operationId)
            let remote = RemoteSessionCreateRequest(
                manager: .tmux,
                operationId: operationId,
                name: name,
                directory: directory
            )
            return NewSessionRequest(kind: .tmux, name: name, directory: directory, operationId: operationId, remote: remote, tmuxCommand: command)
        }
    }

    public static func failureMessage(for error: Error, kind: NewSessionKind) -> String {
        if let failure = error as? RexCreateFailure { return failure.message }
        if let failure = error as? RexFailure { return failure.message }
        if let failure = error as? RemoteProviderException { return failure.failure.message }
        if let failure = error as? TmuxProviderError {
            switch failure {
            case .invalidSession:
                return L10n.Home.errTmuxGone
            case .invalidName:
                return L10n.Home.errTmuxName
            case .invalidOperation:
                return L10n.Home.errOperation
            case .invalidRequest:
                return L10n.Home.errTmuxRequest
            case .invalidTarget:
                return L10n.Home.errTmuxTarget
            case .invalidHookIdentity:
                return L10n.Home.errTmuxIdentity
            }
        }
        if let failure = error as? HcProviderError {
            switch failure {
            case .invalidName:
                return L10n.Home.errHerdrName
            case .invalidAddress, .invalidSession, .invalidTarget, .invalidTerminalList:
                return L10n.Home.errHerdrRejected
            case .invalidSocket:
                return L10n.Home.errHerdrUnreachable
            case .unsupportedProtocol:
                return L10n.Home.errHerdrOld
            }
        }
        if let failure = error as? DirectoryPickerError {
            switch failure {
            case .permissionDenied(let path):
                return L10n.Home.errPermission(path)
            case .disconnected(let path):
                return L10n.Home.errDisconnected(path)
            case .invalidResult(let path):
                return L10n.Home.errNotFolder(path)
            }
        }
        return L10n.Home.errGeneric
    }
}
