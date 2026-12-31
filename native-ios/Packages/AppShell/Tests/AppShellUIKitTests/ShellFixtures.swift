#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit

@MainActor
enum ShellFixtures {
    static let entryID = "spike.connect"

    static func entries() -> [ShellEntry] {
        [ShellEntry(id: entryID, title: "Connect to a computer", systemImage: "desktopcomputer") {
            let controller = UIViewController()
            controller.title = "Connect"
            return controller
        }]
    }

    static func root(_ container: ShellContainer, theme: ShinTheme = .shinphonyDark) -> ShellRootViewController {
        ShellRootViewController(theme: theme, container: container, entries: entries())
    }

    static func allViews(in root: UIView) -> [UIView] {
        var result: [UIView] = []
        var stack = [root]
        while let view = stack.popLast() {
            result.append(view)
            stack.append(contentsOf: view.subviews)
        }
        return result
    }
}
#endif
