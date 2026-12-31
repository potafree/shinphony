import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinModels
import UIKit
import UniformTypeIdentifiers

/// "You're connected" (ON13): what the phone now does for this computer, in rows, then one action.
/// No carousel, no Pro. Presented once per install over the pairing page (`OnboardingStartModel`
/// decides); with `.done` the notification setup starts only after it closes.
@MainActor
public final class ConnectedSheetViewController: UIViewController {
    public static let formSheetWidth: CGFloat = 480
    public static let defaultSheetHeight: CGFloat = 420
    public static let fitDetentIdentifier = UISheetPresentationController.Detent.Identifier("connectedSheet.fit")

    public let primary: ConnectedSheetPrimary
    public let liveActivities: Bool
    private let theme: ShinTheme
    private let onClose: (_ turnOn: Bool) -> Void
    public private(set) var buttons: [String: ShinButtonBase] = [:]
    /// Render seam for the glass path (set before the view loads): the host renderer cannot draw system glass,
    /// so renders use the opaque fallback. Nil uses the running environment.
    public var glassEnvironment: ShinGlassEnvironment?
    private let contentStack = UIStackView()
    private let actionsStack = UIStackView()
    private var reportedSheetHeight: CGFloat = 0

    public init(theme: ShinTheme, primary: ConnectedSheetPrimary, liveActivities: Bool,
                onClose: @escaping (_ turnOn: Bool) -> Void) {
        self.theme = theme
        self.primary = primary
        self.liveActivities = liveActivities
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .formSheet
        preferredContentSize = CGSize(width: Self.formSheetWidth, height: Self.defaultSheetHeight)
        if let sheet = sheetPresentationController {
            let fit = UISheetPresentationController.Detent.custom(identifier: Self.fitDetentIdentifier) { [weak self] context in
                let target = self?.fittedSheetHeight() ?? Self.defaultSheetHeight
                return min(target, context.maximumDetentValue)
            }
            sheet.detents = [fit, .large()]
            sheet.prefersGrabberVisible = true
        }
        isModalInPresentation = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The feature rows, in order.
    public var rows: [(symbol: String, title: String, body: String)] {
        var out = [("bell.badge", L10n.Onboarding.featureNeedsYou, L10n.Onboarding.featureNeedsYouBody)]
        if liveActivities { out.append(("platter.filled.top.iphone", L10n.Onboarding.featureLiveActivity, L10n.Onboarding.featureLiveActivityBody)) }
        out.append(("list.bullet.indent", L10n.Onboarding.featureEverySession, L10n.Onboarding.featureEverySessionBody))
        return out
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.raised.uiColor
        view.accessibilityIdentifier = "connectedSheet"
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.accessibilityIdentifier = "connectedSheet.scroll"
        view.addSubview(scroll)
        let stack = contentStack
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.lg)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let actions = actionsStack
        actions.axis = .vertical
        actions.spacing = CGFloat(ShinSpacing.sm)
        actions.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(actions)
        let pad = CGFloat(ShinSpacing.xl)
        let guide = view.safeAreaLayoutGuide
        let column = actions.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -2 * pad)
        column.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: guide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -CGFloat(ShinSpacing.md)),
            scroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: pad),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(equalTo: actions.widthAnchor),
            actions.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            actions.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth)),
            actions.widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor, constant: -2 * pad),
            column,
            actions.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -pad)
        ])
        let title = StartLabel(L10n.Onboarding.youAreConnected, role: .title2, color: theme.text, identifier: "connectedSheet.title")
        title.accessibilityTraits = .header
        stack.addArrangedSubview(title)
        for (index, row) in rows.enumerated() {
            stack.addArrangedSubview(featureRow(row.symbol, row.title, row.body, identifier: "connectedSheet.row.\(index)"))
        }
        let glass = glassEnvironment ?? PairingPageSupport.glassEnvironment
        switch primary {
        case .turnOnNotifications:
            let turnOn = ShinGlassButton(theme: theme, title: L10n.Onboarding.turnOnTaskNotifications, prominent: true, environment: glass) { [weak self] in self?.close(turnOn: true) }
            turnOn.accessibilityIdentifier = "connectedSheet.notifications"
            let later = ShinTextAction(theme: theme, title: L10n.Common.later) { [weak self] in self?.close(turnOn: false) }
            later.accessibilityIdentifier = "connectedSheet.later"
            buttons = ["notifications": turnOn, "later": later]
            actions.addArrangedSubview(turnOn)
            actions.addArrangedSubview(later)
        case .done:
            let done = ShinGlassButton(theme: theme, title: L10n.Onboarding.done, prominent: true, environment: glass) { [weak self] in self?.close(turnOn: false) }
            done.accessibilityIdentifier = "connectedSheet.done"
            buttons = ["done": done]
            actions.addArrangedSubview(done)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.updatePreferredSheetSize()
        }
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePreferredSheetSize()
    }

    private func fittedSheetHeight() -> CGFloat {
        guard isViewLoaded else { return Self.defaultSheetHeight }
        let pad = CGFloat(ShinSpacing.xl)
        let baseWidth = view.bounds.width > 0 ? view.bounds.width : Self.formSheetWidth
        let contentWidth = max(200, min(baseWidth, CGFloat(ShinLayout.readableWidth)) - 2 * pad)
        let target = CGSize(width: contentWidth, height: UIView.layoutFittingCompressedSize.height)
        let topHeight = contentStack.systemLayoutSizeFitting(
            target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        let bottomHeight = actionsStack.systemLayoutSizeFitting(
            target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        let total = pad + topHeight + CGFloat(ShinSpacing.md) * 2 + bottomHeight + pad
        return max(360, min(ceil(total), 640))
    }

    private func updatePreferredSheetSize() {
        let height = fittedSheetHeight()
        guard abs(height - reportedSheetHeight) > 1 else { return }
        reportedSheetHeight = height
        preferredContentSize = CGSize(width: Self.formSheetWidth, height: height)
        sheetPresentationController?.invalidateDetents()
    }

    private func featureRow(_ symbol: String, _ title: String, _ body: String, identifier: String) -> UIView {
        let icon = StartSymbolView(symbol, color: theme.textSecondary, role: .headline, maxSide: 44)
        let titleLabel = StartLabel(title, role: .headline, color: theme.text)
        let bodyLabel = StartLabel(body, role: .subheadline, color: theme.textSecondary)
        let column = UIStackView(arrangedSubviews: [titleLabel, bodyLabel])
        column.axis = .vertical
        column.spacing = 2
        let row = UIStackView(arrangedSubviews: [icon, column])
        row.spacing = CGFloat(ShinSpacing.md)
        row.alignment = .top
        row.accessibilityIdentifier = identifier
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(title). \(body)"
        return row
    }

    private var closed = false
    /// Tests stand in for the dismissal (a host test has no window to present in).
    var dismissSelf: ((@escaping () -> Void) -> Void)?

    /// The sheet leaves first and answers afterwards, once (F3, A9①): the app used to dismiss it too, and the two
    /// dismissals raced. Not presented (tests, an embedded use): it answers at once.
    private func close(turnOn: Bool) {
        guard !closed else { return }
        closed = true
        if let dismissSelf {
            dismissSelf { [onClose] in onClose(turnOn) }
            return
        }
        guard presentingViewController != nil else {
            onClose(turnOn)
            return
        }
        dismiss(animated: true) { [onClose] in onClose(turnOn) }
    }
}

/// Import SSH config from the start flow (empty Home › Add computer › Import, and Settings): paste an
/// OpenSSH config, or choose the file; every concrete Host alias becomes a computer. Returns the plan through
/// `onImport`; saving (and the Pro capacity check) is Home's job (NR-99).
///
/// F3 (A9②): a grouped form. The field starts empty with the example as a placeholder (it used to hold a made-up
/// `prod` computer that Import would save), and has Paste from clipboard, Choose file and a keyboard Done bar.
@MainActor
public final class OpenSshImportViewController: UIViewController, UITextViewDelegate, UIDocumentPickerDelegate {
    private let theme: ShinTheme
    private let existing: [ServerProfile]
    private let onImport: (OpenSshImportPlan) -> Void
    private let onCancel: () -> Void
    public let textView: UITextView = ShinContextTextView(inputContext: .codeEditor)
    /// The example config, shown while the field is empty.
    public let placeholderLabel = UILabel()
    let status: StartLabel
    public private(set) var plan: OpenSshImportPlan
    /// The clipboard's text (tests replace it).
    public var clipboardText: () -> String? = { UIPasteboard.general.string }
    /// Choose file: nil presents the system document picker.
    public var onChooseFile: (() -> Void)?
    public var tableView: UITableView { form.tableView }
    private let form: OnboardingForm
    private var note: String?

    public init(theme: ShinTheme, existing: [ServerProfile], text: String = "",
                onImport: @escaping (OpenSshImportPlan) -> Void, onCancel: @escaping () -> Void) {
        self.theme = theme
        self.existing = existing
        self.onImport = onImport
        self.onCancel = onCancel
        plan = OpenSshImport.plan(text, existing: existing)
        status = StartLabel("", role: .footnote, color: theme.textSecondary, identifier: "sshImport.status")
        form = OnboardingForm(theme: theme, identifier: "sshImport.table")
        super.init(nibName: nil, bundle: nil)
        textView.text = text
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public var importButton: UIBarButtonItem? { navigationItem.rightBarButtonItem }

    override public func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Save/Done/Cancel (iOS 27 minimization)
        title = L10n.Onboarding.importSshConfig
        navigationItem.largeTitleDisplayMode = .never
        let cancel = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.onCancel() })
        cancel.accessibilityIdentifier = "sshImport.cancel"
        let importItem = UIBarButtonItem(title: L10n.Onboarding.importAction, primaryAction: UIAction { [weak self] _ in self?.commit() })
        importItem.style = .plain
        importItem.isEnabled = false
        importItem.setTitleTextAttributes([.foregroundColor: theme.text.withAlpha(0.42).uiColor], for: .disabled)
        importItem.accessibilityIdentifier = "sshImport.import"
        navigationItem.leftBarButtonItem = cancel
        navigationItem.rightBarButtonItem = importItem

        textView.accessibilityIdentifier = "sshImport.text"
        textView.accessibilityLabel = L10n.Onboarding.openSshConfig
        textView.backgroundColor = .clear
        textView.textColor = theme.text.uiColor
        textView.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.spellCheckingType = .no
        textView.isScrollEnabled = false
        textView.delegate = self
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 132).isActive = true
        // The keyboard has a Return key that adds lines, so leaving the field needs its own Done.
        let bar = UIToolbar()
        bar.sizeToFit()
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.view.endEditing(true) })
        done.accessibilityIdentifier = "sshImport.keyboardDone"
        bar.items = [UIBarButtonItem(systemItem: .flexibleSpace), done]
        textView.inputAccessoryView = bar

        placeholderLabel.text = OpenSshImport.sampleConfig.trimmingCharacters(in: .newlines)
        placeholderLabel.textColor = theme.textTertiary.withAlpha(0.6).uiColor
        placeholderLabel.numberOfLines = 0
        placeholderLabel.isAccessibilityElement = false
        placeholderLabel.accessibilityIdentifier = "sshImport.placeholder"
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        let editor = UIView()
        editor.addSubview(textView)
        editor.addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: editor.topAnchor),
            textView.bottomAnchor.constraint(equalTo: editor.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: editor.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: editor.trailingAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: editor.topAnchor, constant: 4),
            placeholderLabel.leadingAnchor.constraint(equalTo: editor.leadingAnchor),
            placeholderLabel.trailingAnchor.constraint(equalTo: editor.trailingAnchor),
            placeholderLabel.bottomAnchor.constraint(lessThanOrEqualTo: editor.bottomAnchor, constant: -4),
        ])

        form.install(in: self)
        let paste = form.actionCell(title: L10n.Onboarding.pasteFromClipboard, symbol: "doc.on.clipboard", identifier: "sshImport.paste")
        let file = form.actionCell(title: L10n.Onboarding.chooseFile, symbol: "folder", identifier: "sshImport.chooseFile")
        form.onSelect = { [weak self] cell in
            switch cell.accessibilityIdentifier {
            case "sshImport.paste": self?.pasteFromClipboard()
            case "sshImport.chooseFile": self?.chooseFile()
            default: break
            }
        }
        form.sections = [
            .init(id: "sshImport.config", header: L10n.Onboarding.openSshConfig, footer: nil,
                  cells: [form.cell(editor, identifier: "sshImport.textRow", vertical: CGFloat(ShinSpacing.sm))],
                  footerLabel: status),
            .init(id: "sshImport.sources", header: nil,
                  footer: L10n.Onboarding.importFooter,
                  cells: [paste, file]),
        ]
        refreshFonts()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshFonts()
        }
        refresh()
    }

    private func refreshFonts() {
        let font = ShinTypography.font(for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
        textView.font = font
        placeholderLabel.font = font
    }

    public func textViewDidChange(_ textView: UITextView) {
        note = nil
        refresh()
    }

    /// Re-parses the text: the status line under the field and whether Import is enabled.
    public func refresh() {
        let text = textView.text ?? ""
        plan = OpenSshImport.plan(text, existing: existing)
        let n = plan.parsed
        placeholderLabel.isHidden = !text.isEmpty
        status.text = note ?? (n == 0 ? L10n.Onboarding.importNoHosts : n == 1 ? L10n.Onboarding.importOneComputer : L10n.Onboarding.importComputers(n))
        if isViewLoaded { form.resize() }
        let canImport = n > 0
        importButton?.isEnabled = canImport
        importButton?.style = canImport ? .done : .plain
        importButton?.setTitleTextAttributes([.foregroundColor: theme.text.withAlpha(0.42).uiColor], for: .disabled)
    }

    /// Replaces the field with the clipboard's text; an empty clipboard keeps the field and says so.
    public func pasteFromClipboard() {
        let text = (clipboardText() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            note = L10n.Onboarding.clipboardNoText
            refresh()
            return
        }
        loadFile(contents: text + "\n")
    }

    /// Replaces the field with a config file's text (`~/.ssh/config` exported to Files, AirDrop, iCloud Drive).
    public func loadFile(contents: String) {
        note = nil
        textView.text = contents
        refresh()
        if isViewLoaded { form.resize() }
    }

    public func chooseFile() {
        if let onChooseFile {
            onChooseFile()
            return
        }
        // An SSH config has no extension and no declared type, so every file can be picked; it is read as text.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // A config is small text; anything else (a binary, a huge file) is refused instead of filling the field.
        guard let data = try? Data(contentsOf: url), data.count <= 1_000_000,
              let text = String(data: data, encoding: .utf8) else {
            note = L10n.Onboarding.fileUnreadable
            refresh()
            return
        }
        loadFile(contents: text)
    }

    private func commit() {
        refresh()
        guard plan.parsed > 0 else { return }
        onImport(plan)
    }

    /// Import, as the bar button does (tests).
    public func importForTesting() { commit() }
    public func cancelForTesting() { onCancel() }
}

/// Home's onboarding section (NR-99 embeds it): the empty-Home Welcome Hero when there is no
/// computer, otherwise the compact Next Step pill and the trial card (D5). On regular width
/// (>= 700 pt) the empty Home uses two centred columns — hero left, inline pairing start right.
/// Draws `OnboardingStartModel` and re-checks it when the launch quiet or a trial boundary passes.
@MainActor
public final class OnboardingStartViewController: UIViewController {
    public struct Callbacks {
        public var onAddComputer: () -> Void
        public var onOpenDocs: (URL) -> Void
        public var onStep: (String) -> Void
        /// Start the trial in the store, then call `model.finishStartTrial()` and `reload()`.
        public var onStartTrial: () -> Void
        public var onBuy: () -> Void
        /// The hero's "Connect with SSH instead" quiet link (manual SSH escape hatch).
        public var onConnectSSH: () -> Void
        /// Regular-width inline Step 2: present the pairing flow at scan / paste link.
        public var onScanCode: () -> Void
        public var onPasteLink: () -> Void
        public init(onAddComputer: @escaping () -> Void = {}, onOpenDocs: @escaping (URL) -> Void = { _ in },
                    onStep: @escaping (String) -> Void = { _ in }, onStartTrial: @escaping () -> Void = {},
                    onBuy: @escaping () -> Void = {}, onConnectSSH: @escaping () -> Void = {},
                    onScanCode: @escaping () -> Void = {}, onPasteLink: @escaping () -> Void = {}) {
            self.onAddComputer = onAddComputer
            self.onOpenDocs = onOpenDocs
            self.onStep = onStep
            self.onStartTrial = onStartTrial
            self.onBuy = onBuy
            self.onConnectSSH = onConnectSSH
            self.onScanCode = onScanCode
            self.onPasteLink = onPasteLink
        }
    }

    public let model: OnboardingStartModel
    private let theme: ShinTheme
    private let callbacks: Callbacks
    public var liveActivitiesSupported = false
    public var secureLoginAvailable = false
    public var localizedPrice: String?
    /// Tests/render seam for the iOS 26+ glass path; nil uses the running environment.
    public var glassEnvironment: ShinGlassEnvironment?
    private let scroll = UIScrollView()
    private var content: UIView?
    private let stack = UIStackView()
    private var recheck: Timer?
    private var lastLayoutMode: LayoutMode?
    public private(set) var hero: EmptyHomeHeroView?
    public private(set) var inlineStart: InlinePairingStartView?
    public private(set) var nextStepPill: NextStepPillView?
    /// The section was rebuilt (a step done, the pill dismissed, the trial card answered): Home lays its slot out again.
    public var onContentChanged: (() -> Void)?
    /// Home shows the section in the slot above its list (F3, A7②): no page background, no scrolling of its own.
    public var isListAccessory = false {
        didSet { if isViewLoaded { applyAccessoryStyle() } }
    }

    public init(theme: ShinTheme, model: OnboardingStartModel, callbacks: Callbacks) {
        self.theme = theme
        self.model = model
        self.callbacks = callbacks
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Home.title
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = theme.canvas.uiColor
        view.accessibilityIdentifier = "home.start"
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.accessibilityIdentifier = "home.start.scroll"
        view.addSubview(scroll)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: guide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor)
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshLayoutModeIfNeeded()
            self.onContentChanged?()
        }
        applyAccessoryStyle()
        reload()
    }

    private func applyAccessoryStyle() {
        view.backgroundColor = isListAccessory ? .clear : theme.canvas.uiColor
        scroll.isScrollEnabled = !isListAccessory
        scroll.alwaysBounceVertical = !isListAccessory
    }

    /// The height the pill and the trial card need at `width`; 0 with nothing to show, and 0 for the hero (a full
    /// page, never a slot above the list).
    public func fittingHeight(width: CGFloat) -> CGFloat {
        guard isViewLoaded, !model.showsHero, !stack.arrangedSubviews.isEmpty, stack.superview != nil else { return 0 }
        let pad = CGFloat(ShinSpacing.lg)
        let column = min(max(width - 2 * pad, 0), CGFloat(ShinLayout.readableWidth))
        let size = stack.systemLayoutSizeFitting(
            CGSize(width: column, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        return ceil(size.height) + 2 * pad
    }

    private enum LayoutMode: Equatable {
        case cards
        case compactHero
        case wideColumns
        case wideSingleColumn
    }

    /// Regular width is >= 700 pt; at accessibility text sizes the regular-width empty Home falls
    /// back to one column (hero, then Step 1, then Step 2) instead of squeezing two columns.
    private var currentLayoutMode: LayoutMode {
        guard model.showsHero else { return .cards }
        guard view.bounds.width >= 700 else { return .compactHero }
        return traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .wideSingleColumn : .wideColumns
    }

    private func refreshLayoutModeIfNeeded() {
        guard isViewLoaded else { return }
        let mode = currentLayoutMode
        guard lastLayoutMode != mode else { return }
        lastLayoutMode = mode
        reload()
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        refreshLayoutModeIfNeeded()
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        model.refresh()
        reload()
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        recheck?.invalidate()
        recheck = nil
    }

    /// Rebuilds the section from the model and arms the next re-check.
    public func reload() {
        guard isViewLoaded else { return }
        content?.removeFromSuperview()
        content = nil
        stack.removeFromSuperview()
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        hero = nil
        inlineStart = nil
        nextStepPill = nil

        let root = UIView()
        root.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(root)
        content = root
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            root.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            root.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
        let pad = CGFloat(ShinSpacing.lg)
        let mode = currentLayoutMode
        lastLayoutMode = mode

        if model.showsHero {
            let hero = EmptyHomeHeroView(
                theme: theme, glassEnvironment: glassEnvironment,
                onPairComputer: callbacks.onAddComputer,
                onConnectSSH: callbacks.onConnectSSH,
                onOpenDocs: callbacks.onOpenDocs)
            self.hero = hero
            if mode == .wideColumns {
                let inline = InlinePairingStartView(
                    theme: theme, glassEnvironment: glassEnvironment,
                    onScan: callbacks.onScanCode, onPasteLink: callbacks.onPasteLink)
                inlineStart = inline
                let columns = UIStackView(arrangedSubviews: [hero, inline])
                columns.axis = .horizontal
                columns.alignment = .center
                columns.distribution = .fillEqually
                columns.spacing = 40
                columns.translatesAutoresizingMaskIntoConstraints = false
                columns.setContentHuggingPriority(.required, for: .vertical)
                root.addSubview(columns)
                let fill = columns.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -2 * pad)
                fill.priority = .required - 1
                let maxWidth = columns.widthAnchor.constraint(lessThanOrEqualToConstant: 1100)
                NSLayoutConstraint.activate([
                    columns.centerXAnchor.constraint(equalTo: root.centerXAnchor),
                    columns.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: pad),
                    columns.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -pad),
                    maxWidth, fill,
                    columns.topAnchor.constraint(greaterThanOrEqualTo: root.topAnchor, constant: pad),
                    columns.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -pad),
                    columns.centerYAnchor.constraint(equalTo: root.centerYAnchor),
                    root.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor),
                    root.heightAnchor.constraint(greaterThanOrEqualTo: columns.heightAnchor, constant: 2 * pad)
                ])
                let exact = root.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
                exact.priority = UILayoutPriority(999)
                let fitted = root.heightAnchor.constraint(equalTo: columns.heightAnchor, constant: 2 * pad)
                fitted.priority = UILayoutPriority(249)
                exact.isActive = true
                fitted.isActive = true
            } else {
                configureVerticalStack(in: root, pad: pad)
                stack.addArrangedSubview(hero)
                if mode == .wideSingleColumn {
                    let inline = InlinePairingStartView(
                        theme: theme, glassEnvironment: glassEnvironment,
                        onScan: callbacks.onScanCode, onPasteLink: callbacks.onPasteLink)
                    inlineStart = inline
                    stack.addArrangedSubview(inline)
                }
                NSLayoutConstraint.activate([
                    root.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor),
                    stack.topAnchor.constraint(greaterThanOrEqualTo: root.topAnchor, constant: pad),
                    stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -pad),
                    stack.centerYAnchor.constraint(equalTo: root.centerYAnchor),
                    root.heightAnchor.constraint(greaterThanOrEqualTo: stack.heightAnchor, constant: 2 * pad)
                ])
                let exact = root.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
                exact.priority = UILayoutPriority(999)
                let fitted = root.heightAnchor.constraint(equalTo: stack.heightAnchor, constant: 2 * pad)
                fitted.priority = UILayoutPriority(249)
                exact.isActive = true
                fitted.isActive = true
            }
        } else {
            configureVerticalStack(in: root, pad: pad)
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: pad).isActive = true
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -pad).isActive = true
            let showsPill = model.nextStepPill(liveSupported: liveActivitiesSupported,
                                               secureAvailable: secureLoginAvailable)
            if let pill = showsPill {
                let view = NextStepPillView(
                    theme: theme, pill: pill, environment: glassEnvironment,
                    onAction: { [weak self] id in self?.callbacks.onStep(id) },
                    onDismiss: { [weak self] in
                        self?.model.gettingStarted.hide()
                        self?.reload()
                    })
                stack.addArrangedSubview(view)
                nextStepPill = view
            }
        }
        armRecheck()
        onContentChanged?()
    }

    private func configureVerticalStack(in root: UIView, pad: CGFloat) {
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = CGFloat(ShinSpacing.lg)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        let fill = stack.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -2 * pad)
        fill.priority = .required - 1
        let readable = stack.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth))
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: pad),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -pad),
            readable, fill
        ])
    }

    private func armRecheck() {
        recheck?.invalidate()
        recheck = nil
        guard view.window != nil, let delay = model.nextRecheck() else { return }
        // A timer measures wall time; when it fires early on the onboarding clock, the model says
        // what is left and it is armed again (ON4).
        recheck = Timer.scheduledTimer(withTimeInterval: delay + 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.refresh()
                self.reload()
            }
        }
    }
}
#endif
