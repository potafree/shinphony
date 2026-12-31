import Foundation
import ShinL10n

public struct TreeFoldState: Equatable, Sendable, Codable {
    public var collapsedGroupIds: Set<String>
    public var expandedMachineIds: Set<String>
    public var expandedHelperIds: Set<String>

    public init(
        collapsedGroupIds: Set<String> = [],
        expandedMachineIds: Set<String> = [],
        expandedHelperIds: Set<String> = []
    ) {
        self.collapsedGroupIds = collapsedGroupIds
        self.expandedMachineIds = expandedMachineIds
        self.expandedHelperIds = expandedHelperIds
    }

    public func isGroupCollapsed(_ id: String) -> Bool {
        collapsedGroupIds.contains(id)
    }

    public mutating func setGroupCollapsed(_ id: String, collapsed: Bool) {
        if collapsed {
            collapsedGroupIds.insert(id)
        } else {
            collapsedGroupIds.remove(id)
        }
    }

    public mutating func setMachineExpanded(_ serverId: String, expanded: Bool) {
        if expanded {
            expandedMachineIds.insert(serverId)
        } else {
            expandedMachineIds.remove(serverId)
        }
    }

    public func helpersExpanded(_ conversationId: String) -> Bool {
        expandedHelperIds.contains(conversationId)
    }

    public mutating func setHelpersExpanded(_ conversationId: String, expanded: Bool) {
        if expanded {
            expandedHelperIds.insert(conversationId)
        } else {
            expandedHelperIds.remove(conversationId)
        }
    }

    public mutating func expandHelperParents(_ ids: some Collection<String>) {
        expandedHelperIds.formUnion(ids)
    }

    public mutating func reveal(_ location: TreeConversationLocation) {
        collapsedGroupIds.remove("machine:\(location.machine.serverId)")
        collapsedGroupIds.remove(location.group.id)
        expandedMachineIds.insert(location.machine.serverId)
        if let parent = location.parent {
            expandedHelperIds.insert(parent.id)
        }
    }
}

public func treeShowsComputerLevel(_ tree: ConversationTree) -> Bool {
    tree.machines.count > 1
}

public func flattenedTreeGroups(_ tree: ConversationTree) -> [TreeGroup] {
    tree.machines.flatMap(\.groups)
}

public func otherTerminalConversations(_ machine: TreeMachine) -> [TreeConversation] {
    machine.groups.filter { $0.kind == .shells }.flatMap(\.conversations)
}

public func otherTerminalsLabel(_ count: Int) -> String {
    L10n.Inventory.otherTerminals(count)
}

public let treeOlderAfter: TimeInterval = 24 * 60 * 60

public func olderConversations(_ machine: TreeMachine, now: Date) -> [TreeConversation] {
    let cutoff = now.addingTimeInterval(-treeOlderAfter)
    return machine.conversations.filter { conversation in
        guard let updatedAt = conversation.updatedAt else { return false }
        return updatedAt < cutoff
    }
}

public func olderLabel(_ count: Int) -> String {
    L10n.Inventory.older(count)
}
