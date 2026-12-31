import Foundation
import ShinL10n

public enum BackgroundTerminalStrategy: String, Equatable, Sendable, Codable, CaseIterable {
    case readAndBuffer
    case pauseReading
    case readAndDiscard

    public var label: String {
        switch self {
        case .readAndBuffer: return L10n.Models.strategyReadAndBuffer
        case .pauseReading: return L10n.Models.strategyPauseReading
        case .readAndDiscard: return L10n.Models.strategyReadAndDiscard
        }
    }

    public var detail: String {
        switch self {
        case .readAndBuffer: return L10n.Models.strategyReadAndBufferDetail
        case .pauseReading: return L10n.Models.strategyPauseReadingDetail
        case .readAndDiscard: return L10n.Models.strategyReadAndDiscardDetail
        }
    }

    public static func byName(_ name: String?) -> BackgroundTerminalStrategy {
        guard let name, let strategy = BackgroundTerminalStrategy(rawValue: name) else { return .readAndBuffer }
        return strategy
    }
}

public enum BackgroundKeepAliveScope: String, Equatable, Sendable, Codable, CaseIterable {
    case mostRecent
    case pinned
    case all

    public var label: String {
        switch self {
        case .mostRecent: return L10n.Models.scopeMostRecent
        case .pinned: return L10n.Models.scopePinned
        case .all: return L10n.Models.scopeAll
        }
    }

    public var detail: String {
        switch self {
        case .mostRecent: return L10n.Models.scopeMostRecentDetail
        case .pinned: return L10n.Models.scopePinnedDetail
        case .all: return L10n.Models.scopeAllDetail
        }
    }

    public static func byName(_ name: String?) -> BackgroundKeepAliveScope {
        guard let name, let scope = BackgroundKeepAliveScope(rawValue: name) else { return .mostRecent }
        return scope
    }
}

public struct BackgroundKeepAliveSettings: Equatable, Sendable {
    public var strategy: BackgroundTerminalStrategy
    public var scope: BackgroundKeepAliveScope
    public var notificationsEnabled: Bool
    public var reconnectOnReturn: Bool

    public init(
        strategy: BackgroundTerminalStrategy = .readAndBuffer,
        scope: BackgroundKeepAliveScope = .mostRecent,
        notificationsEnabled: Bool = false,
        reconnectOnReturn: Bool = true
    ) {
        self.strategy = strategy
        self.scope = scope
        self.notificationsEnabled = notificationsEnabled
        self.reconnectOnReturn = reconnectOnReturn
    }
}

extension BackgroundKeepAliveSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case strategy
        case scope
        case notificationsEnabled
        case reconnectOnReturn
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let strategyName = (try? container.decodeIfPresent(String.self, forKey: .strategy)) ?? nil
        let scopeName = (try? container.decodeIfPresent(String.self, forKey: .scope)) ?? nil
        let notifications = (try? container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)) ?? nil
        let reconnect = (try? container.decodeIfPresent(Bool.self, forKey: .reconnectOnReturn)) ?? nil
        self.init(
            strategy: BackgroundTerminalStrategy.byName(strategyName),
            scope: BackgroundKeepAliveScope.byName(scopeName),
            notificationsEnabled: notifications == true,
            reconnectOnReturn: reconnect ?? true
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(strategy.rawValue, forKey: .strategy)
        try container.encode(scope.rawValue, forKey: .scope)
        try container.encode(notificationsEnabled, forKey: .notificationsEnabled)
        try container.encode(reconnectOnReturn, forKey: .reconnectOnReturn)
    }
}
