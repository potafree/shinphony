import Foundation
import ShinModels

/// Read-only discovery over an already-connected tab's sideband (port of
/// Dart `ConversationSideband`): one command returns the picker sessions,
/// tmux windows/panes and flattened hc rows, each in a marked block.
public struct ConversationSideband: Sendable {
    public var sessions: [RemoteSessionTarget]
    public var tmuxWindows: [TmuxWindow]
    public var hcRows: [HcTerminalRow]

    public init(sessions: [RemoteSessionTarget] = [], tmuxWindows: [TmuxWindow] = [],
                hcRows: [HcTerminalRow] = []) {
        self.sessions = sessions
        self.tmuxWindows = tmuxWindows
        self.hcRows = hcRows
    }

    public static let sessionsMarker = "__SHINPHONY_TREE_SESSIONS_V1__"
    public static let tmuxMarker = "__SHINPHONY_TREE_TMUX_V1__"
    public static let hcMarker = "__SHINPHONY_TREE_HC_V1__"

    public static func command(includeHc: Bool = true, windows: Bool = false,
                               session: String = "default", socket: String? = nil) throws -> String {
        var lines = [
            "printf '\\n\(sessionsMarker)\\n'",
            RemoteSessionDiscovery.posixCommand,
            "printf '\\n\(tmuxMarker)\\n'",
            TmuxProvider.treeCommand,
        ]
        if includeHc {
            lines.append("printf '\\n\(hcMarker)\\n'")
            lines.append(try HcProvider.listCommand(windows: windows, session: session, socket: socket))
        }
        return lines.joined(separator: "\n")
    }

    public static func parse(_ output: String) -> ConversationSideband {
        var blocks: [String: String] = [:]
        var current: String?
        var buffer = ""
        for rawLine in output.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed == sessionsMarker || trimmed == tmuxMarker || trimmed == hcMarker {
                if let current { blocks[current] = buffer }
                current = trimmed
                buffer = ""
                continue
            }
            if current != nil { buffer += rawLine + "\n" }
        }
        if let current { blocks[current] = buffer }
        let sessionsText = blocks[sessionsMarker] ?? ""
        let tmuxText = blocks[tmuxMarker] ?? ""
        let hcText = blocks[hcMarker] ?? ""
        return ConversationSideband(
            sessions: sessionsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? [] : RemoteSessionDiscovery.parse(sessionsText).sessions,
            tmuxWindows: tmuxText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? [] : TmuxProvider.parseTree(tmuxText),
            hcRows: hcText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? [] : HcProvider.parseListJSON(hcText))
    }
}

/// Polls a conversation sideband: the marked-blocks command plus, paced by
/// `RexDiscoveryPace`, the host's Rex panes (port subset of Dart
/// `_SshSidebandReader.poll`; per-row hc enrichment stays with the tree
/// poll that owns hc targets).
public final class SidebandDiscoveryPoller: @unchecked Sendable {
    public typealias Runner = @Sendable (String) async throws -> String?

    private let rexAvailable: @Sendable () -> Bool
    private let pace: RexDiscoveryPace
    private let mainCommand: String

    public init(rexAvailable: @escaping @Sendable () -> Bool = { true },
                pace: RexDiscoveryPace = RexDiscoveryPace(),
                mainCommand: String? = nil) {
        self.rexAvailable = rexAvailable
        self.pace = pace
        self.mainCommand = mainCommand
            ?? "printf '\\n\(ConversationSideband.sessionsMarker)\\n'\n"
            + RemoteSessionDiscovery.posixCommand
            + "\nprintf '\\n\(ConversationSideband.tmuxMarker)\\n'\n"
            + TmuxProvider.treeCommand
            + "\nprintf '\\n\(ConversationSideband.hcMarker)\\n'\n"
    }

    public func poll(runner: Runner) async throws -> ConversationSideband {
        let raw = try await runner(mainCommand)
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SidebandError.channelDied("sideband discovery returned nothing")
        }
        var parsed = ConversationSideband.parse(raw)
        if rexAvailable() {
            let rex = (try? await pace.load {
                try RexSideband.parseCliDiscovery(try await runner(RexSideband.discoveryCommand) ?? "")
            }) ?? []
            parsed.sessions += rex.map { $0.remoteSessionTarget }
        }
        return parsed
    }
}
