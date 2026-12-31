import Foundation
import ShinL10n

public enum RemoteSessionManager: String, Equatable, Sendable, Codable, CaseIterable {
    case tmux
    case zellij
    case screen
    case byobu
    case hc
    case rex

    public var label: String {
        switch self {
        case .tmux: return "tmux"
        case .zellij: return "Zellij"
        case .screen: return "GNU Screen"
        case .byobu: return "Byobu"
        case .hc: return "hc"
        case .rex: return "Rex"
        }
    }

    public var mayUseTmuxBackend: Bool {
        self == .tmux || self == .byobu
    }

    public static func tryByName(_ name: String?) -> RemoteSessionManager? {
        guard let name else { return nil }
        return RemoteSessionManager(rawValue: name)
    }
}

public struct RemoteSessionTarget: Equatable, Sendable {
    public var manager: RemoteSessionManager
    public var name: String
    public var isAttached: Bool?
    public var windowCount: Int?
    public var notificationEvent: String?
    public var notificationBinary: String?
    public var sessionId: String?
    public var serverPid: Int?
    public var sessionCreated: Int?
    public var directory: String?
    public var agent: String?
    public var activity: String?
    public var observedAt: Date?
    public var rexInstanceId: String?
    public var rexSessionId: String?
    public var rexSocket: String?
    public var rexSessionLabel: String?
    public var hcCoreId: String?
    public var hcCreatedMs: Int?
    public var hcPid: Int?
    public var hcSocket: String?
    public var hcSession: String
    public var hcWindows: Bool
    public var hcSpace: String?
    public var hcTabIndex: Int?
    public var hcSpaceId: String?
    public var hcTabId: String?
    public var hcPinned: Bool?
    public var hcParent: String?
    public var hcMessage: String?
    public var hcState: String?
    public var hcStatusMs: Int?
    public var hcFinishedMs: Int?
    public var hcExitCode: Int?
    public var hcReason: String?
    /// Explicit HC alias. Presence of the field distinguishes a confirmed clear from legacy missing metadata.
    public var hcName: String? {
        didSet {
            hcName = SessionDisplayTitle.boundedName(hcName)
            hcNameKnown = true
        }
    }
    public var hcNameKnown: Bool
    public var hcRawTitle: String?
    public var hcTitle: String?
    public var hcTurn: Int?
    public var hcSeenTurn: Int?
    public var displayName: String?
    public var unknownFields: [String: JSONValue]

    public init(
        manager: RemoteSessionManager,
        name: String,
        isAttached: Bool? = nil,
        windowCount: Int? = nil,
        notificationEvent: String? = nil,
        notificationBinary: String? = nil,
        sessionId: String? = nil,
        serverPid: Int? = nil,
        sessionCreated: Int? = nil,
        directory: String? = nil,
        agent: String? = nil,
        activity: String? = nil,
        observedAt: Date? = nil,
        rexInstanceId: String? = nil,
        rexSessionId: String? = nil,
        rexSocket: String? = nil,
        rexSessionLabel: String? = nil,
        hcCoreId: String? = nil,
        hcCreatedMs: Int? = nil,
        hcPid: Int? = nil,
        hcSocket: String? = nil,
        hcSession: String = "default",
        hcWindows: Bool = false,
        hcSpace: String? = nil,
        hcTabIndex: Int? = nil,
        hcSpaceId: String? = nil,
        hcTabId: String? = nil,
        hcPinned: Bool? = nil,
        hcParent: String? = nil,
        hcMessage: String? = nil,
        hcState: String? = nil,
        hcStatusMs: Int? = nil,
        hcFinishedMs: Int? = nil,
        hcExitCode: Int? = nil,
        hcReason: String? = nil,
        hcTitle: String? = nil,
        hcTurn: Int? = nil,
        hcSeenTurn: Int? = nil,
        hcName: String? = nil,
        hcNameKnown: Bool = false,
        hcRawTitle: String? = nil,
        displayName: String? = nil,
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.manager = manager
        self.name = name
        self.isAttached = isAttached
        self.windowCount = windowCount
        self.notificationEvent = notificationEvent
        self.notificationBinary = notificationBinary
        self.sessionId = sessionId
        self.serverPid = serverPid
        self.sessionCreated = sessionCreated
        self.directory = directory
        self.agent = agent
        self.activity = activity
        self.observedAt = observedAt
        self.rexInstanceId = rexInstanceId
        self.rexSessionId = rexSessionId
        self.rexSocket = rexSocket
        self.rexSessionLabel = rexSessionLabel
        self.hcCoreId = hcCoreId
        self.hcCreatedMs = hcCreatedMs
        self.hcPid = hcPid
        self.hcSocket = hcSocket
        self.hcSession = hcSession
        self.hcWindows = hcWindows
        self.hcSpace = hcSpace
        self.hcTabIndex = hcTabIndex
        self.hcSpaceId = hcSpaceId
        self.hcTabId = hcTabId
        self.hcPinned = hcPinned
        self.hcParent = hcParent
        self.hcMessage = hcMessage
        self.hcState = hcState
        self.hcStatusMs = hcStatusMs
        self.hcFinishedMs = hcFinishedMs
        self.hcExitCode = hcExitCode
        self.hcReason = hcReason
        self.hcTitle = hcTitle
        self.hcRawTitle = SessionDisplayTitle.boundedName(hcRawTitle, max: 1024)
        self.hcTurn = hcTurn
        self.hcSeenTurn = hcSeenTurn
        self.hcName = SessionDisplayTitle.boundedName(hcName)
        self.hcNameKnown = hcNameKnown || self.hcName != nil
        self.displayName = displayName
        self.unknownFields = unknownFields
    }

    public var isHcFinished: Bool {
        manager == .hc && hcState == "finished"
    }

    public var isHcUnread: Bool {
        guard manager == .hc, let turn = hcTurn, turn > 0 else { return false }
        if activity == "working" { return false }
        return turn > (hcSeenTurn ?? 0)
    }

    public var title: String {
        displayName ?? name
    }

    /// The provider title used before name-first presentation, retained for existing ordering and pin metadata.
    public var rawTitle: String { hcRawTitle ?? title }

    static func jsonArrayString(_ values: [JSONValue]) -> String {
        guard let data = try? JSONEncoder().encode(JSONValue.array(values)) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    public var identity: String {
        if manager == .hc {
            return "hc:" + Self.jsonArrayString([
                .string(hcSession),
                hcSocket.map(JSONValue.string) ?? .null,
                hcCoreId.map(JSONValue.string) ?? .null,
                .string(name),
                hcCreatedMs.map(JSONValue.int) ?? .null,
            ])
        }
        if manager == .rex {
            return "rex:" + Self.jsonArrayString([
                rexSocket.map(JSONValue.string) ?? .null,
                rexInstanceId.map(JSONValue.string) ?? .null,
                rexSessionId.map(JSONValue.string) ?? .null,
                .string(name),
            ])
        }
        if manager == .tmux, let sessionId, let serverPid {
            return "tmux:" + Self.jsonArrayString([
                .int(serverPid),
                .string(sessionId),
                sessionCreated.map(JSONValue.int) ?? .null,
            ])
        }
        return legacyIdentity
    }

    public var legacyIdentity: String {
        "\(manager.rawValue):\(name)\(notificationEvent.map { ":\($0)" } ?? "")"
    }

    public var statusLabel: String {
        var parts = [manager.label]
        if manager == .hc { parts.append(L10n.Models.sessionHcDetach) }
        if let windowCount {
            parts.append(windowCount == 1 ? L10n.Models.sessionOneWindow : L10n.Models.sessionWindows(windowCount))
        }
        if let isAttached {
            parts.append(isAttached ? L10n.Models.sessionAttached : L10n.Models.sessionDetached)
        }
        return parts.joined(separator: " · ")
    }

    public static func isValidHcSocket(_ socket: String?) -> Bool {
        guard let socket else { return true }
        if socket.isEmpty || socket.count > 1024 { return false }
        if socket.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) { return false }
        return socket.hasPrefix("/") || socket.hasPrefix("\\\\.\\pipe\\")
    }

    /// Accepts local (`t2sh`) and single-hop federated (`devbox/t6x`) herdr terminal addresses (#913).
    /// Rejects leading `-`, `..`, whitespace, control and shell metacharacters, multi-slash paths and
    /// anything over 80 UTF-8 bytes. Anchored on the whole string (`$` alone would accept a trailing newline).
    public static func isValidHcAddress(_ address: String) -> Bool {
        guard !address.isEmpty, address.utf8.count <= 80, !address.contains("..") else { return false }
        return address.range(
            of: "\\A(?:[A-Za-z0-9][A-Za-z0-9._-]{0,63}/)?t[0-9a-z]+\\z", options: .regularExpression) != nil
    }

    /// The herdr machine a federated hc terminal lives on (`devbox` for `devbox/t6x`); nil for a local one.
    public var hcMachinePrefix: String? {
        guard manager == .hc, let slash = name.firstIndex(of: "/") else { return nil }
        return String(name[..<slash])
    }

    public var hasHcIdentity: Bool {
        manager == .hc
            && Self.isValidHcAddress(name)
            && matchesRegex("^[A-Za-z0-9_-]{1,128}$", hcCoreId ?? "")
            && (hcCreatedMs ?? 0) > 0
            && (hcPid == nil || (hcPid ?? 0) > 1)
            && matchesRegex("^[A-Za-z0-9_.-]{1,64}$", hcSession)
            && hcSession != "."
            && hcSession != ".."
            && Self.isValidHcSocket(hcSocket)
    }

    public static func isRexPipe(_ socket: String?) -> Bool {
        guard let socket else { return false }
        return matchesRegex("^\\\\\\\\\\.\\\\pipe\\\\[A-Za-z0-9._-]{1,200}$", socket) && !socket.contains("..")
    }

    public static func isRexEndpointPath(_ socket: String) -> Bool {
        (socket.hasPrefix("/") && isValidHcSocket(socket)) || isRexPipe(socket)
    }

    public var hasRexRoute: Bool {
        manager == .rex
            && matchesRegex("^block:[a-f0-9-]{36}$", name)
            && (rexInstanceId == nil || matchesRegex("^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$", rexInstanceId!))
            && (rexSessionId == nil || matchesRegex("^session:[a-f0-9-]{36}$", rexSessionId!))
            && (rexSocket == nil || Self.isRexEndpointPath(rexSocket!))
    }

    public var hasRexIdentity: Bool {
        manager == .rex
            && matchesRegex("^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$", rexInstanceId ?? "")
            && matchesRegex("^session:[a-f0-9-]{36}$", rexSessionId ?? "")
            && matchesRegex("^block:[a-f0-9-]{36}$", name)
            && rexSocket != nil
            && Self.isRexEndpointPath(rexSocket!)
    }

    public var isValid: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let notificationOK: Bool
        if notificationEvent == nil && notificationBinary == nil {
            notificationOK = true
        } else {
            notificationOK = (manager == .tmux || manager == .hc || manager == .rex)
                && matchesRegex("^[A-Za-z0-9_-]{1,64}$", notificationEvent ?? "")
                && matchesRegex("^[a-f0-9]{64}$", notificationBinary ?? "")
        }
        return (manager != .rex || hasRexRoute)
            && (manager != .hc || notificationEvent != nil || hasHcIdentity)
            && !trimmed.isEmpty
            && notificationOK
            && trimmed.count <= 512
            && !trimmed.hasPrefix("-")
            && !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f })
            && (windowCount == nil || (windowCount ?? 0) >= 0)
    }

    public func sameHcTerminal(_ other: RemoteSessionTarget) -> Bool {
        manager == .hc
            && other.manager == .hc
            && Self.isValidHcAddress(name)
            && hcSession == other.hcSession
            && (hcSocket == other.hcSocket || hcSocket == nil || other.hcSocket == nil)
            && name == other.name
            && (hcCreatedMs == nil || other.hcCreatedMs == nil || hcCreatedMs == other.hcCreatedMs)
    }

    public func sameRexTerminal(_ other: RemoteSessionTarget) -> Bool {
        manager == .rex
            && other.manager == .rex
            && (rexSocket == nil || other.rexSocket == nil || rexSocket == other.rexSocket)
            && (rexSessionId == nil || other.rexSessionId == nil || rexSessionId == other.rexSessionId)
            && name == other.name
    }

    public func sameIdentity(_ other: RemoteSessionTarget) -> Bool {
        if manager == .hc { return sameHcTerminal(other) }
        if manager == .rex { return sameRexTerminal(other) }
        return identity == other.identity
    }

    public func withoutNotification() -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: manager, name: name, isAttached: isAttached, windowCount: windowCount,
            notificationEvent: nil, notificationBinary: nil,
            sessionId: sessionId, serverPid: serverPid, sessionCreated: sessionCreated,
            directory: directory, agent: agent, activity: activity, observedAt: observedAt,
            rexInstanceId: rexInstanceId, rexSessionId: rexSessionId, rexSocket: rexSocket, rexSessionLabel: rexSessionLabel,
            hcCoreId: hcCoreId, hcCreatedMs: hcCreatedMs, hcPid: hcPid, hcSocket: hcSocket,
            hcSession: hcSession, hcWindows: hcWindows, hcSpace: hcSpace, hcTabIndex: hcTabIndex,
            hcSpaceId: hcSpaceId, hcTabId: hcTabId, hcPinned: hcPinned, hcParent: hcParent,
            hcMessage: hcMessage, hcState: hcState, hcStatusMs: hcStatusMs, hcFinishedMs: hcFinishedMs,
            hcExitCode: hcExitCode, hcReason: hcReason, hcTitle: hcTitle, hcTurn: hcTurn, hcSeenTurn: hcSeenTurn,
            hcName: hcName, hcNameKnown: hcNameKnown, hcRawTitle: hcRawTitle, displayName: displayName, unknownFields: unknownFields
        )
    }

    static let knownKeys: Set<String> = [
        "sessionId", "rexInstanceId", "rexSessionId", "rexSocket", "rexSessionLabel", "serverPid",
        "sessionCreated", "directory", "agent", "activity", "observedAt", "hcCoreId", "hcCreatedMs",
        "hcPid", "hcSocket", "hcSession", "hcWindows", "hcSpace", "hcTabIndex", "hcSpaceId", "hcTabId",
        "hcPinned", "hcParent", "hcMessage", "hcState", "hcStatusMs", "hcFinishedMs", "hcExitCode",
        "hcReason", "hcTitle", "hcName", "hcRawTitle", "hcTurn", "hcSeenTurn", "displayName", "manager", "name", "isAttached",
        "windowCount", "notificationEvent", "notificationBinary",
    ]

    func jsonObject() -> [String: JSONValue] {
        func optString(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        func optInt(_ value: Int?) -> JSONValue { value.map(JSONValue.int) ?? .null }
        func optBool(_ value: Bool?) -> JSONValue { value.map(JSONValue.bool) ?? .null }
        var object = unknownFields
        object["sessionId"] = optString(sessionId)
        object["rexInstanceId"] = optString(rexInstanceId)
        object["rexSessionId"] = optString(rexSessionId)
        object["rexSocket"] = optString(rexSocket)
        object["rexSessionLabel"] = optString(rexSessionLabel)
        object["serverPid"] = optInt(serverPid)
        object["sessionCreated"] = optInt(sessionCreated)
        object["directory"] = optString(directory)
        object["agent"] = optString(agent)
        object["activity"] = optString(activity)
        object["observedAt"] = observedAt.map { JSONValue.string(isoString($0)) } ?? .null
        object["hcCoreId"] = optString(hcCoreId)
        object["hcCreatedMs"] = optInt(hcCreatedMs)
        object["hcPid"] = optInt(hcPid)
        object["hcSocket"] = optString(hcSocket)
        object["hcSession"] = .string(hcSession)
        object["hcWindows"] = .bool(hcWindows)
        object["hcSpace"] = optString(hcSpace)
        object["hcTabIndex"] = optInt(hcTabIndex)
        object["hcSpaceId"] = optString(hcSpaceId)
        object["hcTabId"] = optString(hcTabId)
        object["hcPinned"] = optBool(hcPinned)
        object["hcParent"] = optString(hcParent)
        object["hcMessage"] = optString(hcMessage)
        if let hcState { object["hcState"] = .string(hcState) }
        if let hcStatusMs { object["hcStatusMs"] = .int(hcStatusMs) }
        if let hcFinishedMs { object["hcFinishedMs"] = .int(hcFinishedMs) }
        if let hcExitCode { object["hcExitCode"] = .int(hcExitCode) }
        if let hcReason { object["hcReason"] = .string(hcReason) }
        if hcNameKnown { object["hcName"] = optString(hcName) }
        if let hcRawTitle { object["hcRawTitle"] = .string(hcRawTitle) }
        if let hcTitle { object["hcTitle"] = .string(hcTitle) }
        if let hcTurn { object["hcTurn"] = .int(hcTurn) }
        if let hcSeenTurn { object["hcSeenTurn"] = .int(hcSeenTurn) }
        object["displayName"] = optString(displayName)
        object["manager"] = .string(manager.rawValue)
        object["name"] = .string(name)
        object["isAttached"] = optBool(isAttached)
        object["windowCount"] = optInt(windowCount)
        object["notificationEvent"] = optString(notificationEvent)
        object["notificationBinary"] = optString(notificationBinary)
        return object
    }
}

extension RemoteSessionTarget {
    init?(object: [String: JSONValue]) {
        guard let manager = RemoteSessionManager.tryByName(object.stringValue("manager")) else { return nil }
        func optInt(_ key: String) -> Int? {
            switch object[key] {
            case let .int(value): return value
            case let .double(value): return Int(value)
            case let .string(value): return Int(value)
            default: return nil
            }
        }
        func optBool(_ key: String) -> Bool? {
            if case let .bool(value) = object[key] { return value }
            return nil
        }
        self.init(
            manager: manager,
            name: object.stringValue("name") ?? "",
            isAttached: optBool("isAttached"),
            windowCount: optInt("windowCount"),
            notificationEvent: object.stringValue("notificationEvent"),
            notificationBinary: object.stringValue("notificationBinary"),
            sessionId: object.stringValue("sessionId"),
            serverPid: optInt("serverPid"),
            sessionCreated: optInt("sessionCreated"),
            directory: object.stringValue("directory"),
            agent: object.stringValue("agent"),
            activity: object.stringValue("activity"),
            observedAt: object.dateValue("observedAt"),
            rexInstanceId: object.stringValue("rexInstanceId"),
            rexSessionId: object.stringValue("rexSessionId"),
            rexSocket: object.stringValue("rexSocket"),
            rexSessionLabel: object.stringValue("rexSessionLabel"),
            hcCoreId: object.stringValue("hcCoreId"),
            hcCreatedMs: optInt("hcCreatedMs"),
            hcPid: optInt("hcPid"),
            hcSocket: object.stringValue("hcSocket"),
            hcSession: object.stringValue("hcSession") ?? "default",
            hcWindows: object.boolIsTrue("hcWindows"),
            hcSpace: object.stringValue("hcSpace"),
            hcTabIndex: optInt("hcTabIndex"),
            hcSpaceId: object.stringValue("hcSpaceId"),
            hcTabId: object.stringValue("hcTabId"),
            hcPinned: optBool("hcPinned"),
            hcParent: object.stringValue("hcParent"),
            hcMessage: object.stringValue("hcMessage"),
            hcState: object.stringValue("hcState"),
            hcStatusMs: optInt("hcStatusMs"),
            hcFinishedMs: optInt("hcFinishedMs"),
            hcExitCode: optInt("hcExitCode"),
            hcReason: object.stringValue("hcReason"),
            hcTitle: object.stringValue("hcTitle"),
            hcTurn: optInt("hcTurn"),
            hcSeenTurn: optInt("hcSeenTurn"),
            hcName: object.stringValue("hcName"), hcNameKnown: object["hcName"] != nil, hcRawTitle: object.stringValue("hcRawTitle"),
            displayName: object.stringValue("displayName"),
            unknownFields: object.unknownFields(knownKeys: Self.knownKeys)
        )
        if !isValid { return nil }
    }
}

extension RemoteSessionTarget: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let object = try container.decode([String: JSONValue].self)
        guard let target = RemoteSessionTarget(object: object) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "invalid RemoteSessionTarget")
        }
        self = target
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(JSONValue.object(jsonObject()))
    }
}
