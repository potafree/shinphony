#if canImport(UIKit)
import UIKit

/// R7f (#708): iOS 27 minimizes a navigation bar while its content scrolls (`UINavigationItem.navigationBarMinimization`,
/// `.automatic` by default). A minimized bar drops its title and its horizontal bar items until the scroll direction
/// reverses. On the Duo simulator (iOS 27.1) that removed Save from Add Computer (R7e) and Done from the Key Bar editor
/// after a drag. Pages whose commit or exit is a bar button (Save, Done, Cancel, Import, Close) call this in
/// `viewDidLoad`, so those buttons stay on screen. Browsing pages keep the system behaviour.
public extension UINavigationItem {
    @MainActor func shinNeverMinimizeBar() {
        #if compiler(>=6.4)
        if #available(iOS 27.0, macCatalyst 27.0, *) {
            var minimization = navigationBarMinimization
            guard minimization.minimizationBehavior != .never else { return }
            minimization.minimizationBehavior = .never
            navigationBarMinimization = minimization
        }
        #endif
    }

    /// False only when the bar can minimize (iOS 27+ and not opted out).
    @MainActor var shinBarNeverMinimizes: Bool {
        #if compiler(>=6.4)
        if #available(iOS 27.0, macCatalyst 27.0, *) {
            return navigationBarMinimization.minimizationBehavior == .never
        }
        #endif
        return true
    }
}
#endif
