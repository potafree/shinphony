#if canImport(UIKit)
import ObjectiveC
import UIKit

/// How long a bar item stays visible when the bar runs out of room (Duo side rail, narrow panes, AX sizes).
public enum ShellBarPriority: Sendable, Equatable {
    case high
    case standard
    case low
}

/// Shell bar items as `UIBarButtonItemGroup`s with an explicit visibility priority (R1b). iOS 27+ maps the priority
/// onto `UIBarButtonItem.visibilityPriority`; earlier systems keep UIKit's default order (no behaviour change on
/// iPhone/iPad). High-priority groups are `alwaysAvailable`, so they are not folded into the overflow first.
@MainActor
public enum ShellBarItems {
    private static var priorityKey: UInt8 = 0

    public static func group(_ items: [UIBarButtonItem], priority: ShellBarPriority) -> UIBarButtonItemGroup {
        for item in items {
            objc_setAssociatedObject(item, &priorityKey, priority.rawTag, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            #if compiler(>=6.4)
            if #available(iOS 27, *) {
                switch priority {
                case .high: item.visibilityPriority = .high
                case .standard: item.visibilityPriority = .standard
                case .low: item.visibilityPriority = .low
                }
            }
            #endif
        }
        let group = UIBarButtonItemGroup(barButtonItems: items, representativeItem: nil)
        group.alwaysAvailable = priority == .high
        return group
    }

    /// The priority an item was grouped with, or nil.
    public static func priority(of item: UIBarButtonItem) -> ShellBarPriority? {
        (objc_getAssociatedObject(item, &priorityKey) as? Int).flatMap(ShellBarPriority.init(rawTag:))
    }
}

extension ShellBarPriority {
    fileprivate var rawTag: Int {
        switch self {
        case .high: 2
        case .standard: 1
        case .low: 0
        }
    }

    fileprivate init?(rawTag: Int) {
        switch rawTag {
        case 2: self = .high
        case 1: self = .standard
        case 0: self = .low
        default: return nil
        }
    }
}
#endif
