import Foundation

public struct TerminalWorkspaceTabState: Equatable, Sendable {
    public var id: String
    public var serverId: String
    public var title: String
    public var hasCustomTitle: Bool?
    public var isPinnedForBackground: Bool
    public var remoteTarget: RemoteSessionTarget?
    public var lastMode: Int
    public var lastOpenedAt: Date?
    public var isPlaceholder: Bool
    public var showOnHome: Bool
    public var formerTitle: String?
    public var formerHasCustomTitle: Bool?
    public var formerTarget: RemoteSessionTarget?
    public var formerCause: String?
    public var lostTarget: Bool
    public var unknownFields: [String: JSONValue]

    public init(
        id: String,
        serverId: String,
        title: String,
        hasCustomTitle: Bool? = nil,
        isPinnedForBackground: Bool = false,
        remoteTarget: RemoteSessionTarget? = nil,
        lastMode: Int = 0,
        lastOpenedAt: Date? = nil,
        isPlaceholder: Bool = false,
        showOnHome: Bool = true,
        formerTitle: String? = nil,
        formerHasCustomTitle: Bool? = nil,
        formerTarget: RemoteSessionTarget? = nil,
        formerCause: String? = nil,
        lostTarget: Bool = false,
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.serverId = serverId
        self.title = title
        self.hasCustomTitle = hasCustomTitle
        self.isPinnedForBackground = isPinnedForBackground
        self.remoteTarget = remoteTarget
        self.lastMode = lastMode
        self.lastOpenedAt = lastOpenedAt
        self.isPlaceholder = isPlaceholder
        self.showOnHome = showOnHome
        self.formerTitle = formerTitle
        self.formerHasCustomTitle = formerHasCustomTitle
        self.formerTarget = formerTarget
        self.formerCause = formerCause
        self.lostTarget = lostTarget
        self.unknownFields = unknownFields
    }

    public var isValid: Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !serverId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static let knownKeys: Set<String> = [
        "id", "serverId", "title", "isPinnedForBackground", "remoteTarget", "lastMode", "lastOpenedAt",
        "hasCustomTitle", "formerHasCustomTitle", "lastActiveAt", "isPlaceholder", "showOnHome", "formerTitle", "formerTarget", "formerCause", "lostTarget",
    ]

    func jsonObject() -> [String: JSONValue] {
        var object = unknownFields
        object["id"] = .string(id)
        object["serverId"] = .string(serverId)
        object["title"] = .string(title)
        if let hasCustomTitle { object["hasCustomTitle"] = .bool(hasCustomTitle) }
        if let formerHasCustomTitle { object["formerHasCustomTitle"] = .bool(formerHasCustomTitle) }
        object["isPinnedForBackground"] = .bool(isPinnedForBackground)
        object["remoteTarget"] = remoteTarget.map { JSONValue.object($0.jsonObject()) } ?? .null
        object["lastMode"] = .int(lastMode)
        object["lastOpenedAt"] = lastOpenedAt.map { JSONValue.string(isoString($0)) } ?? .null
        object["isPlaceholder"] = .bool(isPlaceholder)
        object["showOnHome"] = .bool(showOnHome)
        if let formerTitle { object["formerTitle"] = .string(formerTitle) }
        if let formerTarget { object["formerTarget"] = .object(formerTarget.jsonObject()) }
        if let formerCause { object["formerCause"] = .string(formerCause) }
        if lostTarget { object["lostTarget"] = .bool(true) }
        return object
    }

    init(object: [String: JSONValue]) {
        let formerTitleValue = object.stringValue("formerTitle")?.trimmingCharacters(in: .whitespacesAndNewlines)
        formerTitle = (formerTitleValue?.isEmpty ?? true) ? nil : formerTitleValue
        formerTarget = object.objectField("formerTarget").flatMap(RemoteSessionTarget.init(object:))
        formerCause = object.stringValue("formerCause")
        if case let .bool(value) = object["hasCustomTitle"] { hasCustomTitle = value }
        if case let .bool(value) = object["formerHasCustomTitle"] { formerHasCustomTitle = value }
        lostTarget = object.boolIsTrue("lostTarget")
        id = object.stringValue("id") ?? ""
        serverId = object.stringValue("serverId") ?? ""
        title = object.stringValue("title") ?? ""
        let rawMode: Int
        if case let .int(value) = object["lastMode"] {
            rawMode = value
        } else {
            rawMode = 0
        }
        lastMode = min(max(rawMode, 0), 4)
        lastOpenedAt = object.dateValue("lastOpenedAt") ?? object.dateValue("lastActiveAt")
        isPlaceholder = object.boolIsTrue("isPlaceholder")
        showOnHome = object.boolValue("showOnHome", default: true)
        isPinnedForBackground = object.boolIsTrue("isPinnedForBackground")
        remoteTarget = object.objectField("remoteTarget").flatMap(RemoteSessionTarget.init(object:))
        unknownFields = object.unknownFields(knownKeys: Self.knownKeys)
    }
}

extension TerminalWorkspaceTabState: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(object: try container.decode([String: JSONValue].self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(JSONValue.object(jsonObject()))
    }
}

public struct TerminalWorkspaceLayout: Equatable, Sendable {
    public var tabs: [TerminalWorkspaceTabState]
    public var activeSessionId: String?
    public var unknownFields: [String: JSONValue]

    public init(tabs: [TerminalWorkspaceTabState] = [], activeSessionId: String? = nil, unknownFields: [String: JSONValue] = [:]) {
        self.tabs = tabs
        self.activeSessionId = activeSessionId
        self.unknownFields = unknownFields
    }

    static let knownKeys: Set<String> = ["version", "tabs", "activeSessionId"]

    func jsonObject() -> [String: JSONValue] {
        var object = unknownFields
        object["version"] = .int(2)
        object["tabs"] = .array(tabs.map { JSONValue.object($0.jsonObject()) })
        object["activeSessionId"] = activeSessionId.map(JSONValue.string) ?? .null
        return object
    }

    init(object: [String: JSONValue]) {
        tabs = object.arrayField("tabs").compactMap { $0.objectValue }.map(TerminalWorkspaceTabState.init(object:)).filter(\.isValid)
        activeSessionId = object.stringValue("activeSessionId")
        unknownFields = object.unknownFields(knownKeys: Self.knownKeys)
    }
}

extension TerminalWorkspaceLayout: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(object: try container.decode([String: JSONValue].self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(JSONValue.object(jsonObject()))
    }
}
