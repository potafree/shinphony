#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// Quiet monochrome KeyBar session switcher control (`square.stack`, `textSecondary`, 44×44 pt hit target)
/// with an optional static 6 pt amber Needs-You dot (zero pulse/shadow), single-recognizer Tap + Dual-Trigger
/// Hold/Upward-Drag Scrub, and full VoiceOver custom actions ("Previous Session", "All Sessions").
@MainActor
public final class KeyBarSwitcherButton: UIControl {
    public static let dotDiameter: CGFloat = 6

    public let componentTheme: ShinTheme
    public let iconView = UIImageView()
    public let badgeDot = UIView()
    public let scrubRecognizer = SwitcherPressScrubRecognizer()

    public var onTap: (() -> Void)? {
        didSet { scrubRecognizer.onTap = { [weak self] in self?.handleTap() } }
    }
    public var onScrubBegan: ((CGPoint) -> Void)? {
        didSet { scrubRecognizer.onScrubBegan = { [weak self] pt in self?.onScrubBegan?(pt) } }
    }
    public var onScrubChanged: ((CGPoint) -> Void)? {
        didSet { scrubRecognizer.onScrubChanged = { [weak self] pt in self?.onScrubChanged?(pt) } }
    }
    public var onScrubEnded: ((CGPoint) -> Void)? {
        didSet { scrubRecognizer.onScrubEnded = { [weak self] pt in self?.onScrubEnded?(pt) } }
    }
    public var onScrubCancelled: (() -> Void)? {
        didSet { scrubRecognizer.onScrubCancelled = { [weak self] in self?.onScrubCancelled?() } }
    }
    public var onPreviousSessionAction: (() -> Void)? {
        didSet { rebuildAccessibilityCustomActions() }
    }
    public var onAllSessionsAction: (() -> Void)? {
        didSet { rebuildAccessibilityCustomActions() }
    }
    public var canBeginInteraction: (() -> Bool)? {
        didSet { syncPermitsStart() }
    }
    public var hostCoordinateView: (() -> UIView?)? {
        didSet { scrubRecognizer.coordinateSpaceView = hostCoordinateView }
    }

    public var needsYouCount: Int = 0 {
        didSet {
            guard needsYouCount != oldValue else { return }
            refreshBadge()
        }
    }

    public init(theme: ShinTheme) {
        componentTheme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "terminal.switcher"
        isAccessibilityElement = true
        accessibilityTraits = .button
        showsLargeContentViewer = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.isUserInteractionEnabled = false
        iconView.contentMode = .scaleAspectFit
        iconView.image = UIImage(
            systemName: "square.stack",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
        iconView.tintColor = theme.textSecondary.uiColor
        tintColor = theme.textSecondary.uiColor
        addSubview(iconView)

        badgeDot.translatesAutoresizingMaskIntoConstraints = false
        badgeDot.isUserInteractionEnabled = false
        badgeDot.backgroundColor = theme.warning.uiColor
        badgeDot.layer.cornerRadius = Self.dotDiameter / 2
        badgeDot.isHidden = true
        addSubview(badgeDot)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),
            badgeDot.widthAnchor.constraint(equalToConstant: Self.dotDiameter),
            badgeDot.heightAnchor.constraint(equalToConstant: Self.dotDiameter),
            badgeDot.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: -2),
            badgeDot.topAnchor.constraint(equalTo: iconView.topAnchor, constant: -2),
        ])

        addGestureRecognizer(scrubRecognizer)
        syncPermitsStart()
        applyLanguage()
        refreshBadge()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var isEnabled: Bool {
        didSet {
            if !isEnabled { cancelInteraction() }
            alpha = isEnabled ? 1 : 0.38
        }
    }

    public override var isHidden: Bool {
        didSet {
            if isHidden { cancelInteraction() }
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelInteraction() }
    }

    public func cancelInteraction() {
        scrubRecognizer.cancelActiveInteraction()
    }

    public func applyLanguage() {
        accessibilityLabel = L10n.Terminal.switcherButton
        accessibilityHint = L10n.Terminal.switcherButtonHint
        refreshBadge()
        rebuildAccessibilityCustomActions()
    }

    public override func accessibilityActivate() -> Bool {
        guard isEnabled, !isHidden, canBeginInteraction?() != false else { return false }
        cancelInteraction()
        onTap?()
        return true
    }

    private func handleTap() {
        guard isEnabled, !isHidden, canBeginInteraction?() != false else { return }
        onTap?()
    }

    private func syncPermitsStart() {
        scrubRecognizer.permitsStart = { [weak self] in
            guard let self, self.isEnabled, !self.isHidden else { return false }
            return self.canBeginInteraction?() ?? true
        }
    }

    private func refreshBadge() {
        badgeDot.isHidden = needsYouCount <= 0
        if needsYouCount <= 0 {
            accessibilityValue = nil
        } else if needsYouCount == 1 {
            accessibilityValue = L10n.Terminal.switcherNeedsYouOne
        } else {
            accessibilityValue = L10n.Terminal.switcherNeedsYouCount(needsYouCount)
        }
    }

    private func rebuildAccessibilityCustomActions() {
        var actions: [UIAccessibilityCustomAction] = []
        if let onPreviousSessionAction {
            actions.append(UIAccessibilityCustomAction(name: L10n.Home.cmdPreviousSession) { [weak self] _ in
                guard let self, self.isEnabled, !self.isHidden else { return false }
                self.cancelInteraction()
                onPreviousSessionAction()
                return true
            })
        }
        if let onAllSessionsAction {
            actions.append(UIAccessibilityCustomAction(name: L10n.Home.railAllSessions) { [weak self] _ in
                guard let self, self.isEnabled, !self.isHidden else { return false }
                self.cancelInteraction()
                onAllSessionsAction()
                return true
            })
        }
        accessibilityCustomActions = actions.isEmpty ? nil : actions
    }
}
#endif
