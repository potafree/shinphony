import CryptoKit
import Foundation

public func agentSessionKey(agent: String, thread: String) -> String {
    var bytes = Array("shinphony-session-v1".utf8)
    bytes.append(0)
    bytes.append(contentsOf: agent.utf8)
    bytes.append(0)
    bytes.append(contentsOf: thread.utf8)
    let digest = SHA256.hash(data: bytes)
    return digest.map { String(format: "%02x", $0) }.joined().prefix(32).map(String.init).joined()
}

public func agentSessionKeyOf(_ agent: Any?, _ thread: Any?) -> String? {
    guard let rawAgent = agent as? String, let rawThread = thread as? String else { return nil }
    let a = rawAgent.trimmingCharacters(in: .whitespacesAndNewlines)
    let t = rawThread.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !a.isEmpty, !t.isEmpty, a.count <= 32, t.count <= 200 else { return nil }
    return agentSessionKey(agent: a, thread: t)
}

public func parseAgentSessionKey(_ value: Any?) -> String? {
    guard let s = value as? String, InventoryPattern.matches(s, "^[a-f0-9]{32}$") else { return nil }
    return s
}

enum InventoryPattern {
    static func matches(_ value: String, _ pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "^(?:\(pattern))$") else { return false }
        let range = NSRange(value.startIndex..., in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }

    static func hasUnsafe(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (v <= 0x08) || (0x0B...0x1F).contains(v) || v == 0x7F || (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v)
        }
    }
}

public struct AgentRouteContext: Equatable, Sendable {
    public var title: String
    public var session: String
    public var thread: String
    public var route: String
    public var binary: String
    public var preview: String
    public var multiplexer: String
    public var window: String
    public var rexInstance: String?
    public var rexSession: String?
    public var agentSession: String?

    public init(
        title: String = "", session: String = "", thread: String = "", route: String = "",
        binary: String = "", preview: String = "", multiplexer: String = "tmux",
        window: String = "", rexInstance: String? = nil, rexSession: String? = nil,
        agentSession: String? = nil
    ) {
        self.title = title
        self.session = session
        self.thread = thread
        self.route = route
        self.binary = binary
        self.preview = preview
        self.multiplexer = multiplexer
        self.window = window
        self.rexInstance = rexInstance
        self.rexSession = rexSession
        self.agentSession = agentSession
    }

    private static func text(_ raw: Any?, _ limit: Int) -> String? {
        guard let raw = raw else { return "" }
        guard let s = raw as? String, s.utf8.count <= limit, !InventoryPattern.hasUnsafe(s) else { return nil }
        return s
    }

    public static func fromRoute(_ value: [String: Any]?) -> AgentRouteContext? {
        guard let value, let mux = value["multiplexer"] as? String, ["tmux", "hc", "rex"].contains(mux) else { return nil }
        guard let event = (value["eventId"] ?? value["route"]) as? String,
              InventoryPattern.matches(event, "[A-Za-z0-9_-]{1,64}") else { return nil }
        let binary = value["binary"] as? String ?? ""
        guard value["binary"] is String || value["binary"] == nil else { return nil }
        guard binary.isEmpty || InventoryPattern.matches(binary, "[a-f0-9]{64}") else { return nil }
        guard let thread = text(value["thread"], 64), let window = text(value["window"], 80),
              let title = text(value["title"], 120), let session = text(value["session"], 80) else { return nil }
        var rexInstance: String?
        var rexSession: String?
        if mux == "rex" {
            guard InventoryPattern.matches(window, "block:[a-f0-9-]{36}") else { return nil }
            if let rex = value["rex"] {
                guard let map = rex as? [String: Any], (map["block"] as? String) == window,
                      let inst = map["instance"] as? String,
                      InventoryPattern.matches(inst, "[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}"),
                      let sess = map["session"] as? String,
                      InventoryPattern.matches(sess, "session:[a-f0-9-]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}")
                else { return nil }
                rexInstance = inst
                rexSession = sess
            }
        }
        return AgentRouteContext(
            title: title, session: session, thread: thread.isEmpty ? event : thread,
            route: event, binary: binary, multiplexer: mux, window: window,
            rexInstance: rexInstance, rexSession: rexSession,
            agentSession: agentSessionKeyOf(value["agent"], thread)
        )
    }

    public static func parsePlaintext(_ value: [String: Any]?) -> AgentRouteContext? {
        guard let value, let version = value["version"] as? NSNumber, version.intValue == 1,
              (value["version"] as? Int) != nil || version.doubleValue == 1,
              let agent = value["agent"] as? String,
              InventoryPattern.matches(agent, "[A-Za-z0-9_-]{1,64}"),
              let mux = value["multiplexer"] as? String, ["tmux", "hc"].contains(mux)
        else { return nil }
        for key in ["thread", "route"] {
            guard let s = value[key] as? String, InventoryPattern.matches(s, "[A-Za-z0-9_-]{1,64}") else { return nil }
        }
        guard let binary = value["binary"] as? String,
              InventoryPattern.matches(binary, "[a-f0-9]{64}") else { return nil }
        for (key, limit) in [("title", 120), ("session", 80), ("window", 80), ("preview", 700)] {
            let s = value[key] as? String ?? ""
            guard value[key] is String || value[key] == nil, s.utf8.count <= limit,
                  !InventoryPattern.hasUnsafe(s) else { return nil }
        }
        return AgentRouteContext(
            title: value["title"] as? String ?? "", session: value["session"] as? String ?? "",
            thread: value["thread"] as! String, route: value["route"] as! String, binary: binary,
            preview: value["preview"] as? String ?? "", multiplexer: mux,
            window: value["window"] as? String ?? "",
            agentSession: agentSessionKeyOf(agent, value["thread"])
        )
    }
}
