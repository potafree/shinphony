import Foundation

/// A Home pin's target, scoped to one saved computer (Phase 2, #835).
///
/// The identity is the full `RemoteSessionTarget.identity` of the pinned target. It is stored as two structured
/// fields — never as one string split on `/` — so a socket path or a name that contains `/` can never be misread as
/// a server boundary. The canonical string matches `HomeSnapshotKey`'s `target:<serverID>/<identity>`.
public struct HomeTargetKey: Equatable, Hashable, Sendable, Codable {
    public var serverID: String
    public var identity: String

    public init(serverID: String, identity: String) {
        self.serverID = serverID
        self.identity = identity
    }

    public static let prefix = "target:"

    /// `target:<serverID>/<identity>`, the same shape `HomeSnapshotKey` resolves.
    public var canonical: String { "\(Self.prefix)\(serverID)/\(identity)" }
}

/// Who holds a pin's membership (architecture doc §4): the host (herdr / `hc`) or this device only (tmux / Rex).
public enum HomePinSource: String, Equatable, Hashable, Sendable, Codable {
    /// herdr / `hc`: authoritative on the host through `labels.herdr.pinned`, synced across devices via the host.
    case hostHC
    /// tmux session or Rex block: a local bookmark, zero remote writes.
    case local

    public var subtitle: String {
        switch self {
        case .hostHC: return "Synced with the host via herdr"
        case .local: return "On this device only"
        }
    }
}

/// How a pin stands against the latest discovery (architecture doc §5, failure paths).
public enum HomePinAvailability: String, Equatable, Hashable, Sendable, Codable {
    /// A matching live target was found.
    case live
    /// The read did not confirm the target (partial/failed discovery), so the last confirmed row is kept.
    case offline
    /// The host explicitly reported the target gone; the row is kept until the person removes it.
    case gone
}

/// One stored Home pin (architecture doc §5, ShinModels): ordered by `rank`, with the title last shown.
public struct HomePinRecord: Equatable, Hashable, Sendable, Codable {
    public var key: HomeTargetKey
    public var source: HomePinSource
    /// Position in the person's list; new pins append to the end (the highest rank + 1).
    public var rank: Int
    public var shortTitle: String
    public var lastConfirmedAt: Date?

    public init(
        key: HomeTargetKey, source: HomePinSource, rank: Int, shortTitle: String,
        lastConfirmedAt: Date? = nil
    ) {
        self.key = key
        self.source = source
        self.rank = rank
        self.shortTitle = shortTitle
        self.lastConfirmedAt = lastConfirmedAt
    }

    public var canonical: String { key.canonical }
}

/// The read-only pin state the app injects into a Home row (architecture doc §5): the target key, who owns the pin,
/// whether it is pinned, and how the latest read sees it.
public struct HomePinState: Equatable, Hashable, Sendable, Codable {
    public var key: HomeTargetKey
    public var source: HomePinSource
    public var isPinned: Bool
    public var availability: HomePinAvailability

    public init(key: HomeTargetKey, source: HomePinSource, isPinned: Bool, availability: HomePinAvailability = .live) {
        self.key = key
        self.source = source
        self.isPinned = isPinned
        self.availability = availability
    }
}

extension RemoteSessionTarget {
    /// Whether this target can carry a Home pin. `hc` needs a full identity; tmux needs the server PID, session id
    /// and creation time (3 windows in one session = 1 session pin); Rex needs a full block identity. Plain SSH
    /// (`target == nil`) and Zellij / Screen / Byobu (`legacyIdentity`) are not eligible, so a name alone never
    /// becomes a persistent bookmark.
    public var isHomePinEligible: Bool {
        switch manager {
        case .hc:
            return hasHcIdentity
        case .tmux:
            return serverPid != nil && sessionId != nil && sessionCreated != nil
        case .rex:
            return hasRexIdentity
        default:
            return false
        }
    }

    /// The owner of a pin for this target, or nil when the target is not eligible.
    public var homePinSource: HomePinSource? {
        guard isHomePinEligible else { return nil }
        return manager == .hc ? .hostHC : .local
    }

    /// The stable key this target would be pinned under, for a saved computer.
    public func homePinKey(serverID: String) -> HomeTargetKey {
        HomeTargetKey(serverID: serverID, identity: identity)
    }
}
