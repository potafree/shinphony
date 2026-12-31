#if canImport(UIKit)
import FilesUI
import Sessions
import ShinDesign
import ShinL10n
import UIKit

public typealias NewSessionFolderPickerPresenter = @MainActor (UIViewController, String, @escaping (String?) -> Void) -> Void

@MainActor
public final class NewSessionViewController: UIViewController, UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate {
    public var theme: ShinTheme
    public let model: NewSessionModel
    public let creator: any NewSessionCreating
    public var onCreated: ((String) -> Void)?
    public var onCancel: (() -> Void)?

    public private(set) var failureText: String?
    public private(set) var isCreating = false
    public private(set) var keyboardVisible = false
    public private(set) var configuredDetents: [UISheetPresentationController.Detent] = []

    public var preferredDetentIdentifier: UISheetPresentationController.Detent.Identifier {
        keyboardVisible ? .large : .medium
    }

    public var folderValueText: String { model.folder }

    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    /// R3b: New session / New window (a window in an existing tmux session).
    public let modeControl = UISegmentedControl(items: [L10n.Home.newSessionTitle, L10n.Home.newWindow])
    /// The one primary action (D2 prominent glass).
    public private(set) var startButton: ShinGlassButton
    public let computerName: String?
    /// iPad: a centred form sheet, never full width.
    public static let formSheetWidth: CGFloat = 540
    /// iPad: tightened `.formSheet` height fitting all 7 rows cleanly above Start (no void or clipping).
    public static let formSheetHeight: CGFloat = 648
    private static let navigationBarHeight: CGFloat = 54
    public let nameField: ShinTextField
    public let failureLabel = UILabel()
    public let retryButton = UIButton(type: .system)
    public let progressIndicator = UIActivityIndicatorView(style: .medium)

    private let presentFolderPickerOverride: NewSessionFolderPickerPresenter?
    private var createTask: Task<Void, Never>?
    /// Start rides above the keyboard (set from the keyboard frame; the layout guide is not used in host renders).
    private var startBottom: NSLayoutConstraint?
    private lazy var modeHeight = modeControl.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
    private let glassEnvironment: ShinGlassEnvironment?

    private enum Section: Int, CaseIterable {
        case fields
        case kinds
        case tmuxSessions
        case failure
        case creating
    }

    private var newWindow: Bool { model.kind == .tmux && model.tmuxMode == .newWindow }

    public var offersNewWindow: Bool {
        model.offeredKinds.contains(.tmux) && !model.probe.tmuxSessions.isEmpty
    }

    private var visibleSections: [Section] {
        Section.allCases.filter { section in
            switch section {
            case .fields: return true
            case .kinds: return !newWindow && model.offeredKinds.count > 1
            case .tmuxSessions: return newWindow
            case .failure: return failureText != nil
            case .creating: return isCreating
            }
        }
    }

    /// The "Run with" rows, in order.
    public var kindRowTitles: [String] { model.offeredKinds.map(\.title) }

    public func indexPath(ofKind kind: NewSessionKind) -> IndexPath? {
        guard let section = visibleSections.firstIndex(of: .kinds),
              let row = model.offeredKinds.firstIndex(of: kind) else { return nil }
        return IndexPath(row: row, section: section)
    }

    public init(
        theme: ShinTheme,
        model: NewSessionModel,
        creator: any NewSessionCreating,
        onCreated: ((String) -> Void)? = nil,
        presentFolderPicker: NewSessionFolderPickerPresenter? = nil,
        computerName: String? = nil,
        glassEnvironment: ShinGlassEnvironment? = nil
    ) {
        self.theme = theme
        self.model = model
        self.creator = creator
        self.onCreated = onCreated
        self.presentFolderPickerOverride = presentFolderPicker
        self.computerName = computerName
        self.glassEnvironment = glassEnvironment
        self.startButton = ShinGlassButton(theme: theme, title: L10n.Home.start, prominent: true, environment: glassEnvironment)
        self.nameField = ShinTextField(theme: theme, label: L10n.Common.name, placeholder: L10n.Common.optional)
        super.init(nibName: nil, bundle: nil)
        title = L10n.Home.newSessionTitle
        modalPresentationStyle = .pageSheet
        nameField.textField.delegate = self
        nameField.textField.returnKeyType = .done
        nameField.textField.autocorrectionType = .no
        nameField.textField.backgroundColor = theme.raised.uiColor
        nameField.textField.accessibilityIdentifier = "newSession.name"
        nameField.textField.inputAccessoryView = makeKeyboardToolbar()
        // Runs after ShinTextField's own handler (caption label), so the form's roles win.
        nameField.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { [weak self] (_: ShinTextField, _: UITraitCollection) in
            self?.applyNameFonts()
        }
        modeControl.accessibilityIdentifier = "newSession.mode"
        modeControl.accessibilityLabel = L10n.Home.modeLabel
        modeControl.selectedSegmentIndex = 0
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        startButton.accessibilityIdentifier = "newSession.create"
        startButton.addTarget(self, action: #selector(createTapped), for: .touchUpInside)
        retryButton.setTitle(L10n.Common.retry, for: .normal)
        retryButton.accessibilityIdentifier = "newSession.retry"
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
        progressIndicator.hidesWhenStopped = true
        progressIndicator.accessibilityIdentifier = "newSession.progress"
        failureLabel.accessibilityIdentifier = "newSession.failure"
        failureLabel.text = failureText
        failureLabel.isHidden = failureText == nil
        retryButton.isHidden = failureText == nil
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { createTask?.cancel() }

    private func makeKeyboardToolbar() -> UIToolbar {
        let toolbar = UIToolbar()
        toolbar.sizeToFit()
        let flexible = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        let done = UIBarButtonItem(title: L10n.Common.done, style: .done, target: self, action: #selector(keyboardDoneTapped))
        done.accessibilityIdentifier = "newSession.keyboardDone"
        toolbar.items = [flexible, done]
        toolbar.accessibilityIdentifier = "newSession.keyboardToolbar"
        return toolbar
    }

    @objc private func keyboardDoneTapped() { dismissKeyboard() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor
        view.accessibilityIdentifier = "newSession.panel"
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        navigationItem.leftBarButtonItem?.accessibilityIdentifier = "newSession.cancel"

        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.tintColor = theme.accent.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = ShinHitSize.touch
        tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: CGFloat.leastNonzeroMagnitude))
        tableView.sectionHeaderTopPadding = 8
        tableView.sectionFooterHeight = 4
        tableView.keyboardDismissMode = .interactive
        tableView.accessibilityIdentifier = "newSession.list"
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        for identifier in ["newSession.nameCell", "newSession.valueCell", "newSession.checkCell", "newSession.failureCell", "newSession.retryCell", "newSession.progressCell"] {
            tableView.register(UITableViewCell.self, forCellReuseIdentifier: identifier)
        }
        tableView.register(ShinGroupedHeaderView.self, forHeaderFooterViewReuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)

        failureLabel.font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
        failureLabel.textColor = theme.error.uiColor
        failureLabel.numberOfLines = 0
        retryButton.titleLabel?.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        retryButton.setTitleColor(theme.accent.uiColor, for: .normal)
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        progressIndicator.color = theme.textSecondary.uiColor
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false

        syncModeControl()
        applyDynamicType()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.applyDynamicType()
            self.reloadForm()
        }
        modeControl.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(modeControl)
        startButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(startButton)
        let guide = view.layoutMarginsGuide
        func soft(_ constraint: NSLayoutConstraint) -> NSLayoutConstraint {
            constraint.priority = UILayoutPriority(999)
            return constraint
        }
        modeHeight.priority = .required
        startBottom = startButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -ShinSpacing.sm)
        startBottom?.isActive = true
        NSLayoutConstraint.activate([
            modeControl.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: ShinSpacing.sm),
            modeControl.leadingAnchor.constraint(equalTo: tableView.leadingAnchor, constant: ShinSpacing.lg),
            modeControl.trailingAnchor.constraint(equalTo: tableView.trailingAnchor, constant: -ShinSpacing.lg),
            modeHeight,
            tableView.topAnchor.constraint(equalTo: modeControl.bottomAnchor, constant: ShinSpacing.xs),
            tableView.bottomAnchor.constraint(equalTo: startButton.topAnchor, constant: -ShinSpacing.sm),
            startButton.leadingAnchor.constraint(equalTo: tableView.leadingAnchor, constant: ShinSpacing.lg),
            startButton.trailingAnchor.constraint(equalTo: tableView.trailingAnchor, constant: -ShinSpacing.lg),
            startButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            soft(tableView.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: ShinSpacing.sm)),
            soft(tableView.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -ShinSpacing.sm)),
            tableView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: ShinLayout.readableWidth),
        ])
        let presentedStyle = navigationController?.modalPresentationStyle ?? modalPresentationStyle
        if presentedStyle != .formSheet {
            configureSheetPresentation()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillShow(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
        // R9 (#712): expanding on the field gaining focus (not only on `keyboardWillShow`) keeps the sheet large when
        // the keyboard is already up and no show notification arrives.
        NotificationCenter.default.addObserver(
            self, selector: #selector(nameFieldBeganEditing(_:)), name: UITextField.textDidBeginEditingNotification,
            object: nameField.textField)
    }

    /// iPhone: a page sheet (detents set once presented); iPad: a centred form sheet no wider than 640pt.
    public static func configurePresentation(of controller: UIViewController, regularWidth: Bool) {
        if regularWidth {
            controller.modalPresentationStyle = .formSheet
            if let nav = controller as? UINavigationController,
               let root = nav.viewControllers.first {
                // UINavigationController adds its navigation bar (~54pt) on top of root.preferredContentSize.
                root.preferredContentSize = CGSize(
                    width: formSheetWidth,
                    height: max(360, formSheetHeight - navigationBarHeight)
                )
            } else {
                controller.preferredContentSize = CGSize(width: formSheetWidth, height: formSheetHeight)
            }
        } else {
            controller.modalPresentationStyle = .pageSheet
        }
    }

    public func configureSheetPresentation() {
        let detents: [UISheetPresentationController.Detent] = [.medium(), .large()]
        configuredDetents = detents
        guard let sheet = sheetPresentationController else { return }
        sheet.detents = detents
        // R9 (#712): the form holds text fields, so on iPhone it opens at the large detent — Name and Start can never
        // sit under the keyboard, and the medium detent stays reachable by dragging the sheet down.
        sheet.selectedDetentIdentifier = .large
        sheet.prefersGrabberVisible = true
        sheet.prefersScrollingExpandsWhenScrolledToEdge = true
    }

    public func applyKeyboardVisible(_ visible: Bool) {
        keyboardVisible = visible
        if let sheet = sheetPresentationController {
            sheet.selectedDetentIdentifier = preferredDetentIdentifier
        }
    }

    @objc private func keyboardWillShow(_ note: Notification) {
        applyKeyboardVisible(true)
        guard let rawFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else { return }
        let keyboard = keyboardFrameInView(rawFrame.cgRectValue)
        let overlap = max(0, view.bounds.maxY - view.safeAreaInsets.bottom - keyboard.minY)
        startBottom?.constant = -CGFloat(ShinSpacing.sm) - overlap
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    /// R9 (#712): a field gaining focus takes the sheet to the large detent (idempotent with `keyboardWillShow`).
    @objc private func nameFieldBeganEditing(_ note: Notification) {
        guard let field = note.object as? UITextField, field === nameField.textField else { return }
        applyKeyboardVisible(true)
    }

    /// The keyboard's end frame in `view` coordinates: through the window on a device, or, without a window (host
    /// renders), from the screen frame with the view assumed to be the full screen at the origin.
    private func keyboardFrameInView(_ frameInScreen: CGRect) -> CGRect {
        guard let window = view.window else {
            return frameInScreen.offsetBy(dx: -view.frame.minX, dy: -view.frame.minY)
        }
        return view.convert(window.convert(frameInScreen, from: nil), from: window)
    }

    @objc private func keyboardWillHide() {
        // R9 (#712) + #856: the form opens large; when the keyboard goes away (tapping Folder, or Done) the sheet must
        // stay large. Snapping it to `.medium` here hid the `Run with` rows below the fold. `keyboardVisible` still
        // updates so `preferredDetentIdentifier` stays truthful, and the user can still drag the sheet down.
        keyboardVisible = false
        startBottom?.constant = -ShinSpacing.sm
        view.layoutIfNeeded()
    }

    public func dismissKeyboard() {
        nameField.textField.resignFirstResponder()
        // #856: same as `keyboardWillHide` — dismiss must not collapse a large sheet to `.medium`.
        keyboardVisible = false
    }

    @objc public func cancelTapped() {
        dismissKeyboard()
        onCancel?()
        dismiss(animated: true)
    }

    @objc public func createTapped() {
        createTask = Task { [weak self] in await self?.createFromUI() }
    }

    @objc public func retryTapped() {
        createTask = Task { [weak self] in await self?.createFromUI() }
    }

    public func retryFromUI() async {
        await createFromUI()
    }

    public func createFromUI() async {
        guard !isCreating else { return }
        model.typedName = nameField.textField.text ?? ""
        isCreating = true
        failureText = nil
        syncFailureViews()
        progressIndicator.startAnimating()
        startButton.isEnabled = false
        reloadForm()
        defer {
            isCreating = false
            progressIndicator.stopAnimating()
            startButton.isEnabled = true
            reloadForm()
        }
        do {
            let request = try model.buildRequest()
            let reference = try await creator.create(request)
            onCreated?(reference)
            dismiss(animated: true)
        } catch {
            let message = NewSessionModel.failureMessage(for: error, kind: model.kind)
            failureText = message
            failureLabel.text = message
            syncFailureViews()
            reloadForm()
        }
    }

    private func syncFailureViews() {
        failureLabel.isHidden = failureText == nil
        retryButton.isHidden = failureText == nil
    }

    /// Re-reads the title, Cancel, the mode switch, field labels and the form after an in-app language switch;
    /// the typed name, folder and choices stay.
    public func applyLanguage() {
        title = L10n.Home.newSessionTitle
        navigationItem.leftBarButtonItem?.title = L10n.Common.cancel
        modeControl.setTitle(L10n.Home.newSessionTitle, forSegmentAt: 0)
        modeControl.setTitle(L10n.Home.newWindow, forSegmentAt: 1)
        modeControl.accessibilityLabel = L10n.Home.modeLabel
        startButton.setTitleText(L10n.Home.start)
        nameField.setLabelText(L10n.Common.name, placeholder: L10n.Common.optional)
        nameField.textField.inputAccessoryView = makeKeyboardToolbar()
        retryButton.setTitle(L10n.Common.retry, for: .normal)
        reloadForm()
    }

    private func reloadForm() {
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === nameField.textField {
            createTapped()
            return true
        }
        return false
    }

    public func openFolderPicker() {
        let presenter = presentFolderPickerOverride ?? Self.defaultFolderPickerPresenter(theme: theme)
        guard let presenter else { return }
        presenter(self, model.folder) { [weak self] path in
            guard let self, let path, !path.isEmpty else { return }
            self.model.folder = path
            self.reloadForm()
        }
    }

    private static func defaultFolderPickerPresenter(theme: ShinTheme) -> NewSessionFolderPickerPresenter? {
        { from, start, completion in
            guard let vc = from as? NewSessionViewController,
                  let server = vc.model.probe.pickerServer else {
                completion(nil)
                return
            }
            DirectoryPicker.present(
                from: from,
                server: server,
                start: start,
                options: DirectoryPickerOptions(theme: theme),
                completion: completion
            )
        }
    }

    public func startFromUI() async {
        await createFromUI()
    }

    public func selectKindForTesting(_ kind: NewSessionKind) {
        guard model.offeredKinds.contains(kind) else { return }
        model.kind = kind
        syncModeControl()
        reloadForm()
    }

    public func selectTmuxModeForTesting(_ mode: TmuxTargetMode) {
        model.tmuxMode = mode
        syncModeControl()
        reloadForm()
    }

    /// New window = a window in an existing tmux session; New session goes back to the first offered kind.
    public func selectMode(newWindow: Bool) {
        if newWindow {
            guard offersNewWindow else { return }
            model.kind = .tmux
            model.tmuxMode = .newWindow
        } else {
            model.tmuxMode = .newSession
        }
        syncModeControl()
        reloadForm()
    }

    public func selectTmuxSession(_ name: String) {
        model.tmuxSession = name
        reloadForm()
    }

    @objc private func modeChanged() {
        selectMode(newWindow: modeControl.selectedSegmentIndex == 1)
    }

    private func syncModeControl() {
        modeControl.setEnabled(offersNewWindow, forSegmentAt: 1)
        modeControl.selectedSegmentIndex = newWindow ? 1 : 0
    }

    public func numberOfSections(in tableView: UITableView) -> Int {
        visibleSections.count
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch visibleSections[section] {
        case .fields: return fieldRows.count
        case .kinds: return model.offeredKinds.count
        case .tmuxSessions: return model.probe.tmuxSessions.count
        case .failure: return 2
        case .creating: return 1
        }
    }

    /// The section's header text, drawn by `ShinGroupedHeaderView` (not `titleForHeaderInSection`, whose system label
    /// would sit under the scaling one).
    public func headerTitle(forSection section: Int) -> String? {
        switch visibleSections[section] {
        case .kinds: return L10n.Home.runWith
        case .tmuxSessions: return L10n.Home.tmuxSession
        default: return nil
        }
    }

    /// The shared grouped header (footnote role, grows with Dynamic Type) for the titled sections.
    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = headerTitle(forSection: section) else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: ShinGroupedHeaderView.reuseIdentifier)
            as? ShinGroupedHeaderView ?? ShinGroupedHeaderView(reuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        header.configure(text: title, theme: theme, id: "newSession.header.\(section)")
        return header
    }

    public func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        headerTitle(forSection: section) == nil ? CGFloat.leastNonzeroMagnitude : UITableView.automaticDimension
    }

    public func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        section < visibleSections.count - 1 ? 4 : 8
    }

    private enum FieldRow {
        case computer
        case name
        case folder
        case space
    }

    private var fieldRows: [FieldRow] {
        var rows: [FieldRow] = []
        if computerName != nil { rows.append(.computer) }
        rows += [.name, .folder]
        if model.kind == .herdr && !newWindow { rows.append(.space) }
        return rows
    }

    private var selectedTmuxSession: String? { model.tmuxSession ?? model.probe.tmuxSessions.first }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch visibleSections[indexPath.section] {
        case .fields:
            switch fieldRows[indexPath.row] {
            case .computer:
                return valueCell(indexPath, title: L10n.Home.computer, value: computerName ?? "", identifier: "newSession.computer",
                                 mono: false, disclosure: false)
            case .name:
                let cell = tableView.dequeueReusableCell(withIdentifier: "newSession.nameCell", for: indexPath)
                nameField.translatesAutoresizingMaskIntoConstraints = false
                applyDynamicType()
                configure(cell, with: nameField, horizontalInset: ShinSpacing.lg, verticalInset: ShinSpacing.sm)
                cell.selectionStyle = .none
                return cell
            case .folder:
                return valueCell(indexPath, title: L10n.Home.folder, value: model.folder, identifier: "newSession.folder",
                                 mono: true, disclosure: true)
            case .space:
                let cell = valueCell(indexPath, title: L10n.Home.space, value: model.herdrChoiceTitle,
                                     identifier: "newSession.space", mono: false, disclosure: false)
                installSpaceMenu(in: cell)
                return cell
            }
        case .kinds:
            let kind = model.offeredKinds[indexPath.row]
            return checkCell(indexPath, title: kind.title, checked: kind == model.kind,
                             identifier: "newSession.kind.\(kind.rawValue)")
        case .tmuxSessions:
            let name = model.probe.tmuxSessions[indexPath.row]
            return checkCell(indexPath, title: name, checked: name == selectedTmuxSession,
                             identifier: "newSession.tmuxSession.\(name)")
        case .failure:
            if indexPath.row == 0 {
                let cell = tableView.dequeueReusableCell(withIdentifier: "newSession.failureCell", for: indexPath)
                failureLabel.translatesAutoresizingMaskIntoConstraints = false
                configure(cell, with: failureLabel, horizontalInset: ShinSpacing.lg, verticalInset: ShinSpacing.sm)
                cell.selectionStyle = .none
                return cell
            }
            let cell = tableView.dequeueReusableCell(withIdentifier: "newSession.retryCell", for: indexPath)
            retryButton.translatesAutoresizingMaskIntoConstraints = false
            configure(cell, with: retryButton, horizontalInset: ShinSpacing.lg, verticalInset: ShinSpacing.xs)
            cell.selectionStyle = .none
            return cell
        case .creating:
            let cell = tableView.dequeueReusableCell(withIdentifier: "newSession.progressCell", for: indexPath)
            progressIndicator.translatesAutoresizingMaskIntoConstraints = false
            configure(cell, with: progressIndicator, horizontalInset: ShinSpacing.lg, verticalInset: ShinSpacing.sm)
            cell.selectionStyle = .none
            return cell
        }
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch visibleSections[indexPath.section] {
        case .fields:
            switch fieldRows[indexPath.row] {
            case .folder: openFolderPicker()
            case .space:
                // A touch lands on the row's menu button; this is the keyboard / Full Keyboard Access path.
                if #available(iOS 17.4, macCatalyst 17.4, *), let button = spaceMenuButton, button.window != nil {
                    button.performPrimaryAction()
                }
            case .computer, .name: break
            }
        case .kinds:
            model.kind = model.offeredKinds[indexPath.row]
            syncModeControl()
            reloadForm()
        case .tmuxSessions:
            selectTmuxSession(model.probe.tmuxSessions[indexPath.row])
        case .failure, .creating: break
        }
    }

    private var contentCategory: UIContentSizeCategory { traitCollection.preferredContentSizeCategory }

    private func applyNameFonts() {
        let category = contentCategory
        if nameField.traitCollection.preferredContentSizeCategory != category {
            nameField.traitOverrides.preferredContentSizeCategory = category
        }
        nameField.labelView.font = ShinTypography.font(for: .footnote, category: category)
        nameField.textField.font = ShinTypography.font(for: .body, category: category)
    }

    /// The name field (label = footnote, field = body) and the mode segments follow Dynamic Type like the rows.
    private func applyDynamicType() {
        let category = contentCategory
        applyNameFonts()
        // The segments cap at XXXL (as bar controls do) so "New session" / "New window" never truncate at AX5.
        let segmentCategory = category > .extraExtraExtraLarge ? UIContentSizeCategory.extraExtraExtraLarge : category
        let font = ShinTypography.font(for: .subheadline, category: segmentCategory)
        modeControl.setTitleTextAttributes([.font: font, .foregroundColor: theme.textSecondary.uiColor], for: .normal)
        modeControl.setTitleTextAttributes([.font: font, .foregroundColor: theme.text.uiColor], for: .selected)
        modeHeight.constant = max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 14))
    }

    private func valueCell(_ indexPath: IndexPath, title: String, value: String, identifier: String, mono: Bool,
                           disclosure: Bool) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "newSession.valueCell", for: indexPath)
        // #856: this identifier only ever carries a `UIListContentConfiguration`. Removing the content view here
        // detached UIKit's `UIListContentView` on reuse, so every value row went blank after a reload; leave it.
        let accessible = contentCategory.isAccessibilityCategory
        var content = accessible ? UIListContentConfiguration.subtitleCell() : UIListContentConfiguration.valueCell()
        content.text = title
        content.secondaryText = value
        content.textProperties.font = ShinTypography.font(for: .body, category: contentCategory)
        content.textProperties.color = theme.text.uiColor
        content.secondaryTextProperties.font = ShinTypography.font(for: mono ? .monoMeta : .body, category: contentCategory)
        content.secondaryTextProperties.color = theme.textSecondary.uiColor
        content.textProperties.numberOfLines = accessible ? 0 : 1
        content.secondaryTextProperties.numberOfLines = accessible ? 0 : 1
        content.secondaryTextProperties.lineBreakMode = .byTruncatingHead
        // Words stay whole at accessibility sizes; a path is one long token, so only it may break anywhere.
        if accessible { content.secondaryTextProperties.lineBreakMode = mono ? .byCharWrapping : .byWordWrapping }
        cell.contentConfiguration = content
        cell.backgroundColor = theme.raised.uiColor
        cell.accessoryView = nil
        cell.subviews.filter { $0.accessibilityIdentifier == "newSession.space.menu" }.forEach { $0.removeFromSuperview() }
        cell.accessoryType = disclosure ? .disclosureIndicator : .none
        cell.selectionStyle = disclosure ? .default : .none
        cell.accessibilityIdentifier = identifier
        cell.accessibilityTraits = disclosure ? .button : .staticText
        return cell
    }

    private func checkCell(_ indexPath: IndexPath, title: String, checked: Bool, identifier: String) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "newSession.checkCell", for: indexPath)
        // #856: same as `valueCell` — the check rows use only a `UIListContentConfiguration`.
        var content = UIListContentConfiguration.cell()
        content.text = title
        content.textProperties.font = ShinTypography.font(for: .body, category: contentCategory)
        content.textProperties.color = theme.text.uiColor
        content.textProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.backgroundColor = theme.raised.uiColor
        cell.tintColor = theme.text.uiColor
        cell.accessoryType = checked ? .checkmark : .none
        cell.selectionStyle = .default
        cell.accessibilityIdentifier = identifier
        cell.accessibilityTraits = checked ? [.button, .selected] : .button
        return cell
    }

    private func configure(_ cell: UITableViewCell, with content: UIView, horizontalInset: Double, verticalInset: Double) {
        cell.backgroundColor = theme.raised.uiColor
        // #856: clear any leftover list content first so its (now detached) view is discarded before the custom
        // subview is installed; otherwise a recycled cell can keep a stale, detached content view.
        cell.contentConfiguration = nil
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        if content.superview !== cell.contentView {
            content.removeFromSuperview()
            cell.contentView.addSubview(content)
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: horizontalInset),
            content.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -horizontalInset),
            content.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: verticalInset),
            content.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -verticalInset),
        ])
    }

    /// F3b (A5): the Space row's pull-down menu. The row is covered by a clear button that shows the menu as its
    /// primary action, so the system anchors the menu to the row. (It used to add a 1×1 button at the cell's
    /// coordinates in the page's view and send it `touchUpInside`, which does not open a `UIMenu`.)
    public private(set) weak var spaceMenuButton: UIButton?

    private func installSpaceMenu(in cell: UITableViewCell) {
        let button = UIButton(type: .custom)
        button.menu = herdrSpaceMenu()
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = "newSession.space.menu"
        button.accessibilityLabel = L10n.Home.space
        button.accessibilityValue = model.herdrChoiceTitle
        button.translatesAutoresizingMaskIntoConstraints = false
        // On the cell, over its content view: the whole row is the menu's anchor and touch target.
        cell.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: cell.topAnchor),
            button.bottomAnchor.constraint(equalTo: cell.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
        ])
        let chevron = UIImageView(image: UIImage(
            systemName: "chevron.up.chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(font: ShinTypography.font(for: .footnote, category: contentCategory))))
        chevron.tintColor = theme.textTertiary.uiColor
        chevron.sizeToFit()
        cell.accessoryType = .none
        cell.accessoryView = chevron
        cell.selectionStyle = .default
        cell.accessibilityTraits = .button
        // VoiceOver reads the row itself ("Space, <choice>", button); activating it opens the menu (didSelectRow).
        button.isAccessibilityElement = false
        spaceMenuButton = button
    }

    /// Picks the space a new herdr session goes to and redraws the row and its menu.
    public func chooseHerdrSpace(_ choice: HerdrSpaceChoice) {
        // Spelled out: the model's value is optional, and a bare `.none` there is `Optional.none`, which silently
        // fell back to the default space, so "None" could never be chosen.
        model.herdrChoice = Optional.some(choice)
        reloadForm()
    }

    private func herdrSpaceMenu() -> UIMenu {
        let resolved = model.resolvedHerdrChoice
        var all: [UIAction] = model.probe.herdrSpaces.map { space in
            UIAction(title: space.name, state: resolved.kind == .existing && resolved.space?.id == space.id ? .on : .off) { [weak self] _ in
                self?.chooseHerdrSpace(.existing(space))
            }
        }
        if model.canOfferNewSpace {
            all.append(UIAction(title: L10n.Home.newSpace, state: resolved.kind == .create ? .on : .off) { [weak self] _ in
                self?.chooseHerdrSpace(HerdrSpaceChoice.create)
            })
        }
        all.append(UIAction(title: L10n.Common.none, state: resolved.kind == .none ? .on : .off) { [weak self] _ in
            self?.chooseHerdrSpace(HerdrSpaceChoice.none)
        })
        return UIMenu(title: L10n.Home.space, children: all)
    }
}
#endif
