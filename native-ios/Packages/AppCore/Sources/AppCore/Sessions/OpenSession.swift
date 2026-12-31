import Foundation
import ShinConnect
import ShinKit
import ShinModels

/// Where an open session's connection stands.
public enum SessionStatus: Sendable, Hashable {
    case disconnected
    case connecting
    /// A connect that follows a connection this session already had.
    case reconnecting
    case connected
    /// A credential or host key of `HopScope` needs the person; nothing was prompted. A tap or Retry asks.
    case needsUser(HopScope)
    /// The last connect failed; `OpenSession.failure` says why. The attach target is kept (M93).
    case failed
}

/// Why an open session is not connected. Text for people is written by the UI from the case.
public enum SessionFailure: Sendable, Equatable {
    /// Classified by `ShinConnect`.
    case connect(ConnectFailure)
    /// The host never confirmed the attach target in time.
    case targetUnconfirmed
    /// The host answered that the attach target is not there. No replacement shell is opened.
    case targetGone
    /// The saved server cannot sign in as configured.
    case identity(IdentityProblem)
    /// The saved server of this session is not there.
    case serverMissing
    /// The connection was made but the terminal stream could not be opened on it.
    case link
}

/// One open session as the UI reads it. A value: the registry hands out copies.
public struct OpenSession: Sendable, Equatable, Identifiable {
    public let id: String
    public let serverID: String
    public var title: String
    public var hasCustomTitle: Bool?
    /// The remote session this one attaches (hc, tmux, zellij, screen, byobu, Rex); nil for a plain shell. Two open
    /// sessions of one server never hold the same target (D13).
    public var target: RemoteSessionTarget? {
        didSet {
            if !Self.sameBinding(oldValue, target) {
                invalidateBindingEvidence(rebind: true)
                remoteEndConfirmed = false
            } else if let oldValue, var next = target,
                      SessionDisplayTitle.sameVerifiedHCBinding(oldValue, next),
                      oldValue.hcNameKnown, !next.hcNameKnown {
                next.hcName = oldValue.hcName
                target = next
            }
        }
    }
    /// Process-local evidence, never persisted with the tab.
    public private(set) var didConnectInRun = false
    public private(set) var bindingGeneration = 0
    public internal(set) var focusGeneration = 0
    public private(set) var remoteEndConfirmed = false
    public private(set) var bindingProfileInvalid = false

    public mutating func markBindingConnected() {
        didConnectInRun = true
        remoteEndConfirmed = false
        bindingProfileInvalid = false
    }

    public mutating func markRemoteEndConfirmed() {
        remoteEndConfirmed = true
        invalidateBindingEvidence()
    }

    mutating func invalidateBindingProfile() {
        bindingProfileInvalid = true
        invalidateBindingEvidence(rebind: true)
    }

    public mutating func invalidateBindingEvidence(rebind: Bool = false) {
        didConnectInRun = false
        if rebind { bindingGeneration += 1 }
    }

    private static func sameBinding(_ lhs: RemoteSessionTarget?, _ rhs: RemoteSessionTarget?) -> Bool {
        guard let lhs, let rhs else { return lhs == rhs }
        return lhs.sameIdentity(rhs) && lhs.hcCoreId == rhs.hcCoreId &&
            lhs.hcCreatedMs == rhs.hcCreatedMs && lhs.hcSocket == rhs.hcSocket
    }
    public var status: SessionStatus
    public var failure: SessionFailure? {
        didSet {
            switch failure {
            case .targetGone:
                markRemoteEndConfirmed()
            case .serverMissing, .identity:
                if oldValue != failure { invalidateBindingEvidence() }
            default: break
            }
        }
    }
    public var isPinnedForBackground: Bool
    public var lastOpenedAt: Date
    public var lastMode: Int
    public var isPlaceholder: Bool
    public var showOnHome: Bool
    /// What the session was called before it lost its target.
    public var formerTitle: String?
    public var formerHasCustomTitle: Bool?
    /// The target the session lost; opening it again takes this session back.
    public var formerTarget: RemoteSessionTarget?
    public var formerCause: String?
    /// The person disconnected it; only a tap, Retry or opening it again connects it.
    public var userDisconnected: Bool {
        didSet {
            if userDisconnected && !oldValue { invalidateBindingEvidence() }
        }
    }
    /// The background grace ended this session's connection; the next return to the front connects it again.
    public var reconnectOnForeground: Bool
    /// The target a switch in progress is preparing.
    public var pendingTarget: RemoteSessionTarget?
    /// Typing is held while a target switch is being prepared.
    public var inputLocked: Bool
    /// The unsent composer text of the current target.
    public var draft: String
    /// A helper terminal of this session that a notification pointed at, offered as a chip.
    public var helperChip: RemoteSessionTarget?
    /// While the connect keeps retrying: the cause of its last failed round (#740). Nil in every other status.
    public var retrying: ConnectFailure?

    public init(
        id: String, serverID: String, title: String, target: RemoteSessionTarget? = nil,
        status: SessionStatus = .disconnected, failure: SessionFailure? = nil, isPinnedForBackground: Bool = false,
        lastOpenedAt: Date = Date(timeIntervalSince1970: 0), lastMode: Int = 0, isPlaceholder: Bool = false,
        showOnHome: Bool = true, formerTitle: String? = nil, formerTarget: RemoteSessionTarget? = nil,
        formerCause: String? = nil, userDisconnected: Bool = false, reconnectOnForeground: Bool = false,
        pendingTarget: RemoteSessionTarget? = nil, inputLocked: Bool = false, draft: String = "",
        helperChip: RemoteSessionTarget? = nil, hasCustomTitle: Bool? = nil, formerHasCustomTitle: Bool? = nil
    ) {
        self.id = id
        self.serverID = serverID
        self.title = title
        self.hasCustomTitle = hasCustomTitle
        self.target = target
        self.status = status
        self.failure = failure
        self.isPinnedForBackground = isPinnedForBackground
        self.lastOpenedAt = lastOpenedAt
        self.lastMode = lastMode
        self.isPlaceholder = isPlaceholder
        self.showOnHome = showOnHome
        self.formerTitle = formerTitle
        self.formerHasCustomTitle = formerHasCustomTitle
        self.formerTarget = formerTarget
        self.formerCause = formerCause
        self.userDisconnected = userDisconnected
        self.reconnectOnForeground = reconnectOnForeground
        self.pendingTarget = pendingTarget
        self.inputLocked = inputLocked
        self.draft = draft
        self.helperChip = helperChip
    }

    public var isConnected: Bool { status == .connected }
}

/// The open sessions in their order, with the one in front and the one that was in front before it.
public struct RegistrySnapshot: Sendable, Equatable {
    public var sessions: [OpenSession]
    public var activeID: String?
    public var previousID: String?

    public init(sessions: [OpenSession] = [], activeID: String? = nil, previousID: String? = nil) {
        self.sessions = sessions
        self.activeID = activeID
        self.previousID = previousID
    }

    public var active: OpenSession? { sessions.first { $0.id == activeID } }
    public var previous: OpenSession? { sessions.first { $0.id == previousID } }

    public func session(_ id: String) -> OpenSession? { sessions.first { $0.id == id } }

    /// The open session of `serverID` that holds `target`, if any (D13: at most one).
    public func session(serverID: String, target: RemoteSessionTarget) -> OpenSession? {
        sessions.first { $0.serverID == serverID && $0.target?.sameIdentity(target) == true }
    }
}

/// How the registry acquired the tab for an immediate open.
public struct OpenPreparation: Sendable, Equatable {
    public enum Disposition: Sendable, Equatable { case created, reused, restored }
    public let session: OpenSession
    public let disposition: Disposition

    public init(session: OpenSession, disposition: Disposition) {
        self.session = session
        self.disposition = disposition
    }
}

/// What to open: a remote session of a saved server, or a plain shell on it.
public struct OpenRequest: Sendable, Equatable {
    public var serverID: String
    /// nil opens a new plain shell.
    public var target: RemoteSessionTarget?
    /// `.tap` for a row, notification or Live Activity; `.restore` when the person opens a new session.
    public var entry: EnsureEntry
    /// false opens it behind the session in front and does not connect it.
    public var focus: Bool
    public var customTitle: String?

    public init(
        serverID: String, target: RemoteSessionTarget?, entry: EnsureEntry,
        focus: Bool = true, customTitle: String? = nil
    ) {
        self.serverID = serverID
        self.target = target
        self.entry = entry
        self.focus = focus
        self.customTitle = customTitle
    }
}

/// How `SessionRegistry.switchTarget` ended.
public struct TargetSwitchResult: Sendable, Equatable {
    public let succeeded: Bool
    /// The session now in front for the target, when there is one.
    public let sessionID: String?
    /// The target was already open, so nothing was connected.
    public let reused: Bool

    public init(succeeded: Bool, sessionID: String?, reused: Bool) {
        self.succeeded = succeeded
        self.sessionID = sessionID
        self.reused = reused
    }
}
