#if canImport(UIKit)
import ShinDesign
import ShinL10n
import ShinModels
import UIKit

@MainActor
private final class KeyBarScrollView: UIScrollView {
    weak var switcherButton: UIView?

    override func touchesShouldCancel(in view: UIView) -> Bool {
        if let switcherButton, view === switcherButton || view.isDescendant(of: switcherButton) {
            return true
        }
        return super.touchesShouldCancel(in: view)
    }
}

/// The page's key bar (R3a: keyboard-accessory grade). Keys are raised continuous caps in footnote type that size to
/// their labels (never cut, M58); the row scrolls sideways when it is wider than the screen and is centred on regular
/// width. The keyboard key leads the scrolling row (DESIGN.md Key Bar): it hides the keyboard, or brings it back, and
/// is not one of the keys the user arranges. Up to 3 user-arranged tools/keys sit in `trailingStack` (default:
/// Switcher, Voice, Return). A modifier held for one key is outlined; a locked one is the inverse fill (accent /
/// onAccent) with a dot.
@MainActor
public final class TerminalKeyBarView: UIView {
    public static let minimumHeight: CGFloat = 48

    public let componentTheme: ShinTheme
    private let keyBarScrollView = KeyBarScrollView()
    public var scrollView: UIScrollView { keyBarScrollView }
    public let largeContentViewerInteraction = UILargeContentViewerInteraction()
    public private(set) var keys: [TerminalKeyBarKey] = []
    public private(set) var pinnedKeys: [TerminalKeyBarKey] = []
    public var onPress: ((KeyBarItem) -> Void)?
    public var onLongPress: ((KeyBarItem) -> Void)?
    public var onCustomize: (() -> Void)?
    public var onCompose: (() -> Void)?
    /// The keyboard key was pressed; the page hides or raises the keyboard.
    public var onToggleKeyboard: (() -> Void)?
    /// Always the first view of the scrolling row. Built once: saved layouts never rebuild or move it.
    public private(set) var keyboardButton: UIButton?
    /// Whether the key offers "Hide keyboard" (the terminal has text input) or "Show keyboard".
    public private(set) var isKeyboardVisible = false
    public private(set) var customizeButton: UIButton?
    public private(set) var composeButton: UIButton?
    /// Live tool widgets mounted in either `trailingStack` (when pinned) or `scrollView` (when in Active keys).
    public private(set) var switcherButton: UIView?
    public private(set) var attachButton: UIView?
    public private(set) var voiceButton: UIView?
    public private(set) var pinnedActions: [TerminalAccessoryAction]
    public let trailingStack = UIStackView()
    /// Return key instance, mounted in `trailingStack` when pinned or `stack` when dragged to Active keys.
    public let returnKey: TerminalKeyBarKey
    /// Regular width: the key groups are centred instead of left-stranded.
    public var centresKeys = false {
        didSet { if centresKeys != oldValue { setNeedsLayout() } }
    }

    public let stack = UIStackView()
    /// Shown at the scrolling row's trailing edge while more keys lie beyond it.
    public let trailingFade = TerminalKeyBarFade()
    private var rawItems: [KeyBarItem] = []
    private var visibleItems: [KeyBarItem] = []
    private var currentLock = ModifierLock()
    private var offsetObservation: NSKeyValueObservation?
    private var category: UIContentSizeCategory?
    private var customizeHeight: NSLayoutConstraint?
    private var composeHeight: NSLayoutConstraint?
    private var customizeWidth: NSLayoutConstraint?
    private var composeWidth: NSLayoutConstraint?
    private var keyboardHeight: NSLayoutConstraint?

    public init(
        theme: ShinTheme,
        items: [KeyBarItem],
        pinnedActions: [TerminalAccessoryAction] = TerminalAccessoryAction.defaultPinnedActions
    ) {
        componentTheme = theme
        self.pinnedActions = TerminalAccessoryAction.normalizePinnedActions(pinnedActions)
        returnKey = TerminalKeyBarKey(theme: theme, item: .action(.enter))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        directionalLayoutMargins = .zero
        backgroundColor = theme.frame.uiColor
        accessibilityIdentifier = "terminal-key-bar"
        addInteraction(largeContentViewerInteraction)

        keyBarScrollView.translatesAutoresizingMaskIntoConstraints = false
        keyBarScrollView.showsHorizontalScrollIndicator = false
        keyBarScrollView.alwaysBounceHorizontal = true
        keyBarScrollView.accessibilityIdentifier = "terminal-key-bar-scroll"
        addSubview(keyBarScrollView)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = CGFloat(ShinSpacing.xs)
        stack.translatesAutoresizingMaskIntoConstraints = false
        keyBarScrollView.addSubview(stack)

        trailingStack.axis = .horizontal
        trailingStack.alignment = .center
        trailingStack.spacing = CGFloat(ShinSpacing.xs)
        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trailingStack)
        trailingFade.translatesAutoresizingMaskIntoConstraints = false
        trailingFade.isUserInteractionEnabled = false
        trailingFade.isHidden = true
        trailingFade.color = theme.frame.uiColor
        addSubview(trailingFade)
        returnKey.addAction(UIAction { [weak self] _ in self?.onPress?(.action(.enter)) }, for: .touchUpInside)
        // R7c: the fixed group is as narrow as its buttons allow. The mic and the app's attach button only say
        // `width >= 44`, and the scrolling row has no natural width either, so without this the split was Auto
        // Layout's guess — on the iPad simulator the mic took 595 pt and the keys and Compose were squeezed out.
        // Below the buttons' compression resistance (750), so their own sizes still hold.
        let fixedHugs = trailingStack.widthAnchor.constraint(equalToConstant: 0)
        fixedHugs.priority = UILayoutPriority(UILayoutPriority.defaultHigh.rawValue - 1)
        fixedHugs.isActive = true

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumHeight),
            trailingStack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor, constant: -CGFloat(ShinSpacing.xs)),
            trailingStack.topAnchor.constraint(equalTo: topAnchor),
            trailingStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            keyBarScrollView.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            keyBarScrollView.trailingAnchor.constraint(equalTo: trailingStack.leadingAnchor, constant: -CGFloat(ShinSpacing.xs)),
            keyBarScrollView.topAnchor.constraint(equalTo: topAnchor),
            keyBarScrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            trailingFade.trailingAnchor.constraint(equalTo: keyBarScrollView.trailingAnchor),
            trailingFade.topAnchor.constraint(equalTo: keyBarScrollView.topAnchor),
            trailingFade.bottomAnchor.constraint(equalTo: keyBarScrollView.bottomAnchor),
            trailingFade.widthAnchor.constraint(equalToConstant: CGFloat(ShinSpacing.xl)),
            stack.leadingAnchor.constraint(equalTo: keyBarScrollView.contentLayoutGuide.leadingAnchor, constant: CGFloat(ShinSpacing.sm)),
            stack.trailingAnchor.constraint(equalTo: keyBarScrollView.contentLayoutGuide.trailingAnchor, constant: -CGFloat(ShinSpacing.sm)),
            stack.topAnchor.constraint(equalTo: keyBarScrollView.contentLayoutGuide.topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: keyBarScrollView.contentLayoutGuide.bottomAnchor, constant: -2),
            stack.heightAnchor.constraint(equalTo: keyBarScrollView.frameLayoutGuide.heightAnchor, constant: -4)
        ])
        installKeyboardButton()
        installTrailingScrollButtons()
        rawItems = items
        relayoutAccessorySlots()
        offsetObservation = keyBarScrollView.observe(\.contentOffset) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateTrailingFade() }
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.setContentSizeCategory(self.traitCollection.preferredContentSizeCategory)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public var items: [KeyBarItem] { visibleItems }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let available = scrollView.bounds.width
        let content = scrollView.contentSize.width
        let leading = centresKeys && content > 0 && content < available ? ((available - content) / 2).rounded(.down) : 0
        if scrollView.contentInset.left != leading {
            scrollView.contentInset.left = leading
            scrollView.contentOffset.x = -leading
        }
        updateTrailingFade()
    }

    /// Centre only when the keys fit; otherwise they scroll from the leading edge and fade out at the fixed group.
    private func updateTrailingFade() {
        let visibleEnd = scrollView.contentOffset.x + scrollView.bounds.width
        let more = scrollView.contentSize.width - visibleEnd > 1
        if trailingFade.isHidden == more { trailingFade.isHidden = !more }
    }

    private func installKeyboardButton() {
        let button = UIButton(configuration: Self.keyboardConfiguration(theme: componentTheme, visible: isKeyboardVisible))
        button.accessibilityIdentifier = "terminal-key-keyboard"
        button.showsLargeContentViewer = true
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(UIAction { [weak self] _ in self?.onToggleKeyboard?() }, for: .touchUpInside)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.insertArrangedSubview(button, at: 0)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        let height = button.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        height.isActive = true
        keyboardHeight = height
        keyboardButton = button
        applyKeyboardLabel()
    }

    private func installTrailingScrollButtons() {
        let compose = UIButton(configuration: Self.composeConfiguration(theme: componentTheme, font: ShinTypography.font(for: .footnote)))
        compose.titleLabel?.numberOfLines = 0
        compose.accessibilityLabel = L10n.Terminal.compose
        compose.accessibilityIdentifier = "terminal-key-compose"
        compose.translatesAutoresizingMaskIntoConstraints = false
        compose.addAction(UIAction { [weak self] _ in self?.onCompose?() }, for: .touchUpInside)
        composeButton = compose

        var customizeConfiguration = UIButton.Configuration.plain()
        customizeConfiguration.image = UIImage(systemName: "slider.horizontal.3")
        customizeConfiguration.baseForegroundColor = componentTheme.textSecondary.uiColor
        let customize = UIButton(configuration: customizeConfiguration)
        customize.accessibilityLabel = L10n.Terminal.customizeKeyBarHint
        customize.accessibilityIdentifier = "terminal-key-customize"
        customize.showsLargeContentViewer = true
        customize.largeContentTitle = L10n.Terminal.customizeKeyBarHint
        customize.translatesAutoresizingMaskIntoConstraints = false
        customize.addAction(UIAction { [weak self] _ in self?.onCustomize?() }, for: .touchUpInside)
        customizeButton = customize

        let customHeight = customize.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        let composeHeight = compose.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        customizeWidth = customize.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        composeWidth = compose.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        customHeight.isActive = true
        composeHeight.isActive = true
        customizeWidth?.isActive = true
        composeWidth?.isActive = true
        self.customizeHeight = customHeight
        self.composeHeight = composeHeight
    }

    /// The terminal took or gave up text input: the key shows what a press does next.
    public func setKeyboardVisible(_ visible: Bool) {
        guard visible != isKeyboardVisible else { return }
        isKeyboardVisible = visible
        keyboardButton?.configuration = Self.keyboardConfiguration(theme: componentTheme, visible: visible)
        applyKeyboardLabel()
    }

    private func applyKeyboardLabel() {
        let label = isKeyboardVisible ? L10n.Terminal.hideKeyboard : L10n.Terminal.showKeyboard
        keyboardButton?.accessibilityLabel = label
        keyboardButton?.largeContentTitle = label
    }

    private static func keyboardConfiguration(theme: ShinTheme, visible: Bool) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: visible ? "keyboard.chevron.compact.down" : "keyboard")
        configuration.baseForegroundColor = theme.textSecondary.uiColor
        // No side padding: the key is its 44pt touch target, which leaves the row room to show Paste on a
        // 393pt phone without scrolling (F1, #751).
        configuration.contentInsets = .zero
        return configuration
    }

    public func setItems(_ items: [KeyBarItem]) {
        guard items != rawItems else { return }
        rawItems = items
        relayoutAccessorySlots()
    }

    public func setPinnedActions(_ actions: [TerminalAccessoryAction]) {
        let normalized = TerminalAccessoryAction.normalizePinnedActions(actions)
        guard normalized != pinnedActions else { return }
        pinnedActions = normalized
        relayoutAccessorySlots()
    }

    public func setSwitcherButton(_ view: UIView?) {
        guard view !== switcherButton else { return }
        (switcherButton as? KeyBarSwitcherButton)?.cancelInteraction()
        switcherButton?.removeFromSuperview()
        switcherButton = view
        keyBarScrollView.switcherButton = view
        if let switcher = view as? KeyBarSwitcherButton {
            switcher.scrubRecognizer.largeContentViewerExclusionRecognizer =
                largeContentViewerInteraction.gestureRecognizerForExclusionRelationship
        }
        relayoutAccessorySlots()
    }

    public func setAttachButton(_ view: UIView?) {
        guard view !== attachButton else { return }
        attachButton?.removeFromSuperview()
        attachButton = view
        relayoutAccessorySlots()
    }

    /// Mounts the microphone; placed in `trailingStack` when `.voice` is pinned or in `scrollView` when active.
    public func setVoiceButton(_ view: UIView?) {
        guard view !== voiceButton else { return }
        voiceButton?.removeFromSuperview()
        voiceButton = view
        if let mic = view as? VoiceMicButton {
            mic.onTouchDown = { [weak self] in
                (self?.switcherButton as? KeyBarSwitcherButton)?.cancelInteraction()
            }
        }
        relayoutAccessorySlots()
    }

    /// Single authoritative relayout reconciling `pinnedActions`, `rawItems`, and live tool widget instances across
    /// `trailingStack` and `scrollView.stack` without ever duplicating a live tool button.
    public func relayoutAccessorySlots() {
        let previousOffset = scrollView.contentOffset.x
        let wasSwitcherInScroll = switcherButton?.isDescendant(of: scrollView) ?? false

        // 1. Detach all arranged subviews except the fixed leading keyboardButton.
        for view in trailingStack.arrangedSubviews {
            trailingStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for view in stack.arrangedSubviews where view !== keyboardButton {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        keys.removeAll()
        pinnedKeys.removeAll()

        // 2. Mount Pinned Right in exact user order (max 3).
        let pinnedSet = Set(pinnedActions)
        var mountedTools = Set<ObjectIdentifier>()

        func mountLive(_ view: UIView?, into targetStack: UIStackView) -> Bool {
            guard let view else { return false }
            let id = ObjectIdentifier(view)
            guard !mountedTools.contains(id) else { return false }
            mountedTools.insert(id)
            view.translatesAutoresizingMaskIntoConstraints = false
            targetStack.addArrangedSubview(view)
            return true
        }

        for action in pinnedActions {
            switch action {
            case .switcher:
                _ = mountLive(switcherButton, into: trailingStack)
            case .attach:
                _ = mountLive(attachButton, into: trailingStack)
            case .voice:
                _ = mountLive(voiceButton, into: trailingStack)
            case .enter:
                _ = mountLive(returnKey, into: trailingStack)
            case .commandModifier:
                continue
            default:
                let key = makeKey(for: .action(action))
                pinnedKeys.append(key)
                trailingStack.addArrangedSubview(key)
            }
        }

        // 3. Mount Active Keys in `scrollView.stack` after `keyboardButton`, strictly disjoint from `pinnedActions`.
        let filteredItems = rawItems.filter { item in
            if case let .action(action) = item, pinnedSet.contains(action) { return false }
            return true
        }
        visibleItems = filteredItems

        for item in filteredItems {
            switch item {
            case .action(.switcher):
                _ = mountLive(switcherButton, into: stack)
            case .action(.attach):
                _ = mountLive(attachButton, into: stack)
            case .action(.voice):
                _ = mountLive(voiceButton, into: stack)
            case .action(.enter):
                _ = mountLive(returnKey, into: stack)
            default:
                let key = makeKey(for: item)
                keys.append(key)
                stack.addArrangedSubview(key)
            }
        }

        if let composeButton { stack.addArrangedSubview(composeButton) }
        if let customizeButton { stack.addArrangedSubview(customizeButton) }

        applyButtonFonts(category ?? traitCollection.preferredContentSizeCategory)
        show(currentLock)

        // 4. Synchronize Switcher gesture arbitration with its current parent container.
        let isSwitcherInScroll = switcherButton?.isDescendant(of: scrollView) ?? false
        if let switcher = switcherButton as? KeyBarSwitcherButton {
            if wasSwitcherInScroll != isSwitcherInScroll {
                switcher.cancelInteraction()
            }
            switcher.scrubRecognizer.enclosingScrollView = isSwitcherInScroll ? scrollView : nil
            switcher.scrubRecognizer.largeContentViewerExclusionRecognizer =
                largeContentViewerInteraction.gestureRecognizerForExclusionRelationship
        }

        // 5. Preserve valid scroll offset clamped to content width.
        setNeedsLayout()
        if scrollView.bounds.width > 0 && scrollView.contentSize.width > 0 {
            let minX = -scrollView.contentInset.left
            let maxX = max(minX, scrollView.contentSize.width - scrollView.bounds.width)
            scrollView.contentOffset.x = max(minX, min(previousOffset, maxX))
        }
    }

    private func makeKey(for item: KeyBarItem) -> TerminalKeyBarKey {
        let key = TerminalKeyBarKey(theme: componentTheme, item: item)
        if let category { key.setContentSizeCategory(category) }
        key.addAction(UIAction { [weak self] _ in self?.onPress?(item) }, for: .touchUpInside)
        key.onLongPress = { [weak self] in self?.onLongPress?(item) }
        return key
    }

    /// Re-reads the localized key titles and labels after an in-app language switch (the keys keep their
    /// actions and holds).
    public func applyLanguage() {
        keys.forEach { $0.applyLanguage() }
        pinnedKeys.forEach { $0.applyLanguage() }
        returnKey.applyLanguage()
        applyKeyboardLabel()
        (switcherButton as? KeyBarSwitcherButton)?.applyLanguage()
        if let attach = attachButton as? UIButton {
            attach.accessibilityLabel = L10n.Models.keyAttach
            attach.largeContentTitle = L10n.Models.keyAttach
        }
        if let compose = composeButton {
            compose.accessibilityLabel = L10n.Terminal.compose
            applyButtonFonts(category ?? traitCollection.preferredContentSizeCategory)
        }
        customizeButton?.accessibilityLabel = L10n.Terminal.customizeKeyBarHint
        customizeButton?.largeContentTitle = L10n.Terminal.customizeKeyBarHint
    }

    public func key(_ item: KeyBarItem) -> TerminalKeyBarKey? {
        if item == .action(.enter) { return returnKey }
        return keys.first { $0.item == item } ?? pinnedKeys.first { $0.item == item }
    }

    public func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        keys.forEach { $0.setContentSizeCategory(category) }
        pinnedKeys.forEach { $0.setContentSizeCategory(category) }
        returnKey.setContentSizeCategory(category)
        applyButtonFonts(category)
    }

    private func applyButtonFonts(_ category: UIContentSizeCategory) {
        let font = ShinTypography.font(for: .footnote, category: TerminalChromeType.category(category))
        if let composeButton {
            composeButton.configuration = Self.composeConfiguration(theme: componentTheme, font: font)
            composeButton.invalidateIntrinsicContentSize()
        }
        let height = max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 16))
        customizeHeight?.constant = height
        composeHeight?.constant = height
        keyboardHeight?.constant = height
        customizeWidth?.constant = ShinHitSize.touch
        composeWidth?.constant = ShinHitSize.touch
    }

    private static func composeConfiguration(theme: ShinTheme, font: UIFont) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.attributedTitle = AttributedString(L10n.Terminal.compose, attributes: AttributeContainer([.font: font]))
        configuration.baseForegroundColor = theme.textSecondary.uiColor
        configuration.titleLineBreakMode = .byWordWrapping
        return configuration
    }

    public func show(_ lock: ModifierLock) {
        currentLock = lock
        for key in keys {
            guard case let .modifier(modifier) = key.item else { continue }
            key.hold = lock.hold(of: modifier)
        }
    }
}

/// One key: a raised continuous cap (surfaceRaised, radius 12) with its label in footnote type. A modifier held for
/// the next key is outlined in the accent; a locked one is the inverse fill (accent / onAccent) with a dot.
@MainActor
public final class TerminalKeyBarKey: UIControl {
    static let lockDotDiameter: CGFloat = 4
    static let onceBorderWidth: CGFloat = 1.5
    public let item: KeyBarItem
    public let titleLabel = UILabel()
    public let capView = UIView()
    public let lockDot = UIView()
    var onLongPress: (() -> Void)?
    private let theme: ShinTheme

    public var hold: ModifierHold = .off {
        didSet { refreshAppearance() }
    }

    init(theme: ShinTheme, item: KeyBarItem) {
        self.theme = theme
        self.item = item
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityLabel = item.accessibilityLabel
        accessibilityIdentifier = item.identifier
        showsLargeContentViewer = true
        largeContentTitle = item.title

        capView.translatesAutoresizingMaskIntoConstraints = false
        capView.isUserInteractionEnabled = false
        capView.layer.cornerRadius = CGFloat(ShinRadius.controlContinuous)
        capView.layer.cornerCurve = .continuous
        addSubview(capView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = item.title
        titleLabel.numberOfLines = 1
        titleLabel.textAlignment = .center
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(titleLabel)

        lockDot.translatesAutoresizingMaskIntoConstraints = false
        lockDot.isUserInteractionEnabled = false
        lockDot.layer.cornerRadius = Self.lockDotDiameter / 2
        addSubview(lockDot)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: CGFloat(ShinSpacing.sm)),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            capView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            capView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            capView.centerYAnchor.constraint(equalTo: centerYAnchor),
            capView.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 1, constant: -8),
            lockDot.widthAnchor.constraint(equalToConstant: Self.lockDotDiameter),
            lockDot.heightAnchor.constraint(equalToConstant: Self.lockDotDiameter),
            lockDot.centerXAnchor.constraint(equalTo: centerXAnchor),
            lockDot.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1)
        ])

        if case .modifier = item {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
            addGestureRecognizer(press)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.category = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var category: UIContentSizeCategory?

    func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        refreshAppearance()
    }

    @objc private func longPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        onLongPress?()
    }

    override public var isHighlighted: Bool {
        didSet { refreshAppearance() }
    }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get { hold == .off ? [.button] : [.button, .selected] }
        set { super.accessibilityTraits = newValue }
    }

    override public var accessibilityValue: String? {
        get {
            switch hold {
            case .off: return nil
            case .once: return L10n.Terminal.modifierOnce
            case .locked: return L10n.Terminal.modifierLocked
            }
        }
        set { super.accessibilityValue = newValue }
    }

    func applyLanguage() {
        accessibilityLabel = item.accessibilityLabel
        largeContentTitle = item.title
        titleLabel.text = item.title
    }

    func refreshAppearance() {
        let held = hold != .off
        let base = ShinTypography.font(for: .footnote, category: TerminalChromeType.category(category ?? traitCollection.preferredContentSizeCategory))
        titleLabel.font = UIFont.systemFont(ofSize: base.pointSize, weight: held ? .semibold : .medium)
        let locked = hold == .locked
        titleLabel.textColor = (locked ? theme.onAccent : theme.text).uiColor
        if locked {
            capView.backgroundColor = theme.accent.uiColor
        } else {
            capView.backgroundColor = (isHighlighted ? theme.selectedSurface : theme.surfaceRaised).uiColor
        }
        capView.layer.borderWidth = hold == .once ? Self.onceBorderWidth : 0
        capView.layer.borderColor = theme.accent.uiColor.cgColor
        lockDot.backgroundColor = theme.onAccent.uiColor
        lockDot.isHidden = !locked
    }
}

/// A gradient from clear to the bar colour, laid over the end of the scrolling keys.
@MainActor
public final class TerminalKeyBarFade: UIView {
    override public class var layerClass: AnyClass { CAGradientLayer.self }

    public var color: UIColor = .clear {
        didSet { refresh() }
    }

    override public init(frame: CGRect) {
        super.init(frame: frame)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in self.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func refresh() {
        guard let gradient = layer as? CAGradientLayer else { return }
        let resolved = color.resolvedColor(with: traitCollection)
        gradient.colors = [resolved.withAlphaComponent(0).cgColor, resolved.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
    }
}
#endif
