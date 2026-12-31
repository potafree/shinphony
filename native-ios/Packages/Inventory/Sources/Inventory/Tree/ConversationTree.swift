import Foundation
import ShinL10n
import ShinModels

public func conversationActivityLabel(_ activity: String?) -> String {
    switch activity {
    case "working": return L10n.Inventory.working
    case "blocked": return L10n.Inventory.needsYou
    case "question": return L10n.Inventory.question
    case "approval": return L10n.Inventory.approval
    case "failed": return L10n.Inventory.failed
    case "done": return L10n.Inventory.done
    case "idle": return L10n.Inventory.idle
    case "error": return L10n.Inventory.error
    default: return ""
    }
}

public enum TreeGroupKind: Sendable, Equatable {
    case pinned, hcSpace, tmuxSession, other, shells
}

public func listedAgainInTree(_ kind: TreeGroupKind, _ target: RemoteSessionTarget?) -> Bool {
    false
}

public func treeKeyScope(kind: TreeGroupKind, groupId: String, target: RemoteSessionTarget?) -> String {
    listedAgainInTree(kind, target) ? "@\(groupId)" : ""
}

public struct TreePane: Equatable, Sendable {
    public var id: String
    public var title: String
    public var command: String?
    public var directory: String?
    public var active: Bool

    public init(id: String, title: String, command: String? = nil, directory: String? = nil, active: Bool = false) {
        self.id = id
        self.title = title
        self.command = command
        self.directory = directory
        self.active = active
    }
}

public struct TreeConversation: Equatable, Sendable {
    public var id: String
    public var title: String
    public var rawTitle: String
    public var displayQualifier: String?
    public var target: RemoteSessionTarget?
    public var agent: String?
    public var activity: String?
    public var message: String?
    public var updatedAt: Date?
    public var isOpen: Bool
    public var panes: [TreePane]
    public var helpers: [TreeConversation]
    public var isHelper: Bool
    public var isCurrent: Bool
    /// A connect the person started is under way (#810): Home shows an inline spinner instead of a status dot.
    public var isConnecting: Bool

    public init(
        id: String, title: String, target: RemoteSessionTarget? = nil, agent: String? = nil,
        activity: String? = nil, message: String? = nil, updatedAt: Date? = nil,
        isOpen: Bool = false, panes: [TreePane] = [], helpers: [TreeConversation] = [],
        isHelper: Bool = false, isCurrent: Bool = false, isConnecting: Bool = false, rawTitle: String? = nil, displayQualifier: String? = nil
    ) {
        self.id = id
        self.title = title
        self.rawTitle = rawTitle ?? title
        self.displayQualifier = displayQualifier
        self.target = target
        self.agent = agent
        self.activity = activity
        self.message = message
        self.updatedAt = updatedAt
        self.isOpen = isOpen
        self.panes = panes
        self.helpers = helpers
        self.isHelper = isHelper
        self.isCurrent = isCurrent
        self.isConnecting = isConnecting
    }

    public var hasHelpers: Bool { !helpers.isEmpty }
    public var workingHelpers: Int { helpers.filter { $0.activity == "working" }.count }

    public var helperSummary: String {
        if helpers.count == 1 {
            return workingHelpers == 0 ? L10n.Inventory.helperOne : L10n.Inventory.helperOneWorking(workingHelpers)
        }
        return workingHelpers == 0
            ? L10n.Inventory.helpers(helpers.count)
            : L10n.Inventory.helpersWorking(helpers.count, workingHelpers)
    }

    public var activityLabel: String { conversationActivityLabel(activity) }

    public var isFinished: Bool { target?.isHcFinished == true }

    public var isUnread: Bool { target?.isHcUnread == true }

    public var statusLabel: String {
        if let target, target.isHcFinished {
            if let code = target.hcExitCode, code != 0 {
                return L10n.Inventory.exitedCode(Int(code))
            }
            switch target.hcReason {
            case "killed": return L10n.Inventory.killed
            case "signaled": return L10n.Inventory.signaled
            case "holder_lost": return L10n.Inventory.lost
            case "server_stop", "stopped_by_restart", "host_shutdown": return L10n.Inventory.stopped
            default: return L10n.Inventory.exited
            }
        }
        return activityLabel
    }

    public var semanticsLabel: String {
        var parts = [title]
        let label = statusLabel
        if !label.isEmpty { parts.append(label.lowercased()) }
        if isUnread { parts.append(L10n.Inventory.unread) }
        if isOpen { parts.append(L10n.Inventory.inTab) }
        return parts.joined(separator: ", ")
    }

    public func copyWith(title: String? = nil, activity: String? = nil, isOpen: Bool? = nil, helpers: [TreeConversation]? = nil) -> TreeConversation {
        TreeConversation(
            id: id, title: title ?? self.title, target: target, agent: agent,
            activity: activity ?? self.activity, message: message, updatedAt: updatedAt,
            isOpen: isOpen ?? self.isOpen, panes: panes, helpers: helpers ?? self.helpers,
            isHelper: isHelper, isCurrent: isCurrent, isConnecting: isConnecting, rawTitle: rawTitle, displayQualifier: displayQualifier)
    }
}

public struct TreeGroup: Equatable, Sendable {
    public var id: String
    public var label: String
    public var kind: TreeGroupKind
    public var conversations: [TreeConversation]
    public var pinned: Bool
    public var subtitle: String?

    public init(id: String, label: String, kind: TreeGroupKind, conversations: [TreeConversation], pinned: Bool = false, subtitle: String? = nil) {
        self.id = id
        self.label = label
        self.kind = kind
        self.conversations = conversations
        self.pinned = pinned
        self.subtitle = subtitle
    }

    public var updatedAt: Date? {
        conversations.compactMap(\.updatedAt).max()
    }

    public func copyWith(conversations: [TreeConversation]? = nil) -> TreeGroup {
        TreeGroup(
            id: id, label: label, kind: kind,
            conversations: conversations ?? self.conversations,
            pinned: pinned, subtitle: subtitle)
    }
}

/// Two short lines about a connect that could not reach a computer: which one, and what to check (#740).
public struct TreeConnectNote: Equatable, Hashable, Sendable {
    public var status: String
    public var detail: String

    public init(status: String, detail: String) {
        self.status = status
        self.detail = detail
    }
}

/// What the person should see of a computer's connect while it is not connected (#740).
public enum TreeConnectState: Equatable, Hashable, Sendable {
    /// A connect the person started is under way; the note is the cause of its last failed round, if one failed.
    case connecting(TreeConnectNote?)
    /// The last connect or read could not reach it.
    case failed(TreeConnectNote)
}

public struct TreeMachine: Equatable, Sendable {
    public var server: ServerProfile
    public var connected: Bool
    public var stateLabel: String
    public var groups: [TreeGroup]
    public var history: [TreeConversation]
    public var error: String?
    /// Set by `ConversationTree.markingConnect`; nil for a connected computer.
    public var connect: TreeConnectState?

    public init(
        server: ServerProfile,
        connected: Bool,
        stateLabel: String,
        groups: [TreeGroup],
        history: [TreeConversation] = [],
        error: String? = nil
    ) {
        self.server = server
        self.connected = connected
        self.stateLabel = stateLabel
        self.groups = groups
        self.history = history
        self.error = error
    }

    public var serverId: String { server.id }
    public var serverName: String { server.name }

    public var conversations: [TreeConversation] {
        var seen: Set<String> = []
        var out: [TreeConversation] = []
        for group in groups {
            for conversation in group.conversations where seen.insert(conversation.id).inserted {
                out.append(conversation)
            }
        }
        return out
    }

    public var isEmpty: Bool { groups.allSatisfy { $0.conversations.isEmpty } && history.isEmpty }

    /// Its header asks the person to connect (a host key to trust or a credential to enter).
    public var asksToConnect: Bool { stateLabel == ConversationTree.tapToConnectLabel }

    public func copyWith(
        connected: Bool? = nil,
        stateLabel: String? = nil,
        groups: [TreeGroup]? = nil,
        history: [TreeConversation]? = nil,
        error: String? = nil
    ) -> TreeMachine {
        var copy = TreeMachine(
            server: server,
            connected: connected ?? self.connected,
            stateLabel: stateLabel ?? self.stateLabel,
            groups: groups ?? self.groups,
            history: history ?? self.history,
            error: error)
        copy.connect = copy.connected ? nil : connect
        return copy
    }
}

public struct TreeConversationLocation: Sendable {
    public var machine: TreeMachine
    public var group: TreeGroup
    public var conversation: TreeConversation
    public var parent: TreeConversation?

    public init(machine: TreeMachine, group: TreeGroup, conversation: TreeConversation, parent: TreeConversation? = nil) {
        self.machine = machine
        self.group = group
        self.conversation = conversation
        self.parent = parent
    }
}

public struct OpenConversation: Equatable, Sendable {
    public var id: String
    public var title: String
    public var hasCustomTitle: Bool?
    public var livePresentationTarget: RemoteSessionTarget?
    public var acceptsDiscoveryName: Bool
    public var target: RemoteSessionTarget?
    public var agent: String?
    public var activity: String?
    public var message: String?
    public var updatedAt: Date?
    /// #810: the registry session is still connecting; propagated onto its `TreeConversation`.
    public let isConnecting: Bool

    public init(id: String, title: String, target: RemoteSessionTarget? = nil, agent: String? = nil, activity: String? = nil, message: String? = nil, updatedAt: Date? = nil, isConnecting: Bool = false, hasCustomTitle: Bool? = nil, livePresentationTarget: RemoteSessionTarget? = nil, acceptsDiscoveryName: Bool = true) {
        self.id = id
        self.title = title
        self.hasCustomTitle = hasCustomTitle
        self.livePresentationTarget = livePresentationTarget
        self.acceptsDiscoveryName = acceptsDiscoveryName
        self.target = target
        self.agent = agent
        self.activity = activity
        self.message = message
        self.updatedAt = updatedAt
        self.isConnecting = isConnecting
    }
}

public struct MachineTreeInput: Sendable {
    public var server: ServerProfile
    public var connected: Bool
    public var open: [OpenConversation]
    public var discovered: [RemoteSessionTarget]
    public var tmuxWindows: [TreeTmuxWindow]
    public var stateLabel: String?
    public var error: String?
    public var agentRows: [AgentConversation]

    public init(
        server: ServerProfile, connected: Bool,
        open: [OpenConversation] = [], discovered: [RemoteSessionTarget] = [],
        tmuxWindows: [TreeTmuxWindow] = [], stateLabel: String? = nil,
        error: String? = nil, agentRows: [AgentConversation] = []
    ) {
        self.server = server
        self.connected = connected
        self.open = open
        self.discovered = discovered
        self.tmuxWindows = tmuxWindows
        self.stateLabel = stateLabel
        self.error = error
        self.agentRows = agentRows
    }
}

private func treeConversationMatches(_ conversation: TreeConversation, _ needle: String) -> Bool {
    conversation.title.lowercased().contains(needle)
        || SessionDisplayTitle.matchesHarness(conversation.agent, query: needle)
        || (conversation.agent ?? "").lowercased().contains(needle)
        || (conversation.target?.name ?? "").lowercased().contains(needle)
        || (conversation.message ?? "").lowercased().contains(needle)
        || conversation.statusLabel.lowercased().contains(needle)
        || (conversation.target?.hcSpace ?? "").lowercased().contains(needle)
        || (conversation.target?.directory ?? "").lowercased().contains(needle)
}

public struct ConversationTree: Sendable {
    public static let historySelectionPrefix = "history:"

    public static func makeHistorySelection(serverId: String, address: String) -> String {
        "\(historySelectionPrefix)\(serverId)/\(address)"
    }

    public var machines: [TreeMachine]

    public init(machines: [TreeMachine] = []) {
        self.machines = machines
    }

    public var isEmpty: Bool { machines.allSatisfy(\.isEmpty) }

    public static var tapToConnectLabel: String { L10n.Inventory.tapToConnect }

    /// Computers without a connected tab whose silent read needs the person say so in their state.
    public func markingNeedsUser(_ serverIds: Set<String>) -> ConversationTree {
        ConversationTree(machines: machines.map { machine in
            guard !machine.connected, serverIds.contains(machine.serverId) else { return machine }
            return machine.copyWith(stateLabel: Self.tapToConnectLabel, error: machine.error)
        })
    }

    /// Computers without a connected tab carry what is known of their connect: in flight, or why it failed (#740).
    public func markingConnect(_ states: [String: TreeConnectState]) -> ConversationTree {
        ConversationTree(machines: machines.map { machine in
            var machine = machine
            machine.connect = machine.connected ? nil : states[machine.serverId]
            return machine
        })
    }

    public static func build(
        _ inputs: [MachineTreeInput], customTitles: [String: [String: String]] = [:]
    ) -> ConversationTree {
        ConversationTree(machines: inputs.map {
            TreeBuilder.machine($0, customTitles: customTitles[$0.server.id] ?? [:])
        })
    }

    public static func machine(
        _ input: MachineTreeInput, customTitles: [String: String] = [:]
    ) -> TreeMachine {
        TreeBuilder.machine(input, customTitles: customTitles)
    }

    public func location(of conversationId: String) -> TreeConversationLocation? {
        var byTarget: TreeConversationLocation?
        for machine in machines {
            for group in machine.groups {
                for conversation in group.conversations {
                    if conversation.id == conversationId {
                        return TreeConversationLocation(machine: machine, group: group, conversation: conversation)
                    }
                    for helper in conversation.helpers where helper.id == conversationId {
                        return TreeConversationLocation(machine: machine, group: group, conversation: helper, parent: conversation)
                    }
                    if conversation.target?.identity == conversationId,
                       byTarget == nil || (conversation.isCurrent && byTarget?.conversation.isCurrent != true) {
                        byTarget = TreeConversationLocation(machine: machine, group: group, conversation: conversation)
                    }
                }
            }
        }
        return byTarget
    }

    /// Server-scoped lookup (#835): two computers can share one raw tmux / `hc` identity, so a caller that knows the
    /// computer resolves within it and never returns the first machine's same identity.
    public func location(of conversationId: String, serverId: String) -> TreeConversationLocation? {
        guard let machine = machines.first(where: { $0.serverId == serverId }) else { return nil }
        var byTarget: TreeConversationLocation?
        for group in machine.groups {
            for conversation in group.conversations {
                if conversation.id == conversationId {
                    return TreeConversationLocation(machine: machine, group: group, conversation: conversation)
                }
                for helper in conversation.helpers where helper.id == conversationId {
                    return TreeConversationLocation(machine: machine, group: group, conversation: helper, parent: conversation)
                }
                if conversation.target?.identity == conversationId,
                   byTarget == nil || (conversation.isCurrent && byTarget?.conversation.isCurrent != true) {
                    byTarget = TreeConversationLocation(machine: machine, group: group, conversation: conversation)
                }
            }
        }
        return byTarget
    }

    /// Resolves a `"history:<serverId>/<address>"` selection for Wave 2 History viewer / reopen wiring.
    public func historyLocation(of selection: String) -> (machine: TreeMachine, conversation: TreeConversation)? {
        guard selection.hasPrefix(Self.historySelectionPrefix) else { return nil }
        let body = String(selection.dropFirst(Self.historySelectionPrefix.count))
        guard let slash = body.firstIndex(of: "/") else { return nil }
        let serverId = String(body[..<slash])
        let key = String(body[body.index(after: slash)...])
        guard let machine = machines.first(where: { $0.serverId == serverId }) else { return nil }
        guard let conv = machine.history.first(where: { $0.target?.name == key || $0.id == key }) else { return nil }
        return (machine, conv)
    }

    public func helperParentIdsMatching(_ query: String) -> Set<String> {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if needle.isEmpty { return [] }
        var ids: Set<String> = []
        for machine in machines {
            for group in machine.groups {
                for conversation in group.conversations
                where conversation.helpers.contains(where: { treeConversationMatches($0, needle) }) {
                    ids.insert(conversation.id)
                }
            }
        }
        return ids
    }

    public func search(_ query: String) -> ConversationTree {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if needle.isEmpty { return self }
        func hitDeep(_ c: TreeConversation) -> Bool {
            treeConversationMatches(c, needle) || c.helpers.contains { treeConversationMatches($0, needle) }
        }
        var out: [TreeMachine] = []
        for machine in machines {
            let nameHit = machine.serverName.lowercased().contains(needle)
            let groupHit = machine.groups.contains {
                $0.label.lowercased().contains(needle) || $0.conversations.contains(where: hitDeep)
            }
            let matchedHistory = machine.history.filter { treeConversationMatches($0, needle) }
            guard nameHit || groupHit || !matchedHistory.isEmpty else { continue }
            if nameHit {
                out.append(machine)
                continue
            }
            var groups: [TreeGroup] = []
            for group in machine.groups {
                if group.label.lowercased().contains(needle) {
                    groups.append(group)
                } else if group.conversations.contains(where: hitDeep) {
                    var kept: [TreeConversation] = []
                    for conversation in group.conversations {
                        if treeConversationMatches(conversation, needle) {
                            kept.append(conversation)
                        } else if conversation.helpers.contains(where: { treeConversationMatches($0, needle) }) {
                            kept.append(conversation.copyWith(
                                helpers: conversation.helpers.filter { treeConversationMatches($0, needle) }))
                        }
                    }
                    groups.append(group.copyWith(conversations: kept))
                }
            }
            out.append(machine.copyWith(groups: groups, history: matchedHistory))
        }
        return ConversationTree(machines: out)
    }
}

private struct TreeEntry {
    var open: OpenConversation?
    /// The tab's own stored target, or the discovered row for a discovered-only entry.
    var primary: RemoteSessionTarget?
    /// The matching row of the latest discovery read (nil when there is none).
    var read: RemoteSessionTarget?
    var agentRow: AgentConversation?
    var customTitle: String?

    /// The target the tree groups and shows. Activity and message keep their newer-wins resolution in
    /// `resolvedState`; the pin label always comes from a matching discovery row, which is the latest live
    /// `terminal.list` from the host. `terminal.label` changes `herdr.pinned` without moving `observedAt`, so a tab
    /// read and the discovery row can share a timestamp — or the row can even be older when the tab's `status_ms`
    /// cleared back to `created_ms`. Either way the live row owns the pin, or an already-open session kept its old
    /// pin forever (#829).
    var target: RemoteSessionTarget? {
        let base: RemoteSessionTarget?
        if let read, isNewer(read.observedAt, than: primary?.observedAt) || primary?.observedAt == nil {
            base = read
        } else {
            base = primary ?? read
        }
        guard var base else { return nil }
        if let read, read.manager == .hc, base.manager == .hc, read.sameIdentity(base) {
            base.hcPinned = read.hcPinned
        }
        return base
    }
    var effectiveTarget: RemoteSessionTarget? { target }

    var tmuxSessionCustomTitle: String? {
        if open?.hasCustomTitle == true, let openTitle = open?.title {
            return openTitle
        }
        return customTitle
    }

    var id: String { effectiveTarget?.identity ?? "tab:\(open!.id)" }
    var title: String {
        if open?.hasCustomTitle == true, let openTitle = open?.title {
            return openTitle
        }
        if let customTitle {
            return customTitle
        }
        let binding = open?.target ?? primary ?? read
        guard binding?.manager == .hc else { return open?.title ?? effectiveTarget?.title ?? "Shell" }
        return SessionDisplayTitle.resolve(openTitle: open?.title, hasCustomTitle: open?.hasCustomTitle,
                                           target: binding, liveTarget: open?.livePresentationTarget ?? (open?.acceptsDiscoveryName == false ? nil : read)).primary
    }
    var agent: String? { open?.agent ?? effectiveTarget?.agent }

    private var resolvedState: (activity: String?, message: String?) {
        var state: (String?, String?)
        var at: Date?
        if let open {
            state = (open.activity ?? target?.activity, open.message ?? target?.hcMessage)
            at = open.target?.observedAt
        } else {
            state = (target?.activity, target?.hcMessage)
            at = target?.observedAt
        }
        if let read, isNewer(read.observedAt, than: at) {
            state = (read.activity, read.hcMessage)
            at = read.observedAt
        }
        if let row = agentRow, let rowActivity = treeActivity(row.state), isNewer(row.since, than: at) {
            state = (rowActivity, row.message)
        }
        return state
    }

    var activity: String? { resolvedState.activity }
    var message: String? { resolvedState.message }
    var updatedAt: Date? {
        if let tgt = effectiveTarget, tgt.manager == .hc, let observed = tgt.observedAt {
            return observed
        }
        return open?.updatedAt ?? effectiveTarget?.observedAt
    }
    var isOpen: Bool { open != nil }

    func conversation(helpers: [TreeConversation] = [], isHelper: Bool = false) -> TreeConversation {
        TreeConversation(
            id: id, title: title, target: effectiveTarget, agent: agent, activity: activity,
            message: message, updatedAt: updatedAt, isOpen: isOpen,
            helpers: helpers, isHelper: isHelper, isConnecting: open?.isConnecting ?? false,
            rawTitle: open?.title ?? effectiveTarget?.rawTitle ?? title)
    }
}

private func isNewer(_ candidate: Date?, than: Date?) -> Bool {
    guard let candidate else { return false }
    return than == nil || candidate > than!
}


private func treeActivity(_ state: AgentState) -> String? {
    switch state {
    case .question, .approval: return "blocked"
    case .working: return "working"
    case .done: return "done"
    case .failed: return "error"
    case .idle: return "idle"
    case .unknown: return nil
    }
}

private final class GroupDraft {
    var id: String
    var label: String
    var kind: TreeGroupKind
    var subtitle: String?
    var pinned: Bool
    var conversations: [TreeConversation] = []

    init(id: String, label: String, kind: TreeGroupKind, pinned: Bool, subtitle: String? = nil) {
        self.id = id
        self.label = label
        self.kind = kind
        self.pinned = pinned
        self.subtitle = subtitle
    }

    var updatedAt: Date? { conversations.compactMap(\.updatedAt).max() }
}

private enum TreeBuilder {
    static func sortedConversations(_ conversations: [TreeConversation]) -> [TreeConversation] {
        conversations.sorted { a, b in
            let at = a.updatedAt ?? Date(timeIntervalSince1970: 0)
            let bt = b.updatedAt ?? Date(timeIntervalSince1970: 0)
            if at != bt { return bt < at }
            return a.rawTitle.lowercased() < b.rawTitle.lowercased()
        }
    }

    static func stateLabel(_ input: MachineTreeInput) -> String {
        if !input.connected { return L10n.Inventory.notConnected }
        let tabs = input.open.count
        return tabs == 1 ? L10n.Inventory.oneTabConnected : L10n.Inventory.tabsConnected(tabs)
    }

    static func windowConversation(
        _ window: TreeTmuxWindow, session: RemoteSessionTarget, entry: TreeEntry, windowCount: Int = 1
    ) -> TreeConversation {
        let trimmed = window.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let windowTitle = trimmed.isEmpty ? L10n.Inventory.window(window.index) : trimmed
        let title: String
        if let custom = entry.tmuxSessionCustomTitle {
            title = windowCount == 1 ? custom : "\(custom) · \(windowTitle)"
        } else {
            title = windowTitle
        }
        var panes: [TreePane] = []
        if window.panes.count > 1 {
            panes = window.panes.map {
                TreePane(
                    id: "\(window.index).\($0.index)",
                    title: $0.command ?? L10n.Inventory.pane($0.index),
                    command: $0.command, directory: $0.directory, active: $0.active)
            }
        }
        return TreeConversation(
            id: "\(session.identity):w\(window.index)", title: title, target: session,
            updatedAt: entry.updatedAt, isOpen: entry.isOpen,
            panes: panes, isCurrent: window.active,
            rawTitle: windowTitle)
    }

    static func machine(_ input: MachineTreeInput, customTitles: [String: String] = [:]) -> TreeMachine {
        func agentRowFor(_ target: RemoteSessionTarget?) -> AgentConversation? {
            guard let target else { return nil }
            return input.agentRows.first {
                $0.matchesTarget(multiplexer: target.manager.rawValue, name: target.name, title: target.rawTitle)
            }
        }
        func customTitleFor(_ target: RemoteSessionTarget?) -> String? {
            guard let target else { return nil }
            return SessionTitleSanitizer.customTitle(for: target, in: customTitles)
        }

        let liveDiscovered = input.discovered.filter { !$0.isHcFinished }
        let finishedDiscovered = input.discovered.filter(\.isHcFinished)

        var entries: [TreeEntry] = []
        for conversation in input.open {
            let target = conversation.target
            let read = target.flatMap { tgt in
                liveDiscovered.first { $0.sameIdentity(tgt) }
            }
            entries.append(TreeEntry(
                open: conversation, primary: target, read: read,
                agentRow: agentRowFor(target), customTitle: customTitleFor(target ?? read)))
        }
        for target in liveDiscovered {
            let duplicateOpen = input.open.contains {
                $0.target?.sameIdentity(target) == true
            }
            if duplicateOpen { continue }
            if entries.contains(where: { $0.target?.sameIdentity(target) == true }) { continue }
            entries.append(TreeEntry(primary: target, agentRow: agentRowFor(target), customTitle: customTitleFor(target)))
        }

        var seenFinished: Set<String> = []
        var historyConversations: [TreeConversation] = []
        for target in finishedDiscovered {
            let duplicateOpen = input.open.contains { $0.target?.sameIdentity(target) == true }
            if duplicateOpen { continue }
            guard seenFinished.insert(target.identity).inserted else { continue }
            historyConversations.append(TreeEntry(primary: target, customTitle: customTitleFor(target)).conversation())
        }

        var windows: [String: [TreeTmuxWindow]] = [:]
        for window in input.tmuxWindows {
            windows[window.sessionName, default: []].append(window)
        }

        var drafts: [String: GroupDraft] = [:]
        var draftOrder: [String] = []
        func draft(_ key: String, _ make: () -> GroupDraft) -> GroupDraft {
            if let existing = drafts[key] { return existing }
            let created = make()
            drafts[key] = created
            draftOrder.append(key)
            return created
        }

        let hcEntries = entries.filter { $0.target?.manager == .hc }
        var hcByName: [String: TreeEntry] = [:]
        for entry in hcEntries {
            if let name = entry.target?.name, hcByName[name] == nil {
                hcByName[name] = entry
            }
        }
        var topLevelHc: [TreeEntry] = []
        var helperEntries: [String: [TreeEntry]] = [:]
        var unresolved: [TreeEntry] = []
        for entry in hcEntries {
            let parent = entry.target?.hcParent
            if parent == nil || parent == entry.target?.name || entry.target?.hcPinned == true {
                topLevelHc.append(entry)
                continue
            }
            var ancestor = parent!
            var visited: Set<String> = [entry.target!.name]
            var owner: TreeEntry?
            var hops = 0
            while hops < 3 {
                hops += 1
                if !visited.insert(ancestor).inserted { break }
                guard let candidate = hcByName[ancestor] else { break }
                let next = candidate.target?.hcParent
                if next == nil || next == candidate.target?.name || candidate.target?.hcPinned == true {
                    owner = candidate
                    break
                }
                ancestor = next!
            }
            if owner == nil {
                unresolved.append(entry)
            } else {
                helperEntries[ancestor, default: []].append(entry)
            }
        }

        let orderedEntries = topLevelHc + unresolved + entries.filter { $0.target?.manager != .hc }
        for entry in orderedEntries {
            let target = entry.target
            let helpers: [TreeConversation]
            if let name = target?.name, let list = helperEntries[name] {
                helpers = sortedConversations(list.map { $0.conversation(isHelper: true) })
            } else {
                helpers = []
            }
            let conversation = entry.conversation(helpers: helpers)

            if target?.manager == .hc, let target, target.hcPinned == true {
                draft("pinned") {
                    GroupDraft(id: "pinned", label: L10n.Inventory.pinned, kind: .pinned, pinned: true, subtitle: "herdr")
                }.conversations.append(conversation)
                continue
            }
            if target?.manager == .hc, let target {
                let id = target.hcSpaceId ?? target.hcSpace ?? "hc"
                draft("hc:\(id)") {
                    GroupDraft(
                        id: "hc:\(id)", label: target.hcSpace ?? "herdr",
                        kind: .hcSpace, pinned: false, subtitle: "herdr")
                }.conversations.append(conversation)
                continue
            }
            if target?.manager == .tmux, let target {
                let session = target.name
                let groupLabel = entry.tmuxSessionCustomTitle ?? session
                let group = draft("tmux:\(session)") {
                    GroupDraft(id: "tmux:\(session)", label: groupLabel, kind: .tmuxSession, pinned: false, subtitle: "tmux")
                }
                let sessionWindows = windows[session] ?? []
                if sessionWindows.isEmpty {
                    group.conversations.append(conversation)
                } else {
                    for window in sessionWindows {
                        group.conversations.append(windowConversation(
                            window, session: target, entry: entry, windowCount: sessionWindows.count))
                    }
                }
                continue
            }
            if target?.manager == .rex, let target, let session = target.rexSessionId {
                let label = target.rexSessionLabel ?? L10n.Inventory.rexSession(String(session.suffix(7)))
                draft("rex:\(session)") {
                    GroupDraft(id: "rex:\(session)", label: label, kind: .other, pinned: false, subtitle: "Rex")
                }.conversations.append(conversation)
                continue
            }
            if let target {
                let key = "\(target.manager.rawValue):\(target.name)"
                draft(key) {
                    GroupDraft(id: key, label: target.name, kind: .other, pinned: false, subtitle: target.manager.label)
                }.conversations.append(conversation)
                continue
            }
            draft("shells") {
                GroupDraft(id: "shells", label: L10n.Inventory.shells, kind: .shells, pinned: false)
            }.conversations.append(conversation)
        }

        var ordered = draftOrder.compactMap { drafts[$0] }
        let epoch = Date(timeIntervalSince1970: 0)
        ordered.sort { a, b in
            if a.pinned != b.pinned { return a.pinned }
            if (a.kind == .shells) != (b.kind == .shells) { return b.kind == .shells }
            let at = a.updatedAt ?? epoch
            let bt = b.updatedAt ?? epoch
            if at != bt { return bt < at }
            return a.label.lowercased() < b.label.lowercased()
        }

        // Compare unfiltered siblings before any search or expansion. Keep these qualifiers out of matching keys.
        let rows = ordered.flatMap(\.conversations)
        let all = rows + rows.flatMap(\.helpers)
        let unique = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let display = SessionDisplayTitle.disambiguate(unique.values.map {
            .init(id: $0.id, title: .init(primary: $0.title, harness: SessionDisplayTitle.harnessAliases($0.agent).first),
                  host: input.server.name, address: $0.target?.name ?? "")
        })
        func decorated(_ conversation: TreeConversation) -> TreeConversation {
            var copy = conversation
            copy.displayQualifier = display[copy.id]?.disambiguator
            copy.helpers = copy.helpers.map(decorated)
            return copy
        }
        return TreeMachine(
            server: input.server,
            connected: input.connected,
            stateLabel: input.stateLabel ?? stateLabel(input),
            groups: ordered.map {
                TreeGroup(
                    id: $0.id, label: $0.label, kind: $0.kind,
                    conversations: sortedConversations($0.conversations).map(decorated),
                    pinned: $0.pinned, subtitle: $0.subtitle)
            },
            history: sortedConversations(historyConversations),
            error: input.error)
    }
}
