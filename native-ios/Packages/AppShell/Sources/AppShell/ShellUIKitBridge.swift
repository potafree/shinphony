#if canImport(UIKit)
import Foundation
import ShinDesign
import UIKit

extension ShellIdiom {
    public init(_ idiom: UIUserInterfaceIdiom) {
        switch idiom {
        case .phone: self = .phone
        case .pad: self = .pad
        default: self = .other
        }
    }
}

extension ShellSizeClass {
    public init(_ sizeClass: UIUserInterfaceSizeClass) {
        switch sizeClass {
        case .compact: self = .compact
        case .regular: self = .regular
        default: self = .unspecified
        }
    }
}

extension ShellRect {
    public init(_ rect: CGRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

extension ShellSize {
    public init(_ size: CGSize) {
        self.init(width: size.width, height: size.height)
    }
}

extension ShellLayout {
    public static func container(for idiom: ShellIdiom, screenSize: CGSize) -> ShellContainer {
        container(for: idiom, screenSize: ShellSize(screenSize))
    }
}

extension ShellColumn {
    var splitColumn: UISplitViewController.Column {
        switch self {
        case .list: .primary
        case .content: .secondary
        }
    }
}

extension ShellRestorationState {
    static let userInfoKey = "state"

    public init(activity: NSUserActivity?) {
        guard let activity, activity.activityType == Self.activityType else {
            self = .initial
            return
        }
        self.init(data: activity.userInfo?[Self.userInfoKey] as? Data)
    }

    public func userActivity() -> NSUserActivity {
        let activity = NSUserActivity(activityType: Self.activityType)
        if let data = encoded() {
            activity.addUserInfoEntries(from: [Self.userInfoKey: data])
        }
        return activity
    }
}

extension ShinThemeID {
    static func matching(_ theme: ShinTheme) -> ShinThemeID? {
        allCases.first { $0.theme == theme }
    }
}

/// A shell page that recolours its existing views when the theme changes.
@MainActor
public protocol ShellThemeable: AnyObject {
    func apply(theme: ShinTheme)
}
#endif
