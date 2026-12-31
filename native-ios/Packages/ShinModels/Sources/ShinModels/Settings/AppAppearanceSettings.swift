import Foundation

public enum WorkspaceTheme: String, Equatable, Sendable, Codable, CaseIterable {
    case lightModern
    case solarizedLight
    case shinphonyDark
    case nord

    public var label: String {
        switch self {
        case .lightModern: return "VS Code Light Modern"
        case .solarizedLight: return "Solarized Light"
        case .shinphonyDark: return "Shinphony Dark"
        case .nord: return "Nord"
        }
    }

    public var isDark: Bool {
        return self == .shinphonyDark || self == .nord
    }

    public var isBuiltIn: Bool {
        return self != .lightModern
    }

    public static func byName(_ name: String?) -> WorkspaceTheme? {
        guard let name else { return nil }
        return WorkspaceTheme(rawValue: name)
    }
}

public struct SystemWorkspaceThemes: Equatable, Sendable {
    public var enabled: Bool
    public var light: WorkspaceTheme
    public var dark: WorkspaceTheme

    public init(
        enabled: Bool = true,
        light: WorkspaceTheme = .solarizedLight,
        dark: WorkspaceTheme = .shinphonyDark
    ) {
        self.enabled = enabled
        self.light = light
        self.dark = dark
    }

    public func normalized() -> SystemWorkspaceThemes {
        return SystemWorkspaceThemes(
            enabled: enabled,
            light: light.isDark ? .solarizedLight : light,
            dark: dark.isDark ? dark : .shinphonyDark
        )
    }
}

extension SystemWorkspaceThemes: Codable {
    private enum CodingKeys: String, CodingKey {
        case enabled
        case light
        case dark
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = (try? container.decodeIfPresent(Bool.self, forKey: .enabled)) ?? nil
        let lightName = (try? container.decodeIfPresent(String.self, forKey: .light)) ?? nil
        let darkName = (try? container.decodeIfPresent(String.self, forKey: .dark)) ?? nil
        self.init(
            enabled: enabled ?? true,
            light: WorkspaceTheme.byName(lightName) ?? .solarizedLight,
            dark: WorkspaceTheme.byName(darkName) ?? .shinphonyDark
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(light.rawValue, forKey: .light)
        try container.encode(dark.rawValue, forKey: .dark)
    }
}

public enum AttachmentQuality: String, Equatable, Sendable, CaseIterable {
    case smaller
    case original

    public static func byName(_ name: String?) -> AttachmentQuality {
        guard let name, let quality = AttachmentQuality(rawValue: name) else { return .smaller }
        return quality
    }
}

extension AttachmentQuality: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let name = try? container.decode(String.self)
        self = AttachmentQuality.byName(name ?? nil)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
