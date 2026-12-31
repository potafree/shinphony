#if canImport(UIKit)
import ShinL10n
import UIKit

/// OSC 133 output actions shared by the terminal edit menu and the More menu.
extension TerminalPageViewController {
    func wireCommandOutputMenu() {
        terminalView.extraEditMenuBuilder = { [weak self] context in
            guard let self else { return [] }
            var actions: [UIMenuElement] = [commandOutputMenu()]
            if context.hasSelection, let selection = terminalView.controller.copySelection(),
               HcMessageInspectSheet(text: selection, theme: theme) != nil {
                actions.append(UIAction(title: L10n.Terminal.readMessage, image: UIImage(systemName: "text.alignleft")) {
                    [weak self] _ in
                    guard let self, terminalView.controller.copySelection() == selection,
                          let sheet = HcMessageInspectSheet(text: selection, theme: theme) else { return }
                    sheet.onEscape = { [weak self] in
                        UIAccessibility.post(notification: .screenChanged, argument: self?.terminalView)
                    }
                    present(sheet, animated: true)
                })
            }
            return actions
        }
        topBar.outputMenuBuilder = { [weak self] in self?.commandOutputMenu() }
    }

    func commandOutputMenu() -> UIMenu {
        let copyLast = UIAction(
            title: L10n.Terminal.copyLastOutput, image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            guard let self else { return }
            if copyLastCommandOutput() == .noCommandMarks {
                showCommandOutputSetup()
            }
        }
        let previous = UIAction(
            title: L10n.Terminal.previousOutput, image: UIImage(systemName: "chevron.up")) { [weak self] _ in
            self?.navigateCommandOutput(previous: true)
        }
        let next = UIAction(
            title: L10n.Terminal.nextOutput, image: UIImage(systemName: "chevron.down")) { [weak self] _ in
            self?.navigateCommandOutput(previous: false)
        }
        let copyBuffer = UIAction(
            title: L10n.Terminal.copyWholeBuffer, image: UIImage(systemName: "doc.plaintext")) { [weak self] _ in
            self?.copyWholeBuffer()
        }
        let setup = UIAction(
            title: L10n.Terminal.outputSetupMenu, image: UIImage(systemName: "terminal")) { [weak self] _ in
            self?.showCommandOutputSetup()
        }
        var actions: [UIMenuElement] = [copyLast, previous, next, copyBuffer]
        if !commandOutputNavigator.hasCommandMarks { actions.append(setup) }
        return UIMenu(title: L10n.Terminal.outputMenu, children: actions)
    }
}
#endif
