#if canImport(UIKit)
import ShinDesign
import UIKit

/// The detail column of a shell built without a placeholder (demo scenes): the canvas, nothing else. The app passes
/// its Home dashboard instead (D4: no "Open a session from the list." page).
@MainActor
final class ShellBlankContentViewController: UIViewController, ShellThemeable {
    private var theme: ShinTheme

    init(theme: ShinTheme) {
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        apply(theme: theme)
    }

    func apply(theme: ShinTheme) {
        self.theme = theme
        guard isViewLoaded else { return }
        view.backgroundColor = theme.canvas.uiColor
    }
}
#endif
