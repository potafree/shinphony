#if canImport(UIKit)
import ShinDesign
import UIKit

/// The shared shell of the attachment sheets (F6): an inset-grouped table on
/// the grouped background with Cancel in the navigation bar, shown in a
/// system sheet whose height fits the content.
@MainActor
public class AttachmentSheetViewController: UIViewController, UITableViewDataSource, UITableViewDelegate,
    UIAdaptivePresentationControllerDelegate {
    public let componentTheme: ShinTheme
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    /// A dismissed sheet (Cancel or a swipe down): the caller keeps its state.
    public var onDismiss: (() -> Void)?

    private var reportedHeight: CGFloat = 0
    private var cachedFooter: UIView?
    private var measuredWidth: CGFloat = 0
    private weak var presentation: UINavigationController?

    public init(theme: ShinTheme) {
        componentTheme = theme
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let theme = componentTheme
        view.backgroundColor = theme.groupedListBackground.uiColor
        navigationItem.largeTitleDisplayMode = .never
        let cancel = UIBarButtonItem(
            systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismissSheet() })
        cancel.tintColor = theme.text.uiColor
        navigationItem.leftBarButtonItem = cancel

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = 44
        tableView.alwaysBounceVertical = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: AttachmentSheetViewController, _: UITraitCollection) in
            self.cachedFooter = nil
            self.tableView.reloadData()
        }
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if abs(tableView.bounds.width - measuredWidth) > 0.5 {
            // Footer heights depend on the width: measure again once it is known or changes.
            measuredWidth = tableView.bounds.width
            UIView.performWithoutAnimation { tableView.reloadData() }
            tableView.layoutIfNeeded()
        }
        let height = tableView.contentSize.height
        guard abs(height - reportedHeight) > 0.5 else { return }
        reportedHeight = height
        presentation?.sheetPresentationController?.invalidateDetents()
        presentation?.preferredContentSize = CGSize(width: 540, height: height + Self.barHeight)
    }

    // MARK: - Presentation

    static let barHeight: CGFloat = 56

    /// The sheet height that shows the whole table at `width`, bar included.
    public func fittingSheetHeight(width: CGFloat) -> CGFloat {
        loadViewIfNeeded()
        if abs(tableView.bounds.width - width) > 0.5 {
            tableView.frame = CGRect(x: 0, y: 0, width: width, height: max(tableView.bounds.height, 600))
            measuredWidth = width
            tableView.reloadData()
        }
        tableView.layoutIfNeeded()
        return tableView.contentSize.height + Self.barHeight
    }

    /// The navigation controller to present: a system sheet with a grabber,
    /// as tall as the content (and the large detent when that is not enough).
    public func makePresentation() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: self)
        navigation.modalPresentationStyle = .formSheet
        navigation.overrideUserInterfaceStyle = componentTheme.isDark ? .dark : .light
        presentation = navigation
        if let sheet = navigation.sheetPresentationController {
            let fit = UISheetPresentationController.Detent.custom(
                identifier: .init("attachment.fit")
            ) { [weak self, weak navigation] context in
                guard let self else { return nil }
                let width = navigation?.view.bounds.width ?? 0
                let height = self.fittingSheetHeight(width: width > 0 ? width : 390)
                return min(height, context.maximumDetentValue)
            }
            sheet.detents = [fit, .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        navigation.presentationController?.delegate = self
        return navigation
    }

    /// Cancel: reports the dismissal and closes the sheet.
    public func dismissSheet() {
        onDismiss?()
        presentingOrSelf.dismiss(animated: true)
    }

    /// Closes the sheet after a choice (no dismissal is reported).
    func close() {
        presentingOrSelf.dismiss(animated: true)
    }

    private var presentingOrSelf: UIViewController { navigationController ?? self }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onDismiss?()
    }

    // MARK: - Table (subclasses override)

    public func numberOfSections(in tableView: UITableView) -> Int { 1 }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 0 }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        UITableViewCell(style: .default, reuseIdentifier: nil)
    }

    /// The section footer, built once per reload (subclasses override).
    func makeFooter() -> UIView? { nil }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        if cachedFooter == nil { cachedFooter = makeFooter() }
        return cachedFooter
    }

    /// Measured at the table's width: an estimated footer height truncated long text at large sizes.
    public func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        guard let footer = self.tableView(tableView, viewForFooterInSection: section) else { return 0 }
        guard tableView.bounds.width > 0 else { return UITableView.automaticDimension }
        // An inset-grouped table insets its footers by its layout margins, like its cells.
        let width = tableView.bounds.width - tableView.layoutMargins.left - tableView.layoutMargins.right
        return ceil(footer.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
    }

    public func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool { false }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {}

    /// A section footer in the theme's secondary text, following Dynamic Type.
    func footer(_ text: String) -> UIView {
        let label = UILabel()
        label.text = text
        label.font = ShinTypography.font(for: .footnote, category: traitCollection.preferredContentSizeCategory)
        label.textColor = componentTheme.textSecondary.uiColor
        label.numberOfLines = 0
        return SheetFooterView(content: label, top: CGFloat(ShinSpacing.sm))
    }

    func groupedCell() -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = componentTheme.raised.uiColor
        cell.backgroundConfiguration = background
        return cell
    }
}

/// A table footer whose content is aligned with the cell text by explicit side insets, so its measured
/// height matches what is shown (the table changes a footer's layout margins after measuring).
@MainActor
final class SheetFooterView: UIView {
    private var sides: [NSLayoutConstraint] = []
    private let inset = CGFloat(ShinSpacing.lg)

    init(content: UIView, top: CGFloat) {
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        sides = [
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset)
        ]
        NSLayoutConstraint.activate(sides + [
            content.topAnchor.constraint(equalTo: topAnchor, constant: top),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.md))
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
#endif
