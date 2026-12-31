#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// What `⋯` offers for the session in front.
public enum TerminalSessionAction: String, CaseIterable, Sendable {
    /// Paste into the terminal and open the key bar editor: the page handles these two itself.
    case paste
    case customizeKeyBar
    case rename
    case details
    case appearance
    case disconnect
    case close

    public var title: String {
        switch self {
        case .paste: return L10n.Common.paste
        case .customizeKeyBar: return L10n.Terminal.customizeKeyBar
        case .rename: return L10n.Common.rename
        case .details: return L10n.Terminal.sessionDetails
        case .appearance: return L10n.Terminal.terminalAppearance
        case .disconnect: return L10n.Terminal.disconnect
        case .close: return L10n.Terminal.closeSession
        }
    }

    public var systemImage: String {
        switch self {
        case .paste: return "doc.on.clipboard"
        case .customizeKeyBar: return "slider.horizontal.3"
        case .rename: return "pencil"
        case .details: return "info.circle"
        case .appearance: return "textformat.size"
        case .disconnect: return "bolt.horizontal"
        case .close: return "xmark"
        }
    }
}

/// What the hc-only ⋯ entries do (#913 §1.1, §2.3).
public enum HerdrHelpersMenuAction: Sendable, Equatable {
    /// Open the helpers viewer (Sibling Helpers in a child helper).
    case inspect
    /// In a child helper: focus the parent terminal.
    case returnToParent
    /// In a child helper: focus the parent and close this helper's tab (the helper keeps running).
    case returnAndClose
}

/// The one-row header of the terminal page (R3a, D2): back, the title (headline) over a status dot and
/// "host · path" (monoMeta) that opens the session switcher, the glass tool pill [Terminal / Files / Git / Web] and
/// the system ⋯ menu. No second toolbar row; at accessibility sizes the title and subtitle wrap and the row grows.
@MainActor
public final class TerminalTopBar: UIView {
    public static let minimumHeight: CGFloat = 52

    public let componentTheme: ShinTheme
    public let backButton: ShinIconButton
    public let titleButton: TerminalTitleButton
    public let toolMenuButton = UIButton(type: .system)
    public private(set) var toolSegment: ShinToolSegmented
    /// The function-layer glass capsule holding the tool switch; nil when the page offers only the terminal.
    public private(set) var toolPill: UIVisualEffectView?
    public let moreButton: ShinIconButton
    /// #913: the helpers pill / `[↩ Parent]` breadcrumb, left of the tool pill; hidden (0 pt) unless it applies.
    public let helpersButton: HerdrHelpersBarButton
    public let ownHelpersButton: HerdrHelpersBarButton
    public var onOwnHelpers: (() -> Void)?
    public var onHelperContext: (() -> Void)? { didSet { refreshHelperContextMenu(); refreshMoreMenu() } }
    public var onPinHelper: (() -> Void)? { didSet { refreshHelperContextMenu(); refreshMoreMenu() } }
    /// nil: not an hc terminal (no pill, no ⋯ entry).
    public private(set) var helpersMode: HerdrHelpersBarMode?

    public var onBack: (() -> Void)?
    public var onTitle: (() -> Void)?
    public var onTitleLongPress: (() -> Void)?
    public var onSelectTool: ((TerminalTool) -> Void)?
    public var onSessionAction: ((TerminalSessionAction) -> Void)?
    public var onHelpers: (() -> Void)?
    public var onHelpersLongPress: (() -> Void)?
    public var onHelpersMenu: ((HerdrHelpersMenuAction) -> Void)?
    /// #884: ⋯ → Host Monitor, the first item of the host section; nil leaves it out.
    public var onHostMonitor: (() -> Void)? {
        didSet { if (oldValue == nil) != (onHostMonitor == nil) { refreshMoreMenu() } }
    }
    /// The app's host items (Connection Details, Remote screen …), after Host Monitor. Kept across every ⋯ rebuild
    /// (a helpers change rebuilds the menu).
    public var hostMenuActions: [UIMenuElement] = [] {
        didSet { refreshMoreMenu() }
    }

    public private(set) var tools: [TerminalTool]
    public private(set) var selectedTool: TerminalTool = .terminal
    public private(set) var style: ToolSwitchStyle = .icons
    private let stack = UIStackView()
    private var category: UIContentSizeCategory?

    public init(theme: ShinTheme, header: TerminalPageHeader, tools: [TerminalTool],
                glassEnvironment: ShinGlassEnvironment? = nil) {
        componentTheme = theme
        self.tools = tools
        backButton = ShinIconButton(theme: theme, systemImage: "chevron.left", label: L10n.Common.back)
        titleButton = TerminalTitleButton(theme: theme, header: header)
        moreButton = ShinIconButton(theme: theme, systemImage: "ellipsis", label: L10n.Common.more)
        toolSegment = ShinToolSegmented(theme: theme, segments: [], selectedIndex: 0)
        helpersButton = HerdrHelpersBarButton(theme: theme, glassEnvironment: glassEnvironment)
        ownHelpersButton = HerdrHelpersBarButton(theme: theme, glassEnvironment: glassEnvironment)
        if tools.count > 1 {
            let pill = ShinGlass.makeGlassView(
                theme: theme, radius: ShinRadius.controlContinuous, shape: .capsule, interactive: true,
                environment: glassEnvironment)
            pill.accessibilityIdentifier = "terminal-tool-pill"
            toolPill = pill
        }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        directionalLayoutMargins = .zero
        backgroundColor = theme.frame.uiColor
        accessibilityIdentifier = "terminal-top-bar"

        backButton.accessibilityIdentifier = "terminal-back"
        backButton.onTap = { [weak self] in self?.onBack?() }
        titleButton.addAction(UIAction { [weak self] _ in self?.onTitle?() }, for: .touchUpInside)
        titleButton.onLongPress = { [weak self] in self?.onTitleLongPress?() }

        toolMenuButton.accessibilityIdentifier = "terminal-tool-menu"
        toolMenuButton.showsMenuAsPrimaryAction = true
        toolMenuButton.translatesAutoresizingMaskIntoConstraints = false
        toolMenuButton.tintColor = theme.text.uiColor
        // #909: the tool pill must keep the menu button's intrinsic width (icon + popup chevron) on a compact bar;
        // a 750 title used to win the compression race and crush the pill to its 44pt floor (the two glyphs overlapped).
        for control in [backButton, toolMenuButton, moreButton] as [UIView] {
            control.setContentHuggingPriority(.required, for: .horizontal)
            control.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        NSLayoutConstraint.activate([
            toolMenuButton.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            toolMenuButton.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch))
        ])

        moreButton.accessibilityIdentifier = "terminal-more"
        moreButton.showsMenuAsPrimaryAction = true
        helpersButton.addAction(UIAction { [weak self] _ in self?.onHelpers?() }, for: .touchUpInside)
        helpersButton.onLongPress = { [weak self] in
            guard let self else { return }
            if let onHelperContext { onHelperContext() } else { onHelpersLongPress?() }
        }
        ownHelpersButton.accessibilityIdentifier = "terminal-own-helpers-pill"
        ownHelpersButton.addAction(UIAction { [weak self] _ in self?.onOwnHelpers?() }, for: .touchUpInside)
        refreshMoreMenu()

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = CGFloat(ShinSpacing.xs)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(backButton)
        stack.addArrangedSubview(titleButton)
        stack.addArrangedSubview(helpersButton)
        stack.addArrangedSubview(ownHelpersButton)
        if let toolPill {
            toolPill.setContentHuggingPriority(.required, for: .horizontal)
            toolPill.setContentCompressionResistancePriority(.required, for: .horizontal)
            stack.addArrangedSubview(toolPill)
            // The pill hugs its segments; the title takes the spare width (no segments stretched across the bar).
            let hug = toolPill.widthAnchor.constraint(equalToConstant: 0)
            hug.priority = .defaultLow + 1
            hug.isActive = true
        }
        stack.addArrangedSubview(moreButton)
        addSubview(stack)
        addInteraction(UILargeContentViewerInteraction())
        titleButton.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        titleButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumHeight),
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor, constant: CGFloat(ShinSpacing.xs)),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor, constant: -CGFloat(ShinSpacing.sm)),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.xs)),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.xs))
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.category = self.traitCollection.preferredContentSizeCategory
            self.rebuildToolSwitch()
        }
        rebuildToolSwitch()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public func layoutSubviews() {
        super.layoutSubviews()
        // Glass: the capsule `cornerConfiguration` tracks the bounds, and a layer radius written here (before the
        // stack has sized the pill, height 0) clobbered it to a sharp square. Only the opaque fallback needs it.
        if let toolPill, ShinGlass.isOpaqueFallback(toolPill) {
            stack.layoutIfNeeded()
            if toolPill.bounds.height > 0 { toolPill.layer.cornerRadius = toolPill.bounds.height / 2 }
        }
    }

    public func setHeader(_ header: TerminalPageHeader) {
        titleButton.setHeader(header)
    }

    public func setLineage(_ lineage: HerdrLineage?) {
        titleButton.setLineage(lineage)
    }

    public func setOwnHelpersBadge(_ badge: HerdrHelpersBadge?) {
        ownHelpersButton.setMode(badge.map(HerdrHelpersBarMode.helpers) ?? .none)
        refreshMoreMenu()
    }

    /// The helpers slot for an hc terminal; nil hides it and drops the ⋯ entries (plain SSH, tmux, Rex …).
    public func setHelpers(_ mode: HerdrHelpersBarMode?) {
        guard mode != helpersMode else { return }
        helpersMode = mode
        helpersButton.setMode(mode ?? .none)
        refreshHelperContextMenu()
        if mode == nil { ownHelpersButton.setMode(.none); titleButton.setLineage(nil) }
        refreshMoreMenu()
    }

    /// True when the helpers pill takes room left of the tool pill (the tool switch style accounts for it).
    public var hasLeadingAccessory: Bool { !helpersButton.isHidden || !ownHelpersButton.isHidden }

    public func setStatus(_ status: TerminalHeaderStatus) {
        titleButton.setStatus(status)
    }

    /// Re-reads every localized label after an in-app language switch: icon labels, the tool switch, the
    /// helpers pill and both menus. The terminal under the bar is untouched.
    public func applyLanguage() {
        backButton.accessibilityLabel = L10n.Common.back
        moreButton.accessibilityLabel = L10n.Common.more
        titleButton.applyLanguage()
        helpersButton.applyLanguage()
        ownHelpersButton.applyLanguage()
        rebuildToolSwitch()
        refreshToolMenu()
        refreshMoreMenu()
    }

    public func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        titleButton.setContentSizeCategory(category)
        rebuildToolSwitch()
    }

    public func setStyle(_ style: ToolSwitchStyle) {
        guard style != self.style else { return }
        self.style = style
        rebuildToolSwitch()
    }

    public func setSelectedTool(_ tool: TerminalTool) {
        selectedTool = tool
        if let index = tools.firstIndex(of: tool) { toolSegment.setSelectedIndex(index) }
        refreshToolMenu()
    }

    private func rebuildToolSwitch() {
        guard let toolPill else { return }
        toolPill.contentView.subviews.forEach { $0.removeFromSuperview() }
        let control: UIView
        switch style {
        case .menu:
            refreshToolMenu()
            control = toolMenuButton
        case .icons, .labels:
            toolSegment = ShinToolSegmented(
                theme: componentTheme,
                segments: tools.map { ShinToolSegment(systemImage: $0.systemImage, label: $0.label) },
                selectedIndex: tools.firstIndex(of: selectedTool) ?? 0,
                showLabels: style == .labels
            ) { [weak self] index in
                guard let self, tools.indices.contains(index) else { return }
                select(tools[index])
            }
            toolSegment.accessibilityIdentifier = "terminal-tool-segment"
            // Stable per-tool identifiers for UI tests and automation (R7c): "terminal-tool-files", ….
            for (control, tool) in zip(toolSegment.segmentControls, tools) {
                control.accessibilityIdentifier = "terminal-tool-\(tool.rawValue)"
            }
            toolSegment.setContentHuggingPriority(.required, for: .horizontal)
            toolSegment.setContentCompressionResistancePriority(.required, for: .horizontal)
            control = toolSegment
        }
        control.translatesAutoresizingMaskIntoConstraints = false
        toolPill.contentView.addSubview(control)
        // Concentric: the 36pt selected segment (r 18) sits 4pt inside the 44pt Liquid Glass capsule (r 22).
        let inset: CGFloat = style == .menu ? 0 : 4
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: toolPill.contentView.leadingAnchor, constant: inset),
            control.trailingAnchor.constraint(equalTo: toolPill.contentView.trailingAnchor, constant: -inset),
            control.topAnchor.constraint(equalTo: toolPill.contentView.topAnchor),
            control.bottomAnchor.constraint(equalTo: toolPill.contentView.bottomAnchor)
        ])
    }

    private func refreshToolMenu() {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: selectedTool.systemImage)
        configuration.indicator = .popup
        configuration.baseForegroundColor = componentTheme.text.uiColor
        // #913: 7 pt sides keep the menu pill near the 58 pt the top-bar budget assumes (§1.3), clear of the
        // capsule's curve and never below the #909 intrinsic floor.
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 7, bottom: 8, trailing: 7)
        toolMenuButton.configuration = configuration
        toolMenuButton.accessibilityLabel = L10n.Terminal.tool
        toolMenuButton.accessibilityValue = selectedTool.label
        toolMenuButton.menu = UIMenu(children: tools.map { tool in
            UIAction(title: tool.label, image: UIImage(systemName: tool.systemImage),
                     state: tool == selectedTool ? .on : .off) { [weak self] _ in self?.select(tool) }
        })
    }

    private func select(_ tool: TerminalTool) {
        guard tool != selectedTool else { return }
        setSelectedTool(tool)
        onSelectTool?(tool)
    }

    var outputMenuBuilder: (() -> UIMenu?)? {
        didSet { refreshMoreMenu() }
    }

    private func refreshHelperContextMenu() {
        guard case .parentBreadcrumb = helpersMode, onHelperContext != nil || onPinHelper != nil else {
            helpersButton.contextMenuBuilder = nil
            return
        }
        helpersButton.contextMenuBuilder = { [weak self] in
            guard let self, let mode = helpersMode else { return nil }
            var children = Self.helpersMenu(mode) { [weak self] action in self?.onHelpersMenu?(action) }.children
            if onHelperContext != nil {
                children.append(UIAction(title: L10n.Terminal.helperContext) { [weak self] _ in self?.onHelperContext?() })
            }
            if onPinHelper != nil {
                children.append(UIAction(title: L10n.Home.pin) { [weak self] _ in self?.onPinHelper?() })
            }
            return UIMenu(children: children)
        }
    }

    private func refreshMoreMenu() {
        var session = Self.sessionMenu(
            host: hostSection(),
            helpers: helpersMode,
            helpersHandler: { [weak self] action in self?.onHelpersMenu?(action) },
            { [weak self] action in self?.onSessionAction?(action) })
        var contextActions: [UIMenuElement] = []
        if onHelperContext != nil {
            contextActions.append(UIAction(title: L10n.Terminal.helperContext) { [weak self] _ in self?.onHelperContext?() })
        }
        if onPinHelper != nil {
            contextActions.append(UIAction(title: L10n.Home.pin) { [weak self] _ in self?.onPinHelper?() })
        }
        if case let .helpers(badge) = ownHelpersButton.mode {
            contextActions.append(UIAction(title: L10n.Terminal.helpersMenu(badge.count)) { [weak self] _ in self?.onOwnHelpers?() })
        }
        if !contextActions.isEmpty {
            session = session.replacingChildren(session.children + [UIMenu(options: .displayInline, children: contextActions)])
        }
        if outputMenuBuilder != nil {
            let actions = UIDeferredMenuElement.uncached { [weak self] done in
                done(self?.outputMenuBuilder?()?.children ?? [])
            }
            let output = UIMenu(title: L10n.Terminal.outputMenu, children: [actions])
            moreButton.menu = session.replacingChildren(session.children + [output])
        } else {
            moreButton.menu = session
        }
    }

    static let hostMonitorSymbol = "gauge.with.dots.needle.33percent"

    private func hostSection() -> [UIMenuElement] {
        var items: [UIMenuElement] = []
        if onHostMonitor != nil {
            let monitor = UIAction(title: L10n.Terminal.hostMonitor, image: UIImage(systemName: Self.hostMonitorSymbol)) {
                [weak self] _ in self?.onHostMonitor?()
            }
            monitor.accessibilityIdentifier = "terminal-menu-host-monitor"
            items.append(monitor)
        }
        return items + hostMenuActions
    }

    static func helpersMenu(_ mode: HerdrHelpersBarMode,
                            _ handler: @escaping (HerdrHelpersMenuAction) -> Void) -> UIMenu {
        let inspect = UIAction(title: mode.menuTitle, image: UIImage(systemName: "person.2")) { _ in handler(.inspect) }
        inspect.accessibilityIdentifier = "terminal-menu-helpers"
        guard case let .parentBreadcrumb(parentTitle, _, _) = mode else {
            return UIMenu(options: .displayInline, children: [inspect])
        }
        let back = UIAction(title: L10n.Terminal.returnTo(parentTitle), image: UIImage(systemName: "arrow.uturn.backward")) { _ in
            handler(.returnToParent)
        }
        let close = UIAction(title: L10n.Terminal.returnAndCloseHelper, image: UIImage(systemName: "xmark.square")) { _ in
            handler(.returnAndClose)
        }
        return UIMenu(options: .displayInline, children: [back, inspect, close])
    }

    static func sessionMenu(host: [UIMenuElement] = [],
                            helpers: HerdrHelpersBarMode? = nil,
                            helpersHandler: @escaping (HerdrHelpersMenuAction) -> Void = { _ in },
                            _ handler: @escaping (TerminalSessionAction) -> Void) -> UIMenu {
        func action(_ item: TerminalSessionAction, destructive: Bool = false) -> UIAction {
            UIAction(title: item.title, image: UIImage(systemName: item.systemImage),
                     attributes: destructive ? .destructive : []) { _ in handler(item) }
        }
        let hostSection: [UIMenuElement] = host.isEmpty ? [] : [UIMenu(options: .displayInline, children: host)]
        let helpersSection = helpers.map { [helpersMenu($0, helpersHandler)] } ?? []
        return UIMenu(children: hostSection + helpersSection + [
            UIMenu(options: .displayInline, children: [action(.paste), action(.customizeKeyBar)]),
            UIMenu(options: .displayInline, children: [action(.rename), action(.details), action(.appearance)]),
            UIMenu(options: .displayInline, children: [action(.disconnect)]),
            UIMenu(options: .displayInline, children: [action(.close, destructive: true)])
        ])
    }
}

/// The title control: the session's name (headline), and under it a status dot with "host · path" (monoMeta).
/// A tap opens the session switcher; a long press goes back to the previous session.
@MainActor
public final class TerminalTitleButton: UIControl {
    static let statusDotDiameter: CGFloat = 8
    public let titleLabel = UILabel()
    public let subtitleLabel = UILabel()
    public let statusDot = UIView()
    var onLongPress: (() -> Void)?
    private let theme: ShinTheme
    private var category: UIContentSizeCategory?
    private var header: TerminalPageHeader
    public private(set) var status: TerminalHeaderStatus?

    init(theme: ShinTheme, header: TerminalPageHeader) {
        self.theme = theme
        self.header = header
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityIdentifier = "terminal-title"
        accessibilityHint = L10n.Terminal.titleHint
        showsLargeContentViewer = true

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        // #909: the title yields horizontal space to the tool pill and icon buttons on a compact bar (it truncates).
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.accessibilityIdentifier = "terminal-title-text"
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.numberOfLines = 0
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.accessibilityIdentifier = "terminal-subtitle"
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.isUserInteractionEnabled = false
        statusDot.layer.cornerRadius = Self.statusDotDiameter / 2
        statusDot.isHidden = true
        statusDot.accessibilityIdentifier = "terminal-status-dot"
        [titleLabel, statusDot, subtitleLabel].forEach(addSubview)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.xs)),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            statusDot.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: Self.statusDotDiameter),
            statusDot.heightAnchor.constraint(equalToConstant: Self.statusDotDiameter),
            statusDot.centerYAnchor.constraint(equalTo: subtitleLabel.firstBaselineAnchor, constant: -4),
            subtitleLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 6),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
        let press = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        addGestureRecognizer(press)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.category = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
        setHeader(header)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        refreshAppearance()
    }

    private var lineage: HerdrLineage?

    public func setLineage(_ lineage: HerdrLineage?) {
        self.lineage = lineage
        subtitleLabel.text = lineage?.subtitle ?? header.subtitle
        refreshAccessibility()
        refreshAppearance()
    }

    func setHeader(_ header: TerminalPageHeader) {
        self.header = header
        titleLabel.text = header.title
        subtitleLabel.text = lineage?.subtitle ?? header.subtitle
        refreshAccessibility()
        refreshAppearance()
    }

    func applyLanguage() {
        accessibilityHint = L10n.Terminal.titleHint
        refreshAccessibility()
    }

    func setStatus(_ status: TerminalHeaderStatus) {
        self.status = status
        statusDot.isHidden = false
        refreshAccessibility()
        refreshAppearance()
    }

    private func refreshAccessibility() {
        accessibilityLabel = header.title
        largeContentTitle = header.title
        accessibilityValue = [status?.word, lineage?.subtitle ?? header.subtitle].compactMap { $0 }.joined(separator: ", ")
    }

    @objc private func longPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        onLongPress?()
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { refreshAppearance() }
    }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get { [.button] }
        set { super.accessibilityTraits = newValue }
    }

    override public var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }

    private func refreshAppearance() {
        let category = self.category ?? traitCollection.preferredContentSizeCategory
        // Compact by default (one line each, like a navigation title); accessibility sizes wrap, never truncate.
        let wraps = category.isAccessibilityCategory || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        titleLabel.numberOfLines = wraps ? 0 : 1
        titleLabel.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        subtitleLabel.numberOfLines = wraps ? 0 : 1
        subtitleLabel.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        let typeCategory = TerminalChromeType.category(category)
        titleLabel.font = ShinTypography.font(for: .headline, category: typeCategory)
        titleLabel.textColor = theme.text.uiColor
        subtitleLabel.font = ShinTypography.font(for: .monoMeta, category: typeCategory)
        subtitleLabel.textColor = theme.textSecondary.uiColor
        switch status?.tone {
        case .success: statusDot.backgroundColor = theme.success.uiColor
        case .warning: statusDot.backgroundColor = theme.warning.uiColor
        case .danger: statusDot.backgroundColor = theme.danger.uiColor
        case .idle, nil: statusDot.backgroundColor = theme.textTertiary.uiColor
        }
    }
}
#endif
