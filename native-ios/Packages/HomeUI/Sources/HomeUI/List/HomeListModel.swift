import Foundation
import Inventory
import ShinDesign
import ShinL10n
import ShinHcFormat
import ShinModels

/// One session's identity on one computer (#835). Two hosts can share a raw tmux / `hc` identity, so dedupe and
/// claim sets key on `(serverId, id)`: pinning an identity on `s1` never badges or claims `s2`'s same id.
struct ScopedSessionKey: Hashable, Sendable {
    var serverId: String
    var id: String
}

public func homeRelativeTime(_ time: Date?, now: Date) -> String {
    guard let time else { return "" }
    let delta = now.timeIntervalSince(time)
    if delta < 60 { return L10n.Home.relativeNow }
    let minutes = Int(delta / 60)
    if minutes < 60 { return L10n.Home.relativeMinutes(minutes) }
    let hours = Int(delta / 3600)
    if hours < 24 { return L10n.Home.relativeHours(hours) }
    let days = Int(delta / 86400)
    if days < 7 { return L10n.Home.relativeDays(days) }
    if days < 365 { return L10n.Home.relativeWeeks(days / 7) }
    return L10n.Home.relativeYears(days / 365)
}

public func homeAsOfLabel(_ asOf: Date?, now: Date) -> String? {
    guard let asOf, now.timeIntervalSince(asOf) >= 60 else { return nil }
    return L10n.Home.asOf(homeRelativeTime(asOf, now: now))
}

public func homeHostNoteLine(_ note: AgentHostNote, now: Date) -> String {
    if note.state != .notSeenRecently { return note.text }
    guard let seen = note.lastSeen else { return L10n.Home.noReportYet(note.text) }
    let age = homeRelativeTime(seen, now: now)
    return age == L10n.Home.relativeNow ? L10n.Home.lastSeenJustNow(note.text) : L10n.Home.lastSeenAgo(note.text, age)
}

public struct HomeHostNoteRowData: Equatable, Hashable, Sendable {
    public var hostId: String
    public var hostName: String
    public var line: String
    public var spokenLabel: String
    public var canOpen: Bool

    public init(hostId: String, hostName: String, line: String, spokenLabel: String, canOpen: Bool) {
        self.hostId = hostId
        self.hostName = hostName
        self.line = line
        self.spokenLabel = spokenLabel
        self.canOpen = canOpen
    }
}

public func homeHostNoteRowData(note: AgentHostNote, now: Date, canOpen: Bool) -> HomeHostNoteRowData {
    let line = homeHostNoteLine(note, now: now)
    let spoken = [note.hostName, line.lowercased(), canOpen ? "open" : nil].compactMap { $0 }.joined(separator: ", ")
    return HomeHostNoteRowData(hostId: note.hostId, hostName: note.hostName, line: line, spokenLabel: spoken, canOpen: canOpen)
}

public struct HomeAgentRowData: Equatable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var markName: String?
    public var monogram: String?
    public var stateWord: String
    public var timeText: String
    public var folderName: String?
    public var hostName: String
    public var messageLine: String?
    public var asOfText: String?
    public var unread: Bool
    public var selected: Bool
    public var inTab: Bool
    public var detail: String?
    public var helperCount: Int
    public var spokenLabel: String
    public var hostId: String?

    public var showsUnreadDot: Bool { unread }
    public var titleSemibold: Bool { unread || selected }

    public var secondLine: String {
        var parts: [String] = []
        if !stateWord.isEmpty { parts.append(stateWord) }
        if let folderName, !folderName.isEmpty { parts.append(folderName) }
        parts.append(hostName)
        if let asOfText { parts.append(asOfText) }
        if let detail, !detail.isEmpty { parts.append(detail) }
        return parts.joined(separator: " · ")
    }

    public init(id: String, title: String, markName: String?, monogram: String?, stateWord: String, timeText: String,
                folderName: String?, hostName: String, messageLine: String?, asOfText: String?, unread: Bool,
                selected: Bool, inTab: Bool, detail: String?, helperCount: Int, spokenLabel: String,
                hostId: String? = nil) {
        self.id = id
        self.title = title
        self.markName = markName
        self.monogram = monogram
        self.stateWord = stateWord
        self.timeText = timeText
        self.folderName = folderName
        self.hostName = hostName
        self.messageLine = messageLine
        self.asOfText = asOfText
        self.unread = unread
        self.selected = selected
        self.inTab = inTab
        self.detail = detail
        self.helperCount = helperCount
        self.spokenLabel = spokenLabel
        self.hostId = hostId
    }
}

public func homeAgentRowData(
    entry: AgentEntry, unread: Bool, now: Date, compact: Bool = false, grouped: Bool = false,
    showAsOf: Bool = true, selected: Bool = false, inTab: Bool = false, detail: String? = nil
) -> HomeAgentRowData {
    let conversation = entry.conversation
    // The kind (Approval / Question / Failed): rows that need the person sit under the Needs you header.
    let word = agentKindWord(conversation.state, source: conversation.stateSource, mux: conversation.mux)
    let time = conversation.stateSource == .none ? "" : homeRelativeTime(conversation.since, now: now)
    let line = entry.line.map(homeHcDisplayText)
    let showMessage = !compact && line != nil && !(line?.isEmpty ?? true) && (conversation.needsYou || conversation.titleIsHost)
    let asOf = showAsOf ? homeAsOfLabel(entry.asOf, now: now) : nil
    let mark = ShinAgentMarkInfo.known(conversation.agent)
    let folder = grouped ? nil : conversation.folderName
    let spokenParts: [String?] = [
        entry.title,
        SessionDisplayTitle.secondaryHarness(mark?.name, beside: entry.title),
        word.isEmpty ? nil : word.lowercased(),
        time.isEmpty ? nil : time,
        showMessage ? line : nil,
        entry.hostName,
        asOf,
        unread ? L10n.Home.unread : nil,
        inTab ? L10n.Inventory.inTab : nil
    ]
    return HomeAgentRowData(
        id: entry.id, title: entry.title, markName: mark?.name, monogram: mark?.monogram,
        stateWord: word, timeText: time, folderName: folder, hostName: entry.hostName,
        messageLine: showMessage ? line : nil, asOfText: asOf, unread: unread,
        selected: selected, inTab: inTab, detail: detail, helperCount: entry.helpers.count,
        spokenLabel: spokenParts.compactMap { $0 }.joined(separator: ", "),
        hostId: entry.hostId
    )
}

public struct HomeTreeRowData: Equatable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var timeText: String
    public var activityLabel: String
    public var tone: HomeStatusTone
    public var message: String?
    public var markName: String?
    public var monogram: String?
    public var hostName: String
    public var contextLabel: String?
    public var showsHostName: Bool
    public var unread: Bool
    public var isFinished: Bool
    public var serverId: String?
    public var hcAddress: String?
    public var hcPinned: Bool?
    public var inTab: Bool
    public var isCurrent: Bool
    public var helperCount: Int
    public var isConnecting: Bool
    public var spokenLabel: String

    public var statusWord: String {
        if isConnecting { return HomeComputerHeaderData.connectingWord }
        if !activityLabel.isEmpty { return activityLabel }
        return inTab ? L10n.Home.statusOpen : L10n.Home.statusIdle
    }

    public var statusLine: String {
        var parts: [String] = [statusWord]
        if let contextLabel, !contextLabel.isEmpty { parts.append(contextLabel) }
        if showsHostName, !hostName.isEmpty { parts.append(hostName) }
        return parts.joined(separator: " · ")
    }

    public init(id: String, title: String, timeText: String, activityLabel: String,
                tone: HomeStatusTone = .idle, message: String?,
                markName: String?, monogram: String?, hostName: String,
                contextLabel: String? = nil, showsHostName: Bool = false,
                unread: Bool = false, isFinished: Bool = false,
                serverId: String? = nil, hcAddress: String? = nil, hcPinned: Bool? = nil,
                inTab: Bool, isCurrent: Bool,
                helperCount: Int, isConnecting: Bool = false, spokenLabel: String) {
        self.id = id
        self.title = title
        self.timeText = timeText
        self.activityLabel = activityLabel
        self.tone = tone
        self.message = message
        self.markName = markName
        self.monogram = monogram
        self.hostName = hostName
        self.contextLabel = contextLabel
        self.showsHostName = showsHostName
        self.unread = unread
        self.isFinished = isFinished
        self.serverId = serverId
        self.hcAddress = hcAddress
        self.hcPinned = hcPinned
        self.inTab = inTab
        self.isCurrent = isCurrent
        self.helperCount = helperCount
        self.isConnecting = isConnecting
        self.spokenLabel = spokenLabel
    }
}

public func homeTreeRowData(
    _ conversation: TreeConversation,
    hostName: String,
    now: Date,
    serverId: String? = nil,
    showsHostName: Bool = false,
    contextLabel: String? = nil
) -> HomeTreeRowData {
    let time = homeRelativeTime(conversation.updatedAt, now: now)
    let mark = ShinAgentMarkInfo.known(conversation.agent)
    let label = conversation.statusLabel
    let spokenStatus = conversation.isConnecting ? HomeComputerHeaderData.connectingWord : label
    let tone = HomeStatusTone.forConversation(conversation)
    let unread = conversation.isUnread
    let isHc = conversation.target?.manager == .hc
    let hcAddress = isHc ? conversation.target?.name : nil
    let hcPinned: Bool? = isHc ? (conversation.target?.hcPinned ?? false) : nil
    let context = [conversation.displayQualifier, contextLabel].compactMap { $0 }.filter { !$0.isEmpty }
    let visibleContext = context.isEmpty ? nil : context.joined(separator: " · ")
    let spokenParts: [String?] = [
        conversation.title,
        SessionDisplayTitle.secondaryHarness(mark?.name, beside: conversation.title),
        time.isEmpty ? nil : time,
        spokenStatus.isEmpty ? nil : spokenStatus.lowercased(),
        visibleContext,
        showsHostName ? hostName : nil,
        conversation.message.map(homeHcDisplayText),
        unread ? "unread" : nil,
        conversation.inTabLabel
    ]
    return HomeTreeRowData(
        id: conversation.id, title: conversation.title, timeText: time,
        activityLabel: label, tone: tone, message: conversation.message.map(homeHcDisplayText),
        markName: mark?.name, monogram: mark?.monogram, hostName: hostName,
        contextLabel: visibleContext, showsHostName: showsHostName,
        unread: unread, isFinished: conversation.isFinished,
        serverId: serverId, hcAddress: hcAddress, hcPinned: hcPinned,
        inTab: conversation.isOpen, isCurrent: conversation.isCurrent,
        helperCount: conversation.helpers.count, isConnecting: conversation.isConnecting,
        spokenLabel: spokenParts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    )
}

private extension TreeConversation {
    var inTabLabel: String? { isOpen ? L10n.Inventory.inTab : nil }
}

private func homeEntryComesFirst(_ a: AgentEntry, _ b: AgentEntry) -> Bool {
    let at = a.conversation.since ?? Date(timeIntervalSince1970: 0)
    let bt = b.conversation.since ?? Date(timeIntervalSince1970: 0)
    if at != bt { return at > bt }
    let byTitle = a.title.lowercased().compare(b.title.lowercased())
    if byTitle != .orderedSame { return byTitle == .orderedAscending }
    return a.id < b.id
}

public struct HomeComputerInput: Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var stateLabel: String?
    public var asOfText: String?

    public init(id: String, name: String, stateLabel: String? = nil, asOfText: String? = nil) {
        self.id = id
        self.name = name
        self.stateLabel = stateLabel
        self.asOfText = asOfText
    }
}

public enum HomeListItemKind: String, Sendable, Equatable, CaseIterable {
    case needsYouRow, needsYouMore, recentRow, agentRow, treeRow, helperRow, helperSummary,
         computerHeader, groupHeader, historyHeader, hostNote, emptyHome, otherTerminals, listNote,
         /// D4 cards: a Needs You card, a Working snapshot card, the dashboard's "Start a session" card.
         needsYouCard, sessionCard, startSessionCard,
         /// "Show all" under a capped card grid.
         showAll,
         /// "Show less" under an expanded card grid (#829): the collapse partner of `.showAll`.
         showLess,
         /// The one compact row of an offline computer.
         reconnect,
         /// R7: the dashboard's card for a saved computer that is not connected (name, state, Connect/Reconnect).
         computerCard
}

/// How a section is laid out: a horizontal strip of cards, a card grid, or an inset-grouped list.
public enum HomeSectionStyle: Sendable, Equatable, Hashable {
    case list
    case strip
    case grid(columns: Int)
}

/// What a tap that fell back to a computer's sessions tells Home (ShinRouting `ServerListSpec`, NR-99c): one line under
/// that computer, and the multiplexer the task ran in listed first.
public struct HomeListNote: Equatable, Hashable, Sendable {
    public var hostId: String
    public var text: String?
    public var prefer: RemoteSessionManager?

    public init(hostId: String, text: String?, prefer: RemoteSessionManager?) {
        self.hostId = hostId
        self.text = text
        self.prefer = prefer
    }
}


/// The Home pin menu state of one row (Phase 2, #835): the target key, who owns the pin, whether it is pinned, and
/// whether the row is a tmux window (whose menu says "Pin session to Home"). The app resolves it per row id;
/// `isPinnable == false` rows offer no pin action.
public struct HomePinMenuState: Equatable, Sendable {
    public var key: HomeTargetKey
    public var source: HomePinSource
    public var isPinned: Bool
    public var hostName: String
    public var title: String
    public var isWindowRow: Bool
    public var isPinnable: Bool
    /// The `hc` address (`target.name`) a host write needs; nil for local pins.
    public var address: String?

    public init(
        key: HomeTargetKey, source: HomePinSource, isPinned: Bool, hostName: String, title: String,
        isWindowRow: Bool, isPinnable: Bool = true, address: String? = nil
    ) {
        self.key = key
        self.source = source
        self.isPinned = isPinned
        self.hostName = hostName
        self.title = title
        self.isWindowRow = isWindowRow
        self.isPinnable = isPinnable
        self.address = address
    }
}


public struct HomeListItem: Equatable, Hashable, Sendable {
    public var id: String
    public var kind: HomeListItemKind
    public var title: String
    public var subtitle: String
    public var count: Int
    public var depth: Int
    public var isExpanded: Bool
    public var agent: HomeAgentRowData?
    public var tree: HomeTreeRowData?
    public var note: HomeHostNoteRowData?
    /// A computer header whose tap connects in the foreground (trust or credentials); the chevron still folds it.
    public var asksToConnect: Bool
    public var card: HomeCardData?
    public var computer: HomeComputerHeaderData?
    /// What a tap reports with `onSelect` for cards and start cards.
    public var selection: String?
    /// #884: a computer header whose computer is connected (the `Monitor` swipe needs a live host).
    public var isConnected: Bool

    public init(id: String, kind: HomeListItemKind, title: String = "", subtitle: String = "", count: Int = 0,
                depth: Int = 0, isExpanded: Bool = false, agent: HomeAgentRowData? = nil, tree: HomeTreeRowData? = nil,
                note: HomeHostNoteRowData? = nil, asksToConnect: Bool = false, card: HomeCardData? = nil,
                computer: HomeComputerHeaderData? = nil, selection: String? = nil, isConnected: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.count = count
        self.depth = depth
        self.isExpanded = isExpanded
        self.agent = agent
        self.tree = tree
        self.note = note
        self.asksToConnect = asksToConnect
        self.card = card
        self.computer = computer
        self.selection = selection
        self.isConnected = isConnected
    }
}

public struct HomeListSection: Equatable, Hashable, Sendable {
    public var id: String
    public var title: String?
    public var items: [HomeListItem]
    public var style: HomeSectionStyle

    public init(id: String, title: String? = nil, items: [HomeListItem], style: HomeSectionStyle = .list) {
        self.id = id
        self.title = title
        self.items = items
        self.style = style
    }
}

public struct HomeListInput: Sendable {
    public var entries: [AgentEntry]
    public var tree: ConversationTree?
    public var recentCandidates: [RecentCandidate]
    public var currentId: String?
    public var hostNotes: [AgentHostNote]
    public var computers: [HomeComputerInput]
    public var lastSeen: [String: Date]
    public var now: Date
    public var compact: Bool
    public var needsYouExpanded: Bool
    public var expandedMachines: Set<String>
    public var collapsedGroups: Set<String>
    public var expandedGroups: Set<String> = []
    public var expandedHelpers: Set<String>
    public var historyExpanded = false
    public var listNote: HomeListNote?
    /// D4: Settings › Home layout.
    public var layout: HomeLayout = .default
    public var presentation: HomePresentation = .full
    public var cardMetrics: HomeCardMetrics = .phone(accessibility: false)
    /// When each session's stored snapshot was taken (only sessions that have one).
    public var snapshotTimes: [String: Date] = [:]
    /// "Show all" under Continue Working was tapped.
    public var continueExpanded = false
    /// #716: the app has not applied its saved computers yet; an empty Home is then neutral, not "Add computer".
    public var isLoading = false
    /// Phase 2 (#835): the stored Home pin records. `HomeListSnapshot.build` derives the authoritative `Pinned`
    /// section and every pin badge from `HomePinIndex` over the tree plus these records.
    public var homePinRecords: [HomePinRecord] = []
    /// The confirmed host `hc` labels per computer. Nil derives them from the tree's own `.pinned` group.
    public var homePinHostLabels: [String: Set<String>]? = nil

    public init(entries: [AgentEntry] = [], tree: ConversationTree? = nil, recentCandidates: [RecentCandidate] = [],
                currentId: String? = nil, hostNotes: [AgentHostNote] = [], computers: [HomeComputerInput] = [],
                lastSeen: [String: Date] = [:], now: Date = Date(), compact: Bool = false,
                needsYouExpanded: Bool = false, expandedMachines: Set<String> = [],
                collapsedGroups: Set<String> = [], expandedHelpers: Set<String> = [], listNote: HomeListNote? = nil,
                homePinRecords: [HomePinRecord] = [], homePinHostLabels: [String: Set<String>]? = nil) {
        self.homePinRecords = homePinRecords
        self.homePinHostLabels = homePinHostLabels
        self.entries = entries
        self.tree = tree
        self.recentCandidates = recentCandidates
        self.currentId = currentId
        self.hostNotes = hostNotes
        self.computers = computers
        self.lastSeen = lastSeen
        self.now = now
        self.compact = compact
        self.needsYouExpanded = needsYouExpanded
        self.expandedMachines = expandedMachines
        self.collapsedGroups = collapsedGroups
        self.expandedHelpers = expandedHelpers
        self.listNote = listNote
    }
}

extension HomeListInput {
    /// #716: the saved computers are still loading: Home is neutral (no rows), never the first-run state.
    public static var loading: HomeListInput {
        var input = HomeListInput()
        input.isLoading = true
        return input
    }

    /// #748: every computer this list can render from the input (the tree, the saved computers, the entry hosts).
    public var computerIds: Set<String> {
        var ids = Set(computers.map(\.id))
        if let tree { ids.formUnion(tree.machines.map(\.serverId)) }
        for entry in entries { ids.insert(entry.hostId) }
        return ids
    }
}

/// #748 (TF 228): expansion is the person's state, owned by the list. A render hands the list fresh content
/// (a `HomeListInput`) and nothing about expansion; this keeps the toggles, so a read, a connect state or a live
/// update cannot reset them. The app persists `expandedMachines` in the Dart key
/// `conversationTree.expandedMachines`; groups and helpers are kept in memory for the session.
public struct HomeExpansion: Equatable, Sendable {
    public private(set) var expandedMachines: Set<String>
    public private(set) var collapsedGroups: Set<String>
    public private(set) var expandedGroups: Set<String>
    public private(set) var expandedHelpers: Set<String>
    public private(set) var historyExpanded: Bool
    /// #829: Continue Working's "Show all" / "Show less". The list owns it, so an expansion survives a re-render
    /// and a collapse is not undone by the next one.
    public private(set) var continueExpanded: Bool
    /// The computers the list has seen: they let a new computer start expanded and a removed one be forgotten.
    private var knownMachines: Set<String>
    private var hasApplied = false

    public init(expandedMachines: Set<String> = [], collapsedGroups: Set<String> = [],
                expandedGroups: Set<String> = [], expandedHelpers: Set<String> = [],
                historyExpanded: Bool = false, continueExpanded: Bool = false) {
        self.expandedMachines = expandedMachines
        self.collapsedGroups = collapsedGroups
        self.expandedGroups = expandedGroups
        self.expandedHelpers = expandedHelpers
        self.historyExpanded = historyExpanded
        self.continueExpanded = continueExpanded
        knownMachines = []
    }

    /// Applies one render's input. The first apply takes the incoming expansion (the app's stored value; a fresh
    /// install passes every computer expanded). Afterwards a computer the list knows keeps its state, one it has
    /// never seen starts expanded, and one that is gone is forgotten. Groups and helpers are kept for the session.
    /// The #716 loading placeholder establishes nothing, so the first real render is the one that seeds.
    public mutating func merge(_ input: HomeListInput) {
        if input.isLoading, input.computerIds.isEmpty, !hasApplied { return }
        let present = input.computerIds
        if !hasApplied {
            expandedMachines = input.expandedMachines.intersection(present)
            collapsedGroups = input.collapsedGroups
            expandedGroups = input.expandedGroups
            expandedHelpers = input.expandedHelpers
            historyExpanded = input.historyExpanded
            continueExpanded = input.continueExpanded
            hasApplied = true
        } else {
            expandedMachines.formIntersection(present)
            for id in present where !knownMachines.contains(id) { expandedMachines.insert(id) }
        }
        knownMachines = present
    }

    public func isExpanded(_ machineId: String) -> Bool { expandedMachines.contains(machineId) }

    /// The computers the person has collapsed. The app persists these as `machine:<id>` entries in the Dart key
    /// `conversationTree.collapsedGroups`.
    public var collapsedMachines: Set<String> { knownMachines.subtracting(expandedMachines) }

    public mutating func setExpanded(_ machineId: String, _ expanded: Bool) {
        if expanded { expandedMachines.insert(machineId) } else { expandedMachines.remove(machineId) }
    }

    public mutating func setGroupCollapsed(_ id: String, _ collapsed: Bool) {
        if collapsed { collapsedGroups.insert(id) } else { collapsedGroups.remove(id) }
    }

    public mutating func setGroupExpanded(_ id: String, _ expanded: Bool) {
        if expanded { expandedGroups.insert(id) } else { expandedGroups.remove(id) }
    }

    public mutating func setHelperExpanded(_ id: String, _ expanded: Bool) {
        if expanded { expandedHelpers.insert(id) } else { expandedHelpers.remove(id) }
    }

    public mutating func setHistoryExpanded(_ expanded: Bool) {
        historyExpanded = expanded
    }

    public mutating func setContinueExpanded(_ expanded: Bool) {
        continueExpanded = expanded
    }
}

public func filterHomeListInput(_ input: HomeListInput, query: String) -> HomeListInput {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !needle.isEmpty else { return input }
    var out = input
    let lowered = needle.lowercased()
    let matched = Set(filterAgentEntries(input.entries, query: query).map(\.id))
    /// D4 search: session title, directory and computer name.
    out.entries = input.entries.filter { entry in
        matched.contains(entry.id)
            || entry.hostName.lowercased().contains(lowered)
            || (entry.conversation.directory ?? "").lowercased().contains(lowered)
    }
    if let tree = input.tree {
        let searched = tree.search(query)
        out.tree = searched
        out.expandedHelpers.formUnion(searched.helperParentIdsMatching(query))
        out.expandedMachines.formUnion(searched.machines.map(\.serverId))
        for machine in searched.machines {
            for group in machine.groups where group.kind == .shells && !group.conversations.isEmpty {
                out.expandedGroups.insert("\(machine.serverId)/\(group.id)")
            }
            if !machine.history.isEmpty {
                out.historyExpanded = true
            }
        }
    }
    return out
}

/// An open session as a Home row sees it (F3b). `keptInBackground` is nil when keeping a session in the background
/// would change nothing (the U16 background setting does not look at it), so the row does not offer it.
public struct HomeOpenSessionState: Equatable, Sendable {
    public var keptInBackground: Bool?

    public init(keptInBackground: Bool?) {
        self.keptInBackground = keptInBackground
    }
}

/// The menu of a computer's header on Home (F3b), in menu order; Delete is last and destructive.
public enum HomeComputerAction: String, CaseIterable, Sendable {
    /// #884: Host Monitor is #2, right below New session (it replaces Server info).
    case newSession, hostMonitor, edit, copyAddress, delete

    public var title: String {
        switch self {
        case .newSession: return L10n.Home.newSession
        case .hostMonitor: return L10n.Home.hostMonitor
        case .edit: return L10n.Common.edit
        case .copyAddress: return L10n.Home.copyAddress
        case .delete: return L10n.Common.delete
        }
    }

    public var symbol: String {
        switch self {
        case .newSession: return "plus"
        case .hostMonitor: return "gauge.with.dots.needle.33percent"
        case .edit: return "pencil"
        case .copyAddress: return "doc.on.doc"
        case .delete: return "trash"
        }
    }
}

public struct HomeListSnapshot: Equatable, Sendable {
    public var sections: [HomeListSection]
    public var expandedHelperIds: Set<String>

    public init(sections: [HomeListSection], expandedHelperIds: Set<String> = []) {
        self.sections = sections
        self.expandedHelperIds = expandedHelperIds
    }

    public var allItems: [HomeListItem] { sections.flatMap(\.items) }

    /// The one line a search without a match shows (plain text, not a button).
    public static func noResults(query: String, expandedHelperIds: Set<String> = []) -> HomeListSnapshot {
        HomeListSnapshot(
            sections: [HomeListSection(id: "no-results", title: nil, items: [
                HomeListItem(id: "no-results", kind: .listNote, title: L10n.Home.noResults(query)),
            ])],
            expandedHelperIds: expandedHelperIds)
    }
    public var itemIds: [String] { allItems.map(\.id) }

    public func item(id: String) -> HomeListItem? { allItems.first { $0.id == id } }

    private struct ScopedConversation {
        let machine: TreeMachine
        let conversation: TreeConversation
    }

    private enum TopSessionSource {
        case entry(AgentEntry)
        case tree(ScopedConversation)

        var id: String {
            switch self {
            case let .entry(entry): return entry.id
            case let .tree(scoped): return scoped.conversation.id
            }
        }

        var timestamp: Date {
            switch self {
            case let .entry(entry): return entry.conversation.since ?? Date(timeIntervalSince1970: 0)
            case let .tree(scoped): return scoped.conversation.updatedAt ?? Date(timeIntervalSince1970: 0)
            }
        }

        var title: String {
            switch self {
            case let .entry(entry): return entry.title
            case let .tree(scoped): return scoped.conversation.title
            }
        }

        var hostKey: String {
            switch self {
            case let .entry(entry): return entry.hostId
            case let .tree(scoped): return scoped.machine.serverId
            }
        }
    }

    private static func scopedComesFirst(_ a: ScopedConversation, _ b: ScopedConversation) -> Bool {
        let at = a.conversation.updatedAt ?? Date(timeIntervalSince1970: 0)
        let bt = b.conversation.updatedAt ?? Date(timeIntervalSince1970: 0)
        if at != bt { return at > bt }
        let byTitle = a.conversation.title.lowercased().compare(b.conversation.title.lowercased())
        if byTitle != .orderedSame { return byTitle == .orderedAscending }
        if a.machine.serverId != b.machine.serverId { return a.machine.serverId < b.machine.serverId }
        return a.conversation.id < b.conversation.id
    }

    private static func topSourceComesFirst(_ a: TopSessionSource, _ b: TopSessionSource) -> Bool {
        if a.timestamp != b.timestamp { return a.timestamp > b.timestamp }
        let byTitle = a.title.lowercased().compare(b.title.lowercased())
        if byTitle != .orderedSame { return byTitle == .orderedAscending }
        if a.hostKey != b.hostKey { return a.hostKey < b.hostKey }
        return a.id < b.id
    }

    public static func build(_ input: HomeListInput) -> HomeListSnapshot {
        var sections: [HomeListSection] = []
        let now = input.now
        let presentation = input.presentation
        /// D4: the dashboard is always cards; the phone and the collapsed column follow Settings › Home layout.
        let cards = input.layout == .cards || presentation == .dashboard
        let cardColumns = max(1, input.cardMetrics.columns)
        func unread(_ entry: AgentEntry) -> Bool { agentEntryUnread(entry, lastSeen: input.lastSeen) }
        let activeMachines = (input.tree?.machines ?? []).filter { $0.stateLabel != L10n.Inventory.notSeenRecently }
        let multiMachine = (input.tree?.machines.count ?? 0) > 1

        // #835: the authoritative `Pinned` projection comes from `HomePinIndex` — every eligible target matched by
        // exact `(serverID, identity)`, in the person's stored order — not from what Continue Working happened to
        // render. The tree's own `.pinned` group is the host signal when no explicit labels are supplied.
        let pinIndex = HomePinIndex.build(
            tree: input.tree ?? ConversationTree(), records: input.homePinRecords,
            hostLabels: input.homePinHostLabels)
        var pinnedIds: Set<ScopedSessionKey> = []
        for item in pinIndex {
            pinnedIds.insert(ScopedSessionKey(serverId: item.serverId, id: item.conversation.id))
            for helper in item.conversation.helpers {
                pinnedIds.insert(ScopedSessionKey(serverId: item.serverId, id: helper.id))
            }
        }
        func machineFor(_ serverId: String) -> TreeMachine? {
            input.tree?.machines.first { $0.serverId == serverId }
        }

        var needsYouIds: Set<ScopedSessionKey> = []
        /// #810: every session already shown in a higher intent section; the sections below never repeat them.
        /// Keyed by `(serverId, id)` (#835) so a claim on one computer never hides another's same raw id.
        var topClaimedIds: Set<ScopedSessionKey> = []
        if presentation != .sidebar {
            let lensSections = buildAgentSections(input.entries, lastSeen: input.lastSeen)
            let entryNeedsYou = lensSections.first { $0.section == .needsYou }?.entries ?? []
            var needsSources: [TopSessionSource] = []
            for entry in entryNeedsYou
            where needsYouIds.insert(ScopedSessionKey(serverId: entry.hostId, id: entry.id)).inserted {
                needsSources.append(.entry(entry))
            }
            var treeNeeds: [ScopedConversation] = []
            for machine in activeMachines {
                for group in machine.groups {
                    for conversation in group.conversations where !conversation.isFinished {
                        if ["blocked", "question", "approval"].contains(conversation.activity),
                           needsYouIds.insert(ScopedSessionKey(serverId: machine.serverId, id: conversation.id)).inserted {
                            treeNeeds.append(ScopedConversation(machine: machine, conversation: conversation))
                        }
                        for helper in conversation.helpers where !helper.isFinished {
                            if ["blocked", "question", "approval"].contains(helper.activity),
                               needsYouIds.insert(ScopedSessionKey(serverId: machine.serverId, id: helper.id)).inserted {
                                treeNeeds.append(ScopedConversation(machine: machine, conversation: helper))
                            }
                        }
                    }
                }
            }
            treeNeeds.sort(by: scopedComesFirst)
            needsSources.append(contentsOf: treeNeeds.map(TopSessionSource.tree))
            topClaimedIds.formUnion(needsYouIds)

            var items: [HomeListItem] = []
            let visibleCount: Int
            let remainingCount: Int
            if input.needsYouExpanded {
                visibleCount = needsSources.count
                remainingCount = 0
            } else if cards && presentation == .dashboard && cardColumns >= 2 {
                // #883 (DESIGN.md D4): unexpanded Needs You on dashboard caps cleanly to 1 exact row
                // (`columns` items total) so row 1 never wraps an orphan "N more" card onto row 2.
                if needsSources.count <= cardColumns {
                    visibleCount = needsSources.count
                    remainingCount = 0
                } else {
                    visibleCount = cardColumns - 1
                    remainingCount = needsSources.count - visibleCount
                }
            } else {
                visibleCount = min(3, needsSources.count)
                remainingCount = max(0, needsSources.count - 3)
            }
            let visible = Array(needsSources.prefix(visibleCount))
            for source in visible {
                switch source {
                case let .entry(entry):
                    let data = homeAgentRowData(entry: entry, unread: unread(entry), now: now, compact: input.compact)
                    let id = "needsyou:\(entry.hostId)/\(entry.id)"
                    if cards {
                        let card = homeCardData(entry, sessionId: entry.id, unread: unread(entry), now: now,
                                                snapshotTimes: input.snapshotTimes, needsYou: true)
                        items.append(HomeListItem(id: id, kind: .needsYouCard, title: card.title, agent: data, card: card, selection: entry.id))
                    } else {
                        items.append(HomeListItem(id: id, kind: .needsYouRow, title: data.title, agent: data))
                        items.append(contentsOf: helperItems(for: entry, input: input, prefix: "needsyou:\(entry.hostId)"))
                    }
                case let .tree(scoped):
                    let id = "needsyou:\(scoped.machine.serverId)/\(scoped.conversation.id)"
                    if cards {
                        var card = homeCardData(scoped.conversation, sessionId: scoped.conversation.id,
                                                serverId: scoped.machine.serverId,
                                                hostName: scoped.machine.serverName, now: now,
                                                snapshotTimes: input.snapshotTimes)
                        card.tone = .warning
                        card.question = scoped.conversation.message.map(homeHcDisplayText)
                        if card.statusWord.isEmpty { card.statusWord = L10n.Home.needsYouState }
                        items.append(HomeListItem(id: id, kind: .needsYouCard, title: card.title, card: card,
                                                  selection: scoped.conversation.id))
                    } else {
                        let context = scoped.conversation.target?.hcSpace ?? scoped.conversation.folderName
                        let data = homeTreeRowData(scoped.conversation, hostName: scoped.machine.serverName, now: now,
                                                   serverId: scoped.machine.serverId, showsHostName: multiMachine,
                                                   contextLabel: context)
                        items.append(HomeListItem(id: id, kind: .needsYouRow, title: data.title, tree: data,
                                                  selection: scoped.conversation.id))
                    }
                }
            }
            if remainingCount > 0 {
                items.append(HomeListItem(id: "needsyou-more", kind: .needsYouMore, title: L10n.Home.more(remainingCount), subtitle: "", count: remainingCount))
            }
            if !items.isEmpty {
                let style: HomeSectionStyle = !cards ? .list : presentation == .dashboard ? .grid(columns: cardColumns) : .strip
                sections.append(HomeListSection(id: "needs-you", title: L10n.Home.sectionNeedsYou, items: items, style: style))
            }

            // 2. Continue Working ("recent"): opened/connected sessions as real snapshot cards. An opened Pinned
            // session is promoted here with its pin badge and also stays in the authoritative Pinned list below
            // (#832). Only the rows actually rendered claim a slot, so a session hidden behind "Show all" is free
            // for Working instead of being silently dropped from every section.
            var recentItems: [HomeListItem] = []
            /// The session id behind each `recentItems` entry, in order, so only the visible rows are claimed.
            var recentClaimedIds: [ScopedSessionKey] = []
            let orderedCandidates: [RecentCandidate] = cards
                ? recencyOrder(input.recentCandidates.filter { !$0.needsYou }, currentId: input.currentId)
                : Array(recentRows(input.recentCandidates, currentId: input.currentId).prefix(3))
            var seenRecentIds: Set<ScopedSessionKey> = []
            for candidate in orderedCandidates {
                let scoped = ScopedSessionKey(serverId: candidate.serverId, id: candidate.id)
                guard !topClaimedIds.contains(scoped), seenRecentIds.insert(scoped).inserted else { continue }
                if let item = continueItem(candidate, input: input, cards: cards, multiMachine: multiMachine,
                                           unread: unread, pinnedIds: pinnedIds) {
                    recentItems.append(item)
                    recentClaimedIds.append(scoped)
                }
            }
            if cards {
                let limit = max(1, input.cardMetrics.limit)
                let canToggle = recentItems.count > limit
                let visibleCount = input.continueExpanded ? recentItems.count : min(limit, recentItems.count)
                var items = Array(recentItems.prefix(visibleCount))
                topClaimedIds.formUnion(recentClaimedIds.prefix(visibleCount))
                if canToggle {
                    items.append(input.continueExpanded
                        ? HomeListItem(id: "continue-show-less", kind: .showLess, title: L10n.Home.showLess, count: recentItems.count)
                        : HomeListItem(id: "continue-show-all", kind: .showAll, title: L10n.Home.showAll, count: recentItems.count))
                }
                if !items.isEmpty {
                    sections.append(HomeListSection(id: "recent", title: L10n.Home.sectionContinueWorking, items: items, style: .grid(columns: cardColumns)))
                } else if presentation == .dashboard {
                    let starts = (input.tree?.machines ?? []).filter(\.connected).map { machine in
                        HomeListItem(id: "start:\(machine.serverId)", kind: .startSessionCard, title: L10n.Home.startSession,
                                     subtitle: machine.serverName, selection: "new-session:\(machine.serverId)")
                    }
                    if !starts.isEmpty {
                        sections.append(HomeListSection(id: "start", title: L10n.Home.sectionContinueWorking, items: starts, style: .grid(columns: cardColumns)))
                    } else {
                        // R7: computers are saved but none is connected: one card each, never "Add your first computer".
                        let offline = dashboardComputerCards(input)
                        if !offline.isEmpty {
                            sections.append(HomeListSection(id: "computers-offline", title: L10n.Home.sectionComputers, items: offline,
                                                            style: .grid(columns: cardColumns)))
                        }
                    }
                }
            } else if !recentItems.isEmpty {
                topClaimedIds.formUnion(recentClaimedIds.prefix(3))
                sections.append(HomeListSection(id: "recent", title: L10n.Home.sectionContinueWorking, items: Array(recentItems.prefix(3))))
            }

            // 3. Pinned: authoritative compact rows for **every** live Pinned session across all computers (#832).
            // It is never filtered by what Continue Working happened to render: an opened Pinned session appears
            // both as a card above and here. Claiming every Pinned id keeps Working from repeating them. Compact
            // rows on both the phone and the iPad Dashboard: an un-opened Pinned session has no snapshot, so a card
            // would only be an empty "No preview yet" placeholder.
            if !pinIndex.isEmpty {
                topClaimedIds.formUnion(pinnedIds)
                var pinnedItems: [HomeListItem] = []
                for pinned in pinIndex {
                    let conversation = pinned.conversation
                    let context = conversation.target?.hcSpace ?? conversation.folderName
                    let data = homeTreeRowData(conversation, hostName: pinned.hostName, now: now,
                                               serverId: pinned.serverId, showsHostName: multiMachine,
                                               contextLabel: context)
                    pinnedItems.append(HomeListItem(
                        id: "pinned:\(pinned.serverId)/\(conversation.id)",
                        kind: .treeRow, title: data.title, depth: 0, tree: data,
                        selection: conversation.id))
                    if !conversation.helpers.isEmpty, let machine = machineFor(pinned.serverId) {
                        pinnedItems.append(contentsOf: treeHelperItems(
                            for: conversation, machine: machine, input: input,
                            prefix: "pinned:\(pinned.serverId)", parentDepth: 0, showsHostName: multiMachine))
                    }
                }
                sections.append(HomeListSection(id: "pinned", title: L10n.Home.sectionPinned, items: pinnedItems, style: .list))
            }

            // 4. Working: compact rows for active remote sessions not already shown above; never a placeholder card.
            var workingSources: [TopSessionSource] = []
            var seenWorkingIds: Set<ScopedSessionKey> = []
            for machine in activeMachines {
                for group in machine.groups where group.kind != .pinned && group.kind != .shells {
                    for conversation in group.conversations {
                        let scoped = ScopedSessionKey(serverId: machine.serverId, id: conversation.id)
                        guard conversation.activity == "working", !conversation.isFinished,
                              !topClaimedIds.contains(scoped), seenWorkingIds.insert(scoped).inserted
                        else { continue }
                        workingSources.append(.tree(ScopedConversation(machine: machine, conversation: conversation)))
                    }
                }
            }
            let includeEntryWorking = input.tree != nil || !input.recentCandidates.isEmpty
            if includeEntryWorking {
                let recentFilter: Set<ScopedSessionKey>? = input.tree == nil
                    ? Set(input.recentCandidates.map { ScopedSessionKey(serverId: $0.serverId, id: $0.id) }) : nil
                let workingEntries = lensSections.first { $0.section == .working }?.entries ?? []
                for entry in workingEntries {
                    let scoped = ScopedSessionKey(serverId: entry.hostId, id: entry.id)
                    guard !topClaimedIds.contains(scoped),
                          (recentFilter?.contains(scoped) ?? true),
                          seenWorkingIds.insert(scoped).inserted
                    else { continue }
                    workingSources.append(.entry(entry))
                }
            }
            workingSources.sort(by: topSourceComesFirst)
            if !workingSources.isEmpty {
                var workingItems: [HomeListItem] = []
                for source in workingSources {
                    workingItems.append(workingItem(source, input: input, multiMachine: multiMachine, unread: unread))
                    if case let .tree(scoped) = source, !scoped.conversation.helpers.isEmpty {
                        workingItems.append(contentsOf: treeHelperItems(
                            for: scoped.conversation, machine: scoped.machine, input: input,
                            prefix: "working:\(scoped.machine.serverId)", parentDepth: 0, showsHostName: multiMachine))
                    }
                }
                sections.append(HomeListSection(id: "working", title: L10n.Home.sectionWorking, items: workingItems, style: .list))
            }
        }

        if presentation != .dashboard {
            sections.append(contentsOf: computerSections(computerItems(input: input, unread: unread)))
            if !input.hostNotes.isEmpty {
                let items = input.hostNotes.map { note -> HomeListItem in
                    let canOpen = note.state == .notSeenRecently
                    let data = homeHostNoteRowData(note: note, now: now, canOpen: canOpen)
                    return HomeListItem(id: "host-note:\(note.hostId)", kind: .hostNote, title: note.hostName, subtitle: data.line, note: data)
                }
                sections.append(HomeListSection(id: "host-notes", title: nil, items: items))
            }
        }

        if presentation == .full {
            var allHistory: [ScopedConversation] = []
            for machine in activeMachines {
                for conversation in machine.history {
                    allHistory.append(ScopedConversation(machine: machine, conversation: conversation))
                }
            }
            allHistory.sort(by: scopedComesFirst)
            if !allHistory.isEmpty {
                let count = allHistory.count
                var historyItems: [HomeListItem] = [
                    HomeListItem(id: "history-toggle", kind: .historyHeader, title: count == 1 ? L10n.Home.finishedOne : L10n.Home.finishedCount(count),
                                 count: count, depth: 0, isExpanded: input.historyExpanded)
                ]
                if input.historyExpanded {
                    for scoped in allHistory.prefix(50) {
                        let context = scoped.conversation.target?.hcSpace ?? scoped.conversation.folderName
                        let data = homeTreeRowData(scoped.conversation, hostName: scoped.machine.serverName, now: now,
                                                   serverId: scoped.machine.serverId, showsHostName: multiMachine,
                                                   contextLabel: context)
                        let address = scoped.conversation.target?.name ?? scoped.conversation.id
                        let selection = ConversationTree.makeHistorySelection(
                            serverId: scoped.machine.serverId, address: address)
                        historyItems.append(HomeListItem(
                            id: "history:\(scoped.machine.serverId)/\(scoped.conversation.id)",
                            kind: .treeRow, title: data.title, depth: 0, tree: data, selection: selection))
                    }
                }
                sections.append(HomeListSection(id: "history", title: L10n.Home.sectionHistory, items: historyItems, style: .list))
            }
        }

        if sections.isEmpty && input.isLoading {
            return HomeListSnapshot(sections: [], expandedHelperIds: input.expandedHelpers)
        }
        if sections.isEmpty {
            return HomeListSnapshot(
                sections: [HomeListSection(id: "empty", title: nil, items: [
                    HomeListItem(id: "empty-home", kind: .emptyHome, title: L10n.Home.addComputer, subtitle: L10n.Home.addFirstComputer)
                ])],
                expandedHelperIds: input.expandedHelpers
            )
        }
        return HomeListSnapshot(sections: sections, expandedHelperIds: input.expandedHelpers)
    }

    /// A compact Working row for a live working session across inventory or the tree.
    private static func workingItem(
        _ source: TopSessionSource, input: HomeListInput, multiMachine: Bool, unread: (AgentEntry) -> Bool
    ) -> HomeListItem {
        let now = input.now
        switch source {
        case let .entry(entry):
            let data = homeAgentRowData(entry: entry, unread: unread(entry), now: now, compact: input.compact)
            return HomeListItem(id: "working:\(entry.hostId)/\(entry.id)", kind: .recentRow, title: data.title,
                                agent: data, selection: entry.id)
        case let .tree(scoped):
            let context = scoped.conversation.target?.hcSpace ?? scoped.conversation.folderName
            let data = homeTreeRowData(scoped.conversation, hostName: scoped.machine.serverName, now: now,
                                       serverId: scoped.machine.serverId, showsHostName: multiMachine,
                                       contextLabel: context)
            return HomeListItem(id: "working:\(scoped.machine.serverId)/\(data.id)", kind: .treeRow,
                                title: data.title, tree: data, selection: scoped.conversation.id)
        }
    }

    /// A Continue Working card (Cards) or row (List) for an open session, resolved through the inventory or the tree.
    private static func continueItem(
        _ candidate: RecentCandidate, input: HomeListInput, cards: Bool, multiMachine: Bool,
        unread: (AgentEntry) -> Bool, pinnedIds: Set<ScopedSessionKey>
    ) -> HomeListItem? {
        let now = input.now
        let isPinned = pinnedIds.contains(ScopedSessionKey(serverId: candidate.serverId, id: candidate.id))
        if let entry = input.entries.first(where: { $0.id == candidate.id }) {
            let data = homeAgentRowData(entry: entry, unread: unread(entry), now: now, compact: input.compact)
            guard cards else {
                return HomeListItem(id: "recent:\(entry.hostId)/\(entry.id)", kind: .recentRow, title: data.title, agent: data)
            }
            let card = homeCardData(entry, sessionId: candidate.id, unread: unread(entry), now: now,
                                    snapshotTimes: input.snapshotTimes, isPinned: isPinned)
            return HomeListItem(id: "card:\(entry.hostId)/\(candidate.id)", kind: .sessionCard, title: card.title,
                                agent: data, card: card, selection: candidate.id)
        }
        // #835: resolve within the candidate's own computer, so two hosts' identical identities never collide.
        guard let tree = input.tree,
              let location = tree.location(of: candidate.id, serverId: candidate.serverId)
                ?? tree.location(of: candidate.id)
        else { return nil }
        let data = homeTreeRowData(location.conversation, hostName: location.machine.serverName, now: now,
                                   serverId: location.machine.serverId, showsHostName: multiMachine)
        guard cards else {
            return HomeListItem(id: "recent:\(location.machine.serverId)/\(data.id)", kind: .recentRow,
                                title: data.title, tree: data, selection: candidate.id)
        }
        let card = homeCardData(location.conversation, sessionId: candidate.id, serverId: location.machine.serverId,
                                hostName: location.machine.serverName, now: now, snapshotTimes: input.snapshotTimes,
                                isPinned: isPinned, isConnected: candidate.connected)
        return HomeListItem(id: "card:\(candidate.serverId)/\(candidate.id)", kind: .sessionCard, title: card.title,
                            tree: data, card: card, selection: candidate.id)
    }

    private static func treeHelperItems(
        for conversation: TreeConversation, machine: TreeMachine, input: HomeListInput, prefix: String,
        parentDepth: Int, showsHostName: Bool
    ) -> [HomeListItem] {
        guard !conversation.helpers.isEmpty else { return [] }
        if input.expandedHelpers.contains(conversation.id) {
            return conversation.helpers.map { helper in
                let hdata = homeTreeRowData(helper, hostName: machine.serverName, now: input.now,
                                            serverId: machine.serverId, showsHostName: showsHostName)
                return HomeListItem(id: "\(prefix)/helper:\(helper.id)", kind: .helperRow, title: hdata.title,
                                    depth: parentDepth + 1, tree: hdata, selection: helper.id)
            }
        }
        return [HomeListItem(id: "\(prefix)/helpers:\(conversation.id)", kind: .helperSummary,
                             title: conversation.helperSummary, count: conversation.helpers.count,
                             depth: parentDepth + 1)]
    }

    /// R7: a card per saved computer that is not connected. A computer that asks for trust or a password says
    /// "Connect"; one that dropped says "Reconnect". A tap reports `connect:<id>` (`onConnectComputer`).
    private static func dashboardComputerCards(_ input: HomeListInput) -> [HomeListItem] {
        func card(id: String, name: String, status: String, tone: HomeStatusTone, action: String) -> HomeListItem {
            let header = HomeComputerHeaderData(serverId: id, name: name, statusWord: status, tone: tone, canAddSession: false)
            return HomeListItem(id: "connect:\(id)", kind: .computerCard, title: name, subtitle: action, computer: header,
                                selection: "connect:\(id)")
        }
        if let machines = input.tree?.machines, !machines.isEmpty {
            return machines.filter { !$0.connected }.map { machine in
                var header = homeComputerHeader(machine)
                if let connect = machine.connect {
                    // #740: no action word while the connect runs (a tap joins it); a failed one says Retry.
                    let action: String
                    if case .failed = connect { action = L10n.Common.retry } else { action = "" }
                    return HomeListItem(id: "connect:\(machine.serverId)", kind: .computerCard, title: machine.serverName,
                                        subtitle: action, computer: header, selection: "connect:\(machine.serverId)")
                }
                if machine.asksToConnect { header.statusWord = L10n.Home.notConnected }
                return card(id: machine.serverId, name: machine.serverName, status: header.statusWord, tone: header.tone,
                            action: machine.asksToConnect ? L10n.Common.connect : L10n.Common.reconnect)
            }
        }
        return input.computers.filter { $0.stateLabel != L10n.Home.connected }.map { computer in
            card(id: computer.id, name: computer.name, status: computer.stateLabel ?? L10n.Home.notConnected, tone: .idle, action: L10n.Common.connect)
        }
    }

    /// One inset-grouped section per computer (D4): a new section starts at each computer header; the first is titled.
    private static func computerSections(_ items: [HomeListItem]) -> [HomeListSection] {
        var sections: [HomeListSection] = []
        for item in items {
            if item.kind == .computerHeader || sections.isEmpty {
                let id = item.kind == .computerHeader
                    ? "computers:\(item.id.dropFirst("computer:".count))" : "computers"
                sections.append(HomeListSection(id: id, title: sections.isEmpty ? L10n.Home.sectionComputers : nil, items: []))
            }
            sections[sections.count - 1].items.append(item)
        }
        return sections
    }

    private static func helperItems(for entry: AgentEntry, input: HomeListInput, prefix: String, parentDepth: Int = 0) -> [HomeListItem] {
        guard !entry.helpers.isEmpty else { return [] }
        if input.expandedHelpers.contains(entry.id) {
            return entry.helpers.map { helper in
                let data = homeAgentRowData(entry: helper, unread: agentEntryUnread(helper, lastSeen: input.lastSeen), now: input.now, compact: input.compact)
                return HomeListItem(id: "\(prefix)/helper:\(helper.id)", kind: .helperRow, title: data.title, depth: parentDepth + 1, agent: data)
            }
        }
        let working = entry.helpers.filter { $0.conversation.state == .working }.count
        let count = entry.helpers.count
        let title: String
        switch (count == 1, working == 0) {
        case (true, true): title = L10n.Home.helperOne
        case (false, true): title = L10n.Home.helpers(count)
        case (true, false): title = L10n.Home.helperOneWorking(working)
        case (false, false): title = L10n.Home.helpersWorking(count, working)
        }
        return [HomeListItem(id: "\(prefix)/helpers:\(entry.id)", kind: .helperSummary, title: title, count: entry.helpers.count, depth: parentDepth + 1)]
    }

    private static func computerItems(input: HomeListInput, unread: (AgentEntry) -> Bool) -> [HomeListItem] {
        if let tree = input.tree, !tree.machines.isEmpty {
            return treeComputerItems(tree: tree, input: input)
        }
        if !input.computers.isEmpty {
            return declaredComputerItems(input: input, unread: unread)
        }
        if !input.entries.isEmpty {
            return entryComputerItems(input: input, unread: unread)
        }
        return []
    }

    private static func treeComputerItems(tree: ConversationTree, input: HomeListInput) -> [HomeListItem] {
        var items: [HomeListItem] = []
        for machine in tree.machines {
            let notSeen = machine.stateLabel == L10n.Inventory.notSeenRecently
            let expanded = input.expandedMachines.contains(machine.serverId)
            let header = homeComputerHeader(machine)
            // #740: while a connect runs or after it failed, the header says so and a tap on it connects.
            let connect = machine.connected ? nil : machine.connect
            items.append(HomeListItem(
                id: "computer:\(machine.serverId)", kind: .computerHeader,
                title: machine.serverName, subtitle: connect == nil ? machine.stateLabel : header.statusWord,
                count: machine.conversations.count, depth: 0, isExpanded: expanded,
                asksToConnect: machine.asksToConnect || connect != nil, computer: header,
                isConnected: machine.connected
            ))
            if connect != nil, !header.detail.isEmpty {
                items.append(HomeListItem(id: "connect-note:\(machine.serverId)", kind: .listNote, title: header.detail, depth: 1))
            }
            // D4: an offline computer shows one compact Reconnect row (its open sessions, if any, stay listed).
            if case .failed? = connect {
                items.append(HomeListItem(id: "reconnect:\(machine.serverId)", kind: .reconnect, title: L10n.Common.retry, depth: 1))
            } else if connect == nil, !machine.connected, !machine.asksToConnect {
                items.append(HomeListItem(id: "reconnect:\(machine.serverId)", kind: .reconnect, title: L10n.Common.reconnect, depth: 1))
            }
            let note = input.listNote?.hostId == machine.serverId ? input.listNote : nil
            if let text = note?.text, !text.isEmpty {
                items.append(HomeListItem(id: "list-note:\(machine.serverId)", kind: .listNote, title: text, depth: 1))
            }
            if notSeen { continue }
            if expanded {
                for group in preferredFirst(machine.groups, note?.prefer) {
                    if input.presentation != .sidebar && group.kind == .pinned { continue }
                    let scopedId = "\(machine.serverId)/\(group.id)"
                    let collapsed: Bool
                    if group.kind == .shells {
                        collapsed = !(input.expandedGroups.contains(group.id) || input.expandedGroups.contains(scopedId))
                    } else {
                        collapsed = input.collapsedGroups.contains(group.id) || input.collapsedGroups.contains(scopedId)
                    }
                    let title = group.kind == .shells ? otherTerminalsLabel(group.conversations.count) : group.label
                    let groupDepth = 1
                    items.append(HomeListItem(
                        id: "group:\(scopedId)", kind: group.kind == .shells ? .otherTerminals : .groupHeader,
                        title: title, subtitle: group.subtitle ?? "", count: group.conversations.count,
                        depth: groupDepth, isExpanded: !collapsed
                    ))
                    if collapsed { continue }
                    for conversation in group.conversations {
                        let data = homeTreeRowData(conversation, hostName: machine.serverName, now: input.now,
                                                   serverId: machine.serverId, showsHostName: false)
                        items.append(HomeListItem(id: "tree:\(scopedId)/\(conversation.id)", kind: .treeRow,
                                                  title: data.title, depth: groupDepth + 1, tree: data,
                                                  selection: conversation.id))
                        if !conversation.helpers.isEmpty {
                            items.append(contentsOf: treeHelperItems(
                                for: conversation, machine: machine, input: input,
                                prefix: "tree:\(scopedId)", parentDepth: groupDepth + 1, showsHostName: false))
                        }
                    }
                }
            }
        }
        return items
    }

    /// The groups of the task's multiplexer first (Dart picker `prefer`); otherwise the tree's own order. Stable.
    private static func preferredFirst(_ groups: [TreeGroup], _ prefer: RemoteSessionManager?) -> [TreeGroup] {
        guard let prefer else { return groups }
        func matches(_ group: TreeGroup) -> Bool {
            switch prefer {
            case .hc: return group.kind == .hcSpace || group.kind == .pinned
            case .tmux: return group.kind == .tmuxSession
            default: return group.conversations.contains { $0.target?.manager == prefer }
            }
        }
        return groups.filter(matches) + groups.filter { !matches($0) }
    }

    private static func declaredComputerItems(input: HomeListInput, unread: (AgentEntry) -> Bool) -> [HomeListItem] {
        var items: [HomeListItem] = []
        let multi = input.computers.count > 1
        for computer in input.computers {
            let expanded = !multi || input.expandedMachines.contains(computer.id)
            if multi {
                let subtitle = [computer.stateLabel, computer.asOfText].compactMap { $0 }.joined(separator: " · ")
                let header = HomeComputerHeaderData(
                    serverId: computer.id, name: computer.name, statusWord: computer.stateLabel ?? "",
                    tone: computer.stateLabel == L10n.Home.connected ? .success : .idle, canAddSession: false)
                items.append(HomeListItem(id: "computer:\(computer.id)", kind: .computerHeader, title: computer.name, subtitle: subtitle, isExpanded: expanded, computer: header))
            }
            if expanded {
                let hostEntries = input.entries.filter { $0.hostId == computer.id }
                if !hostEntries.isEmpty {
                    items.append(contentsOf: groupedEntryItems(hostId: computer.id, hostName: computer.name, entries: hostEntries, input: input, unread: unread, grouped: multi))
                }
            }
        }
        let known = Set(input.computers.map(\.id))
        let extra = input.entries.filter { !known.contains($0.hostId) }
        if !extra.isEmpty {
            items.append(contentsOf: entryComputerItems(input: input, unread: unread, onlyEntries: extra))
        }
        return items
    }

    private static func entryComputerItems(input: HomeListInput, unread: (AgentEntry) -> Bool, onlyEntries: [AgentEntry]? = nil) -> [HomeListItem] {
        let entries = onlyEntries ?? input.entries
        var hosts: [String] = []
        var byHost: [String: [AgentEntry]] = [:]
        for entry in entries {
            if byHost[entry.hostId] == nil { hosts.append(entry.hostId) }
            byHost[entry.hostId, default: []].append(entry)
        }
        hosts.sort { a, b in
            let at = byHost[a]?.compactMap { $0.conversation.since }.max() ?? Date.distantPast
            let bt = byHost[b]?.compactMap { $0.conversation.since }.max() ?? Date.distantPast
            return at > bt || (at == bt && a < b)
        }
        let multi = hosts.count > 1
        var items: [HomeListItem] = []
        for hostId in hosts {
            let hostEntries = byHost[hostId] ?? []
            let hostName = hostEntries.first?.hostName ?? hostId
            let expanded = !multi || input.expandedMachines.contains(hostId)
            if multi {
                let asOf = hostEntries.compactMap(\.asOf).max().flatMap { homeAsOfLabel($0, now: input.now) }
                let header = HomeComputerHeaderData(serverId: hostId, name: hostName, statusWord: asOf ?? L10n.Home.sessionsCount(hostEntries.count),
                                                    tone: .idle, canAddSession: false)
                items.append(HomeListItem(id: "computer:\(hostId)", kind: .computerHeader, title: hostName, subtitle: asOf ?? L10n.Home.sessionsCount(hostEntries.count), count: hostEntries.count, isExpanded: expanded, computer: header))
            }
            if expanded {
                items.append(contentsOf: groupedEntryItems(hostId: hostId, hostName: hostName, entries: hostEntries, input: input, unread: unread, grouped: multi))
            }
        }
        return items
    }

    private static func groupedEntryItems(hostId: String, hostName: String, entries: [AgentEntry], input: HomeListInput, unread: (AgentEntry) -> Bool, grouped: Bool) -> [HomeListItem] {
        let ids = Set(entries.map(\.id))
        var helpersByParent: [String: [AgentEntry]] = [:]
        var tops: [AgentEntry] = []
        for entry in entries {
            if let parent = entry.conversation.parent, parent != entry.id, ids.contains(parent) {
                helpersByParent[parent, default: []].append(entry)
            } else {
                tops.append(entry)
            }
        }
        func project(_ entry: AgentEntry) -> String {
            entry.conversation.group?.name ?? entry.conversation.folderName ?? entry.conversation.mux
        }
        var order: [String] = []
        var byProject: [String: [AgentEntry]] = [:]
        for entry in tops {
            let key = project(entry)
            if byProject[key] == nil { order.append(key) }
            byProject[key, default: []].append(entry)
        }
        var items: [HomeListItem] = []
        for key in order {
            let rows = byProject[key] ?? []
            let groupDepth = grouped ? 1 : 0
            items.append(HomeListItem(id: "group:\(hostId)/\(key)", kind: .groupHeader, title: key, subtitle: "", count: rows.count, depth: groupDepth, isExpanded: true))
            for entry in rows.sorted(by: homeEntryComesFirst) where !input.collapsedGroups.contains(key) && !input.collapsedGroups.contains("\(hostId)/\(key)") {
                var withHelpers = entry
                if entry.helpers.isEmpty, let helpers = helpersByParent[entry.id] {
                    withHelpers = entry.copyWith(helpers: helpers)
                }
                let data = homeAgentRowData(entry: withHelpers, unread: unread(withHelpers), now: input.now, compact: input.compact, grouped: grouped)
                items.append(HomeListItem(id: "tree:\(hostId)/\(key)/\(entry.id)", kind: .agentRow, title: data.title, depth: groupDepth + 1, agent: data))
                items.append(contentsOf: helperItems(for: withHelpers, input: input, prefix: "tree:\(hostId)/\(key)", parentDepth: groupDepth + 1))
            }
        }
        return items
    }
}


/// Only recognized envelopes change presentation. The inventory still owns the original text.
func homeHcDisplayText(_ text: String) -> String {
    HcMessageFormatter.parseDocument(text).map {
        switch $0 {
        case let .plain(span): span
        case let .hcMessage(message): message.body
        }
    }.joined()
}
