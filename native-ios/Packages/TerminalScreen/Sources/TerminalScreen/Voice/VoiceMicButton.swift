#if canImport(UIKit)
import ShinDesign
import ShinL10n
import ShinVoice
import UIKit

/// The key-bar microphone (DESIGN.md › Key Bar): a round accent control, the
/// one highlighted action of the bar. Hold to talk (drag up to cancel) or tap
/// to toggle. It is the press-and-hold control, so it carries no tooltip (R07):
/// VoiceOver gets the label and the hint instead.
@MainActor
public final class VoiceMicButton: UIControl {
    /// How far up a hold must travel before releasing cancels the recording.
    public static let cancelDistance: CGFloat = 72
    /// Shorter than the system's 500 ms: talking should feel immediate.
    public static let holdDelay: TimeInterval = 0.22

    public let componentTheme: ShinTheme
    public let controller: VoiceInputController
    public let circleView = UIView()
    public let iconView = UIImageView()
    public let spinner = UIActivityIndicatorView(style: .medium)

    /// Pinned in the key bar: the visible circle grows to 40 pt.
    public var prominent: Bool {
        didSet { applyShape(); refreshAppearance() }
    }

    public var onHoldStart: (() -> Void)?
    public var onRelease: (() -> Void)?
    public var onTap: (() -> Void)?
    /// Fires immediately on touch-down so sibling KeyBar controls can enforce mutual exclusion.
    public var onTouchDown: (() -> Void)?

    public private(set) lazy var longPress: UILongPressGestureRecognizer = {
        let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        recognizer.minimumPressDuration = Self.holdDelay
        return recognizer
    }()
    public private(set) lazy var tapRecognizer: UITapGestureRecognizer = {
        UITapGestureRecognizer(target: self, action: #selector(handleTap))
    }()

    private var holding = false
    private var holdStart: CGPoint = .zero
    private var circleSize: NSLayoutConstraint?

    public var longPressDuration: TimeInterval { longPress.minimumPressDuration }

    public init(theme: ShinTheme, controller: VoiceInputController, prominent: Bool = false) {
        componentTheme = theme
        self.controller = controller
        self.prominent = prominent
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = L10n.Terminal.voiceInput
        accessibilityHint = L10n.Terminal.voiceInputHint

        circleView.translatesAutoresizingMaskIntoConstraints = false
        circleView.isUserInteractionEnabled = false
        circleView.layer.masksToBounds = true
        addSubview(circleView)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        circleView.addSubview(iconView)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        spinner.color = theme.accent.uiColor
        circleView.addSubview(spinner)

        let size = circleView.widthAnchor.constraint(equalToConstant: 36)
        circleSize = size
        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            circleView.centerXAnchor.constraint(equalTo: centerXAnchor),
            circleView.centerYAnchor.constraint(equalTo: centerYAnchor),
            size,
            circleView.heightAnchor.constraint(equalTo: circleView.widthAnchor),
            iconView.centerXAnchor.constraint(equalTo: circleView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: circleView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),
            spinner.centerXAnchor.constraint(equalTo: circleView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: circleView.centerYAnchor),
        ])

        addGestureRecognizer(longPress)
        addGestureRecognizer(tapRecognizer)

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _: UITraitCollection) in self.refreshAppearance()
        }
        applyShape()
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if isEnabled { onTouchDown?() }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        circleView.layer.cornerRadius = circleView.bounds.height / 2
    }

    public func refreshAppearance() {
        let active = controller.recording
        let working = controller.phase == .transcribing || controller.phase == .polishing
        circleView.backgroundColor = active
            ? componentTheme.accent.uiColor
            : componentTheme.accentSubtle.uiColor
        let foreground = active ? componentTheme.canvas : componentTheme.accent
        iconView.tintColor = foreground.uiColor
        iconView.image = UIImage(
            systemName: active ? "mic.fill" : "mic",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
        spinner.color = foreground.uiColor
        if working {
            spinner.startAnimating()
            iconView.isHidden = true
        } else {
            spinner.stopAnimating()
            iconView.isHidden = false
        }
        accessibilityLabel = active ? L10n.Terminal.stopVoiceInput : L10n.Terminal.voiceInput
        accessibilityTraits = active ? [.button, .selected] : [.button]
        if !isEnabled { accessibilityTraits.insert(.notEnabled) }
        alpha = isEnabled ? 1 : 0.38
    }

    public override var isEnabled: Bool {
        didSet { refreshAppearance() }
    }

    private func applyShape() {
        circleSize?.constant = prominent ? 40 : 36
        setNeedsLayout()
    }

    // MARK: - Gestures

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard isEnabled else { return }
            holding = true
            holdStart = recognizer.location(in: self)
            // A recognized hold must not also fire the tap on touch-up.
            tapRecognizer.isEnabled = false
            onHoldStart?()
        case .changed:
            guard holding else { return }
            let dy = recognizer.location(in: self).y - holdStart.y
            controller.armCancel(dy < -Self.cancelDistance)
        case .ended, .cancelled, .failed:
            guard holding else { return }
            holding = false
            onRelease?()
            // Re-enable from the next run loop so this touch's tap stays blocked.
            DispatchQueue.main.async { [weak self] in self?.tapRecognizer.isEnabled = true }
        default:
            break
        }
    }

    @objc private func handleTap() {
        guard isEnabled, !holding else { return }
        onTap?()
    }

    // MARK: - Test seams (same handlers the recognizers call)

    public func beginHoldForTesting() {
        holding = true
        onHoldStart?()
    }

    public func updateHoldForTesting(translationY: CGFloat) {
        guard holding else { return }
        controller.armCancel(translationY < -Self.cancelDistance)
    }

    public func endHoldForTesting() {
        guard holding else { return }
        holding = false
        onRelease?()
    }

    public func tapForTesting() {
        guard isEnabled, !holding else { return }
        onTap?()
    }
}
#endif
