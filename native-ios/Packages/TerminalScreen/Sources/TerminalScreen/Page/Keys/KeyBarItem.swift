import Foundation
import ShinL10n
import ShinModels

/// One key on the terminal page's key bar: a modifier the bar holds, or an action from the shared key set.
public enum KeyBarItem: Hashable, Sendable {
    case modifier(LockableModifier)
    case action(TerminalAccessoryAction)
    case custom(id: String, label: String)

    /// Every key the bar can show as a key cap. `commandModifier` (hardware ⌘) and live tool actions
    /// (`switcher`, `attach`, `voice`) are excluded.
    public static let fullSet: [KeyBarItem] =
        LockableModifier.allCases.map(KeyBarItem.modifier)
            + TerminalAccessoryAction.allCases.filter { $0 != .commandModifier && !$0.isToolAction }.map(KeyBarItem.action)

    /// Where Ctrl and Alt sit in the bar: after the third key (Esc · Tab · Paste with the default keys). They are
    /// not keys the person arranges, so they keep one place.
    public static let modifierSlot = 3

    /// The bar for `actions` (the person's choice, or the shared defaults), in exactly that order (F1, #751: no key
    /// is pulled to the front or the end), with Ctrl and Alt at `modifierSlot` and the custom actions last.
    public static func bar(actions: [TerminalAccessoryAction] = TerminalAccessoryAction.defaultActions,
                           customActions: [TerminalCustomAction] = [],
                           pinnedActions: [TerminalAccessoryAction] = TerminalAccessoryAction.defaultPinnedActions) -> [KeyBarItem] {
        let pinnedSet = Set(pinnedActions)
        let chosen = TerminalAccessoryAction.withRequiredDefaults(actions, excluding: pinnedSet)
            .filter { $0 != .commandModifier && !pinnedSet.contains($0) }
        var items = chosen.map(KeyBarItem.action)
        items.insert(contentsOf: [.modifier(.control), .modifier(.alt)], at: min(modifierSlot, items.count))
        let slots = max(0, TerminalAccessoryAction.maxActiveItems - chosen.count)
        let customs = customActions.filter(\.isRunnable).prefix(slots)
            .map { KeyBarItem.custom(id: $0.id, label: $0.label) }
        return items + customs
    }

    public var title: String {
        switch self {
        case .modifier(.control): return "Ctrl"
        case .modifier(.alt): return "Alt"
        case let .custom(_, label): return label
        case let .action(action):
            switch action {
            case .arrowUp: return "↑"
            case .arrowDown: return "↓"
            case .arrowLeft: return "←"
            case .arrowRight: return "→"
            // The fixed Return key is a glyph like the arrows: "Enter" as a word cost the scrolling row 14pt.
            case .enter: return "↵"
            default: return action.label
            }
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .modifier(.control): return "Control"
        case .modifier(.alt): return "Option"
        case let .custom(_, label): return label
        case let .action(action):
            switch action {
            case .arrowUp: return L10n.Terminal.keyUpArrow
            case .arrowDown: return L10n.Terminal.keyDownArrow
            case .arrowLeft: return L10n.Terminal.keyLeftArrow
            case .arrowRight: return L10n.Terminal.keyRightArrow
            case .escape: return L10n.Terminal.keyEscape
            default: return action.label
            }
        }
    }

    public var identifier: String {
        switch self {
        case let .modifier(modifier): return "terminal-key-\(modifier.rawValue)"
        case let .action(action): return "terminal-key-\(action.rawValue)"
        case let .custom(id, _): return "terminal-key-custom-\(id)"
        }
    }
}
