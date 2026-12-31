#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// The attach menu as a system sheet: photos/videos, files, and a clipboard
/// image only when the clipboard holds one. One inset-grouped row per source.
public final class AttachmentPickerSheetViewController: AttachmentSheetViewController {
    public let items: [AttachmentPickerMenuItem]
    public var onSelect: ((AttachmentPickerSource) -> Void)?

    public init(theme: ShinTheme, hasClipboardImage: Bool) {
        items = AttachmentPickerMenu.items(hasClipboardImage: hasClipboardImage)
        super.init(theme: theme)
        title = L10n.Terminal.attachTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "terminal.attachment.picker"
        tableView.accessibilityIdentifier = "terminal.attachment.picker.sheet"
        navigationItem.leftBarButtonItem?.accessibilityIdentifier = "terminal.attachment.picker.cancel"
    }

    private static func symbol(for source: AttachmentPickerSource) -> String {
        switch source {
        case .clipboardImage: return "doc.on.clipboard"
        case .photos: return "photo.on.rectangle"
        case .editImage: return "crop"
        case .files: return "folder"
        }
    }

    public func select(_ source: AttachmentPickerSource) {
        onSelect?(source)
        close()
    }

    override public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.count
    }

    override func makeFooter() -> UIView? {
        footer(L10n.Terminal.attachFooter)
    }

    override public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let theme = componentTheme
        let item = items[indexPath.row]
        let category = traitCollection.preferredContentSizeCategory
        let cell = groupedCell()
        var content = UIListContentConfiguration.subtitleCell()
        content.text = item.title
        content.secondaryText = item.detail
        content.image = UIImage(systemName: Self.symbol(for: item.source))
        content.imageProperties.tintColor = theme.text.uiColor
        content.textProperties.font = ShinTypography.font(for: .body, category: category)
        content.textProperties.color = theme.text.uiColor
        content.secondaryTextProperties.font = ShinTypography.font(for: .footnote, category: category)
        content.secondaryTextProperties.color = theme.textSecondary.uiColor
        content.textToSecondaryTextVerticalPadding = 2
        content.directionalLayoutMargins.top = 10
        content.directionalLayoutMargins.bottom = 10
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityIdentifier = "terminal.attachment.picker.\(item.source.rawValue)"
        cell.accessibilityTraits = item.isEnabled ? .button : [.button, .notEnabled]
        cell.contentView.alpha = item.isEnabled ? 1 : 0.38
        cell.selectionStyle = item.isEnabled ? .default : .none
        return cell
    }

    override public func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        items[indexPath.row].isEnabled
    }

    override public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = items[indexPath.row]
        guard item.isEnabled else { return }
        select(item.source)
    }
}
#endif
