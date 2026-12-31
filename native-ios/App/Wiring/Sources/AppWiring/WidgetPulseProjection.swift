import CryptoKit
import Foundation
import Inventory
import ShinShared

/// A bounded, deterministic projection of the same Home state shown on-device.
public enum WidgetPulseProjection {
    public static func build(tree: ConversationTree, needsYou: [AgentEntry], privateMode: Bool, now: Date) -> WidgetPulseSnapshot {
        var snapshot = WidgetPulseSnapshot(updatedAt: seconds(now), privateMode: privateMode)
        for machine in tree.machines where PrivateNotificationShared.identifier(machine.serverId) {
            var host = WidgetPulseSnapshot.HostSummary(hostId: machine.serverId, name: machine.serverName,
                                                       working: 0, needsYou: 0, failed: 0)
            var pending = needsYou.filter { $0.hostId == machine.serverId && $0.conversation.needsYou }
            var seen = Set<String>()
            func append(id: String, status: String, agent: String?, title: String, project: String?, at: Date?) {
                switch status {
                case "attention": host.needsYou += 1; snapshot.totalNeedsYou += 1
                case "failed": host.failed += 1; snapshot.totalFailed += 1
                case "working": host.working += 1; snapshot.totalWorking += 1
                case "completed": snapshot.totalCompleted += 1
                default: return
                }
                if !privateMode {
                    snapshot.items.append(.init(id: opaqueID(host: machine.serverId, id: id), hostId: machine.serverId,
                                                status: status, agent: agentCode(agent), title: title,
                                                project: project, updatedAt: at.map(seconds) ?? 0))
                }
            }
            func visit(_ row: TreeConversation) {
                guard seen.insert(row.id).inserted else { return }
                let matching = pending.first { entry in
                    if row.id == entry.id || row.id == "\(HomePushStatus.pushGroupId):\(entry.id)" { return true }
                    guard let target = row.target else { return false }
                    return entry.conversation.matchesTarget(multiplexer: target.manager.rawValue, name: target.name, title: row.rawTitle)
                }
                if let matching { pending.removeAll { $0.id == matching.id } }
                let status = matching != nil ? "attention" : statusCode(row.activity)
                let ended = row.isFinished || ["ended", "gone"].contains(row.target?.hcState ?? "")
                if let status, !ended || status == "attention" {
                    append(id: row.id, status: status, agent: row.agent ?? matching?.conversation.agent,
                           title: row.title, project: row.target?.directory.map { URL(fileURLWithPath: $0).lastPathComponent },
                           at: matching?.conversation.since ?? row.updatedAt)
                }
                row.helpers.forEach(visit)
            }
            let previousCompleted = snapshot.totalCompleted
            machine.conversations.forEach(visit)
            for entry in pending where seen.insert(entry.id).inserted {
                append(id: entry.id, status: "attention", agent: entry.conversation.agent, title: entry.title,
                       project: entry.conversation.folderName, at: entry.conversation.since)
            }
            if host.working > 0 || host.needsYou > 0 || host.failed > 0 || previousCompleted != snapshot.totalCompleted {
                snapshot.hosts.append(host)
            }
        }
        return snapshot.sanitized()
    }

    private static func seconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }

    private static func opaqueID(host: String, id: String) -> String {
        SHA256.hash(data: Data("\(host):\(id)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static func statusCode(_ activity: String?) -> String? {
        switch activity {
        case "attention", "blocked", "question", "approval": return "attention"
        case "failed", "error": return "failed"
        case "working": return "working"
        case "done", "completed": return "completed"
        default: return nil
        }
    }

    private static func agentCode(_ agent: String?) -> String? {
        switch agentDisplayName(agent) {
        case "Claude Code": return "claude"
        case "Codex": return "codex"
        case "Antigravity": return "agy"
        case "dsh": return "dsh"
        case "pi": return "pi"
        case "omp": return "omp"
        default: return nil
        }
    }
}
