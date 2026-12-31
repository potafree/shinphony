#if canImport(UIKit)
import UIKit

/// The dismiss side of one presented sheet, the object a page's own actions hold. It keeps the sheet weakly: the sheet
/// holds its root page, the page holds the action closure, and a closure that held the sheet would keep the page (and
/// its editor or password field) alive after the sheet is gone.
@MainActor
public final class SheetHandle {
    public private(set) weak var sheet: UIViewController?

    public init() {}

    /// Remembers `sheet` before a presenter that is not the caller shows it.
    public func attach(_ sheet: UIViewController) {
        self.sheet = sheet
    }

    public func present(_ sheet: UIViewController, over presenter: UIViewController) {
        attach(sheet)
        presenter.present(sheet, animated: true)
    }

    public func dismiss(animated: Bool = true, completion: (() -> Void)? = nil) {
        sheet?.dismiss(animated: animated, completion: completion)
    }
}
#endif
