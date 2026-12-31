#if canImport(UIKit)
import ShinDesign
import ShinL10n
import ShinModels
import ShinVoice
import UIKit

public enum VoicePreviewAction: Sendable, Equatable {
    case insert
    case insertAndEnter
}

/// Review the transcript before it reaches the terminal: edit it, switch the
/// post-processing style (re-processed from the original transcript, cached
/// per style), then Insert or Insert & Enter. A failed insert keeps the text
/// and shows why. Ported from the Dart `VoicePreviewSheet`.
@MainActor
public final class VoicePreviewSheetViewController: UIViewController, UITextViewDelegate,
    UIAdaptivePresentationControllerDelegate {
    public let componentTheme: ShinTheme
    public let result: VoiceResult
    public let target: String
    public private(set) var onInsert: (String, VoicePreviewAction) async -> String?
    public var onFinished: (() -> Void)?

    public let targetLabel = UILabel()
    public let textView: UITextView = ShinContextTextView(inputContext: .agentPrompt)
    public let noteLabel = UILabel()
    /// The post-processing styles (hidden when only Original is available).
    public let styleControl: SheetSegmentedControl
    public private(set) lazy var insertButton = ShinGlassButton(
        theme: componentTheme, title: L10n.Terminal.insert, prominent: true, environment: glassEnvironment,
        onTap: { [weak self] in Task { @MainActor [weak self] in await self?.insert(.insert) } })
    public private(set) lazy var insertAndEnterButton = ShinGlassButton(
        theme: componentTheme, title: L10n.Terminal.insertAndEnter, prominent: false, environment: glassEnvironment,
        onTap: { [weak self] in Task { @MainActor [weak self] in await self?.insert(.insertAndEnter) } })

    /// The styles row (hidden when only Original is available).
    public var stylesRow: UIView { stylesScroll }
    public private(set) var stylesFadeLeading = false
    public private(set) var stylesFadeTrailing = false
    public private(set) var currentStyleId: String
    public private(set) var working = false
    public private(set) var inserting = false
    public private(set) var note: String

    /// Centred `.formSheet` width on regular-width layouts (iPad and unfolded Duo).
    public static let formSheetWidth: CGFloat = 520
    /// Custom detent identifier for the content-fitted sheet height.
    public static let fitDetentIdentifier = UISheetPresentationController.Detent.Identifier("voicePreview.fit")
    /// Standard navigation bar height reserved by sheet height estimates (matches `AttachmentSheetViewController`).
    static let barHeight: CGFloat = 56
    /// Comfortable editing box height for a short 1–3 line transcript at rest; layout still allows
    /// `textBackground` to compress down to 108 pt when the keyboard rises.
    private static let restingTextHeight: CGFloat = 156
    /// Maximum resting transcript box height before internal scrolling takes over.
    private static let maximumRestingTextHeight: CGFloat = 260
    /// Maximum resting form-sheet height at standard Dynamic Type sizes.
    private static let maximumFormSheetHeight: CGFloat = 640

    private let service: any VoiceCloudServing
    private let glassEnvironment: ShinGlassEnvironment?
    private let styles: [VoiceStyle]
    private let stylesScroll = UIScrollView()
    private let stylesFadeMask = CAGradientLayer()
    private let scrollView = UIScrollView()
    private let content = UIStackView()
    public let buttonsRow = UIStackView()
    private let textBackground = UIView()
    private var cache: [String: String] = [:]
    private var buttonsBottom: NSLayoutConstraint?
    private weak var presentation: UINavigationController?
    private var reportedDetentHeight: CGFloat = 0
    private var lastDynamicTypeCategory: UIContentSizeCategory?

    public init(
        theme: ShinTheme,
        result: VoiceResult,
        service: any VoiceCloudServing,
        target: String,
        glassEnvironment: ShinGlassEnvironment? = nil,
        onInsert: @escaping (String, VoicePreviewAction) async -> String?
    ) {
        componentTheme = theme
        self.glassEnvironment = glassEnvironment
        styleControl = SheetSegmentedControl(theme: theme)
        self.result = result
        self.service = service
        self.target = target
        self.onInsert = onInsert
        styles = result.settings.availableStyles
        currentStyleId = result.style.id
        note = result.note
        super.init(nibName: nil, bundle: nil)
        cache[VoiceSettings.builtInStyles[0].id] = result.original
        cache[result.style.id] = result.text
        title = L10n.Terminal.voiceInputTitle
    }

    /// The content height below the navigation bar that fits the target line, optional style row,
    /// transcript editor, optional note, and action buttons at `width`.
    public func fittingContentHeight(width: CGFloat) -> CGFloat {
        loadViewIfNeeded()
        let effectiveWidth = width > 0 ? width : Self.formSheetWidth
        let contentWidth = max(120, effectiveWidth - 2 * CGFloat(ShinSpacing.lg))
        refreshDynamicType()
        let category = traitCollection.preferredContentSizeCategory

        let stackSpacing = CGFloat(ShinSpacing.md)
        var stackHeight: CGFloat = 0
        var visibleItems = 0
        func addItem(_ height: CGFloat) {
            if visibleItems > 0 { stackHeight += stackSpacing }
            stackHeight += height
            visibleItems += 1
        }

        let targetHeight = ceil(targetLabel.sizeThatFits(
            CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height)
        addItem(max(18, targetHeight))

        if !stylesScroll.isHidden {
            let styleHeight = max(
                CGFloat(ShinHitSize.touch),
                ceil(styleControl.sizeThatFits(
                    CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height))
            addItem(styleHeight)
        }

        let textFit = ceil(textView.sizeThatFits(
            CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height)
        let textCeiling = category.isAccessibilityCategory
            ? Self.maximumRestingTextHeight + 60 : Self.maximumRestingTextHeight
        let textHeight = min(max(textFit, Self.restingTextHeight), textCeiling)
        addItem(textHeight)

        if !noteLabel.isHidden, !(noteLabel.text ?? "").isEmpty {
            let noteHeight = ceil(noteLabel.sizeThatFits(
                CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height)
            addItem(max(18, noteHeight))
        }

        let buttonsHeight: CGFloat
        if buttonsRow.axis == .vertical {
            let primary = max(50, ceil(insertButton.sizeThatFits(
                CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height))
            let secondary = max(50, ceil(insertAndEnterButton.sizeThatFits(
                CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height))
            buttonsHeight = primary + CGFloat(ShinSpacing.md) + secondary
        } else {
            let halfWidth = max(80, (contentWidth - CGFloat(ShinSpacing.md)) / 2)
            let primary = max(50, ceil(insertButton.sizeThatFits(
                CGSize(width: halfWidth, height: .greatestFiniteMagnitude)).height))
            let secondary = max(50, ceil(insertAndEnterButton.sizeThatFits(
                CGSize(width: halfWidth, height: .greatestFiniteMagnitude)).height))
            buttonsHeight = max(primary, secondary)
        }

        let contentTotal = CGFloat(ShinSpacing.md)
            + stackHeight
            + CGFloat(ShinSpacing.sm)
            + buttonsHeight
            + CGFloat(ShinSpacing.lg)
        let maxSheet: CGFloat = category.isAccessibilityCategory ? 760 : Self.maximumFormSheetHeight
        return ceil(min(contentTotal, maxSheet - Self.barHeight))
    }

    /// The full sheet height (navigation bar included) that fits the content at `width`.
    public func fittingSheetHeight(width: CGFloat) -> CGFloat {
        fittingContentHeight(width: width) + Self.barHeight
    }

    /// The navigation controller to present: a centred `.formSheet` fitted to the transcript on iPad
    /// and unfolded Duo, adapting to a content-fitted system sheet (with `.large()` fallback) on iPhone.
    /// A swipe down discards, like Cancel.
    public func makePresentation() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: self)
        navigation.modalPresentationStyle = .formSheet
        navigation.overrideUserInterfaceStyle = componentTheme.isDark ? .dark : .light
        presentation = navigation
        updatePreferredSheetSize(invalidateDetents: false)
        if let sheet = navigation.sheetPresentationController {
            let fit = UISheetPresentationController.Detent.custom(
                identifier: Self.fitDetentIdentifier
            ) { [weak self, weak navigation] context in
                guard let self else { return nil }
                let boundsWidth = navigation?.view.bounds.width ?? 0
                let fallbackWidth: CGFloat = navigation?.traitCollection.horizontalSizeClass == .regular
                    ? Self.formSheetWidth : 393
                let height = self.fittingSheetHeight(width: boundsWidth > 0 ? boundsWidth : fallbackWidth)
                return min(height, context.maximumDetentValue)
            }
            sheet.detents = [fit, .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        navigation.presentationController?.delegate = self
        return navigation
    }

    /// Keeps `preferredContentSize` aligned with the fitted content height (`UINavigationController`
    /// automatically adds its own navigation bar height on top of `self.preferredContentSize`) and
    /// invalidates sheet detents when the measured height changes.
    private func updatePreferredSheetSize(invalidateDetents: Bool = true) {
        loadViewIfNeeded()
        let contentHeight = fittingContentHeight(width: Self.formSheetWidth)
        let contentSize = CGSize(width: Self.formSheetWidth, height: contentHeight)
        if abs(preferredContentSize.width - contentSize.width) > 0.5
            || abs(preferredContentSize.height - contentSize.height) > 0.5 {
            preferredContentSize = contentSize
        }
        let currentWidth = view.bounds.width > 0 ? view.bounds.width : Self.formSheetWidth
        let detentHeight = abs(currentWidth - Self.formSheetWidth) < 0.5
            ? contentHeight + Self.barHeight : fittingSheetHeight(width: currentWidth)
        if abs(detentHeight - reportedDetentHeight) > 0.5 {
            reportedDetentHeight = detentHeight
            if invalidateDetents {
                presentation?.sheetPresentationController?.invalidateDetents()
            }
        }
    }

    public func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        !inserting
    }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onFinished?()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = componentTheme.groupedListBackground.uiColor
        view.accessibilityIdentifier = "voice.preview"
        navigationItem.largeTitleDisplayMode = .never
        let cancel = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.discard() })
        cancel.accessibilityIdentifier = "voice.preview.close"
        cancel.accessibilityLabel = L10n.Terminal.discard
        cancel.tintColor = componentTheme.text.uiColor
        navigationItem.leftBarButtonItem = cancel
        buildHeader()
        buildContent()
        buildButtons()
        layout()
        reloadStyles()
        setNote(note)
        updateControls()
        textView.delegate = self
        textView.text = result.text
        updateControls()
        observeKeyboard()
        textView.accessibilityIdentifier = "voice.preview.text"
        textView.accessibilityLabel = L10n.Terminal.transcript
        insertButton.accessibilityIdentifier = "voice.preview.insert"
        insertButton.accessibilityLabel = L10n.Terminal.insert
        insertAndEnterButton.accessibilityIdentifier = "voice.preview.insertEnter"
        insertAndEnterButton.accessibilityLabel = L10n.Terminal.insertAndEnter
    }

    // MARK: - Build

    private func buildHeader() {
        targetLabel.text = L10n.Terminal.insertInto(target)
        targetLabel.font = ShinTypography.font(for: .secondary)
        targetLabel.textColor = componentTheme.textSecondary.uiColor
        targetLabel.adjustsFontForContentSizeCategory = true
        targetLabel.numberOfLines = 0
    }

    private func buildContent() {
        textView.font = ShinTypography.font(for: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = componentTheme.text.uiColor
        textView.backgroundColor = .clear
        textView.isEditable = true
        textView.isScrollEnabled = true
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        textView.keyboardAppearance = componentTheme.isDark ? .dark : .light

        textBackground.backgroundColor = componentTheme.raised.uiColor
        textBackground.layer.cornerRadius = ShinRadius.cardContinuous
        textBackground.layer.cornerCurve = .continuous
        textBackground.translatesAutoresizingMaskIntoConstraints = false
        textView.translatesAutoresizingMaskIntoConstraints = false
        textBackground.addSubview(textView)

        noteLabel.font = ShinTypography.font(for: .secondary)
        noteLabel.textColor = componentTheme.textSecondary.uiColor
        noteLabel.numberOfLines = 0
        noteLabel.adjustsFontForContentSizeCategory = true
        noteLabel.accessibilityIdentifier = "voice.preview.note"
        noteLabel.isHidden = true

        styleControl.accessibilityIdentifier = "voice.preview.styles"
        styleControl.accessibilityLabel = L10n.Terminal.style
        styleControl.translatesAutoresizingMaskIntoConstraints = false
        styleControl.addAction(UIAction { [weak self] _ in
            guard let self, styles.indices.contains(styleControl.selectedSegmentIndex) else { return }
            let id = styles[styleControl.selectedSegmentIndex].id
            Task { await self.selectStyle(id) }
        }, for: .valueChanged)
        // Many custom styles scroll sideways instead of truncating their names.
        stylesScroll.translatesAutoresizingMaskIntoConstraints = false
        stylesScroll.showsHorizontalScrollIndicator = false
        stylesScroll.alwaysBounceHorizontal = false
        stylesScroll.delegate = self
        stylesScroll.addSubview(styleControl)
        NSLayoutConstraint.activate([
            styleControl.topAnchor.constraint(equalTo: stylesScroll.contentLayoutGuide.topAnchor),
            styleControl.bottomAnchor.constraint(equalTo: stylesScroll.contentLayoutGuide.bottomAnchor),
            styleControl.leadingAnchor.constraint(equalTo: stylesScroll.contentLayoutGuide.leadingAnchor),
            styleControl.trailingAnchor.constraint(equalTo: stylesScroll.contentLayoutGuide.trailingAnchor),
            styleControl.heightAnchor.constraint(equalTo: stylesScroll.frameLayoutGuide.heightAnchor),
            styleControl.widthAnchor.constraint(greaterThanOrEqualTo: stylesScroll.frameLayoutGuide.widthAnchor),
        ])

        content.axis = .vertical
        content.spacing = CGFloat(ShinSpacing.md)
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addArrangedSubview(targetLabel)
        content.addArrangedSubview(stylesScroll)
        content.addArrangedSubview(textBackground)
        textBackground.heightAnchor.constraint(greaterThanOrEqualToConstant: 108).isActive = true
        textBackground.setContentHuggingPriority(UILayoutPriority(1), for: .vertical)
        content.addArrangedSubview(noteLabel)
    }

    private func buildButtons() {
        buttonsRow.spacing = CGFloat(ShinSpacing.md)
        buttonsRow.distribution = .fillEqually
        buttonsRow.translatesAutoresizingMaskIntoConstraints = false
        arrangeButtons()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: VoicePreviewSheetViewController, _: UITraitCollection) in
            self.refreshDynamicType(force: true)
            self.view.setNeedsLayout()
            self.updatePreferredSheetSize()
        }
    }

    /// Side by side with the primary action trailing; stacked with it first at accessibility sizes.
    private func arrangeButtons() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let targetAxis: NSLayoutConstraint.Axis = stacked ? .vertical : .horizontal
        guard buttonsRow.arrangedSubviews.isEmpty || buttonsRow.axis != targetAxis else { return }
        buttonsRow.arrangedSubviews.forEach { buttonsRow.removeArrangedSubview($0) }
        buttonsRow.axis = targetAxis
        let order: [UIView] = stacked ? [insertButton, insertAndEnterButton] : [insertAndEnterButton, insertButton]
        order.forEach(buttonsRow.addArrangedSubview)
    }

    private func refreshStyleFont() {
        styleControl.refreshFont(for: traitCollection.preferredContentSizeCategory)
        view.setNeedsLayout()
    }

    private func refreshDynamicType(force: Bool = false) {
        let category = traitCollection.preferredContentSizeCategory
        if !force, lastDynamicTypeCategory == category { return }
        lastDynamicTypeCategory = category
        targetLabel.font = ShinTypography.font(for: .secondary, category: category)
        noteLabel.font = ShinTypography.font(for: .secondary, category: category)
        textView.font = ShinTypography.font(for: .body, category: category)
        styleControl.refreshFont(for: category)
        insertButton.setContentSizeCategory(category)
        insertAndEnterButton.setContentSizeCategory(category)
        arrangeButtons()
    }

    public override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // The page's category, in case the subviews' own traits lag (no window).
        refreshDynamicType()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        styleControl.fitTitles(in: stylesScroll.bounds.width)
        stylesScroll.layoutIfNeeded()
        updateStylesFade()
        updatePreferredSheetSize()
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === stylesScroll { updateStylesFade() }
    }

    /// Fades the edge of the style row that has more styles beyond it, so a name cut by the edge reads as
    /// "scroll for more" (round 1: "To Englis" looked clipped).
    private func updateStylesFade() {
        let width = stylesScroll.bounds.width
        let overflow = styleControl.bounds.width - width
        let offset = stylesScroll.contentOffset.x
        let scrolls = !stylesScroll.isHidden && width > 0 && overflow > 1
        stylesFadeLeading = scrolls && offset > 1
        stylesFadeTrailing = scrolls && offset < overflow - 1
        guard stylesFadeLeading || stylesFadeTrailing else {
            stylesScroll.layer.mask = nil
            return
        }
        let clear = UIColor.clear.cgColor
        let solid = UIColor.black.cgColor
        let stop = min(0.25, 36 / width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stylesFadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        stylesFadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        stylesFadeMask.colors = [stylesFadeLeading ? clear : solid, solid, solid, stylesFadeTrailing ? clear : solid]
        stylesFadeMask.locations = [0, NSNumber(value: stop), NSNumber(value: 1 - stop), 1]
        stylesFadeMask.frame = stylesScroll.bounds
        CATransaction.commit()
        if stylesScroll.layer.mask !== stylesFadeMask { stylesScroll.layer.mask = stylesFadeMask }
    }

    private func layout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.keyboardDismissMode = .interactive
        view.addSubview(scrollView)
        view.addSubview(buttonsRow)
        scrollView.addSubview(content)

        let contentWidth = content.widthAnchor.constraint(
            equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -2 * CGFloat(ShinSpacing.lg))
        contentWidth.priority = .required
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: buttonsRow.topAnchor, constant: -CGFloat(ShinSpacing.sm)),

            content.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor,
                                         constant: CGFloat(ShinSpacing.md)),
            content.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor,
                                            constant: CGFloat(ShinSpacing.lg)),
            content.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor,
                                             constant: -CGFloat(ShinSpacing.lg)),
            contentWidth,
            // The transcript takes the height the sheet has left.
            content.heightAnchor.constraint(
                greaterThanOrEqualTo: scrollView.frameLayoutGuide.heightAnchor, constant: -CGFloat(ShinSpacing.md)),

            textView.topAnchor.constraint(equalTo: textBackground.topAnchor),
            textView.bottomAnchor.constraint(equalTo: textBackground.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: textBackground.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: textBackground.trailingAnchor),



            buttonsRow.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            buttonsRow.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            buttonsRow.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        let bottom = buttonsRow.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -CGFloat(ShinSpacing.lg))
        bottom.isActive = true
        buttonsBottom = bottom
        view.layoutMargins = UIEdgeInsets(
            top: CGFloat(ShinSpacing.lg), left: CGFloat(ShinSpacing.lg),
            bottom: CGFloat(ShinSpacing.lg), right: CGFloat(ShinSpacing.lg))
    }

    private func syncStyleSelection() {
        styleControl.selectedSegmentIndex = styles.firstIndex { $0.id == currentStyleId }
            ?? UISegmentedControl.noSegment
    }

    private func reloadStyles() {
        styleControl.removeAllSegments()
        let show = styles.count > 1
        stylesScroll.isHidden = !show
        styleControl.isHidden = !show
        guard show else { return }
        for (index, style) in styles.enumerated() {
            styleControl.insertSegment(withTitle: style.name, at: index, animated: false)
        }
        refreshStyleFont()
        syncStyleSelection()
    }

    // MARK: - Actions

    public func setTextForTesting(_ text: String) {
        setText(text)
    }

    /// Discards the dictated text without inserting anything.
    public func discard() {
        guard !inserting else { return }
        onFinished?()
        if presentingViewController != nil {
            dismiss(animated: true)
        }
    }

    public func selectStyle(_ id: String) async {
        guard id != currentStyleId, !inserting, let style = styles.first(where: { $0.id == id }) else { return }
        currentStyleId = id
        syncStyleSelection()
        setNote("")
        if let cached = cache[id] {
            setText(cached)
            working = false
            updateControls()
            return
        }
        working = true
        updateControls()
        var text: String?
        var failure: String?
        do {
            let processed = try await service.postProcess(result.settings, style: style, transcript: result.original)
            if processed.timedOut {
                failure = L10n.Terminal.styleTimedOut(style.displayName)
            } else {
                text = processed.text
            }
        } catch let error as VoiceServiceError {
            failure = error.message
        } catch {
            failure = L10n.Terminal.couldNotApply(style.displayName)
        }
        if let text {
            cache[id] = text
            setText(text)
        }
        working = false
        setNote(failure ?? "")
        updateControls()
    }

    public func insert(_ action: VoicePreviewAction) async {
        guard !inserting, !working else { return }
        let text = textView.text ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        inserting = true
        setNote("")
        updateControls()
        var failure: String?
        do {
            failure = await onInsert(text, action)
        } catch {
            failure = L10n.Terminal.couldNotInsert
        }
        inserting = false
        if let failure {
            setNote(failure)
            updateControls()
            return
        }
        updateControls()
        onFinished?()
        if presentingViewController != nil {
            dismiss(animated: true)
        }
    }

    private func observeKeyboard() {
        // Selector observers are removed automatically when the controller goes away.
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardFrameChanged(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardFrameChanged(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let inView = view.convert(frame, from: nil)
        let overlap = max(0, view.bounds.maxY - inView.minY)
        buttonsBottom?.constant = -(overlap + CGFloat(ShinSpacing.lg))
        view.layoutIfNeeded()
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        buttonsBottom?.constant = -CGFloat(ShinSpacing.lg)
        view.layoutIfNeeded()
    }

    // MARK: - State

    private func setText(_ text: String) {
        textView.text = text
        textView.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        if cache[currentStyleId] != text { cache[currentStyleId] = text }
        if isViewLoaded { updatePreferredSheetSize() }
    }

    private func setNote(_ text: String) {
        note = text
        noteLabel.text = text.isEmpty ? nil : text
        noteLabel.isHidden = text.isEmpty
        noteLabel.textColor = componentTheme.error.uiColor
        if isViewLoaded { updatePreferredSheetSize() }
    }

    private func updateControls() {
        let busy = working || inserting
        insertButton.isEnabled = !busy && !(textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        insertAndEnterButton.isEnabled = insertButton.isEnabled
        textView.isEditable = !busy
        styleControl.isEnabled = !busy
    }

    public func textViewDidChange(_ textView: UITextView) {
        cache[currentStyleId] = textView.text
        updateControls()
        updatePreferredSheetSize()
    }
}
#endif
