import Foundation
import ShinL10n

public enum AgentState: String, Sendable, Equatable, CaseIterable {
    case question, approval, working, done, failed, idle, unknown
}

public enum AgentStateSource: String, Sendable, Equatable, CaseIterable {
    case hook, mux, none
}

public enum AgentInventoryLimits {
    public static let schema = 1
    public static let maxConversations = 200
    public static let maxMessageChars = 120
    public static let maxBlobBytes = 24 * 1024
    static let maxErrors = 16
    static let maxErrorChars = 40
    static let maxTitleChars = 200
    static let maxMuxChars = 16
    static let maxSessionChars = 80
    static let maxDirectoryChars = 512
    static let maxKindChars = 8
    static let maxGroupNameChars = 80
    static let maxGroupKindChars = 24
    static let maxAgentChars = 32
}

public let agentInventoryMinimumSequence = 2026111602

public func agentStateWord(_ state: AgentState, source: AgentStateSource = .hook, mux: String? = nil) -> String {
    if source == .none { return "" }
    if source != .hook {
        if mux == "hc" {
            switch state {
            case .working: return L10n.Inventory.working
            case .done: return L10n.Inventory.done
            case .question, .approval: return L10n.Inventory.needsYou
            case .failed: return L10n.Inventory.failed
            case .idle, .unknown: return L10n.Inventory.idle
            }
        }
        return state == .working ? L10n.Inventory.active : L10n.Inventory.quiet
    }
    if state == .failed { return L10n.Inventory.failed }
    switch state {
    case .question, .approval: return L10n.Inventory.needsYou
    case .working: return L10n.Inventory.working
    case .done: return L10n.Inventory.done
    case .idle: return L10n.Inventory.idle
    case .failed, .unknown: return ""
    }
}

/// The word a row that needs the person shows inside Needs you (NR-99c round 2): the kind, since the section header
/// already says Needs you. A hook names the kind; hc alone cannot tell a question from an approval.
public func agentKindWord(_ state: AgentState, source: AgentStateSource = .hook, mux: String? = nil) -> String {
    guard source == .hook else { return agentStateWord(state, source: source, mux: mux) }
    switch state {
    case .question: return L10n.Inventory.question
    case .approval: return L10n.Inventory.approval
    default: return agentStateWord(state, source: source, mux: mux)
    }
}

/// The agent's name as its badge shows it (ShinDesign `ShinAgentMarkInfo.known`; a HomeUI test keeps them equal),
/// or the agent's own word capitalised, or nil.
public func agentDisplayName(_ agent: String?) -> String? {
    let value = (agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if value.isEmpty { return nil }
    if value.contains("claude") { return "Claude Code" }
    if value.contains("codex") { return "Codex" }
    if value == "agy" || value.contains("antigravity") { return "Antigravity" }
    if value == "dsh" || value.hasPrefix("dsh") { return "dsh" }
    if value == "pi" || value.hasPrefix("π") { return "pi" }
    if value == "omp" || value.hasSuffix("omp") { return "omp" }
    return value.prefix(1).uppercased() + value.dropFirst()
}

public enum InventoryCommandError: Error, Equatable, Sendable {
    case invalidHookIdentity
}

public enum AgentInventoryCommand {
    private static func hookCommand(_ binary: String, _ arguments: String) -> String {
        let root = "$HOME/.shinphony-agent"
        let current = "\(root)/shinphony-hook-\(binary)"
        let legacy = "\(root)/agent-\(binary)"
        return "\"$(if test -x \"\(current)\"; then printf %s \"\(current)\"; else printf %s \"\(legacy)\"; fi)\" \(arguments)"
    }

    public static func command(hookBinary: String?) -> String {
        guard let hookBinary, InventoryPattern.matches(hookBinary, "[a-f0-9]{64}") else { return "true" }
        return "\(hookCommand(hookBinary, "inventory")) 2>/dev/null || true"
    }

    public static func updateCommand(hookBinary: String) throws -> String {
        guard InventoryPattern.matches(hookBinary, "[a-f0-9]{64}") else {
            throw InventoryCommandError.invalidHookIdentity
        }
        return hookCommand(hookBinary, "check-update --min-sequence \(agentInventoryMinimumSequence)")
    }
}

public func agentHookNeedsUpdate(_ status: [String: Any]?) -> Bool {
    guard let status, let number = status["releaseSequence"] as? NSNumber else { return false }
    let sequence = number.intValue
    guard Double(sequence) == number.doubleValue else { return false }
    return sequence > 0 && sequence < agentInventoryMinimumSequence
}

public struct AgentGroup: Equatable, Sendable {
    public var name: String
    public var kind: String

    public init(name: String, kind: String = "other") {
        self.name = name
        self.kind = kind
    }
}

enum InventoryText {
    static func bounded(_ value: String?, _ limit: Int, marker: String = "") -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !InventoryPattern.hasUnsafe(trimmed) else { return nil }
        let chars = Array(trimmed)
        if chars.count <= limit { return trimmed }
        let end = limit - marker.count
        guard end >= 1 else { return nil }
        let head = String(chars.prefix(end)).trimmingCharacters(in: .whitespacesAndNewlines)
        return head + marker
    }

    static func identifier(_ value: String?) -> String? {
        guard let value, InventoryPattern.matches(value, "[A-Za-z0-9:_-]{1,80}") else { return nil }
        return value
    }

    static func derivedId(mux: String, session: String?, title: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in Array("\(mux)|\(session ?? "")|\(title)".utf8) {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        let hex = String(hash, radix: 16)
        return "c_" + String(repeating: "0", count: max(0, 16 - hex.count)) + hex
    }

    static func lastSegment(_ path: String?) -> String? {
        guard let path else { return nil }
        let parts = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return parts.last.map(String.init)
    }
}

public struct AgentPane: Equatable, Sendable {
    public var mux: String
    public var name: String

    public init(mux: String, name: String) {
        self.mux = mux
        self.name = name
    }
}

public struct AgentConversation: Equatable, Sendable {
    public var id: String
    public var title: String
    public var titleIsHost: Bool
    public var mux: String
    public var group: AgentGroup?
    public var directory: String?
    public var agent: String?
    public var kind: String?
    public var state: AgentState
    public var stateSource: AgentStateSource
    public var since: Date?
    public var message: String?
    public var parent: String?
    public var route: AgentRouteContext?
    public var session: String?
    public var window: String?
    public var agentSession: String?

    public init(
        id: String, title: String, titleIsHost: Bool = false, mux: String = "shell",
        group: AgentGroup? = nil, directory: String? = nil, agent: String? = nil,
        kind: String? = nil, state: AgentState = .unknown, stateSource: AgentStateSource = .none,
        since: Date? = nil, message: String? = nil, parent: String? = nil,
        route: AgentRouteContext? = nil, session: String? = nil, window: String? = nil,
        agentSession: String? = nil
    ) {
        self.id = id
        self.title = title
        self.titleIsHost = titleIsHost
        self.mux = mux
        self.group = group
        self.directory = directory
        self.agent = agent
        self.kind = kind
        self.state = state
        self.stateSource = stateSource
        self.since = since
        self.message = message
        self.parent = parent
        self.route = route
        self.session = session
        self.window = window
        self.agentSession = agentSession
    }

    public var coarse: Bool { stateSource != .hook }

    public var isShell: Bool {
        if kind == "shell" { return true }
        if kind == "agent" { return false }
        return agent == nil && stateSource != .hook
    }

    public var isHerdr: Bool { mux == "hc" }

    public var needsYou: Bool { state == .question || state == .approval }

    public var asksForUser: Bool {
        needsYou && (stateSource == .hook || (stateSource == .mux && isHerdr))
    }

    public var stateWord: String { agentStateWord(state, source: stateSource, mux: mux) }

    public var folderName: String? {
        guard let directory else { return nil }
        return InventoryText.lastSegment(directory) ?? directory
    }

    public var paneKey: String {
        if let agentSession { return "session:\(agentSession)" }
        guard let event = route?.route, !event.isEmpty else { return "id:\(id)" }
        return "\(mux):\(event)"
    }

    public var pane: AgentPane? {
        guard mux == "hc" || mux == "tmux" || mux == "rex" else { return nil }
        let name: String?
        switch mux {
        case "hc": name = window ?? session
        case "rex": name = window
        default: name = session
        }
        guard let name, !name.isEmpty else { return nil }
        return AgentPane(mux: mux, name: name)
    }

    public func matchesTarget(multiplexer: String?, name: String?, title: String? = nil) -> Bool {
        guard let multiplexer, let name, !name.isEmpty, multiplexer == mux else { return false }
        switch mux {
        case "hc":
            let candidate = (window == nil || window!.isEmpty) ? session : window
            return name == candidate
        case "tmux":
            if session == nil || name == session {
                return window == nil || window!.isEmpty || title == window
            }
            return window != nil && name == window
        case "rex":
            return window != nil && name == window
        default:
            return session == nil || name == session
        }
    }

    public func withPushState(_ push: AgentConversation) -> AgentConversation {
        AgentConversation(
            id: id, title: title, titleIsHost: titleIsHost, mux: mux, group: group,
            directory: directory, agent: agent ?? push.agent, kind: kind,
            state: push.state, stateSource: push.stateSource, since: push.since,
            message: push.message, parent: parent, route: route, session: session,
            window: window, agentSession: agentSession
        )
    }

    public func inPlaceOf(_ row: AgentConversation) -> AgentConversation {
        AgentConversation(
            id: row.id, title: title, titleIsHost: titleIsHost, mux: mux,
            group: group ?? row.group, directory: directory ?? row.directory,
            agent: agent ?? row.agent, kind: row.kind ?? kind,
            state: state, stateSource: stateSource, since: since, message: message,
            parent: row.parent, route: route, session: session ?? row.session,
            window: window ?? row.window, agentSession: agentSession
        )
    }
}

private struct DynKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init(_ value: String) { stringValue = value }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { stringValue = String(intValue); self.intValue = intValue }
}

private extension KeyedDecodingContainer where Key == DynKey {
    func present<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        (try? decodeIfPresent(type, forKey: DynKey(key))) ?? nil
    }
}

private struct LossyString: Decodable {
    var value: String?
    init(from decoder: Decoder) throws {
        value = try? decoder.singleValueContainer().decode(String.self)
    }
}

private struct LossyConversation: Decodable {
    var value: AgentConversation?
    init(from decoder: Decoder) throws {
        value = try? AgentConversation(from: decoder)
    }
}

private struct RouteField: Decodable {
    var dict: [String: Any]?

    init(from decoder: Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            if let data = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data),
               let dict = obj as? [String: Any] {
                self.dict = dict
            } else {
                dict = nil
            }
            return
        }
        let container = try decoder.container(keyedBy: DynKey.self)
        var dict: [String: Any] = [:]
        for key in ["session", "window", "agent", "thread", "multiplexer", "route", "eventId", "binary", "title", "rex"] {
            if key == "rex" {
                if let rex = container.present(DynKeyStringDict.self, key) { dict[key] = rex.dict }
            } else if let s = container.present(String.self, key) {
                dict[key] = s
            }
        }
        self.dict = dict
    }
}

private struct DynKeyStringDict: Decodable {
    var dict: [String: Any] = [:]
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynKey.self)
        for key in ["block", "instance", "session"] {
            if let s = container.present(String.self, key) { dict[key] = s }
        }
    }
}

extension AgentConversation: Decodable {
    private enum Keys: String, CodingKey {
        case id, title, mux, group, directory, agent, kind, state, stateSource, since, message, parent, route, session, window
    }

    private struct GroupRaw: Decodable {
        var name: String?
        var kind: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: DynKey.self)
            name = c.present(String.self, "name")
            kind = c.present(String.self, "kind")
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynKey.self)
        let rawTitle = InventoryText.bounded(c.present(String.self, "title"), AgentInventoryLimits.maxTitleChars) ?? ""
        let rawMux = InventoryText.bounded(c.present(String.self, "mux"), AgentInventoryLimits.maxMuxChars) ?? "shell"
        let muxes: Set<String> = ["hc", "tmux", "rex", "zellij", "shell"]
        let mux = muxes.contains(rawMux) ? rawMux : "shell"
        let routeField: RouteField? = c.present(RouteField.self, "route")
        let routeDict = routeField?.dict
        let route = AgentRouteContext.fromRoute(routeDict)
        let routeSession = InventoryText.bounded(routeDict?["session"] as? String, AgentInventoryLimits.maxSessionChars)
        let routeOwnSession = (route?.session.isEmpty ?? true) ? nil : route!.session
        let session = routeSession ?? routeOwnSession ?? InventoryText.bounded(c.present(String.self, "session"), AgentInventoryLimits.maxSessionChars)
        let window = InventoryText.bounded(routeDict?["window"] as? String, AgentInventoryLimits.maxSessionChars)
        let directory = InventoryText.bounded(c.present(String.self, "directory"), AgentInventoryLimits.maxDirectoryChars)
        let rawKind = InventoryText.bounded(c.present(String.self, "kind"), AgentInventoryLimits.maxKindChars)
        let id = InventoryText.identifier(c.present(String.self, "id")) ?? InventoryText.derivedId(mux: mux, session: session, title: rawTitle)
        let groupRaw: GroupRaw? = c.present(GroupRaw.self, "group")
        let groupName = InventoryText.bounded(groupRaw?.name, AgentInventoryLimits.maxGroupNameChars)
        let groupKind = InventoryText.bounded(groupRaw?.kind, AgentInventoryLimits.maxGroupKindChars)
        let stateRaw = c.present(String.self, "state")
        let sourceRaw = c.present(String.self, "stateSource")
        let sinceSeconds = c.present(Double.self, "since")
        let agentRaw = routeDict?["agent"] as? String ?? c.present(String.self, "agent")
        self.init(
            id: id,
            title: rawTitle.isEmpty ? (session ?? InventoryText.lastSegment(directory) ?? "Shell") : rawTitle,
            mux: mux,
            group: groupName.map { AgentGroup(name: $0, kind: groupKind ?? "other") },
            directory: directory,
            agent: InventoryText.bounded(c.present(String.self, "agent"), AgentInventoryLimits.maxAgentChars),
            kind: (rawKind == "shell" || rawKind == "agent") ? rawKind : nil,
            state: stateRaw.flatMap(AgentState.init(rawValue:)) ?? .unknown,
            stateSource: sourceRaw.flatMap(AgentStateSource.init(rawValue:)) ?? .none,
            since: sinceSeconds.map { seconds in Date(timeIntervalSince1970: (seconds * 1000).rounded() / 1000) },
            message: InventoryText.bounded(c.present(String.self, "message"), AgentInventoryLimits.maxMessageChars, marker: "…"),
            parent: InventoryText.identifier(c.present(String.self, "parent")),
            route: route,
            session: session,
            window: window,
            agentSession: agentSessionKeyOf(agentRaw, routeDict?["thread"])
        )
    }
}

public struct AgentInventory: Equatable, Sendable {
    public var hostId: String
    public var generatedAt: Date
    public var conversations: [AgentConversation]
    public var errors: [String]

    public init(hostId: String, generatedAt: Date, conversations: [AgentConversation] = [], errors: [String] = []) {
        self.hostId = hostId
        self.generatedAt = generatedAt
        self.conversations = conversations
        self.errors = errors
    }

    public static func parse(_ data: Data, hostId: String) -> AgentInventory? {
        try? JSONDecoder().decode(AgentInventoryDoc.self, from: data).inventory(hostId: hostId)
    }

    public static func parseOutput(_ raw: String, hostId: String) -> AgentInventory? {
        let text = raw.replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        let slice = String(text[start...end])
        guard let data = slice.data(using: .utf8) else { return nil }
        return parse(data, hostId: hostId)
    }

    public func copyWith(generatedAt: Date? = nil, conversations: [AgentConversation]? = nil, errors: [String]? = nil) -> AgentInventory {
        AgentInventory(
            hostId: hostId, generatedAt: generatedAt ?? self.generatedAt,
            conversations: conversations ?? self.conversations, errors: errors ?? self.errors
        )
    }
}

private struct AgentInventoryDoc: Decodable {
    var generatedAt: Date
    var conversations: [AgentConversation]
    var errors: [String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynKey.self)
        guard let schema = c.present(Int.self, "schema"), schema == AgentInventoryLimits.schema else {
            throw DecodingError.dataCorruptedError(forKey: DynKey("schema"), in: c, debugDescription: "schema")
        }
        guard let generated = c.present(Double.self, "generatedAt") else {
            throw DecodingError.dataCorruptedError(forKey: DynKey("generatedAt"), in: c, debugDescription: "generatedAt")
        }
        guard let raw = c.present([LossyConversation].self, "conversations") else {
            throw DecodingError.dataCorruptedError(forKey: DynKey("conversations"), in: c, debugDescription: "conversations")
        }
        generatedAt = Date(timeIntervalSince1970: (generated * 1000).rounded() / 1000)
        conversations = raw.prefix(AgentInventoryLimits.maxConversations).compactMap(\.value)
        let rawErrors = c.present([LossyString].self, "errors") ?? []
        errors = rawErrors.prefix(AgentInventoryLimits.maxErrors).compactMap { entry -> String? in
            guard let code = InventoryText.bounded(entry.value, AgentInventoryLimits.maxErrorChars),
                  InventoryPattern.matches(code, "[a-z0-9_]+") else { return nil }
            return code
        }
    }

    func inventory(hostId: String) -> AgentInventory {
        AgentInventory(hostId: hostId, generatedAt: generatedAt, conversations: conversations, errors: errors)
    }
}
