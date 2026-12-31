#if canImport(UIKit)
import UIKit

/// A sheet root that brings its own header (Cancel/title/Save) and therefore
/// must not show an empty navigation bar above it when wrapped in a
/// `UINavigationController` sheet. Sheets whose roots use the navigation bar
/// do not conform, so their bar is unchanged.
@MainActor
public protocol SheetOwnsHeader: AnyObject {
    var sheetOwnsHeader: Bool { get }
}

extension UINavigationController {
    /// Hides the navigation bar when the root view controller (the one the
    /// sheet was created with) says it brings its own header.
    public func hideNavigationBarIfRootOwnsSheetHeader() {
        guard let root = viewControllers.first as? SheetOwnsHeader, root.sheetOwnsHeader else { return }
        setNavigationBarHidden(true, animated: false)
    }
}
#endif
