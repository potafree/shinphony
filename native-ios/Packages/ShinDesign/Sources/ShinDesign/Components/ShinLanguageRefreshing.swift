#if canImport(UIKit)
import UIKit

/// A page that relabels itself in place when the in-app language changes (#906). Workspace tool pages such as the
/// file browser and the Git workspace are built by the app and hosted by a terminal page, which forwards the
/// switch to every tool it holds without importing the tool's package.
@MainActor
public protocol ShinLanguageRefreshing: UIViewController {
    func applyLanguage()
}
#endif
