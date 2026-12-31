import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinKit
import UIKit

@MainActor
public final class DeleteComputerViewController: UIViewController, SheetOwnsHeader {
    private let theme: ShinTheme
    private let confirmation: DeleteComputerConfirmation
    private let serverID: String
    private let revocation: (any RevocationEntry)?
    private let onDelete: () -> Void
    private let onCancel: () -> Void
    private var revokeButton: UIView?
    private var deleteButton: ShinDangerButton!

    /// The page shows its own title and Cancel: no bar above it (#755).
    public var sheetOwnsHeader: Bool { true }

    public init(
        theme: ShinTheme,
        confirmation: DeleteComputerConfirmation,
        serverID: String,
        revocation: (any RevocationEntry)?,
        onDelete: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.theme = theme
        self.confirmation = confirmation
        self.serverID = serverID
        self.revocation = revocation
        self.onDelete = onDelete
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let (_, stack) = ServerDesign.scrollStack(
            in: self, theme: theme, scrollID: "delete.scroll", stackID: "delete.panel", spacing: CGFloat(ShinSpacing.lg),
            grouped: true)
        let header = UIStackView()
        header.axis = .vertical
        header.alignment = .center
        header.spacing = CGFloat(ShinSpacing.sm)

        let symbol = ServerDesign.symbolView("trash", color: theme.danger, id: "delete.symbol", pointSize: 40)
        let title = ServerDesign.label(
            confirmation.title, role: .title2, color: theme.text, id: "delete.title", alignment: .center)
        let message = ServerDesign.label(
            confirmation.message, role: .body, color: theme.textSecondary, id: "delete.message", alignment: .center)
        header.addArrangedSubview(symbol)
        header.addArrangedSubview(title)
        header.addArrangedSubview(message)
        stack.addArrangedSubview(header)

        // Without a revocation flow the button would do nothing; deleting then revokes the key itself.
        if confirmation.showsRevokeEntryPoint, revocation != nil {
            let revoke = ShinDestructiveTextButton(theme: theme, title: confirmation.revokeButtonTitle) { [weak self] in
                Task { @MainActor [weak self] in await self?.runRevoke() }
            }
            revoke.accessibilityIdentifier = "delete.revoke"
            revoke.translatesAutoresizingMaskIntoConstraints = false
            revokeButton = revoke
            stack.addArrangedSubview(revoke)
        }

        deleteButton = ShinDangerButton(theme: theme, title: L10n.Server.deleteComputer) { [weak self] in self?.onDelete() }
        deleteButton.accessibilityIdentifier = "delete.confirm"
        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(deleteButton)

        let cancel = ServerDesign.secondaryButton(theme: theme, title: L10n.Common.cancel, id: "delete.cancel") { [weak self] in
            self?.onCancel()
        }
        stack.addArrangedSubview(cancel)
    }

    public func tapRevokeForTesting() async {
        await runRevoke()
    }

    private func runRevoke() async {
        guard let revocation else { return }
        let outcome = await revocation.revoke(serverID: serverID)
        if outcome != .cancelled {
            onDelete()
        }
    }
}
#endif
