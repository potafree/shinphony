import ShinKit
import ShinModels

/// The entry point that asked for a connection. Recorded as the `trigger` of `connect.ensure`.
public enum EnsureEntry: String, Sendable, Hashable, CaseIterable {
    /// The app came back to the front.
    case foreground = "return"
    /// The person switched to the session.
    case switchTo = "focus"
    /// A notification, Live Activity or Agents row tap brought the session forward.
    case tap
    /// The person chose Retry or Reconnect.
    case retry
    /// The person opened the session, or the workspace restored it.
    case restore
    /// A periodic read (Home, the tree, Host Monitor). It reuses a live transport without the pre-probe: the read
    /// itself proves the transport, and a failed read tears it down so the next one redials (M3, PW-D2).
    case poll

    public var code: String { rawValue }

    /// The person asked for this connection here and now, so it overrides an earlier Disconnect.
    public var overridesDisconnect: Bool { self == .tap || self == .retry || self == .restore }
}

/// What to connect: one open session of a saved server.
public struct EnsureTarget: Sendable, Equatable {
    /// What the transport is for (PW-D2): a tab, or a computer's shared service, transfer or screen transport.
    public let role: EnsureRole
    /// The pool's name for it. At most one connect per id is in flight; a second call joins it.
    public var id: String { role.poolKey }
    public let plan: ConnectionPlan
    /// The session to attach (hc, tmux, zellij, screen, byobu or Rex), or nil for a plain shell the person asked for. A target is never replaced by a plain
    /// shell, never dropped and never downgraded by a failed connect (D7, D10, M93).
    public let attach: RemoteSessionTarget?
    /// Fingerprints a paired target must present (pairing pins); nil when the server has none.
    public let hostPins: Set<String>?

    /// A tab's own transport, named by its session's ensure id (a shared role's `poolKey` reads back as that role).
    public init(id: String, plan: ConnectionPlan, attach: RemoteSessionTarget?, hostPins: Set<String>? = nil) {
        self.init(role: EnsureRole(poolKey: id), plan: plan, attach: attach, hostPins: hostPins)
    }

    public init(role: EnsureRole, plan: ConnectionPlan, attach: RemoteSessionTarget? = nil, hostPins: Set<String>? = nil) {
        self.role = role
        self.plan = plan
        self.attach = attach
        self.hostPins = hostPins
    }
}

/// What a host said about an attach target. Only an answer the host gave counts; a slow, failed or unreadable reply
/// is thrown by `AttachTargetCheck.check` and is never taken as `gone` (D8).
public enum TargetAnswer: Sendable, Equatable {
    /// The target is there; the host may name it more precisely (a new pid, the session id).
    case present(RemoteSessionTarget)
    /// The host answered that the target is not there.
    case gone
}

/// Asks the host whether an attach target is still there, before the session attaches to it. `Sessions` implements
/// it (hc `resolve-event` and terminal list, tmux list).
public protocol AttachTargetCheck: Sendable {
    /// `round` counts the reconnect rounds of one ensure from 1; a later round may be more patient. Throws when the
    /// host gave no readable answer.
    func check(_ target: RemoteSessionTarget, on connection: any ChainConnection, round: Int) async throws -> TargetAnswer
}

/// A signed-in connection ready for its session.
public struct EnsuredConnection: Sendable {
    public let connection: any ChainConnection
    /// The pane to attach as the host confirmed it, or nil only when the target had none (D7).
    public let attach: RemoteSessionTarget?
    /// The connection was already open and answered, so nothing was dialled.
    public let reused: Bool

    public init(connection: any ChainConnection, attach: RemoteSessionTarget?, reused: Bool) {
        self.connection = connection
        self.attach = attach
        self.reused = reused
    }
}

/// Why `ensureConnected` did not try.
public enum EnsureHold: String, Sendable, Hashable, CaseIterable {
    /// The app is in the background; the next resume calls again.
    case background
    /// The person disconnected this session and the entry does not override it.
    case userDisconnected = "user_disconnected"
}

/// Why a connect failed after every attempt it was allowed.
public enum EnsureFailureCause: Sendable, Equatable {
    case connect(ConnectFailure)
    /// The host never confirmed the attach target in time; the target is kept.
    case targetUnconfirmed
}

/// A failed ensure. The attach target is the one that was asked for, kept for the next Retry (M93).
public struct EnsureFailure: Sendable, Equatable {
    public let cause: EnsureFailureCause
    public let attach: RemoteSessionTarget?
    public let rounds: Int

    public init(cause: EnsureFailureCause, attach: RemoteSessionTarget?, rounds: Int) {
        self.cause = cause
        self.attach = attach
        self.rounds = rounds
    }
}

/// How `ensureConnected` ended. The outcomes that are not success stay apart: needing the person, cancelled, held,
/// gone and failed.
public enum EnsureOutcome: Sendable {
    case connected(EnsuredConnection)
    /// A credential or host key of `HopScope` needs the person and the intent was silent; nothing was prompted.
    case needsUser(HopScope)
    /// The caller or the person stopped it. Not a failure, never retried automatically.
    case cancelled
    case held(EnsureHold)
    /// The host answered that the attach target is not there (D8); the session shows the host's list.
    case targetGone(RemoteSessionTarget)
    case failed(EnsureFailure)
}

/// The one connect path (M92). Return to the front, switch, tap, Retry and restore all call `ensureConnected`;
/// no other package dials a `ChainConnector` for a session.
public protocol ConnectionEnsurer: Sendable {
    /// Connects `target` or reuses its live connection, then checks its attach target with the host. Only an
    /// interactive intent may prompt (Face ID, password, host key); a silent intent returns `needsUser` without
    /// calling `CredentialGate.unlock` or the host-key prompt. Time spent in a prompt does not count toward any bound.
    func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome

    /// The person disconnected the session: it is closed and held until an entry that overrides it.
    func disconnect(_ targetID: String) async

    /// The session's connection ended (EOF, channel closed): the next ensure dials again.
    func connectionEnded(_ targetID: String) async

    /// A counted use of a shared transport (`.service`, `.transfer`, `.screen`). The transport stays open while a
    /// lease is held and closes after the role's idle time once the last one is released (PW-D2). A tab's role is
    /// ensured as usual and its lease's release does nothing.
    func lease(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> LeaseOutcome
}

public extension ConnectionEnsurer {
    /// Ensurers without leases (fakes, adapters) hand out the ensured connection; releasing it does nothing.
    func lease(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> LeaseOutcome {
        switch await ensureConnected(target, intent: intent, entry: entry) {
        case .connected(let ensured):
            return .leased(ServiceLease(role: target.role, ensured: ensured, release: {}))
        case let other:
            return .unavailable(other)
        }
    }
}
