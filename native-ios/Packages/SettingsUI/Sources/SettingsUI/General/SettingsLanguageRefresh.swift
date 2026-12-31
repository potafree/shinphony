import Foundation
#if canImport(UIKit)
import UIKit

/// A Settings page that relabels itself in place when the UI language changes (#906).
@MainActor
public protocol SettingsLanguageApplying: AnyObject {
    func applyLanguage()
}

/// Relabels every page of an open Settings stack (and a sheet it presented) after a language switch, so going back
/// shows no old-language titles.
@MainActor
public enum SettingsLanguageRefresh {
    public static func apply(to navigation: UINavigationController) {
        for page in navigation.viewControllers {
            (page as? SettingsLanguageApplying)?.applyLanguage()
        }
        if let presented = navigation.presentedViewController as? UINavigationController {
            apply(to: presented)
        } else {
            (navigation.presentedViewController as? SettingsLanguageApplying)?.applyLanguage()
        }
    }
}
#endif
