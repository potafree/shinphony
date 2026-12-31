import AppCore
import Foundation
import ShinModels
import ShinL10n
#if canImport(UIKit)
import UIKit
#endif

/// The tools of a session's page. Terminal is always there; the others come from their own packages.
public enum TerminalTool: String, CaseIterable, Sendable, Hashable {
    case terminal
    case files
    case git

    public var label: String {
        switch self {
        case .terminal: return L10n.Terminal.toolTerminal
        case .files: return L10n.Terminal.toolFiles
        case .git: return "Git"
        }
    }

    public var systemImage: String {
        switch self {
        case .terminal: return "terminal"
        case .files: return "folder"
        case .git: return "arrow.triangle.branch"
        }
    }
}

/// How the header's glass tool pill shows the tools (R3a, D2): icons on compact width, icons + labels on regular
/// width, and one menu button (current tool's icon) on compact width at accessibility text sizes, where three 44pt
/// icons would squeeze the title.
public enum ToolSwitchStyle: Sendable, Equatable {
    case icons
    case labels
    case menu

    /// Below this width the pill is one current-tool menu button, so the title keeps its room.
    public static let narrowWidth: Double = 430
    /// With a leading bar accessory (the #913 helpers pill) the menu threshold moves up to this width, so the
    /// 455.5 pt Duo right pane keeps a usable title (#913 §1.3). Geometry only, never a device model.
    public static let narrowWidthWithAccessory: Double = 490
    /// With a leading accessory, regular panes below this width show icons instead of labels.
    public static let iconsWidthWithAccessory: Double = 680

    public static func resolve(compactWidth: Bool, accessibility: Bool, width: Double? = nil,
                               hasLeadingBarAccessory: Bool = false) -> ToolSwitchStyle {
        let menuThreshold = hasLeadingBarAccessory ? narrowWidthWithAccessory : narrowWidth
        if let width, width < menuThreshold { return .menu }
        if compactWidth { return accessibility ? .menu : .icons }
        if accessibility { return .icons }
        if let width, hasLeadingBarAccessory, width < iconsWidthWithAccessory { return .icons }
        return .labels
    }
}

#if canImport(UIKit)
/// The page's bars (header, key bar) cap their type at the largest non-accessibility size, as system bars do; at
/// accessibility sizes a long press shows the Large Content Viewer, and the title still wraps instead of truncating.
public enum TerminalChromeType {
    public static func category(_ category: UIContentSizeCategory) -> UIContentSizeCategory {
        category > .extraExtraExtraLarge ? .extraExtraExtraLarge : category
    }
}
#endif

/// The header's status dot and its word (R3a): colour only for status, always with a word.
public struct TerminalHeaderStatus: Sendable, Equatable {
    public enum Tone: Sendable, Equatable {
        case success, warning, danger, idle
    }

    public var word: String
    public var tone: Tone

    public init(word: String, tone: Tone) {
        self.word = word
        self.tone = tone
    }

    public init(_ status: SessionStatus) {
        switch status {
        case .connected: self.init(word: L10n.Terminal.statusConnected, tone: .success)
        case .connecting: self.init(word: L10n.Terminal.statusConnecting, tone: .warning)
        case .reconnecting: self.init(word: L10n.Terminal.statusReconnecting, tone: .warning)
        case .needsUser: self.init(word: L10n.Terminal.statusNeedsYou, tone: .warning)
        case .failed: self.init(word: L10n.Terminal.statusFailed, tone: .danger)
        case .disconnected: self.init(word: L10n.Terminal.statusDisconnected, tone: .idle)
        }
    }
}

/// The page's title and its subtitle "host · path" (the hc space when no path is known).
public struct TerminalPageHeader: Sendable, Equatable {
    public var title: String
    public var space: String?
    public var computer: String
    public var path: String?
    public var harness: String?

    public init(title: String, space: String?, computer: String, path: String? = nil, harness: String? = nil) {
        self.title = title
        self.space = space
        self.computer = computer
        self.path = path
        self.harness = harness
    }

    public var subtitle: String {
        let second = [path, space].compactMap { $0 }.first { !$0.isEmpty && $0 != title }
        return [SessionDisplayTitle.secondaryHarness(harness, beside: title), computer, second].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
