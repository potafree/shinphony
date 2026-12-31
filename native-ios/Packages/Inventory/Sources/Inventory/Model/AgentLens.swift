import Foundation
import ShinModels
import ShinL10n

public enum AgentSection: Sendable, Equatable, CaseIterable {
    case needsYou, failed, done, working, quiet
}

public struct AgentEntry: Equatable, Sendable {
    public var conversation: AgentConversation
    public var hostId: String
    public var hostName: String
    public var helpers: [AgentEntry]
    public var asOf: Date?
    public var projectedTitle: String?

    public init(conversation: AgentConversation, hostId: String, hostName: String, helpers: [AgentEntry] = [], asOf: Date? = nil, projectedTitle: String? = nil) {
        self.conversation = conversation
        self.hostId = hostId
        self.hostName = hostName
        self.helpers = helpers
        self.asOf = asOf
        self.projectedTitle = projectedTitle
    }

    public var id: String { conversation.id }
    public var hasHelpers: Bool { !helpers.isEmpty }

    /// A row with no route is titled with its agent, never the computer (the second line names the computer;
    /// NR-99c round 2).
    public var title: String {
        conversation.titleIsHost ? (agentDisplayName(conversation.agent) ?? L10n.Inventory.agent) : projectedTitle ?? conversation.title
    }

    /// The row's note: the question or the notification's line. A row with no route says it too; the tap still
    /// opens the computer's session list.
    public var line: String? {
        guard let message = conversation.message, !message.isEmpty else { return nil }
        return message
    }

    public func copyWith(helpers: [AgentEntry]? = nil) -> AgentEntry {
        AgentEntry(conversation: conversation, hostId: hostId, hostName: hostName, helpers: helpers ?? self.helpers, asOf: asOf, projectedTitle: projectedTitle)
    }
}

public struct AgentSectionView: Equatable, Sendable {
    public var section: AgentSection
    public var title: String
    public var entries: [AgentEntry]

    public init(section: AgentSection, title: String, entries: [AgentEntry]) {
        self.section = section
        self.title = title
        self.entries = entries
    }
}

public func agentEntryUnread(_ entry: AgentEntry, lastSeen: [String: Date]) -> Bool {
    let conversation = entry.conversation
    if conversation.stateSource == .none { return false }
    switch conversation.state {
    case .question, .approval, .done, .failed:
        break
    default:
        return false
    }
    guard let seen = lastSeen[entry.id] else { return true }
    guard let since = conversation.since else { return false }
    return since > seen
}

public func agentSectionOf(_ entry: AgentEntry, unread: Bool) -> AgentSection {
    let conversation = entry.conversation
    if !conversation.coarse {
        if conversation.needsYou { return .needsYou }
        if conversation.state == .failed { return .failed }
        if conversation.state == .done { return unread ? .done : .quiet }
    } else if conversation.isHerdr {
        if conversation.needsYou { return .needsYou }
        if conversation.state == .failed { return .failed }
        if conversation.state == .done && unread { return .done }
    }
    if conversation.state == .working { return .working }
    return .quiet
}

public func agentSectionTitle(_ section: AgentSection, count: Int) -> String {
    switch section {
    case .needsYou: return L10n.Inventory.needsYou
    case .failed: return L10n.Inventory.failed
    case .done: return L10n.Inventory.done
    case .working: return L10n.Inventory.working
    case .quiet: return L10n.Inventory.sectionQuiet(count)
    }
}

func agentEntryComesFirst(_ a: AgentEntry, _ b: AgentEntry) -> Bool {
    let at = a.conversation.since ?? Date(timeIntervalSince1970: 0)
    let bt = b.conversation.since ?? Date(timeIntervalSince1970: 0)
    if at != bt { return at > bt }
    let byTitle = a.conversation.title.lowercased().compare(b.conversation.title.lowercased())
    if byTitle != .orderedSame { return byTitle == .orderedAscending }
    return a.id < b.id
}

func sortedAgentEntries(_ entries: [AgentEntry]) -> [AgentEntry] {
    entries.sorted(by: agentEntryComesFirst)
}

public func buildAgentSections(
    _ entries: [AgentEntry],
    lastSeen: [String: Date] = [:],
    isUnread: ((AgentEntry) -> Bool)? = nil
) -> [AgentSectionView] {
    let unreadOf: (AgentEntry) -> Bool = isUnread ?? { agentEntryUnread($0, lastSeen: lastSeen) }
    var top: [AgentEntry] = []
    var helpersByParent: [String: [AgentEntry]] = [:]
    let ids = Set(entries.map(\.id))
    for entry in entries {
        let parent = entry.conversation.parent
        if let parent, parent != entry.id, ids.contains(parent) {
            helpersByParent[parent, default: []].append(entry)
            continue
        }
        top.append(entry)
    }
    let folded = top.map { entry in
        entry.copyWith(helpers: sortedAgentEntries(helpersByParent[entry.id] ?? []))
    }
    var sections: [AgentSectionView] = []
    for section in AgentSection.allCases {
        let rows = sortedAgentEntries(folded.filter { agentSectionOf($0, unread: unreadOf($0)) == section })
        if rows.isEmpty { continue }
        sections.append(AgentSectionView(section: section, title: agentSectionTitle(section, count: rows.count), entries: rows))
    }
    return sections
}

public func filterAgentEntries(
    _ entries: [AgentEntry],
    query: String = "",
    hostIds: Set<String> = []
) -> [AgentEntry] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    func hit(_ conversation: AgentConversation) -> Bool {
        conversation.title.lowercased().contains(needle)
            || SessionDisplayTitle.matchesHarness(conversation.agent, query: needle)
            || (conversation.agent ?? "").lowercased().contains(needle)
            || (conversation.folderName ?? "").lowercased().contains(needle)
            || (conversation.message ?? "").lowercased().contains(needle)
    }
    func hitEntry(_ entry: AgentEntry) -> Bool {
        hit(entry.conversation)
            || entry.title.lowercased().contains(needle)
            || (entry.line ?? "").lowercased().contains(needle)
    }
    return entries.compactMap { entry in
        if !hostIds.isEmpty && !hostIds.contains(entry.hostId) { return nil }
        if needle.isEmpty {
            return entry
        }
        if hitEntry(entry) {
            return entry.helpers.isEmpty ? entry : entry.copyWith(helpers: entry.helpers.filter { hit($0.conversation) })
        }
        if entry.helpers.contains(where: { hit($0.conversation) }) {
            return entry.copyWith(helpers: entry.helpers.filter { hit($0.conversation) })
        }
        return nil
    }
}

public struct AgentRowGroup: Equatable, Sendable {
    public var id: String
    public var hostId: String
    public var hostName: String
    public var project: String
    public var entries: [AgentEntry]
    public var entryCount: Int?

    public init(id: String, hostId: String, hostName: String, project: String, entries: [AgentEntry], entryCount: Int? = nil) {
        self.id = id
        self.hostId = hostId
        self.hostName = hostName
        self.project = project
        self.entries = entries
        self.entryCount = entryCount
    }

    public var count: Int { entryCount ?? entries.count }
    public var label: String { "\(hostName) · \(project)" }
}

public struct AgentQuietView: Equatable, Sendable {
    public var count: Int
    public var groups: [AgentRowGroup]
    public var olderGroups: [AgentRowGroup]

    public init(count: Int, groups: [AgentRowGroup], olderGroups: [AgentRowGroup]) {
        self.count = count
        self.groups = groups
        self.olderGroups = olderGroups
    }

    public var olderCount: Int {
        olderGroups.reduce(0) { $0 + $1.count }
    }
}

public struct AgentLensView: Equatable, Sendable {
    public var sections: [AgentSectionView]
    public var quiet: AgentQuietView?
    public var shellGroups: [AgentRowGroup]
    public var shellCount: Int

    public init(sections: [AgentSectionView], quiet: AgentQuietView?, shellGroups: [AgentRowGroup], shellCount: Int) {
        self.sections = sections
        self.quiet = quiet
        self.shellGroups = shellGroups
        self.shellCount = shellCount
    }

    public var isEmpty: Bool { sections.isEmpty && quiet == nil && shellGroups.isEmpty }
}

public let agentQuietOlderAfter: TimeInterval = 24 * 60 * 60

public func buildAgentLensView(
    _ entries: [AgentEntry],
    lastSeen: [String: Date] = [:],
    now: Date? = nil,
    isUnread: ((AgentEntry) -> Bool)? = nil
) -> AgentLensView {
    let sections = buildAgentSections(entries, lastSeen: lastSeen, isUnread: isUnread)
    var agentSections: [AgentSectionView] = []
    var shellRows: [AgentEntry] = []
    var shellCounts: [String: Int] = [:]
    for section in sections where section.section != .quiet {
        var rows: [AgentEntry] = []
        for entry in section.entries {
            if entry.conversation.isShell {
                collectShell(entry, into: &shellRows, counts: &shellCounts)
            } else {
                rows.append(entry)
            }
        }
        if !rows.isEmpty {
            agentSections.append(AgentSectionView(section: section.section, title: agentSectionTitle(section.section, count: rows.count), entries: rows))
        }
    }
    var quietRows: [AgentEntry] = []
    for section in sections where section.section == .quiet {
        for entry in section.entries {
            if entry.conversation.isShell {
                collectShell(entry, into: &shellRows, counts: &shellCounts)
            } else {
                quietRows.append(entry)
            }
        }
    }
    let cutoff = (now ?? Date()).addingTimeInterval(-agentQuietOlderAfter)
    var older: [AgentEntry] = []
    var recent: [AgentEntry] = []
    for entry in quietRows {
        if let since = entry.conversation.since, since < cutoff {
            older.append(entry)
        } else {
            recent.append(entry)
        }
    }
    let shellGroups = rowGroups(shellRows, counts: shellCounts)
    let shellCount = shellCounts.values.reduce(0, +)
    return AgentLensView(
        sections: agentSections,
        quiet: quietRows.isEmpty ? nil : AgentQuietView(count: recent.count, groups: rowGroups(recent), olderGroups: rowGroups(older)),
        shellGroups: shellGroups,
        shellCount: shellCount
    )
}

private func collectShell(_ entry: AgentEntry, into rows: inout [AgentEntry], counts: inout [String: Int]) {
    let id = "\(entry.hostId)|\(projectLabel(entry))"
    counts[id, default: 0] += 1
    rows.append(entry)
    rows.append(contentsOf: entry.helpers)
}

private func projectLabel(_ entry: AgentEntry) -> String {
    entry.conversation.folderName ?? entry.conversation.group?.name ?? L10n.Inventory.other
}

private func newest(_ entries: [AgentEntry]) -> TimeInterval {
    entries.map { $0.conversation.since?.timeIntervalSince1970 ?? 0 }.max() ?? 0
}

private func rowGroups(_ rows: [AgentEntry], counts: [String: Int]? = nil) -> [AgentRowGroup] {
    var byId: [String: [AgentEntry]] = [:]
    var hosts: [String: AgentEntry] = [:]
    var projects: [String: String] = [:]
    var order: [String] = []
    for entry in rows {
        let project = projectLabel(entry)
        let id = "\(entry.hostId)|\(project)"
        if byId[id] == nil { order.append(id) }
        if hosts[id] == nil { hosts[id] = entry }
        projects[id] = project
        byId[id, default: []].append(entry)
    }
    var groups = order.map { id in
        AgentRowGroup(
            id: id, hostId: hosts[id]!.hostId, hostName: hosts[id]!.hostName,
            project: projects[id]!, entries: byId[id]!, entryCount: counts?[id]
        )
    }
    groups.sort {
        let aTime = newest($0.entries)
        let bTime = newest($1.entries)
        if aTime != bTime { return aTime > bTime }
        return $0.label < $1.label
    }
    return groups
}

public enum AgentHostNoteState: Sendable, Equatable {
    case waiting, notSeenRecently, updating
}

public struct AgentHostInfo: Equatable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct AgentHostNote: Equatable, Sendable {
    public var hostId: String
    public var hostName: String
    public var state: AgentHostNoteState
    public var lastSeen: Date?
    public var hookOutdated: Bool

    public init(hostId: String, hostName: String, state: AgentHostNoteState, lastSeen: Date? = nil, hookOutdated: Bool = false) {
        self.hostId = hostId
        self.hostName = hostName
        self.state = state
        self.lastSeen = lastSeen
        self.hookOutdated = hookOutdated
    }

    public var text: String {
        switch state {
        case .notSeenRecently: return L10n.Inventory.notSeenRecently
        case .updating: return L10n.Inventory.updatingHook
        case .waiting:
            return hookOutdated
                ? L10n.Inventory.hookOutdated
                : L10n.Inventory.waitingFirstReport
        }
    }

    public var isProgress: Bool { state == .updating }
}

public func buildAgentHostNotes(
    entries: [AgentEntry],
    hosts: [AgentHostInfo],
    store: AgentInventoryStore,
    now: Date? = nil,
    outdatedHooks: Set<String> = [],
    updatingHooks: Set<String> = []
) -> [AgentHostNote] {
    var notes: [AgentHostNote] = []
    for host in hosts {
        if updatingHooks.contains(host.id) {
            notes.append(AgentHostNote(hostId: host.id, hostName: host.name, state: .updating))
            continue
        }
        if !store.isPrivate(host.id) { continue }
        let view = store.viewFor(host.id, now: now)
        if view.notSeenRecently {
            notes.append(AgentHostNote(hostId: host.id, hostName: host.name, state: .notSeenRecently, lastSeen: store.remoteReceivedAt(host.id)))
            continue
        }
        if view.hasSnapshot { continue }
        if entries.contains(where: { $0.hostId == host.id }) { continue }
        notes.append(AgentHostNote(hostId: host.id, hostName: host.name, state: .waiting, hookOutdated: outdatedHooks.contains(host.id)))
    }
    return notes
}
