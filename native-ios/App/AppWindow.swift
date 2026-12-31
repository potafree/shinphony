import ShinL10n
import UIKit

/// The window's hardware-keyboard commands: ⌘K shows the list, ⌘[ goes back to the previous session.
final class AppWindow: UIWindow {
    weak var coordinator: AppCoordinator?

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: L10n.Wiring.showSessions, action: #selector(showSessions), input: "k",
                         modifierFlags: .command),
            UIKeyCommand(title: L10n.TerminalKit.cmdPreviousSession, action: #selector(previousSession), input: "[",
                         modifierFlags: .command),
        ]
    }

    @objc private func showSessions() { coordinator?.showList() }
    @objc private func previousSession() { coordinator?.showPreviousSession() }
}
