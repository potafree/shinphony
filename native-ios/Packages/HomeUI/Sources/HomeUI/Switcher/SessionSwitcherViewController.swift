#if canImport(UIKit)
import ShinDesign
import ShinL10n
import ShinModels
import UIKit

@MainActor
public final class SessionSwitcherViewController: UIViewController {
    public var theme: ShinTheme
    public var tracker: PreviousSessionTracker
    public var onSelect: ((String) -> Void)?
    public var onPreviousSession: ((String) -> Void)?
    public weak var renamer: SessionRenaming?
    /// F3b (A6): closes an open session from a row's menu; the row leaves the list at once.
    public var onClose: ((String) -> Void)?
    public var onCopyAddress: ((String) -> Void)?
    /// Test seam for the Close bar button (a host test has no window to present in).
    var dismissSelf: (() -> Void)?
    private var searchHeight: NSLayoutConstraint?

    public private(set) var sessions: [SwitcherSession]
    /// The rows in display order, Recent first (a session can appear in Recent and in its computer).
    public private(set) var filteredSessions: [SwitcherSession] = []
    public private(set) var sections: [SwitcherSection] = []
    public private(set) var selectedIndex: Int = 0
    public private(set) var terminalTitle: String = ""
    public private(set) var currentQuery: String = ""

    /// #906: session search keeps the general keyboard memory (`.searchAndNaming`).
    public let searchField: UISearchTextField = {
        let field = ShinContextSearchTextField()
        field.smartQuotesType = .no
        field.smartDashesType = .no
        return field
    }()
    public let emptyLabel = UILabel()
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    /// The width of the iPad panel (a form sheet with the search on top).
    public static let panelWidth: CGFloat = 480

    public var selectedSessionID: String? {
        filteredSessions.indices.contains(selectedIndex) ? filteredSessions[selectedIndex].id : nil
    }

    public var presentationKind: SwitcherPresentationKind {
        Self.presentationKind(horizontalSizeClass: traitCollection.horizontalSizeClass)
    }

    public static func presentationKind(horizontalSizeClass: UIUserInterfaceSizeClass) -> SwitcherPresentationKind {
        SwitcherPresentationKind(horizontalSizeClassRegular: horizontalSizeClass == .regular)
    }

    public init(theme: ShinTheme, sessions: [SwitcherSession], currentID: String?, renamer: SessionRenaming? = nil, onSelect: ((String) -> Void)? = nil) {
        self.theme = theme
        self.tracker = PreviousSessionTracker(currentID: currentID)
        self.sessions = sessions
        self.renamer = renamer
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)
        // F3b (A6): a titled sheet with Close. The bar never minimizes, so Close stays on screen.
        title = L10n.Home.sessions
        navigationItem.title = L10n.Home.sessions
        navigationItem.largeTitleDisplayMode = .never
        let close = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(closeTapped))
        close.accessibilityIdentifier = "switcher.close"
        close.accessibilityLabel = L10n.Common.close
        navigationItem.rightBarButtonItem = close
        navigationItem.shinNeverMinimizeBar()
        applySessions(sessions, currentID: currentID)
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor
        searchField.placeholder = L10n.Home.searchSessions
        searchField.attributedPlaceholder = NSAttributedString(string: L10n.Home.searchSessions, attributes: [.foregroundColor: theme.textSecondary.uiColor])
        searchField.returnKeyType = .done
        searchField.backgroundColor = theme.raised.uiColor
        searchField.textColor = theme.text.uiColor
        searchField.tintColor = theme.accent.uiColor
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.accessibilityIdentifier = "switcher.search"
        searchField.addTarget(self, action: #selector(searchFieldChanged), for: .editingChanged)
        tableView.keyboardDismissMode = .onDrag
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.tintColor = theme.accent.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.accessibilityIdentifier = "switcher.list"
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        tableView.register(SwitcherRowCell.self, forCellReuseIdentifier: SwitcherRowCell.reuseIdentifier)
        tableView.register(ShinGroupedHeaderView.self, forHeaderFooterViewReuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        emptyLabel.numberOfLines = 0
        emptyLabel.textColor = theme.textSecondary.uiColor
        emptyLabel.textAlignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.accessibilityIdentifier = "switcher.empty"
        // The field is 44 pt at the default size and grows with the text (it was fixed and clipped large text).
        let searchHeight = searchField.heightAnchor.constraint(equalToConstant: 44)
        self.searchHeight = searchHeight
        view.addSubview(searchField)
        view.addSubview(tableView)
        view.addSubview(emptyLabel)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            searchHeight,
            tableView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 12),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            emptyLabel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16)
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.applyDynamicType()
            self.tableView.reloadData()
        }
        applyDynamicType()
        refreshEmptyState()
        refreshTable()
    }

    private func applyDynamicType() {
        let category = traitCollection.preferredContentSizeCategory
        let font = ShinTypography.font(for: .body, category: category)
        searchField.font = font
        emptyLabel.font = font
        searchHeight?.constant = max(44, ceil(font.lineHeight) + 20)
        // The page is titled "Sessions"; at accessibility sizes the long placeholder would be cut.
        searchField.attributedPlaceholder = NSAttributedString(
            string: category.isAccessibilityCategory ? L10n.Common.search : L10n.Home.searchSessions,
            attributes: [.foregroundColor: theme.textSecondary.uiColor, .font: font])
    }

    /// "No matches" for a search without a row; "No open sessions" when there is nothing to switch to.
    private func refreshEmptyState() {
        let searching = !currentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        emptyLabel.text = searching ? switcherEmptyText : switcherNoSessionsText
        emptyLabel.isHidden = !filteredSessions.isEmpty
    }

    @objc func closeTapped() {
        searchField.resignFirstResponder()
        if let dismissSelf { dismissSelf() } else { dismiss(animated: true) }
    }

    /// The switcher inside its navigation controller, set up as the iPhone sheet or the iPad panel.
    public func makeSheet(regularWidth: Bool) -> UINavigationController {
        let nav = UINavigationController(rootViewController: self)
        nav.navigationBar.prefersLargeTitles = false
        if regularWidth {
            nav.modalPresentationStyle = .formSheet
            nav.preferredContentSize = CGSize(width: Self.panelWidth, height: 640)
        } else {
            nav.modalPresentationStyle = .pageSheet
            if let sheet = nav.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.selectedDetentIdentifier = .medium
                sheet.prefersGrabberVisible = true
            }
        }
        return nav
    }

    public func performCopyAddress(_ id: String) { onCopyAddress?(id) }

    public func performClose(_ id: String) {
        guard sessions.contains(where: { $0.id == id }) else { return }
        onClose?(id)
        applySessions(sessions.filter { $0.id != id }, currentID: tracker.currentID)
    }

    public func configureSheetPresentation() {
        configurePresentation(regularWidth: false)
    }

    /// iPhone: a sheet with medium/large detents and a grabber. iPad: a centred panel at least 420pt wide.
    public func configurePresentation(regularWidth: Bool) {
        if regularWidth {
            modalPresentationStyle = .formSheet
            preferredContentSize = CGSize(width: Self.panelWidth, height: 640)
            return
        }
        modalPresentationStyle = .pageSheet
        guard let sheet = sheetPresentationController else { return }
        sheet.detents = [.medium(), .large()]
        sheet.selectedDetentIdentifier = .medium
        sheet.prefersGrabberVisible = true
    }

    public func indexPath(forFilteredIndex index: Int) -> IndexPath {
        var remaining = index
        for (section, content) in sections.enumerated() {
            if remaining < content.rows.count { return IndexPath(row: remaining, section: section) }
            remaining -= content.rows.count
        }
        return IndexPath(row: 0, section: 0)
    }

    public func filteredIndex(for indexPath: IndexPath) -> Int {
        sections.prefix(indexPath.section).reduce(0) { $0 + $1.rows.count } + indexPath.row
    }

    private func rebuildSections() {
        sections = switcherSections(sessions, query: currentQuery)
        filteredSessions = sections.flatMap(\.rows)
    }

    /// Opening the switcher selects the previous session, else the first row that is not the current one.
    private func initialSelection() -> Int {
        if let previous = tracker.previousID, let index = filteredSessions.firstIndex(where: { $0.id == previous }) {
            return index
        }
        return filteredSessions.firstIndex { !$0.isCurrent } ?? 0
    }

    public func applySessions(_ newSessions: [SwitcherSession], currentID: String?) {
        sessions = newSessions.map { session in
            var copy = session
            copy.isCurrent = session.id == currentID
            return copy
        }
        if let currentID, tracker.currentID != currentID {
            tracker.switchTo(currentID)
        }
        terminalTitle = sessions.first { $0.isCurrent }?.name ?? terminalTitle
        refilterPreservingQuery()
    }

    /// Re-reads the title, Close, the search placeholder, rows and the empty line after an in-app language switch.
    public func applyLanguage() {
        title = L10n.Home.sessions
        navigationItem.title = L10n.Home.sessions
        navigationItem.rightBarButtonItem?.accessibilityLabel = L10n.Common.close
        guard isViewLoaded else { return }
        searchField.placeholder = L10n.Home.searchSessions
        applyDynamicType()
        applyFilter(currentQuery)
    }

    public func applyFilter(_ query: String) {
        currentQuery = query
        rebuildSections()
        selectedIndex = filteredSessions.isEmpty ? 0 : min(selectedIndex, filteredSessions.count - 1)
        refreshEmptyState()
        refreshTable()
    }

    @discardableResult
    public func renameSession(id: String, to name: String) -> Bool {
        guard let trimmed = SessionTitleSanitizer.sanitize(name), sessions.contains(where: { $0.id == id }) else { return false }
        renamer?.renameSession(id: id, to: trimmed)
        var updated = sessions
        if let index = updated.firstIndex(where: { $0.id == id }) {
            updated[index].name = trimmed
        }
        applySessions(updated, currentID: tracker.currentID)
        return true
    }

    public func selectSession(atFilteredIndex index: Int) {
        guard filteredSessions.indices.contains(index) else { return }
        let session = filteredSessions[index]
        searchField.resignFirstResponder()
        tracker.switchTo(session.id)
        onSelect?(session.id)
        dismiss(animated: true)
    }

    /// The keyboard selection is highlighted only once the arrow keys are used; a touch-opened switcher shows only
    /// the current session's checkmark.
    public private(set) var showsKeyboardSelection = false

    public func handleMoveSelection(by delta: Int) {
        guard !filteredSessions.isEmpty else { return }
        showsKeyboardSelection = true
        selectedIndex = min(max(0, selectedIndex + delta), filteredSessions.count - 1)
        refreshTable()
        tableView.selectRow(at: indexPath(forFilteredIndex: selectedIndex), animated: false, scrollPosition: .middle)
    }

    @objc public func handleReturnCommand() {
        selectSession(atFilteredIndex: selectedIndex)
    }

    @objc public func handleOpenCommand() {
        focusSearch()
    }

    @objc public func handlePreviousCommand() {
        guard let previous = tracker.goToPrevious() else { return }
        onPreviousSession?(previous)
    }

    public func focusSearch() {
        searchField.becomeFirstResponder()
    }

    public func contextMenuActions(forFilteredIndex index: Int) -> [UIAction] {
        guard filteredSessions.indices.contains(index) else { return [] }
        let session = filteredSessions[index]
        let open = UIAction(title: L10n.Home.open, image: UIImage(systemName: "arrow.up.forward.app")) { [weak self] _ in
            self?.selectSession(atFilteredIndex: index)
        }
        let rename = UIAction(title: L10n.Common.rename, image: UIImage(systemName: "pencil")) { [weak self] _ in
            self?.presentRenameAlert(for: session)
        }
        var actions = [open, rename]
        if onCopyAddress != nil {
            actions.append(UIAction(title: L10n.Home.copyAddress, image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                self?.performCopyAddress(session.id)
            })
        }
        if onClose != nil {
            actions.append(UIAction(title: L10n.Common.close, image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
                self?.performClose(session.id)
            })
        }
        return actions
    }

    override public var keyCommands: [UIKeyCommand]? {
        switcherKeyCommandSpecs.map { spec in
            let selector: Selector
            switch spec.input {
            case "k": selector = #selector(handleOpenCommand)
            case "[": selector = #selector(handlePreviousCommand)
            case "\u{F700}": selector = #selector(moveSelectionUp)
            case "\u{F701}": selector = #selector(moveSelectionDown)
            default: selector = #selector(handleReturnCommand)
            }
            let command = UIKeyCommand(input: spec.input, modifierFlags: spec.requiresCommand ? .command : [], action: selector)
            command.title = spec.title
            return command
        }
    }

    @objc private func moveSelectionUp() { handleMoveSelection(by: -1) }
    @objc private func moveSelectionDown() { handleMoveSelection(by: 1) }

    @objc private func searchFieldChanged() {
        applyFilter(searchField.text ?? "")
    }

    private func presentRenameAlert(for session: SwitcherSession) {
        let alert = UIAlertController(title: L10n.Home.renameSession, message: session.hostName, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = session.name
            field.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.Common.rename, style: .default) { [weak self, weak alert] _ in
            guard let self, let name = alert?.textFields?.first?.text else { return }
            _ = self.renameSession(id: session.id, to: name)
        })
        present(alert, animated: true)
    }

    private func refilterPreservingQuery() {
        rebuildSections()
        selectedIndex = initialSelection()
        refreshEmptyState()
        refreshTable()
    }

    private func refreshTable() {
        guard isViewLoaded else { return }
        tableView.reloadData()
        if showsKeyboardSelection, filteredSessions.indices.contains(selectedIndex) {
            tableView.selectRow(at: indexPath(forFilteredIndex: selectedIndex), animated: false, scrollPosition: .none)
        }
    }
}

extension SessionSwitcherViewController: UITableViewDataSource, UITableViewDelegate {
    public func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections.indices.contains(section) ? sections[section].rows.count : 0
    }

    /// The section's header text, drawn by `ShinGroupedHeaderView` (not `titleForHeaderInSection`, whose system label
    /// would sit under the scaling one).
    public func headerTitle(forSection section: Int) -> String? {
        sections.indices.contains(section) ? sections[section].title : nil
    }

    /// The shared grouped header (footnote role, grows with Dynamic Type).
    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = headerTitle(forSection: section) else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: ShinGroupedHeaderView.reuseIdentifier)
            as? ShinGroupedHeaderView ?? ShinGroupedHeaderView(reuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        header.configure(text: title, theme: theme, id: "switcher.header.\(section)")
        return header
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: SwitcherRowCell.reuseIdentifier, for: indexPath)
        guard let row = cell as? SwitcherRowCell else { return cell }
        let content = sections[indexPath.section]
        let session = content.rows[indexPath.row]
        row.configure(session, theme: theme, hostChip: !currentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                      (content.kind == .recent && switcherShowsHostChip(sessions)),
                      category: traitCollection.preferredContentSizeCategory)
        return row
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let index = filteredIndex(for: indexPath)
        selectedIndex = index
        selectSession(atFilteredIndex: index)
    }

    public func tableView(
        _ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let actions = contextMenuActions(forFilteredIndex: filteredIndex(for: indexPath))
        guard !actions.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(title: "", children: actions)
        }
    }
}

/// One switcher row: agent mark · title (headline) over status dot + word · time; the current session carries the
/// trailing checkmark.
@MainActor
public final class SwitcherRowCell: UITableViewCell {
    static let reuseIdentifier = "switcher.row"
    public let titleLabel = UILabel()
    public let detailLabel = UILabel()
    public private(set) var markView: ShinAgentMark?
    private let markSlot = UIView()
    private let textStack = UIStackView()
    private var markInset: NSLayoutConstraint!
    private var textLeading: NSLayoutConstraint!
    private var accessibleTextLeading: NSLayoutConstraint!

    override public init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        markSlot.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        detailLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(detailLabel)
        contentView.addSubview(markSlot)
        contentView.addSubview(textStack)
        let margins = contentView.layoutMarginsGuide
        markInset = markSlot.leadingAnchor.constraint(equalTo: margins.leadingAnchor)
        textLeading = textStack.leadingAnchor.constraint(equalTo: markSlot.trailingAnchor, constant: CGFloat(ShinSpacing.md))
        accessibleTextLeading = textStack.leadingAnchor.constraint(equalTo: margins.leadingAnchor)
        NSLayoutConstraint.activate([
            markInset,
            markSlot.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            markSlot.widthAnchor.constraint(equalToConstant: Self.markSize),
            markSlot.heightAnchor.constraint(equalToConstant: Self.markSize),
            textLeading,
            textStack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            textStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    static let markSize: CGFloat = 24

    func configure(_ session: SwitcherSession, theme: ShinTheme, hostChip: Bool, category: UIContentSizeCategory) {
        let accessible = category.isAccessibilityCategory
        markInset.constant = session.depth > 0 ? CGFloat(ShinSpacing.md) : 0
        accessibleTextLeading.constant = markInset.constant + CGFloat(ShinSpacing.sm)
        markSlot.isHidden = accessible
        textLeading.isActive = !accessible
        accessibleTextLeading.isActive = accessible
        backgroundColor = theme.raised.uiColor
        let selection = UIView()
        selection.backgroundColor = theme.selectedSurface.uiColor
        selectedBackgroundView = selection
        tintColor = theme.text.uiColor
        titleLabel.text = session.depth > 0 ? "↳ " + session.name : session.name
        titleLabel.font = ShinTypography.font(for: .headline, category: category)
        titleLabel.textColor = theme.text.uiColor
        titleLabel.numberOfLines = accessible ? 0 : 1
        titleLabel.lineBreakMode = accessible ? .byWordWrapping : .byTruncatingTail
        titleLabel.adjustsFontForContentSizeCategory = false
        let harness = SessionDisplayTitle.secondaryHarness(SessionDisplayTitle.harnessAliases(session.agent).first, beside: session.name)
        let showHarnessInDetail = accessible || ShinAgentMarkInfo.known(session.agent) == nil
        let detail = ([switcherDetailText(session, hostChip: hostChip)] +
            (showHarnessInDetail ? [harness].compactMap { $0 } : []) + session.ancestry).joined(separator: " · ")
        detailLabel.attributedText = HomeListCell.statusText(
            detail, tone: session.tone, theme: theme, font: ShinTypography.font(for: .subheadline, category: category))
        detailLabel.numberOfLines = accessible ? 0 : 1
        detailLabel.lineBreakMode = accessible ? .byWordWrapping : .byTruncatingTail
        markView?.removeFromSuperview()
        let mark = ShinAgentMark(theme: theme, agent: session.agent, size: Self.markSize, background: theme.groupedListBackground)
        mark.isAccessibilityElement = false
        markSlot.addSubview(mark)
        NSLayoutConstraint.activate([
            mark.centerXAnchor.constraint(equalTo: markSlot.centerXAnchor),
            mark.centerYAnchor.constraint(equalTo: markSlot.centerYAnchor),
        ])
        markView = mark
        accessoryType = session.isCurrent ? .checkmark : .none
        accessibilityIdentifier = "switcher.row.\(session.id)"
        accessibilityLabel = [session.name, showHarnessInDetail ? nil : harness].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = detail
        accessibilityTraits = session.isCurrent ? [.button, .selected] : [.button]
    }
}

@MainActor
public final class SessionSwitcherTitleControl: UIControl {
    public var onLongPressPrevious: (() -> Void)?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        recognizer.minimumPressDuration = 0.35
        addGestureRecognizer(recognizer)
        isAccessibilityElement = true
        accessibilityTraits = [.button]
        accessibilityLabel = L10n.Home.switcherTitleLabel
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        goToPreviousFromTitle()
    }

    public func goToPreviousFromTitle() {
        onLongPressPrevious?()
    }
}
#endif
