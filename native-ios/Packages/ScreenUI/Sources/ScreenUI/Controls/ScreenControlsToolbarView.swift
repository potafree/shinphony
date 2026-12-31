#if canImport(UIKit)
import CoreGraphics
import CoreVideo
import ShinDesign
import ShinL10n
import UIKit

/// Single key button inside `ScreenKeyStripView` (`>= 44×44pt`, Dynamic Type scaling, sticky modifier indicator).
@MainActor
private final class ScreenStripKeyControl: UIControl {
    let specialKey: ScreenSpecialKey
    private(set) var theme: ShinTheme
    private(set) var modifierState: ScreenModifierState = .off
    private let titleLabel = UILabel()
    private let stateDot = UIView()
    private var minHeightConstraint: NSLayoutConstraint!
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?

    init(key: ScreenSpecialKey, theme: ShinTheme) {
        self.specialKey = key
        self.theme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "screen.key.\(key.rawValue)"
        isAccessibilityElement = true
        accessibilityLabel = key.accessibilityTitle

        layer.cornerCurve = .continuous
        layer.cornerRadius = ShinRadius.control

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = key.label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 1
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        stateDot.translatesAutoresizingMaskIntoConstraints = false
        stateDot.isUserInteractionEnabled = false
        stateDot.isHidden = true
        addSubview(stateDot)

        minHeightConstraint = heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            minHeightConstraint,
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.xs)),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.xs)),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            stateDot.widthAnchor.constraint(equalToConstant: 4),
            stateDot.heightAnchor.constraint(equalToConstant: 4),
            stateDot.centerXAnchor.constraint(equalTo: centerXAnchor),
            stateDot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])

        addAction(UIAction { [weak self] _ in
            self?.onTap?()
        }, for: .touchUpInside)

        if key.isModifier {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
            hold.minimumPressDuration = 0.35
            addGestureRecognizer(hold)
        }

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshAppearance()
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        stateDot.layer.cornerRadius = min(CGFloat(ShinRadius.pill), stateDot.bounds.height / 2.0)
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began {
            onLongPress?()
        }
    }

    /// The key's spoken name in the current UI language (#906); the cap text stays the key's own name.
    func applyLanguage() {
        accessibilityLabel = specialKey.accessibilityTitle
        titleLabel.text = specialKey.label
        refreshAppearance()
    }

    func apply(theme: ShinTheme, state: ScreenModifierState, category: UIContentSizeCategory? = nil) {
        self.theme = theme
        self.modifierState = state
        refreshAppearance(explicitCategory: category)
    }

    func refreshAppearance(explicitCategory: UIContentSizeCategory? = nil) {
        let category = explicitCategory ?? traitCollection.preferredContentSizeCategory
        let baseFont = ShinTypography.font(for: .footnote, category: category)
        let isLit = modifierState != .off
        titleLabel.font = UIFont.systemFont(ofSize: baseFont.pointSize, weight: isLit ? .semibold : .medium)
        minHeightConstraint.constant = max(CGFloat(ShinHitSize.touch), ceil(baseFont.lineHeight + 16))

        if isLit {
            backgroundColor = theme.accent.uiColor
            titleLabel.textColor = theme.onAccent.uiColor
            layer.borderWidth = 0
            stateDot.isHidden = modifierState != .locked
            stateDot.backgroundColor = theme.onAccent.uiColor
            accessibilityTraits = [.button, .selected]
            accessibilityValue = modifierState == .locked ? L10n.Screen.modifierLocked : L10n.Screen.modifierOneShot
        } else {
            backgroundColor = theme.surfaceRaised.uiColor
            titleLabel.textColor = theme.text.uiColor
            layer.borderWidth = 0.5
            layer.borderColor = theme.hairline.uiColor.cgColor
            stateDot.isHidden = true
            accessibilityTraits = [.button]
            accessibilityValue = nil
        }
    }
}

/// Action button inside `ScreenControlsToolbarView` (`>= 44×44pt`, icon + optional wrapping label, Dynamic Type ready).
@MainActor
private final class ScreenToolbarItemControl: UIControl {
    private(set) var theme: ShinTheme
    private var symbolName: String
    private var titleText: String?
    private var isActiveState = false
    private var isDestructive = false
    private var isChromeless = false

    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let stack = UIStackView()
    private var minHeightConstraint: NSLayoutConstraint!
    var onTap: (() -> Void)?

    init(
        identifier: String,
        accessibilityTitle: String,
        symbolName: String,
        title: String? = nil,
        destructive: Bool = false,
        chromeless: Bool = false,
        theme: ShinTheme
    ) {
        self.theme = theme
        self.symbolName = symbolName
        self.titleText = title
        self.isDestructive = destructive
        self.isChromeless = chromeless
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = identifier
        isAccessibilityElement = true
        accessibilityLabel = accessibilityTitle

        layer.cornerCurve = .continuous
        layer.cornerRadius = ShinRadius.control

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = CGFloat(ShinSpacing.xs)
        stack.isUserInteractionEnabled = false
        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(titleLabel)
        addSubview(stack)

        minHeightConstraint = heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        let horizontalPad: CGFloat = chromeless
            ? CGFloat(ShinSpacing.md)
            : (title == nil ? CGFloat(ShinSpacing.xs) : CGFloat(ShinSpacing.sm))
        let hugLeading = stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPad)
        let hugTrailing = stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPad)
        hugLeading.priority = chromeless ? .required : .defaultLow
        hugTrailing.priority = chromeless ? .required : .defaultLow
        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            minHeightConstraint,
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: horizontalPad),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -horizontalPad),
            hugLeading,
            hugTrailing,
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: CGFloat(ShinSpacing.xs)),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -CGFloat(ShinSpacing.xs))
        ])

        addAction(UIAction { [weak self] _ in
            self?.onTap?()
        }, for: .touchUpInside)

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshAppearance()
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(
        symbol: String? = nil,
        title: String? = nil,
        accessibilityTitle: String? = nil,
        active: Bool? = nil,
        theme newTheme: ShinTheme? = nil,
        category: UIContentSizeCategory? = nil
    ) {
        if let symbol { symbolName = symbol }
        titleText = title
        if let accessibilityTitle { accessibilityLabel = accessibilityTitle }
        if let active { isActiveState = active }
        if let newTheme { theme = newTheme }
        refreshAppearance(explicitCategory: category)
    }

    func refreshAppearance(explicitCategory: UIContentSizeCategory? = nil) {
        let category = explicitCategory ?? traitCollection.preferredContentSizeCategory
        let font = ShinTypography.font(for: .footnote, category: category)
        titleLabel.font = UIFont.systemFont(ofSize: font.pointSize, weight: isActiveState ? .semibold : .medium)
        titleLabel.text = titleText
        titleLabel.isHidden = (titleText == nil || titleText?.isEmpty == true)

        let iconPointSize = min(22.0, max(15.0, font.pointSize * 1.05))
        let config = UIImage.SymbolConfiguration(pointSize: iconPointSize, weight: .medium)
        iconView.image = UIImage(systemName: symbolName, withConfiguration: config)

        let foreground: ShinColor
        if isChromeless {
            foreground = theme.text
            backgroundColor = .clear
            layer.borderWidth = 0
        } else if isDestructive {
            foreground = theme.danger
            backgroundColor = theme.surfaceRaised.uiColor
            layer.borderWidth = 0.5
            layer.borderColor = theme.hairline.uiColor.cgColor
        } else if isActiveState {
            foreground = theme.text
            backgroundColor = theme.selectedSurface.uiColor
            layer.borderWidth = 0
        } else {
            foreground = theme.text
            backgroundColor = theme.surfaceRaised.uiColor
            layer.borderWidth = 0.5
            layer.borderColor = theme.hairline.uiColor.cgColor
        }

        iconView.tintColor = foreground.uiColor
        titleLabel.textColor = foreground.uiColor
        minHeightConstraint.constant = max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 16))
        accessibilityTraits = isActiveState ? [.button, .selected] : [.button]
    }
}

/// Floating special-keys strip (`Esc`, `Tab`, `Ctrl`, `Alt`, `Cmd`, `←`, `↑`, `↓`, `→`) above the controls bar.
@MainActor
public final class ScreenKeyStripView: UIView {
    public private(set) var theme: ShinTheme
    public let glassEnvironment: ShinGlassEnvironment?
    public var onKeyTap: ((ScreenSpecialKey) -> Void)?
    public var onKeyLongPress: ((ScreenSpecialKey) -> Void)?

    private var glassView: UIVisualEffectView
    private let rowsStack = UIStackView()
    private var keyButtons: [ScreenSpecialKey: ScreenStripKeyControl] = [:]
    private var currentModifiers = ScreenStickyModifiers()
    private var explicitCategory: UIContentSizeCategory?
    private var lastAppliedCategory: UIContentSizeCategory?

    public init(theme: ShinTheme = .appDark, glassEnvironment: ShinGlassEnvironment? = nil) {
        self.theme = theme
        self.glassEnvironment = glassEnvironment
        self.glassView = ShinGlass.makeGlassView(
            theme: theme,
            radius: ShinRadius.cardContinuous,
            environment: glassEnvironment
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "screen.keyStrip"
        backgroundColor = .clear

        installGlassBackground()

        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.axis = .vertical
        rowsStack.alignment = .fill
        rowsStack.spacing = CGFloat(ShinSpacing.xs)
        addSubview(rowsStack)

        NSLayoutConstraint.activate([
            rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.sm)),
            rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.sm)),
            rowsStack.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.sm)),
            rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.sm))
        ])

        for key in ScreenSpecialKey.allCases {
            let btn = ScreenStripKeyControl(key: key, theme: theme)
            btn.onTap = { [weak self] in
                self?.onKeyTap?(key)
            }
            btn.onLongPress = { [weak self] in
                self?.onKeyLongPress?(key)
            }
            keyButtons[key] = btn
        }

        rebuildKeyRows(for: effectiveCategory)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.explicitCategory = nil
            self.rebuildKeyRows(for: self.effectiveCategory)
            self.syncModifiers(self.currentModifiers)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var effectiveCategory: UIContentSizeCategory {
        explicitCategory ?? traitCollection.preferredContentSizeCategory
    }

    public func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard explicitCategory != category || lastAppliedCategory != category else { return }
        explicitCategory = category
        rebuildKeyRows(for: category)
        syncModifiers(currentModifiers)
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        glassView.frame = bounds
        let current = effectiveCategory
        if lastAppliedCategory != current {
            rebuildKeyRows(for: current)
            syncModifiers(currentModifiers)
        }
        updateFallbackShadow()
    }

    public func apply(theme newTheme: ShinTheme) {
        theme = newTheme
        glassView.removeFromSuperview()
        glassView = ShinGlass.makeGlassView(
            theme: newTheme,
            radius: ShinRadius.cardContinuous,
            environment: glassEnvironment
        )
        installGlassBackground()
        syncModifiers(currentModifiers)
        setNeedsLayout()
    }

    /// Every key's spoken name and modifier state in the current UI language (#906).
    public func applyLanguage() {
        keyButtons.values.forEach { $0.applyLanguage() }
        syncModifiers(currentModifiers)
    }

    public func syncModifiers(_ modifiers: ScreenStickyModifiers) {
        currentModifiers = modifiers
        let category = effectiveCategory
        for (key, button) in keyButtons {
            let state = key.isModifier ? modifiers.state(of: key.keysym) : .off
            button.apply(theme: theme, state: state, category: category)
        }
    }

    private func installGlassBackground() {
        glassView.translatesAutoresizingMaskIntoConstraints = true
        glassView.isUserInteractionEnabled = false
        insertSubview(glassView, at: 0)
        updateFallbackShadow()
    }

    private func updateFallbackShadow() {
        if ShinGlass.isOpaqueFallback(glassView) && !theme.isDark && bounds.width > 0 && bounds.height > 0 {
            layer.shadowColor = ShinColor.black.withAlpha(0.16).uiColor.cgColor
            layer.shadowOpacity = 1
            layer.shadowRadius = 14
            layer.shadowOffset = CGSize(width: 0, height: 5)
            layer.shadowPath = UIBezierPath(
                roundedRect: bounds,
                cornerRadius: CGFloat(ShinRadius.cardContinuous)
            ).cgPath
        } else {
            layer.shadowOpacity = 0
        }
    }

    private func rebuildKeyRows(for category: UIContentSizeCategory) {
        let isAX = category.isAccessibilityCategory
        lastAppliedCategory = category

        for sub in rowsStack.arrangedSubviews {
            rowsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let groups: [[ScreenSpecialKey]]
        if isAX {
            groups = [
                [.escape, .tab, .control],
                [.alt, .command, .left],
                [.up, .down, .right]
            ]
        } else {
            groups = [
                [.escape, .tab, .control, .alt, .command],
                [.left, .up, .down, .right]
            ]
        }

        for rowKeys in groups {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.alignment = .fill
            row.spacing = CGFloat(ShinSpacing.xs)
            for key in rowKeys {
                if let btn = keyButtons[key] {
                    btn.removeFromSuperview()
                    btn.refreshAppearance(explicitCategory: category)
                    row.addArrangedSubview(btn)
                }
            }
            rowsStack.addArrangedSubview(row)
        }
    }
}

/// Collapsible floating controls toolbar over `ScreenViewController` (`NR-89`).
@MainActor
public final class ScreenControlsToolbarView: UIView {
    public let controls: ScreenControlsController
    public private(set) var theme: ShinTheme
    public let glassEnvironment: ShinGlassEnvironment?
    public var onHostStatusTap: (() -> Void)?

    private var glassView: UIVisualEffectView
    private let contentStack = UIStackView()
    private var stackLeadingConstraint: NSLayoutConstraint!
    private var stackTrailingConstraint: NSLayoutConstraint!
    private var stackTopConstraint: NSLayoutConstraint!
    private var stackBottomConstraint: NSLayoutConstraint!

    private let expandButton: ScreenToolbarItemControl
    private let modeButton: ScreenToolbarItemControl
    private let qualityButton: ScreenToolbarItemControl
    private let collapseButton: ScreenToolbarItemControl
    private let keysButton: ScreenToolbarItemControl
    private let clipboardButton: ScreenToolbarItemControl
    private let voiceButton: ScreenToolbarItemControl
    private let fitButton: ScreenToolbarItemControl
    private let hostStatusButton: ScreenToolbarItemControl
    private let disconnectButton: ScreenToolbarItemControl

    private var currentZoom: CGFloat = 1.0
    private var explicitCategory: UIContentSizeCategory?
    private var lastCollapsedState: Bool?
    private var lastAppliedCategory: UIContentSizeCategory?
    private var lastStateSnapshot: ToolbarStateSnapshot?
    private var appliedGlassShape: ShinGlassShape?

    private static func glassShape(collapsed: Bool) -> ShinGlassShape {
        collapsed ? .capsuleMax(ShinRadius.pill) : .rounded(ShinRadius.cardContinuous)
    }

    /// Immutable, `Equatable` snapshot of everything `syncState(zoom:)` renders, so an unchanged snapshot is a
    /// 0-cost early return (`#855` P0-1) instead of reconfiguring all ten buttons and looking up SF Symbols.
    private struct ToolbarStateSnapshot: Equatable {
        var isCollapsed: Bool
        var inputMode: ScreenInputMode
        var qualityChoice: ScreenQualityChoice
        var isKeyStripVisible: Bool
        var isZoomed: Bool
        var zoomTenths: Int
        var category: UIContentSizeCategory
        var theme: ShinTheme
    }

    /// Benchmark seam (`#855` P0-1): how many toolbar buttons were reconfigured. Must stay flat during
    /// streaming, cursor moves and drags; a genuine state/theme change is the only thing that may move it.
    public private(set) var buttonConfigureCount = 0

    public func resetBenchmarkCounters() {
        buttonConfigureCount = 0
    }

    public init(
        controls: ScreenControlsController,
        theme: ShinTheme = .appDark,
        glassEnvironment: ShinGlassEnvironment? = nil
    ) {
        self.controls = controls
        self.theme = theme
        self.glassEnvironment = glassEnvironment
        self.glassView = ShinGlass.makeGlassView(
            theme: theme,
            radius: ShinRadius.cardContinuous,
            shape: Self.glassShape(collapsed: controls.isCollapsed),
            environment: glassEnvironment
        )

        self.expandButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.expand",
            accessibilityTitle: L10n.Screen.expandControls,
            symbolName: "slider.horizontal.below.rectangle",
            title: L10n.Screen.controls,
            chromeless: true,
            theme: theme
        )
        self.modeButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.mode",
            accessibilityTitle: L10n.Screen.inputMode,
            symbolName: "rectangle.and.hand.point.up.left",
            title: controls.inputMode.label,
            theme: theme
        )
        self.qualityButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.quality",
            accessibilityTitle: L10n.Screen.videoQuality,
            symbolName: "sparkles.tv",
            title: controls.qualityChoice.label,
            theme: theme
        )
        self.collapseButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.collapse",
            accessibilityTitle: L10n.Screen.collapseControls,
            symbolName: "chevron.down",
            theme: theme
        )
        self.keysButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.keys",
            accessibilityTitle: L10n.Screen.specialKeys,
            symbolName: "keyboard",
            theme: theme
        )
        self.clipboardButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.clipboard",
            accessibilityTitle: L10n.Screen.syncClipboard,
            symbolName: "doc.on.clipboard",
            theme: theme
        )
        self.voiceButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.voice",
            accessibilityTitle: L10n.Screen.voiceToScreen,
            symbolName: "mic",
            theme: theme
        )
        self.fitButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.fit",
            accessibilityTitle: L10n.Screen.fitScreen,
            symbolName: "arrow.down.right.and.arrow.up.left",
            theme: theme
        )
        self.hostStatusButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.hostStatus",
            accessibilityTitle: L10n.Screen.hookScreenHost,
            symbolName: "server.rack",
            theme: theme
        )
        self.disconnectButton = ScreenToolbarItemControl(
            identifier: "screen.toolbar.disconnect",
            accessibilityTitle: L10n.Screen.disconnect,
            symbolName: "xmark.circle",
            destructive: true,
            theme: theme
        )

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "screen.controlsToolbar"
        backgroundColor = .clear

        installGlassBackground()

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = CGFloat(ShinSpacing.xs)
        addSubview(contentStack)

        stackLeadingConstraint = contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.sm))
        stackTrailingConstraint = contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.sm))
        stackTopConstraint = contentStack.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.sm))
        stackBottomConstraint = contentStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.sm))
        NSLayoutConstraint.activate([
            stackLeadingConstraint,
            stackTrailingConstraint,
            stackTopConstraint,
            stackBottomConstraint
        ])

        wireButtonActions()
        rebuildLayout()
        syncState(zoom: 1.0)

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.explicitCategory = nil
            self.rebuildLayout()
            self.syncState(zoom: self.currentZoom)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var effectiveCategory: UIContentSizeCategory {
        explicitCategory ?? traitCollection.preferredContentSizeCategory
    }

    public func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard explicitCategory != category || lastAppliedCategory != category else { return }
        explicitCategory = category
        rebuildLayout()
        syncState(zoom: currentZoom)
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        glassView.frame = bounds
        let radius = controls.isCollapsed
            ? min(CGFloat(ShinRadius.pill), bounds.height / 2.0)
            : CGFloat(ShinRadius.cardContinuous)
        if ShinGlass.isOpaqueFallback(glassView) {
            glassView.layer.cornerRadius = radius
            glassView.layer.cornerCurve = .continuous
        } else {
            // Glass: the native corner configuration (capsule collapsed, card expanded); never a layer radius.
            let shape = Self.glassShape(collapsed: controls.isCollapsed)
            if appliedGlassShape != shape {
                appliedGlassShape = shape
                ShinGlass.updateShape(shape, of: glassView)
            }
        }

        let current = effectiveCategory
        if lastAppliedCategory != current || lastCollapsedState != controls.isCollapsed {
            rebuildLayout()
            syncState(zoom: currentZoom)
        }
        updateFallbackShadow(radius: radius)
    }

    public func apply(theme newTheme: ShinTheme) {
        theme = newTheme
        glassView.removeFromSuperview()
        glassView = ShinGlass.makeGlassView(
            theme: newTheme,
            radius: ShinRadius.cardContinuous,
            shape: Self.glassShape(collapsed: controls.isCollapsed),
            environment: glassEnvironment
        )
        appliedGlassShape = nil
        installGlassBackground()
        syncState(zoom: currentZoom)
        setNeedsLayout()
    }

    /// Relabels every toolbar control in the current UI language (#906).
    public func applyLanguage() {
        lastStateSnapshot = nil
        syncState(zoom: currentZoom)
    }

    public func syncState(zoom: CGFloat) {
        currentZoom = zoom
        let category = effectiveCategory
        let snapshot = ToolbarStateSnapshot(
            isCollapsed: controls.isCollapsed,
            inputMode: controls.inputMode,
            qualityChoice: controls.qualityChoice,
            isKeyStripVisible: controls.isKeyStripVisible,
            isZoomed: zoom > 1.01,
            zoomTenths: Int((zoom * 10).rounded()),
            category: category,
            theme: theme
        )
        if snapshot == lastStateSnapshot {
            return
        }
        lastStateSnapshot = snapshot
        if lastCollapsedState != controls.isCollapsed || lastAppliedCategory != category {
            rebuildLayout()
        }
        buttonConfigureCount += 10

        let modeSymbol = controls.inputMode == .trackpad
            ? "rectangle.and.hand.point.up.left"
            : "hand.point.up.left"
        expandButton.configure(
            symbol: modeSymbol,
            title: L10n.Screen.controls,
            accessibilityTitle: L10n.Screen.expandControls,
            active: false,
            theme: theme,
            category: category
        )
        modeButton.configure(
            symbol: modeSymbol,
            title: controls.inputMode.label,
            accessibilityTitle: L10n.Screen.inputModeValue(controls.inputMode.label),
            active: controls.inputMode == .trackpad,
            theme: theme,
            category: category
        )
        qualityButton.configure(
            symbol: "sparkles.tv",
            title: controls.qualityChoice.label,
            accessibilityTitle: L10n.Screen.videoQualityValue(controls.qualityChoice.label),
            active: controls.qualityChoice != .auto,
            theme: theme,
            category: category
        )
        collapseButton.configure(
            symbol: "chevron.down",
            title: nil,
            accessibilityTitle: L10n.Screen.collapseControls,
            active: false,
            theme: theme,
            category: category
        )
        keysButton.configure(
            symbol: "keyboard",
            title: nil,
            accessibilityTitle: L10n.Screen.specialKeys,
            active: controls.isKeyStripVisible,
            theme: theme,
            category: category
        )
        clipboardButton.configure(
            symbol: "doc.on.clipboard",
            title: nil,
            accessibilityTitle: L10n.Screen.syncClipboard,
            active: false,
            theme: theme,
            category: category
        )
        voiceButton.configure(
            symbol: "mic",
            title: nil,
            accessibilityTitle: L10n.Screen.voiceToScreen,
            active: false,
            theme: theme,
            category: category
        )
        let isZoomed = zoom > 1.01
        fitButton.configure(
            symbol: "arrow.down.right.and.arrow.up.left",
            title: nil,
            accessibilityTitle: isZoomed
                ? L10n.Screen.resetZoom(Double(zoom))
                : L10n.Screen.fitScreen,
            active: isZoomed,
            theme: theme,
            category: category
        )
        hostStatusButton.configure(
            symbol: "server.rack",
            title: nil,
            accessibilityTitle: L10n.Screen.hookScreenHost,
            active: false,
            theme: theme,
            category: category
        )
        disconnectButton.configure(
            symbol: "xmark.circle",
            title: nil,
            accessibilityTitle: L10n.Screen.disconnect,
            active: false,
            theme: theme,
            category: category
        )
    }

    private func wireButtonActions() {
        expandButton.onTap = { [weak self] in
            self?.controls.setCollapsed(false)
        }
        modeButton.onTap = { [weak self] in
            self?.controls.toggleInputMode()
        }
        qualityButton.onTap = { [weak self] in
            guard let self else { return }
            let all = ScreenQualityChoice.allCases
            let currentIdx = all.firstIndex(of: self.controls.qualityChoice) ?? 0
            let next = all[(currentIdx + 1) % all.count]
            self.controls.selectQuality(next)
        }
        collapseButton.onTap = { [weak self] in
            self?.controls.setCollapsed(true)
        }
        keysButton.onTap = { [weak self] in
            self?.controls.toggleKeyStrip()
        }
        clipboardButton.onTap = { [weak self] in
            self?.controls.syncClipboardToRemote()
        }
        voiceButton.onTap = { [weak self] in
            self?.controls.requestVoiceInput()
        }
        fitButton.onTap = { [weak self] in
            self?.controls.resetZoomToFit()
        }
        hostStatusButton.onTap = { [weak self] in
            self?.onHostStatusTap?()
        }
        disconnectButton.onTap = { [weak self] in
            self?.controls.disconnect()
        }
    }

    private func rebuildLayout() {
        let isCollapsed = controls.isCollapsed
        let category = effectiveCategory
        let isAX = category.isAccessibilityCategory
        lastCollapsedState = isCollapsed
        lastAppliedCategory = category

        for sub in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let allControls = [
            expandButton, modeButton, qualityButton, collapseButton,
            keysButton, clipboardButton, voiceButton, fitButton,
            hostStatusButton, disconnectButton
        ]
        for control in allControls {
            control.removeFromSuperview()
        }

        if isCollapsed {
            stackLeadingConstraint.constant = CGFloat(ShinSpacing.xs)
            stackTrailingConstraint.constant = -CGFloat(ShinSpacing.xs)
            stackTopConstraint.constant = 2
            stackBottomConstraint.constant = -2
            contentStack.addArrangedSubview(expandButton)
            return
        }

        stackLeadingConstraint.constant = CGFloat(ShinSpacing.sm)
        stackTrailingConstraint.constant = -CGFloat(ShinSpacing.sm)
        stackTopConstraint.constant = CGFloat(ShinSpacing.sm)
        stackBottomConstraint.constant = -CGFloat(ShinSpacing.sm)

        if isAX {
            contentStack.addArrangedSubview(modeButton)

            let qualityRow = UIStackView(arrangedSubviews: [qualityButton, collapseButton])
            qualityRow.axis = .horizontal
            qualityRow.alignment = .fill
            qualityRow.spacing = CGFloat(ShinSpacing.xs)
            collapseButton.setContentHuggingPriority(.required, for: .horizontal)
            contentStack.addArrangedSubview(qualityRow)

            let actionsRow1 = UIStackView(arrangedSubviews: [keysButton, clipboardButton, voiceButton])
            actionsRow1.axis = .horizontal
            actionsRow1.distribution = .fillEqually
            actionsRow1.spacing = CGFloat(ShinSpacing.xs)
            contentStack.addArrangedSubview(actionsRow1)

            let actionsRow2 = UIStackView(arrangedSubviews: [fitButton, hostStatusButton, disconnectButton])
            actionsRow2.axis = .horizontal
            actionsRow2.distribution = .fillEqually
            actionsRow2.spacing = CGFloat(ShinSpacing.xs)
            contentStack.addArrangedSubview(actionsRow2)
        } else {
            let topRow = UIStackView(arrangedSubviews: [modeButton, qualityButton, collapseButton])
            topRow.axis = .horizontal
            topRow.alignment = .fill
            topRow.spacing = CGFloat(ShinSpacing.xs)
            modeButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
            qualityButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
            collapseButton.setContentHuggingPriority(.required, for: .horizontal)
            let equalWidth = modeButton.widthAnchor.constraint(equalTo: qualityButton.widthAnchor)
            equalWidth.priority = .defaultHigh
            equalWidth.isActive = true
            contentStack.addArrangedSubview(topRow)

            let bottomRow = UIStackView(arrangedSubviews: [
                keysButton, clipboardButton, voiceButton, fitButton, hostStatusButton, disconnectButton
            ])
            bottomRow.axis = .horizontal
            bottomRow.distribution = .fillEqually
            bottomRow.alignment = .fill
            bottomRow.spacing = CGFloat(ShinSpacing.xs)
            contentStack.addArrangedSubview(bottomRow)
        }
    }

    private func installGlassBackground() {
        glassView.translatesAutoresizingMaskIntoConstraints = true
        glassView.isUserInteractionEnabled = false
        insertSubview(glassView, at: 0)
    }

    private func updateFallbackShadow(radius: CGFloat) {
        if ShinGlass.isOpaqueFallback(glassView) && !theme.isDark && bounds.width > 0 && bounds.height > 0 {
            layer.shadowColor = ShinColor.black.withAlpha(0.16).uiColor.cgColor
            layer.shadowOpacity = 1
            layer.shadowRadius = 14
            layer.shadowOffset = CGSize(width: 0, height: 5)
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        } else {
            layer.shadowOpacity = 0
        }
    }
}

/// Visual region magnifier / zoom lens drawn over `ScreenVideoView` showing live magnified remote pixels.
@MainActor
public final class ScreenMagnifierLensView: UIView {
    private let previewImageView = UIImageView()
    private let badgeContainer = UIView()
    private let badgeLabel = UILabel()

    public init(theme: ShinTheme = .appDark) {
        super.init(frame: .zero)
        accessibilityIdentifier = "screen.magnifierLens"
        isUserInteractionEnabled = false
        isHidden = true
        clipsToBounds = true
        layer.cornerCurve = .continuous
        layer.cornerRadius = ShinRadius.cardContinuous
        layer.borderWidth = 1.5
        backgroundColor = theme.raised.uiColor

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.contentMode = .scaleToFill
        previewImageView.clipsToBounds = true
        addSubview(previewImageView)

        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.layer.cornerCurve = .continuous
        addSubview(badgeContainer)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.textAlignment = .center
        badgeContainer.addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            previewImageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            previewImageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            previewImageView.topAnchor.constraint(equalTo: topAnchor),
            previewImageView.bottomAnchor.constraint(equalTo: bottomAnchor),

            badgeContainer.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.xs)),
            badgeContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.xs)),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: CGFloat(ShinSpacing.sm)),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -CGFloat(ShinSpacing.sm)),
            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func layoutSubviews() {
        super.layoutSubviews()
        badgeContainer.layer.cornerRadius = min(CGFloat(ShinRadius.pill), badgeContainer.bounds.height / 2.0)
    }

    public func apply(
        magnifier: ScreenRegionMagnifier,
        frame pixelFrame: ScreenPixelFrame? = nil,
        frameSize: CGSize = .zero,
        theme: ShinTheme,
        in viewSize: CGSize
    ) {
        guard magnifier.isActive, viewSize.width > 0, viewSize.height > 0 else {
            isHidden = true
            previewImageView.image = nil
            return
        }
        isHidden = false
        frame = magnifier.lensRectInView(viewSize: viewSize)
        backgroundColor = theme.raised.uiColor
        layer.borderColor = theme.border.uiColor.cgColor

        badgeContainer.backgroundColor = theme.raised.withAlpha(0.88).uiColor
        badgeLabel.font = ShinTypography.font(for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
        badgeLabel.textColor = theme.text.uiColor
        badgeLabel.text = L10n.Screen.magnifierBadge(Double(magnifier.magnification))

        if let pixelFrame {
            let effectiveFrameSize = (frameSize.width > 0 && frameSize.height > 0)
                ? frameSize
                : CGSize(width: pixelFrame.width, height: pixelFrame.height)
            let src = magnifier.sourceRegionInFrame(frameSize: effectiveFrameSize)
            previewImageView.image = Self.cropImage(from: pixelFrame, region: src, fullFrameSize: effectiveFrameSize)
        } else {
            previewImageView.image = nil
        }
        setNeedsLayout()
    }

    private static func cropImage(
        from pixelFrame: ScreenPixelFrame,
        region: CGRect,
        fullFrameSize: CGSize
    ) -> UIImage? {
        let buf = pixelFrame.pixelBuffer
        let bufW = pixelFrame.width
        let bufH = pixelFrame.height
        guard bufW > 1, bufH > 1, fullFrameSize.width > 0, fullFrameSize.height > 0 else { return nil }

        let scaleX = CGFloat(bufW) / fullFrameSize.width
        let scaleY = CGFloat(bufH) / fullFrameSize.height
        let x0 = min(bufW - 1, max(0, Int((region.minX * scaleX).rounded(.down))))
        let y0 = min(bufH - 1, max(0, Int((region.minY * scaleY).rounded(.down))))
        let cw = min(bufW - x0, max(1, Int((region.width * scaleX).rounded())))
        let ch = min(bufH - y0, max(1, Int((region.height * scaleY).rounded())))

        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buf) else { return nil }
        let srcStride = CVPixelBufferGetBytesPerRow(buf)
        let dstStride = cw * 4
        var rgbaBytes = [UInt8](repeating: 0, count: dstStride * ch)
        for rowIdx in 0..<ch {
            let srcRow = base.advanced(by: (y0 + rowIdx) * srcStride + x0 * 4).assumingMemoryBound(to: UInt8.self)
            let dstOffset = rowIdx * dstStride
            for colIdx in 0..<cw {
                let s = colIdx * 4
                let d = dstOffset + s
                rgbaBytes[d] = srcRow[s + 2]
                rgbaBytes[d + 1] = srcRow[s + 1]
                rgbaBytes[d + 2] = srcRow[s]
                rgbaBytes[d + 3] = 255
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(rgbaBytes) as CFData),
              let cg = CGImage(
                  width: cw,
                  height: ch,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: dstStride,
                  space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }
}
#endif
