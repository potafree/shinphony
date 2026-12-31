import AppCore
import Inventory
import ShinModels

public enum HomeRenameTarget: Equatable, Sendable {
    case openSession(id: String)
    case target(serverID: String, target: RemoteSessionTarget)
}

public enum HomeRenameResolver {
    public static func resolve(
        rowId: String, serverId: String?, tree: ConversationTree,
        sessions: [OpenSession], servers: [ServerProfile],
        agentEntries: [AgentEntry]
    ) -> HomeRenameTarget? {
        if rowId.hasPrefix("\(HomePushStatus.pushGroupId):") {
            return nil
        }
        switch HomeRouting.route(
            selection: rowId, serverID: serverId, tree: tree, sessions: sessions, servers: servers
        ) {
        case let .focus(sessionID):
            return .openSession(id: sessionID)
        case let .open(targetServerID, target):
            guard let target else { return nil }
            return .target(serverID: targetServerID, target: target)
        case .history, .addComputer:
            return nil
        case .none:
            break
        }
        let matchingEntries = agentEntries.filter { entry in
            entry.id == rowId && (serverId == nil || entry.hostId == serverId)
        }
        for entry in matchingEntries {
            let hostId = entry.hostId
            if let open = sessions.first(where: { session in
                guard session.serverID == hostId, let target = session.target else { return false }
                return entry.conversation.matchesTarget(
                    multiplexer: target.manager.rawValue, name: target.name, title: session.title)
            }) {
                return .openSession(id: open.id)
            }
            if let machine = tree.machines.first(where: { $0.serverId == hostId }),
               let conversation = (machine.conversations + machine.conversations.flatMap(\.helpers)).first(where: { conversation in
                   guard let target = conversation.target, !conversation.isFinished else { return false }
                   return entry.conversation.matchesTarget(
                       multiplexer: target.manager.rawValue, name: target.name, title: conversation.rawTitle)
               }),
               let target = conversation.target {
                if case let .focus(openID) = SessionRouting.pick(
                    serverID: hostId, target: target, snapshot: RegistrySnapshot(sessions: sessions)
                ) {
                    return .openSession(id: openID)
                }
                return .target(serverID: hostId, target: target)
            }
        }
        return nil
    }

    public static func prefillTitle(
        target resolved: HomeRenameTarget,
        fallbackTitle: String,
        sessions: [OpenSession],
        customTitles: [String: [String: String]],
        treeStore: HerdrTreeStore = .shared
    ) -> String {
        switch resolved {
        case let .openSession(id):
            guard let session = sessions.first(where: { $0.id == id }) else { return fallbackTitle }
            if session.hasCustomTitle == true { return session.title }
            if let target = session.target,
               let saved = SessionTitleSanitizer.customTitle(for: target, in: customTitles[session.serverID] ?? [:]) {
                return saved
            }
            if session.target?.manager == .tmux, !session.title.isEmpty {
                return session.title
            }
            return SessionDisplayTitle.resolve(
                openTitle: session.title, hasCustomTitle: session.hasCustomTitle,
                target: session.target,
                liveTarget: SessionDisplayProjection.liveTarget(for: session, treeStore: treeStore)
            ).primary
        case let .target(serverID, target):
            if let saved = SessionTitleSanitizer.customTitle(for: target, in: customTitles[serverID] ?? [:]) {
                return saved
            }
            if target.manager == .tmux {
                return target.name
            }
            return fallbackTitle
        }
    }
}
