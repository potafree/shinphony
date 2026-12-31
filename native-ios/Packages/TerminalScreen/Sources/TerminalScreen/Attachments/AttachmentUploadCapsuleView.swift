#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

public enum AttachmentRingMode: Equatable, Sendable {
    case hidden
    case indeterminate
    case progress(Double)
    case full
    case check
}

/// The capsule's 22 pt ring: determinate while bytes travel, turning while
/// they are prepared, a full ring at the insert, and the check at the end.
/// The one looping animation is the indeterminate turn (DESIGN.md); Reduce
/// Motion keeps it still.
public final class AttachmentUploadRingView: UIView {
    public private(set) var mode: AttachmentRingMode = .hidden
    private let trackLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private let checkLayer = CAShapeLayer()
    public let color: UIColor

    public init(color: UIColor) {
        self.color = color
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isOpaque = false
        backgroundColor = .clear
        isAccessibilityElement = false

        for layer in [trackLayer, ringLayer, checkLayer] {
            layer.fillColor = UIColor.clear.cgColor
            layer.lineCap = .round
            layer.lineJoin = .round
            self.layer.addSublayer(layer)
        }
        trackLayer.strokeColor = color.withAlphaComponent(0.18).cgColor
        trackLayer.lineWidth = 2
        ringLayer.strokeColor = color.cgColor
        ringLayer.lineWidth = 2
        checkLayer.strokeColor = color.cgColor
        checkLayer.lineWidth = 2
        ringLayer.isHidden = true
        checkLayer.isHidden = true
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public var showsCheck: Bool { mode == .check }

    public var isSpinning: Bool { ringLayer.animation(forKey: "spin") != nil }

    func stopSpin() {
        ringLayer.removeAnimation(forKey: "spin")
    }

    func resumeSpin() {
        updateLayers()
    }

    public func apply(_ mode: AttachmentRingMode) {
        self.mode = mode
        setNeedsLayout()
        updateLayers()
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let line: CGFloat = 2
        let rect = bounds.insetBy(dx: line / 2, dy: line / 2)
        let circle = UIBezierPath(ovalIn: rect)
        trackLayer.frame = bounds
        ringLayer.frame = bounds
        checkLayer.frame = bounds
        trackLayer.path = circle.cgPath
        ringLayer.path = circle.cgPath
        let check = UIBezierPath()
        check.move(to: CGPoint(x: bounds.width * 0.28, y: bounds.height * 0.52))
        check.addLine(to: CGPoint(x: bounds.width * 0.45, y: bounds.height * 0.69))
        check.addLine(to: CGPoint(x: bounds.width * 0.74, y: bounds.height * 0.34))
        checkLayer.path = check.cgPath
        updateLayers()
    }

    private func updateLayers() {
        let turning = mode == .indeterminate
        trackLayer.isHidden = mode == .hidden || mode == .check
        ringLayer.isHidden = mode == .hidden || mode == .check
        checkLayer.isHidden = mode != .check

        switch mode {
        case .hidden:
            break
        case .indeterminate:
            ringLayer.strokeStart = 0
            ringLayer.strokeEnd = 0.28
        case let .progress(value):
            ringLayer.strokeStart = 0
            ringLayer.strokeEnd = CGFloat(min(max(value, 0), 1))
        case .full:
            ringLayer.strokeStart = 0
            ringLayer.strokeEnd = 1
        case .check:
            break
        }

        if turning, !UIAccessibility.isReduceMotionEnabled {
            if ringLayer.animation(forKey: "spin") == nil {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = Double.pi * 2
                spin.duration = 0.9
                spin.repeatCount = .infinity
                ringLayer.add(spin, forKey: "spin")
            }
        } else {
            ringLayer.removeAnimation(forKey: "spin")
        }

        if mode == .check {
            let close = CABasicAnimation(keyPath: "strokeEnd")
            close.fromValue = 0
            close.toValue = 1
            close.duration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.35
            checkLayer.add(close, forKey: "check")
        }
    }
}

/// DESIGN.md › Upload capsule: centred above the key bar, content-sized and
/// at most 360 pt wide, raised fill with a pill silhouette. A 22 pt ring, two
/// lines (`body` 15/500 over `mono-meta`), and a round × with a 44 pt target.
/// The caller owns when it fades; this view keeps one identity from Preparing
/// to the result so the ring can close into the check in place.
public final class AttachmentUploadCapsuleView: UIView {
    public static let maxWidth: CGFloat = ShinCapsuleSurface.maxWidth
    public static let minimumWidth: CGFloat = 120
    public static let keyBarSpacing: CGFloat = ShinCapsuleSurface.barSpacing

    public let componentTheme: ShinTheme
    public let surface: ShinCapsuleSurface
    public let ring: AttachmentUploadRingView
    /// The 28pt local thumbnail chip (TF237 PR-B, Demand A2a), leading the ring
    /// when the capsule state carries local bytes; hidden otherwise.
    public let thumbnailImageView = UIImageView()
    public let primaryLabel = UILabel()
    public let detailLabel = UILabel()
    public let cancelButton = UIButton(type: .custom)
    public var onCancel: (() -> Void)?
    public private(set) var state: AttachmentCapsuleState?

    private let contentStack = UIStackView()
    private let linesStack = UIStackView()
    private let cancelCircle = UIView()
    private let cancelMark = UIImageView()

    public init(theme: ShinTheme) {
        componentTheme = theme
        surface = ShinCapsuleSurface(theme: theme)
        ring = AttachmentUploadRingView(color: theme.text.uiColor)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        accessibilityIdentifier = "terminal.attachment.capsule"

        addSubview(surface)
        surface.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: Self.maxWidth),
            widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumWidth),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        ])

        thumbnailImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailImageView.accessibilityIdentifier = "terminal.attachment.thumbnail"
        thumbnailImageView.contentMode = .scaleAspectFill
        thumbnailImageView.clipsToBounds = true
        thumbnailImageView.layer.cornerRadius = CGFloat(ShinRadius.control)
        thumbnailImageView.layer.cornerCurve = .continuous
        thumbnailImageView.backgroundColor = theme.canvas.uiColor
        thumbnailImageView.isHidden = true
        thumbnailImageView.isAccessibilityElement = false

        primaryLabel.translatesAutoresizingMaskIntoConstraints = false
        primaryLabel.accessibilityIdentifier = "terminal.attachment.primary"
        primaryLabel.font = UIFont.systemFont(
            ofSize: ShinTypography.font(for: .body).pointSize, weight: .medium)
        primaryLabel.textColor = theme.text.uiColor
        primaryLabel.numberOfLines = 1
        primaryLabel.lineBreakMode = .byTruncatingTail
        primaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.accessibilityIdentifier = "terminal.attachment.detail"
        detailLabel.font = ShinTypography.font(for: .monoMeta)
        detailLabel.textColor = theme.textSecondary.uiColor
        detailLabel.numberOfLines = 1
        detailLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        linesStack.axis = .vertical
        linesStack.alignment = .leading
        linesStack.spacing = 2
        linesStack.addArrangedSubview(primaryLabel)
        linesStack.addArrangedSubview(detailLabel)

        cancelCircle.translatesAutoresizingMaskIntoConstraints = false
        cancelCircle.isUserInteractionEnabled = false
        cancelCircle.layer.borderWidth = 0.5
        cancelCircle.layer.borderColor = theme.hairline.uiColor.cgColor
        cancelCircle.backgroundColor = .clear

        cancelMark.translatesAutoresizingMaskIntoConstraints = false
        cancelMark.image = UIImage(
            systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        cancelMark.tintColor = theme.textSecondary.uiColor
        cancelMark.contentMode = .center

        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.accessibilityIdentifier = "terminal.attachment.cancel"
        cancelButton.accessibilityLabel = L10n.Terminal.cancelUpload
        cancelButton.isAccessibilityElement = true
        cancelButton.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        cancelButton.addSubview(cancelCircle)
        cancelCircle.addSubview(cancelMark)
        NSLayoutConstraint.activate([
            cancelButton.widthAnchor.constraint(equalToConstant: ShinHitSize.touch),
            cancelButton.heightAnchor.constraint(equalToConstant: ShinHitSize.touch),
            cancelCircle.widthAnchor.constraint(equalToConstant: 28),
            cancelCircle.heightAnchor.constraint(equalToConstant: 28),
            cancelCircle.centerXAnchor.constraint(equalTo: cancelButton.centerXAnchor),
            cancelCircle.centerYAnchor.constraint(equalTo: cancelButton.centerYAnchor),
            cancelMark.centerXAnchor.constraint(equalTo: cancelCircle.centerXAnchor),
            cancelMark.centerYAnchor.constraint(equalTo: cancelCircle.centerYAnchor)
        ])

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .horizontal
        contentStack.alignment = .center
        contentStack.spacing = 12
        contentStack.addArrangedSubview(thumbnailImageView)
        contentStack.addArrangedSubview(ring)
        NSLayoutConstraint.activate([
            thumbnailImageView.widthAnchor.constraint(equalToConstant: 28),
            thumbnailImageView.heightAnchor.constraint(equalToConstant: 28)
        ])
        contentStack.addArrangedSubview(linesStack)
        contentStack.addArrangedSubview(cancelButton)
        surface.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: ShinCapsuleSurface.contentInsets.leading),
            contentStack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -ShinCapsuleSurface.contentInsets.trailing),
            contentStack.topAnchor.constraint(equalTo: surface.topAnchor, constant: ShinCapsuleSurface.contentInsets.top),
            contentStack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -ShinCapsuleSurface.contentInsets.bottom)
        ])
        linesStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override public func layoutSubviews() {
        super.layoutSubviews()
        cancelCircle.layer.cornerRadius = cancelCircle.bounds.height / 2
    }

    public func apply(_ state: AttachmentCapsuleState) {
        self.state = state
        if let data = state.thumbnailData, let image = UIImage(data: data) {
            thumbnailImageView.image = image
            thumbnailImageView.isHidden = false
        } else {
            thumbnailImageView.image = nil
            thumbnailImageView.isHidden = true
        }
        primaryLabel.text = state.primary
        detailLabel.text = state.detail
        detailLabel.isHidden = state.detail == nil
        detailLabel.lineBreakMode = state.detailIsName ? .byTruncatingMiddle : .byTruncatingTail
        detailLabel.numberOfLines = state.stage == .failed ? 2 : 1
        detailLabel.font = state.stage == .failed
            ? ShinTypography.font(for: .subheadline)
            : ShinTypography.font(for: .monoMeta)

        switch state.stage {
        case .preparing:
            ring.apply(.indeterminate)
        case .uploading:
            ring.apply(state.progress.map { .progress($0) } ?? .indeterminate)
        case .finishing:
            ring.apply(.full)
        case .done:
            ring.apply(.check)
        case .cancelled, .failed:
            ring.apply(.hidden)
        }

        let offersCancel = state.stage == .preparing || state.stage == .uploading
        cancelButton.isHidden = !offersCancel
        cancelButton.isEnabled = offersCancel
        accessibilityLabel = state.spoken
        if state.isResult {
            UIAccessibility.post(notification: .announcement, argument: state.spoken)
        }
    }

    public override var isHidden: Bool {
        didSet {
            if isHidden { ring.stopSpin() } else { ring.resumeSpin() }
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { ring.stopSpin() } else { ring.resumeSpin() }
    }

    public func show() {
        isHidden = false
        alpha = 1
    }

    public func hide(animated: Bool, completion: (() -> Void)? = nil) {
        guard animated, ShinCapsuleSurface.animatesTransitions() else {
            isHidden = true
            alpha = 1
            completion?()
            return
        }
        UIView.animate(withDuration: 0.16, animations: { self.alpha = 0 }, completion: { _ in
            self.isHidden = true
            self.alpha = 1
            completion?()
        })
    }
}
#endif
