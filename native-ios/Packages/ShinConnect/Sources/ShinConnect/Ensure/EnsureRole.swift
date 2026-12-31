import Foundation

/// What a pooled transport is for (PW-D2, #979). The role replaces the old string prefixes of ensure ids: the pool
/// reads it to decide sharing, leases, idle closes and liveness, and nobody parses an id to learn it.
public enum EnsureRole: Sendable, Hashable {
    /// One terminal tab's own transport (M8: keystrokes never queue behind another tab's traffic).
    case interactive(sessionID: String)
    /// The computer's shared control-plane transport: Home reads, the tree, helpers, Git, Host Monitor, hc history.
    /// Ref-counted leases, a channel budget, and an idle close.
    case service(serverID: String)
    /// The computer's bulk SFTP transport (D6), apart from `.service` so a 16 MiB read or write never holds a
    /// control read behind it.
    case transfer(serverID: String)
    /// Remote Screen's video transport; its lease ends with the screen session.
    case screen(serverID: String)

    public var transportClass: TransportClass {
        switch self {
        case .interactive: .interactive
        case .service: .service
        case .transfer: .transfer
        case .screen: .screen
        }
    }

    /// The saved computer of a shared transport; nil for a tab, whose server the session registry knows.
    public var serverID: String? {
        switch self {
        case .interactive: nil
        case .service(let id), .transfer(let id), .screen(let id): id
        }
    }

    /// The pool's name for the role's first transport. A tab keeps its session's ensure id as it was; a shared
    /// role gets a name no session id can take (session ids never contain the unit separator).
    public var poolKey: String {
        switch self {
        case .interactive(let sessionID): sessionID
        case .service(let id): Self.key(.service, id)
        case .transfer(let id): Self.key(.transfer, id)
        case .screen(let id): Self.key(.screen, id)
        }
    }

    /// The role a pool key names, for the pool's own published maps (`retryUpdates`, `liveUpdates`). A key the pool did
    /// not make from a shared role is a tab.
    public init(poolKey: String) {
        let parts = poolKey.split(separator: Self.separator, omittingEmptySubsequences: false)
        if parts.count >= 3, parts[0].isEmpty, let kind = TransportClass(rawValue: String(parts[1])) {
            let id = String(parts[2])
            switch kind {
            case .service: self = .service(serverID: id)
            case .transfer: self = .transfer(serverID: id)
            case .screen: self = .screen(serverID: id)
            case .interactive: self = .interactive(sessionID: poolKey)
            }
        } else {
            self = .interactive(sessionID: poolKey)
        }
    }

    static let separator: Character = "\u{1F}"

    private static func key(_ kind: TransportClass, _ id: String) -> String {
        "\(separator)\(kind.rawValue)\(separator)\(id)"
    }

    /// The key of the `slot`-th transport of a shared role (slot 1 is `poolKey`); a full channel budget opens the next.
    func key(slot: Int) -> String {
        slot <= 1 ? poolKey : "\(poolKey)\(Self.separator)\(slot)"
    }

    /// Shared roles take leases and close when idle; a tab's transport lives with its session.
    var isShared: Bool { transportClass != .interactive }
}

/// The liveness and lease class of a transport.
public enum TransportClass: String, Sendable, Hashable, CaseIterable {
    case interactive
    case service
    case transfer
    case screen
}
