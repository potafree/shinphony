#if canImport(UIKit)
import ShinDesign
import ShinFiles
import ShinL10n
import UIKit

/// The photo and video size choice as a system sheet: a native segmented
/// control, what the choice means, Cancel and Done. Offered only when at
/// least one picked item can be made smaller; Smaller is the remembered
/// default, Original is remembered once picked. Cancel keeps the stored size.
public final class AttachmentQualitySheetViewController: AttachmentSheetViewController {
    public let qualityControl: SheetSegmentedControl
    public let videoLabel = UILabel()
    public let detailLabel = UILabel()
    public private(set) var selection: AttachmentQuality

    /// The chosen size, when the sheet is confirmed.
    public var onChoose: ((AttachmentQuality) -> Void)?

    private let offer: AttachmentQualityOffer
    private let footnoteLabel = UILabel()

    public init(theme: ShinTheme, offer: AttachmentQualityOffer) {
        self.offer = offer
        selection = offer.stored
        qualityControl = SheetSegmentedControl(theme: theme, items: [L10n.Terminal.sizeSmaller, L10n.Terminal.sizeOriginal])
        super.init(theme: theme)
        title = L10n.Terminal.sizeTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let theme = componentTheme
        view.accessibilityIdentifier = "terminal.attachment.quality"
        tableView.accessibilityIdentifier = "terminal.attachment.quality.sheet"
        tableView.separatorStyle = .none
        navigationItem.leftBarButtonItem?.accessibilityIdentifier = "terminal.attachment.quality.cancel"
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.confirm() })
        done.accessibilityIdentifier = "terminal.attachment.quality.done"
        done.tintColor = theme.accent.uiColor
        navigationItem.rightBarButtonItem = done

        qualityControl.selectedSegmentIndex = selection == .smaller ? 0 : 1
        qualityControl.accessibilityIdentifier = "terminal.attachment.quality.control"
        qualityControl.accessibilityLabel = L10n.Terminal.sizeLabel
        qualityControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            choose(qualityControl.selectedSegmentIndex == 0 ? .smaller : .original)
        }, for: .valueChanged)

        videoLabel.text = offer.videoSizeLine
        videoLabel.isHidden = offer.videoSizeLine == nil
        videoLabel.textColor = theme.textSecondary.uiColor
        videoLabel.numberOfLines = 0
        videoLabel.accessibilityIdentifier = "terminal.attachment.quality.estimate"
        detailLabel.textColor = theme.textSecondary.uiColor
        detailLabel.numberOfLines = 0
        detailLabel.accessibilityIdentifier = "terminal.attachment.quality.detail"
        footnoteLabel.text = L10n.Terminal.sizeFooter
        footnoteLabel.textColor = theme.textTertiary.uiColor
        footnoteLabel.numberOfLines = 0
        refreshFonts()
        updateDetail()
    }

    private func refreshFonts() {
        let category = traitCollection.preferredContentSizeCategory
        videoLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        detailLabel.font = ShinTypography.font(for: .footnote, category: category)
        footnoteLabel.font = ShinTypography.font(for: .footnote, category: category)
        qualityControl.refreshFont(for: category)
    }

    /// Applies the choice in place.
    public func choose(_ quality: AttachmentQuality) {
        selection = quality
        qualityControl.selectedSegmentIndex = quality == .smaller ? 0 : 1
        updateDetail()
    }

    /// Done: reports the selection and closes the sheet.
    public func confirm() {
        onChoose?(selection)
        close()
    }

    private func updateDetail() {
        detailLabel.text = selection == .smaller
            ? L10n.Terminal.sizeSmallerDetail
            : L10n.Terminal.sizeOriginalDetail
        guard isViewLoaded, tableView.window != nil else { return }
        UIView.performWithoutAnimation { tableView.performBatchUpdates(nil) }
    }

    override public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 1 }

    override public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        refreshFonts()
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundConfiguration = .clear()
        cell.selectionStyle = .none
        qualityControl.removeFromSuperview()
        qualityControl.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(qualityControl)
        NSLayoutConstraint.activate([
            qualityControl.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
            qualityControl.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
            qualityControl.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
            qualityControl.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor)
        ])
        return cell
    }

    override func makeFooter() -> UIView? {
        let stack = UIStackView(arrangedSubviews: [videoLabel, detailLabel, footnoteLabel])
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.sm)
        return SheetFooterView(content: stack, top: CGFloat(ShinSpacing.md))
    }
}
#endif
