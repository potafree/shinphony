import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// Clean Up & Copy (NR-17, restyled in F6): an inset-grouped page with the
/// clean-up options, an editable preview and the preview actions. Cancel and
/// Copy sit in the navigation bar.
public final class CleanUpCopyPanelViewController: UIViewController, UITextViewDelegate,
    UITableViewDataSource, UITableViewDelegate {
    public let model: CleanUpCopyModel
    public let componentTheme: ShinTheme
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    public let previewTextView: UITextView = ShinContextTextView(inputContext: .codeEditor)
    public var clipboardWriter: (String) -> Bool = { text in
        UIPasteboard.general.string = text
        return true
    }
    public var onCancel: (() -> Void)?
    public var onDidCopy: (() -> Void)?

    private enum Section: Int, CaseIterable { case options, preview, actions }
    private enum Option: Int, CaseIterable {
        case join, quotes, links

        var title: String {
            switch self {
            case .join: return L10n.Terminal.cleanUpJoin
            case .quotes: return L10n.Terminal.cleanUpQuotes
            case .links: return L10n.Terminal.cleanUpLinks
            }
        }

        var identifier: String {
            switch self {
            case .join: return "cleanCopy.joinSwitch"
            case .quotes: return "cleanCopy.quotesSwitch"
            case .links: return "cleanCopy.linksSwitch"
            }
        }
    }

    private enum Action: Int, CaseIterable {
        case apply, restore, undo

        var title: String {
            switch self {
            case .apply: return L10n.Terminal.cleanUpApply
            case .restore: return L10n.Terminal.cleanUpRestore
            case .undo: return L10n.Terminal.cleanUpUndo
            }
        }

        var identifier: String {
            switch self {
            case .apply: return "cleanCopy.applyButton"
            case .restore: return "cleanCopy.restoreButton"
            case .undo: return "cleanCopy.undoButton"
            }
        }
    }

    private static let previewBaseHeight: CGFloat = 180
    private var switches: [Option: ShinSwitch] = [:]
    private var previewHeight: NSLayoutConstraint?
    private var shownError: String?

    /// `theme` is the app theme; nil follows the system appearance (the app
    /// appearances), for callers that have none to hand.
    public init(source: String, reflowed: String? = nil, theme: ShinTheme? = nil) {
        model = CleanUpCopyModel(source: source, reflowed: reflowed)
        componentTheme = theme
            ?? (UITraitCollection.current.userInterfaceStyle == .dark ? ShinTheme.appDark : ShinTheme.appLight)
        super.init(nibName: nil, bundle: nil)
        title = L10n.Terminal.cleanUpAndCopy
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        let theme = componentTheme
        view.backgroundColor = theme.groupedListBackground.uiColor
        view.accessibilityIdentifier = "cleanCopy.page"
        navigationItem.largeTitleDisplayMode = .never

        let cancel = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancel() })
        cancel.accessibilityIdentifier = "cleanCopy.cancelButton"
        cancel.tintColor = theme.text.uiColor
        navigationItem.leftBarButtonItem = cancel
        let copy = UIBarButtonItem(
            title: L10n.Common.copy, image: nil, primaryAction: UIAction { [weak self] _ in self?.copyPreview() })
        copy.style = .done
        copy.accessibilityIdentifier = "cleanCopy.copyButton"
        copy.tintColor = theme.accent.uiColor
        navigationItem.rightBarButtonItem = copy

        for option in Option.allCases {
            let control = ShinSwitch(theme: theme, isOn: isOn(option)) { [weak self] value in
                self?.set(option, value)
            }
            control.switchControl.accessibilityIdentifier = option.identifier
            control.switchControl.accessibilityLabel = option.title
            switches[option] = control
        }

        previewTextView.accessibilityIdentifier = "cleanCopy.preview"
        previewTextView.accessibilityLabel = L10n.Terminal.cleanUpPreview
        previewTextView.text = model.draft
        previewTextView.delegate = self
        previewTextView.isScrollEnabled = true
        previewTextView.backgroundColor = .clear
        previewTextView.textColor = theme.text.uiColor
        previewTextView.tintColor = theme.accent.uiColor
        previewTextView.keyboardAppearance = theme.isDark ? .dark : .light
        previewTextView.autocorrectionType = .no
        previewTextView.autocapitalizationType = .none
        previewTextView.smartQuotesType = .no
        previewTextView.smartDashesType = .no
        previewTextView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        refreshPreviewFont()

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        tableView.dataSource = self
        tableView.delegate = self
        tableView.keyboardDismissMode = .interactive
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 52
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.accessibilityIdentifier = "cleanCopy.table"
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        // The keyboard covers the bottom of the sheet: inset the table instead of pinning it to the keyboard
        // layout guide, which has no position before the view is in a window.
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardFrameChanged(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: CleanUpCopyPanelViewController, _: UITraitCollection) in
            self.refreshPreviewFont()
            self.tableView.reloadData()
        }
    }

    // MARK: - Actions (also the test seams)

    public func cancel() {
        model.cancel()
        onCancel?()
    }

    public func copyPreview() {
        if model.copyDraft(write: clipboardWriter) { onDidCopy?() }
        refresh()
    }

    public func applyCleanup() {
        model.applyCleanup()
        refresh()
    }

    public func restoreOriginal() {
        model.restoreOriginal()
        refresh()
    }

    public func undoChange() {
        model.undoChange()
        refresh()
    }

    public func setQuotePrefixRemoved(_ value: Bool) {
        set(.quotes, value)
        switches[.quotes]?.setOn(value)
    }

    /// The loaded action row with this identifier (Apply, Restore, Undo).
    public func actionCell(_ identifier: String) -> UITableViewCell? {
        guard let action = Action.allCases.first(where: { $0.identifier == identifier }) else { return nil }
        let path = IndexPath(row: action.rawValue, section: Section.actions.rawValue)
        tableView.layoutIfNeeded()
        if tableView.cellForRow(at: path) == nil {
            tableView.scrollToRow(at: path, at: .bottom, animated: false)
            tableView.layoutIfNeeded()
        }
        return tableView.cellForRow(at: path)
    }

    private func isOn(_ option: Option) -> Bool {
        switch option {
        case .join: return model.joinParagraphs
        case .quotes: return model.removeQuotePrefix
        case .links: return model.repairLinks
        }
    }

    private func set(_ option: Option, _ value: Bool) {
        switch option {
        case .join: model.joinParagraphs = value
        case .quotes: model.removeQuotePrefix = value
        case .links: model.repairLinks = value
        }
    }

    private func isEnabled(_ action: Action) -> Bool {
        action != .undo || model.undoText != nil
    }

    private func refresh() {
        guard isViewLoaded else { return }
        if previewTextView.text != model.draft { previewTextView.text = model.draft }
        // The preview section is reloaded only for its footer (the error): reloading it moves the text view
        // to a new cell, which would drop the keyboard.
        var sections = IndexSet(integer: Section.actions.rawValue)
        if shownError != model.errorMessage {
            shownError = model.errorMessage
            sections.insert(Section.preview.rawValue)
        }
        UIView.performWithoutAnimation { tableView.reloadSections(sections, with: .none) }
    }

    @objc private func keyboardFrameChanged(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              view.window != nil else { return }
        let overlap = max(0, view.bounds.maxY - view.convert(frame, from: nil).minY - view.safeAreaInsets.bottom)
        tableView.contentInset.bottom = overlap
        tableView.verticalScrollIndicatorInsets.bottom = overlap
    }

    private var category: UIContentSizeCategory { traitCollection.preferredContentSizeCategory }

    private func refreshPreviewFont() {
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: UIFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        previewTextView.font = font
        previewTextView.typingAttributes = [.font: font, .foregroundColor: componentTheme.text.uiColor]
        previewHeight?.constant = UIFontMetrics(forTextStyle: .body).scaledValue(
            for: Self.previewBaseHeight, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }

    public func textViewDidChange(_ textView: UITextView) {
        model.draft = textView.text ?? ""
    }

    // MARK: - Table

    public func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .options: return Option.allCases.count
        case .preview: return 1
        case .actions: return Action.allCases.count
        case nil: return 0
        }
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section) == .preview ? L10n.Terminal.cleanUpPreview : nil
    }

    public func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .options:
            return L10n.Terminal.cleanUpFooter
        case .preview:
            return model.errorMessage ?? L10n.Terminal.cleanUpReview
        default:
            return nil
        }
    }

    public func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        guard let footer = view as? UITableViewHeaderFooterView else { return }
        let isError = Section(rawValue: section) == .preview && model.errorMessage != nil
        footer.textLabel?.textColor = (isError ? componentTheme.error : componentTheme.textSecondary).uiColor
        footer.accessibilityIdentifier = Section(rawValue: section) == .preview ? "cleanCopy.errorLabel" : nil
    }

    public func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        (view as? UITableViewHeaderFooterView)?.textLabel?.textColor = componentTheme.textSecondary.uiColor
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let theme = componentTheme
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        cell.backgroundConfiguration = background

        switch Section(rawValue: indexPath.section) {
        case .options:
            guard let option = Option(rawValue: indexPath.row), let control = switches[option] else { return cell }
            cell.selectionStyle = .none
            let label = UILabel()
            label.text = option.title
            label.font = ShinTypography.font(for: .body, category: category)
            label.textColor = theme.text.uiColor
            label.numberOfLines = 0
            label.isAccessibilityElement = false
            control.removeFromSuperview()
            control.setContentHuggingPriority(.required, for: .horizontal)
            control.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [label, control])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = CGFloat(ShinSpacing.md)
            row.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(row)
            let margins = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
                row.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 4),
                row.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -4),
                row.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch))
            ])
        case .preview:
            cell.selectionStyle = .none
            previewTextView.removeFromSuperview()
            previewTextView.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(previewTextView)
            let height = previewTextView.heightAnchor.constraint(equalToConstant: Self.previewBaseHeight)
            height.priority = UILayoutPriority(999)
            previewHeight = height
            NSLayoutConstraint.activate([
                previewTextView.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                previewTextView.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
                previewTextView.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
                previewTextView.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
                height
            ])
            refreshPreviewFont()
        case .actions:
            guard let action = Action(rawValue: indexPath.row) else { return cell }
            let enabled = isEnabled(action)
            var content = UIListContentConfiguration.cell()
            content.text = action.title
            content.textProperties.font = ShinTypography.font(for: .body, category: category)
            content.textProperties.color = (enabled ? theme.accent : theme.textTertiary).uiColor
            content.directionalLayoutMargins.top = 12
            content.directionalLayoutMargins.bottom = 12
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = action.identifier
            cell.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
            cell.selectionStyle = enabled ? .default : .none
        case nil:
            break
        }
        return cell
    }

    public func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        guard Section(rawValue: indexPath.section) == .actions, let action = Action(rawValue: indexPath.row)
        else { return false }
        return isEnabled(action)
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard Section(rawValue: indexPath.section) == .actions, let action = Action(rawValue: indexPath.row),
              isEnabled(action) else { return }
        switch action {
        case .apply: applyCleanup()
        case .restore: restoreOriginal()
        case .undo: undoChange()
        }
    }
}
#endif
