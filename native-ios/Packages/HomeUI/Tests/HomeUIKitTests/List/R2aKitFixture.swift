#if canImport(UIKit)
// Copies of the HomeUITests fixtures (test targets cannot share sources).
import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

final class HomeTestSupport {
    static let now = Date(timeIntervalSince1970: 1_763_200_000)

    static func entry(
        _ id: String,
        title: String = "fix tap routing",
        agent: String? = "claude",
        mux: String = "hc",
        state: AgentState = .working,
        source: AgentStateSource = .hook,
        message: String? = nil,
        directory: String? = "/Users/me/repos/Shinphony",
        since: Date? = nil,
        hostId: String = "capture-prod",
        hostName: String = "Production",
        parent: String? = nil,
        titleIsHost: Bool = false,
        asOf: Date? = nil,
        groupName: String? = "shinphony"
    ) -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(
                id: id, title: title, titleIsHost: titleIsHost, mux: mux,
                group: groupName.map { AgentGroup(name: $0) },
                directory: directory, agent: agent, state: state, stateSource: source,
                since: since ?? now.addingTimeInterval(-120), message: message, parent: parent
            ),
            hostId: hostId, hostName: hostName, asOf: asOf
        )
    }

    static func server(_ id: String, _ name: String) -> ServerProfile {
        ServerProfile(id: id, name: name, host: "\(id).local", port: 22, username: "me")
    }

    static func treeMachine(
        _ id: String,
        _ name: String,
        groups: [TreeGroup],
        connected: Bool = true,
        stateLabel: String? = nil
    ) -> TreeMachine {
        TreeMachine(server: server(id, name), connected: connected, stateLabel: stateLabel ?? "Connected", groups: groups)
    }

    static func treeConversation(
        _ id: String,
        title: String,
        activity: String? = "working",
        message: String? = nil,
        agent: String? = "claude",
        helpers: [TreeConversation] = [],
        isOpen: Bool = false,
        updatedAt: Date? = nil
    ) -> TreeConversation {
        TreeConversation(id: id, title: title, agent: agent, activity: activity, message: message,
                         updatedAt: updatedAt ?? now.addingTimeInterval(-60), isOpen: isOpen, helpers: helpers)
    }

    static func input(
        entries: [AgentEntry] = [],
        tree: ConversationTree? = nil,
        recent: [RecentCandidate] = [],
        currentId: String? = nil,
        hostNotes: [AgentHostNote] = [],
        computers: [HomeComputerInput] = [],
        now: Date = now,
        compact: Bool = false,
        needsYouExpanded: Bool = false,
        expandedMachines: Set<String> = [],
        collapsedGroups: Set<String> = [],
        expandedHelpers: Set<String> = [],
        layout: HomeLayout = .list
    ) -> HomeListInput {
        var input = HomeListInput(
            entries: entries, tree: tree, recentCandidates: recent, currentId: currentId,
            hostNotes: hostNotes, computers: computers, now: now, compact: compact,
            needsYouExpanded: needsYouExpanded, expandedMachines: expandedMachines,
            collapsedGroups: collapsedGroups, expandedHelpers: expandedHelpers
        )
        // The rows tests below predate D4's cards; they cover the List layout.
        input.layout = layout
        return input
    }
}

enum R2aFixture {
    static let now = HomeTestSupport.now

    /// Mac mini (connected) with six sessions, devbox offline; one question entry on Production.
    static func tree(sessionCount: Int = 6) -> ConversationTree {
        let conversations = (0..<sessionCount).map { index in
            TreeConversation(
                id: "o\(index)", title: "Session \(index)", agent: index.isMultiple(of: 2) ? "claude" : "codex",
                activity: index == 1 ? "failed" : "working", updatedAt: now.addingTimeInterval(Double(-60 * (index + 1))),
                isOpen: true, panes: [TreePane(id: "p\(index)", title: "zsh", directory: "/Users/me/repos/app\(index)", active: true)])
        }
        let mini = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: conversations)
        ])
        let devbox = HomeTestSupport.treeMachine("s2", "devbox", groups: [], connected: false, stateLabel: "Not connected")
        return ConversationTree(machines: [mini, devbox])
    }

    static func recents(_ count: Int) -> [RecentCandidate] {
        (0..<count).map { RecentCandidate(id: "o\($0)", serverId: "s1", focusedAt: now.addingTimeInterval(Double(-$0 * 30)), connected: true) }
    }

    static let needsYou = HomeTestSupport.entry("n1", title: "Allow rm -rf build?", state: .question, message: "Allow rm -rf build?")

    static func input(
        layout: HomeLayout = .cards, presentation: HomePresentation = .full, metrics: HomeCardMetrics = .phone(accessibility: false),
        recents: Int = 6, sessionCount: Int = 6, entries: [AgentEntry] = [needsYou], snapshotTimes: [String: Date] = [:]
    ) -> HomeListInput {
        var input = HomeTestSupport.input(entries: entries, tree: tree(sessionCount: sessionCount), recent: self.recents(recents),
                                          expandedMachines: ["s1", "s2"])
        input.layout = layout
        input.presentation = presentation
        input.cardMetrics = metrics
        input.snapshotTimes = snapshotTimes
        return input
    }
}
#endif
