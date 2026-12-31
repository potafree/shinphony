import AppCore
import Inventory
import ShinModels

/// One finished herdr session selected from Home's History section (`history:<serverId>/<address>`).
public struct HomeHistorySelection: Equatable, Sendable {
    public let serverID: String
    public let address: String
    public let title: String
    public let directory: String?
    public let space: String?
    public let exitCode: Int?
    public let reason: String?
    public let hcSession: String
    public let hcSocket: String?
    public let hcWindows: Bool

    public init(
        serverID: String, address: String, title: String, directory: String? = nil, space: String? = nil,
        exitCode: Int? = nil, reason: String? = nil, hcSession: String = "default", hcSocket: String? = nil,
        hcWindows: Bool = false
    ) {
        self.serverID = serverID
        self.address = address
        self.title = title
        self.directory = directory
        self.space = space
        self.exitCode = exitCode
        self.reason = reason
        self.hcSession = hcSession
        self.hcSocket = hcSocket
        self.hcWindows = hcWindows
    }
}

/// What a tap on a home row does. A row never turns into a plain shell unless it is the server's New session row.
public enum HomeRoute: Equatable, Sendable {
    case open(serverID: String, target: RemoteSessionTarget?)
    case focus(sessionID: String)
    case history(HomeHistorySelection)
    case addComputer
    case none
}

/// The home bar's add button: a menu once a computer exists, otherwise straight to adding one.
/// R2a (#670): the computer a "new-session:<id>" selection (computer header +, dashboard start card) names.
extension HomeRouting {
    public static func newSessionServer(selection: String) -> String? {
        let prefix = "new-session:"
        guard selection.hasPrefix(prefix) else { return nil }
        let id = String(selection.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    public static func historySelection(
        selection: String, tree: ConversationTree?, servers: [ServerProfile]
    ) -> HomeHistorySelection? {
        guard let location = tree?.historyLocation(of: selection),
              servers.contains(where: { $0.id == location.machine.server.id })
        else { return nil }
        let target = location.conversation.target
        let resolvedTitle = location.conversation.title
        return HomeHistorySelection(
            serverID: location.machine.server.id,
            address: target?.name ?? location.conversation.id,
            title: resolvedTitle,
            directory: target?.directory,
            space: target?.hcSpace,
            exitCode: target?.hcExitCode,
            reason: target?.hcReason,
            hcSession: target?.hcSession ?? "default",
            hcSocket: target?.hcSocket,
            hcWindows: target?.hcWindows ?? false
        )
    }
}

public enum HomeAddButton: Equatable, Sendable {
    case menu
    case addComputer
}

public enum HomeAddMenuItem: Equatable, Sendable {
    /// Pair with a computer (NR-99: the pairing flow).
    case addComputer
    /// The computer editor.
    case addManually
    /// An OpenSSH config (NR-63 sheet).
    case importSshConfig
    case importKey
    case edit(serverID: String, name: String)
    case duplicate(serverID: String, name: String)
    case delete(serverID: String, name: String)
}

public enum HomeRouting {
    /// The ways to add a computer, pairing first; empty Home's + offers exactly these.
    public static let addComputerMenu: [HomeAddMenuItem] = [.addComputer, .addManually, .importSshConfig]

    /// The add menu: add or import first, then edit, duplicate and delete for each saved computer.
    public static func addMenu(servers: [ServerProfile]) -> [HomeAddMenuItem] {
        addComputerMenu + [.importKey]
            + servers.map { .edit(serverID: $0.id, name: $0.name) }
            + servers.map { .duplicate(serverID: $0.id, name: $0.name) }
            + servers.map { .delete(serverID: $0.id, name: $0.name) }
    }

    static let newSessionPrefix = "new-session:"
    static let openTabPrefix = "tab:"

    /// The route of the row the list reported with `onSelect`. When the caller knows the row's computer
    /// (`serverID != nil`, #835), the target is resolved inside it, so two hosts' identical raw ids never collide.
    public static func route(
        selection: String, serverID: String? = nil, tree: ConversationTree?, sessions: [OpenSession],
        servers: [ServerProfile]
    ) -> HomeRoute {
        if selection.hasPrefix(newSessionPrefix) {
            let serverID = String(selection.dropFirst(newSessionPrefix.count))
            return servers.contains { $0.id == serverID } ? .open(serverID: serverID, target: nil) : .none
        }
        if let history = historySelection(selection: selection, tree: tree, servers: servers) {
            return .history(history)
        }
        let sessionID = selection.hasPrefix(openTabPrefix) ? String(selection.dropFirst(openTabPrefix.count)) : selection
        if sessions.contains(where: { $0.id == sessionID }) {
            return .focus(sessionID: sessionID)
        }
        let location: TreeConversationLocation?
        if let serverID {
            location = tree?.location(of: selection, serverId: serverID)
        } else {
            location = tree?.location(of: selection)
        }
        guard let location, let target = location.conversation.target,
              servers.contains(where: { $0.id == location.machine.server.id })
        else { return .none }
        return SessionRouting.pick(
            serverID: location.machine.server.id, target: target, snapshot: RegistrySnapshot(sessions: sessions))
    }

    public static func addButton(servers: [ServerProfile]) -> HomeAddButton {
        servers.isEmpty ? .addComputer : .menu
    }
}
