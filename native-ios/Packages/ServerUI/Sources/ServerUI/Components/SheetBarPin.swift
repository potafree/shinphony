#if canImport(UIKit)
import UIKit

/// R7e: a sheet form whose only exits are its bar buttons (Cancel / Save, Connect) keeps its bar: it opts out of the
/// `hidesBars*` behaviours and shows a hidden bar again on its next layout. R7f (#708) found the actual cause of the
/// missing Save on Duo: iOS 27 bar minimization on scroll, handled by `shinNeverMinimizeBar()` in each page's
/// `viewDidLoad`. This guard stays as a cheap second line.
extension UIViewController {
    func pinSheetNavigationBar() {
        guard let navigationController, navigationController.topViewController === self else { return }
        if navigationController.hidesBarsOnSwipe { navigationController.hidesBarsOnSwipe = false }
        if navigationController.hidesBarsOnTap { navigationController.hidesBarsOnTap = false }
        if navigationController.hidesBarsWhenKeyboardAppears { navigationController.hidesBarsWhenKeyboardAppears = false }
        if navigationController.hidesBarsWhenVerticallyCompact { navigationController.hidesBarsWhenVerticallyCompact = false }
        if navigationController.isNavigationBarHidden || navigationController.navigationBar.isHidden {
            navigationController.setNavigationBarHidden(false, animated: false)
        }
    }
}
#endif
