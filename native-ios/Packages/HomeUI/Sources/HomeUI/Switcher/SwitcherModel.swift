import Foundation
import ShinModels
import ShinL10n

public struct SwitcherSession: Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var hostName: String
    public var serverID: String
    public var parentSessionID: String?
    public var ancestry: [String]
    public var address: String?
    public var disambiguator: String?
    public var depth: Int = 0
    public var isConnected: Bool
    public var isCurrent: Bool
    /// The agent running in the session (for its mark); nil = a plain terminal.
    public var agent: String?
    /// The status word beside the dot ("Working", "Needs you", …); nil falls back to the connection word.
    public var statusWord: String?
    public var tone: HomeStatusTone
    public var timeText: String?
    public var needsYou: Bool
    /// When the session was last in front (Recent order).
    public var focusedAt: Date?

    public init(id: String, name: String, hostName: String, isConnected: Bool = true, isCurrent: Bool = false,
                agent: String? = nil, statusWord: String? = nil, tone: HomeStatusTone? = nil, timeText: String? = nil,
                needsYou: Bool = false, focusedAt: Date? = nil, serverID: String? = nil,
                parentSessionID: String? = nil, ancestry: [String] = [], address: String? = nil, disambiguator: String? = nil) {
        self.id = id
        self.name = name
        self.hostName = hostName
        self.serverID = serverID ?? hostName
        self.parentSessionID = parentSessionID
        self.ancestry = ancestry
        self.address = address
        self.disambiguator = disambiguator
        self.isConnected = isConnected
        self.isCurrent = isCurrent
        self.agent = agent
        self.statusWord = statusWord
        self.tone = tone ?? (needsYou ? .warning : isConnected ? .success : .idle)
        self.timeText = timeText
        self.needsYou = needsYou
        self.focusedAt = focusedAt
    }
}

/// R3b (#687): the switcher's sections — Recent (DESIGN RECENT rules), then one per computer.
public enum SwitcherSectionKind: Equatable, Hashable, Sendable {
    case recent
    case computer(String)
}

public struct SwitcherSection: Equatable, Sendable {
    public var kind: SwitcherSectionKind
    public var rows: [SwitcherSession]

    public var title: String {
        switch kind {
        case .recent: return L10n.Home.recent
        case let .computer(id): return rows.first?.hostName ?? id
        }
    }
}

public let switcherRecentLimit = 4
public let switcherRecentMinimumTabs = 3

/// Recent: every open tab on every computer except the current one, needs you → connected → the rest, each by last
/// focus; at most 4; hidden with fewer than 3 open tabs and while searching. Then one section per computer (in the
/// order the computers first appear), the current session included.
public func switcherSections(_ sessions: [SwitcherSession], query: String) -> [SwitcherSection] {
    var sections: [SwitcherSection] = []
    let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    if !searching && sessions.count >= switcherRecentMinimumTabs {
        let recent = switcherRecent(sessions)
        if !recent.isEmpty { sections.append(SwitcherSection(kind: .recent, rows: recent)) }
    }
    var order: [String] = []
    var groups: [String: [SwitcherSession]] = [:]
    for session in filterSwitcherSessions(sessions, query: query) {
        if groups[session.serverID] == nil { order.append(session.serverID) }
        groups[session.serverID, default: []].append(session)
    }
    sections += order.map { id in
        let rows = groups[id] ?? []
        return SwitcherSection(kind: .computer(id), rows: searching ? rows : nestedSwitcherRows(rows))
    }
    return sections
}

/// A missing parent leaves the helper visible at the computer's top level.
private func nestedSwitcherRows(_ rows: [SwitcherSession]) -> [SwitcherSession] {
    let parentIDs = Set(rows.filter { $0.parentSessionID == nil }.map(\.id))
    var children: [String: [SwitcherSession]] = [:]
    var roots: [SwitcherSession] = []
    for var row in rows {
        row.depth = 0
        if let parent = row.parentSessionID, parentIDs.contains(parent), parent != row.id {
            row.depth = 1
            children[parent, default: []].append(row)
        } else {
            roots.append(row)
        }
    }
    return roots.flatMap { [$0] + (children[$0.id] ?? []) }
}

func switcherRecent(_ sessions: [SwitcherSession]) -> [SwitcherSession] {
    func rank(_ session: SwitcherSession) -> Int { session.needsYou ? 0 : session.isConnected ? 1 : 2 }
    let candidates = sessions.enumerated().filter { !$0.element.isCurrent }
    let sorted = candidates.sorted { lhs, rhs in
        let (l, r) = (lhs.element, rhs.element)
        if rank(l) != rank(r) { return rank(l) < rank(r) }
        let lt = l.focusedAt ?? .distantPast, rt = r.focusedAt ?? .distantPast
        if lt != rt { return lt > rt }
        return lhs.offset < rhs.offset
    }
    return Array(sorted.prefix(switcherRecentLimit).map(\.element))
}

/// Recent rows name their computer only when more than one computer has open tabs.
public func switcherShowsHostChip(_ sessions: [SwitcherSession]) -> Bool {
    Set(sessions.map(\.serverID)).count > 1
}

/// The row's second line after the dot: status word · time [· computer].
public func switcherDetailText(_ session: SwitcherSession, hostChip: Bool) -> String {
    let word = session.statusWord ?? (session.isConnected ? L10n.Home.connected : L10n.Home.offline)
    var parts = [word]
    if let qualifier = session.disambiguator, qualifier != session.hostName || !hostChip { parts.append(qualifier) }
    if let time = session.timeText, !time.isEmpty { parts.append(time) }
    if hostChip, !session.hostName.isEmpty { parts.append(session.hostName) }
    return parts.joined(separator: " · ")
}

public var switcherEmptyText: String { L10n.Home.noMatches }
public var switcherNoSessionsText: String { L10n.Home.noOpenSessions }

public func filterSwitcherSessions(_ sessions: [SwitcherSession], query: String) -> [SwitcherSession] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !needle.isEmpty else { return sessions }
    return sessions.filter {
        $0.name.lowercased().contains(needle) || $0.hostName.lowercased().contains(needle) ||
            $0.ancestry.contains { $0.lowercased().contains(needle) } ||
            ($0.address?.lowercased().contains(needle) ?? false) ||
            SessionDisplayTitle.matchesHarness($0.agent, query: needle)
    }
}

public func switcherOrderedSessions(_ sessions: [SwitcherSession], previousID: String?) -> [SwitcherSession] {
    let candidates = sessions.filter { !$0.isCurrent }
    let previous = previousID.flatMap { id in candidates.first { $0.id == id } }
    let rest = candidates.filter { $0.id != previous?.id }
    let connected = rest.filter(\.isConnected)
    let offline = rest.filter { !$0.isConnected }
    if let previous {
        return [previous] + connected + offline
    }
    return connected + offline
}

public struct PreviousSessionTracker: Equatable, Sendable {
    public private(set) var currentID: String?
    public private(set) var previousID: String?

    public init(currentID: String? = nil, previousID: String? = nil) {
        self.currentID = currentID
        self.previousID = previousID
    }

    public mutating func switchTo(_ id: String) {
        guard id != currentID else { return }
        previousID = currentID
        currentID = id
    }

    @discardableResult
    public mutating func goToPrevious() -> String? {
        guard let previousID else { return nil }
        switchTo(previousID)
        return currentID
    }

    public func resolvePrevious(in sessions: [SwitcherSession]) -> SwitcherSession? {
        guard let previousID else { return nil }
        return sessions.first { $0.id == previousID }
    }
}

public enum SwitcherPresentationKind: String, Sendable, Equatable, CaseIterable {
    case sheet
    case rightColumn

    public init(horizontalSizeClassRegular: Bool) {
        self = horizontalSizeClassRegular ? .rightColumn : .sheet
    }
}

public struct SwitcherKeyCommandSpec: Equatable, Sendable {
    public var input: String
    public var requiresCommand: Bool
    public var title: String

    public init(input: String, requiresCommand: Bool, title: String) {
        self.input = input
        self.requiresCommand = requiresCommand
        self.title = title
    }
}

public var switcherKeyCommandSpecs: [SwitcherKeyCommandSpec] {
    [
        SwitcherKeyCommandSpec(input: "k", requiresCommand: true, title: L10n.Home.cmdOpenSwitcher),
        SwitcherKeyCommandSpec(input: "[", requiresCommand: true, title: L10n.Home.cmdPreviousSession),
        SwitcherKeyCommandSpec(input: "\u{F700}", requiresCommand: false, title: L10n.Home.cmdSelectPrevious),
        SwitcherKeyCommandSpec(input: "\u{F701}", requiresCommand: false, title: L10n.Home.cmdSelectNext),
        SwitcherKeyCommandSpec(input: "\r", requiresCommand: false, title: L10n.Home.cmdOpenSelected)
    ]
}

public protocol SessionRenaming: AnyObject {
    func renameSession(id: String, to name: String)
}

#if canImport(UIKit)
import ShinDesign

#endif
