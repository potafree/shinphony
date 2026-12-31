import Foundation

public enum TerminalCustomActionKind: String, Equatable, Sendable, Codable, CaseIterable {
    case text
    case shortcut
    case paste

    public var label: String {
        switch self {
        case .text: return "Text Macro"
        case .shortcut: return "Shortcut"
        case .paste: return "Paste"
        }
    }

    public static func byName(_ name: String?) -> TerminalCustomActionKind? {
        guard let name else { return nil }
        return TerminalCustomActionKind(rawValue: name)
    }
}

public struct TerminalCustomAction: Equatable, Sendable {
    public var id: String
    public var label: String
    public var kind: TerminalCustomActionKind
    public var text: String
    public var appendEnter: Bool
    public var shortcutKey: TerminalShortcutKey
    public var shortcutModifiers: TerminalShortcutModifiers

    public static let maxLabelLength = 24
    public static let maxTextLength = 2048
    public static let maxCustomActions = 100

    public init(
        id: String? = nil,
        label: String,
        kind: TerminalCustomActionKind = .text,
        text: String = "",
        appendEnter: Bool = false,
        shortcutKey: TerminalShortcutKey = .r,
        shortcutModifiers: TerminalShortcutModifiers? = nil
    ) {
        self.id = id ?? UUID().uuidString.lowercased()
        self.label = label
        self.kind = kind
        self.text = text
        self.appendEnter = appendEnter
        self.shortcutKey = shortcutKey
        self.shortcutModifiers = shortcutModifiers ?? TerminalShortcutModifiers(control: true)
    }

    public var inputText: String {
        switch kind {
        case .text: return appendEnter ? text + "\r" : text
        case .shortcut: return shortcutKey.sequence(shortcutModifiers)
        case .paste: return ""
        }
    }

    public var isRunnable: Bool {
        return kind == .paste || !inputText.isEmpty
    }

    public var detail: String {
        switch kind {
        case .text: return appendEnter ? text + " + Enter" : text
        case .shortcut: return shortcutModifiers.displayLabel(shortcutKey.label)
        case .paste: return "Paste clipboard text"
        }
    }

    public func normalized() -> TerminalCustomAction {
        let normalizedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cappedLabel = normalizedLabel.count <= Self.maxLabelLength
            ? normalizedLabel
            : String(normalizedLabel.prefix(Self.maxLabelLength))
        let normalizedText = text.count <= Self.maxTextLength
            ? text
            : String(text.prefix(Self.maxTextLength))
        let fallbackLabel: String
        switch kind {
        case .text: fallbackLabel = "Macro"
        case .shortcut: fallbackLabel = shortcutModifiers.displayLabel(shortcutKey.label)
        case .paste: fallbackLabel = "Paste"
        }
        return TerminalCustomAction(
            id: id,
            label: cappedLabel.isEmpty ? fallbackLabel : cappedLabel,
            kind: kind,
            text: kind == .text ? normalizedText : "",
            appendEnter: kind == .text && appendEnter,
            shortcutKey: shortcutKey,
            shortcutModifiers: shortcutModifiers
        )
    }
}

extension TerminalCustomAction: Codable {
    private enum CodingKeys: String, CodingKey {
        case id
        case label
        case title
        case kind
        case text
        case commandContent
        case appendEnter
        case commandSendMode
        case shortcutKey
        case shortcutModifiers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = (try? container.decodeIfPresent(String.self, forKey: .kind)) ?? nil
        let shortcutKeyName = (try? container.decodeIfPresent(String.self, forKey: .shortcutKey)) ?? nil
        let kind: TerminalCustomActionKind
        if let known = TerminalCustomActionKind.byName(rawKind) {
            kind = known
        } else if rawKind == "command" {
            kind = .text
        } else if shortcutKeyName != nil {
            kind = .shortcut
        } else {
            kind = .text
        }
        let labelValue = ((try? container.decodeIfPresent(String.self, forKey: .label)) ?? nil)
            ?? ((try? container.decodeIfPresent(String.self, forKey: .title)) ?? nil)
            ?? "Macro"
        let textValue = ((try? container.decodeIfPresent(String.self, forKey: .text)) ?? nil)
            ?? ((try? container.decodeIfPresent(String.self, forKey: .commandContent)) ?? nil)
            ?? ""
        let appendEnterValue = (try? container.decodeIfPresent(Bool.self, forKey: .appendEnter)) ?? nil
        let sendMode = (try? container.decodeIfPresent(String.self, forKey: .commandSendMode)) ?? nil
        let modifiers = (try? container.decodeIfPresent(TerminalShortcutModifiers.self, forKey: .shortcutModifiers)) ?? nil
        let value = TerminalCustomAction(
            id: (try? container.decodeIfPresent(String.self, forKey: .id)) ?? nil,
            label: labelValue,
            kind: kind,
            text: textValue,
            appendEnter: appendEnterValue == true || sendMode == "insertAndEnter",
            shortcutKey: TerminalShortcutKey.byName(shortcutKeyName) ?? .r,
            shortcutModifiers: modifiers ?? TerminalShortcutModifiers(control: true)
        ).normalized()
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let normalized = normalized()
        try container.encode(normalized.id, forKey: .id)
        try container.encode(normalized.label, forKey: .label)
        try container.encode(normalized.kind.rawValue, forKey: .kind)
        try container.encode(normalized.text, forKey: .text)
        try container.encode(normalized.appendEnter, forKey: .appendEnter)
        try container.encode(normalized.shortcutKey.rawValue, forKey: .shortcutKey)
        try container.encode(normalized.shortcutModifiers, forKey: .shortcutModifiers)
    }
}
