import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// The ring on the Next Step pill: an accent arc over a hairline track for `done / total`.
@MainActor
public final class NextStepProgressRing: UIView {
    public let done: Int
    public let total: Int
    private let trackColor: UIColor
    private let progressColor: UIColor

    init(theme: ShinTheme, done: Int, total: Int) {
        self.done = done
        self.total = total
        trackColor = theme.border.uiColor
        progressColor = theme.accent.uiColor
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isAccessibilityElement = false
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 20).isActive = true
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public func draw(_ rect: CGRect) {
        let inset = rect.insetBy(dx: 1.5, dy: 1.5)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(inset.width, inset.height) / 2
        let track = UIBezierPath(arcCenter: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        trackColor.setStroke()
        track.lineWidth = 2.5
        track.stroke()
        let fraction = total > 0 ? min(max(Double(done) / Double(total), 0), 1) : 0
        guard fraction > 0 else { return }
        let arc = UIBezierPath(
            arcCenter: center, radius: radius,
            startAngle: -.pi / 2, endAngle: -.pi / 2 + .pi * 2 * CGFloat(fraction), clockwise: true)
        arc.lineWidth = 2.5
        arc.lineCapStyle = .round
        progressColor.setStroke()
        arc.stroke()
    }
}

/// D5: the compact, dismissible post-pair Next Step pill on Home — a progress ring `n/4`, one
/// contextual action and a close button, on a `ShinGlass` pill (opaque fallback when glass is off).
@MainActor
public final class NextStepPillView: UIView {
    public let glassView: UIVisualEffectView
    public let progressRing: NextStepProgressRing
    public let progressLabel: UILabel
    public let actionButton: ShinTextAction
    public let closeButton: ShinIconButton

    private let row = UIStackView()
    private let column = UIStackView()
    private let progressRow = UIStackView()
    private let spacer = UIView()

    public init(theme: ShinTheme, pill: NextStepPill, environment: ShinGlassEnvironment? = nil,
                onAction: @escaping (String) -> Void, onDismiss: @escaping () -> Void) {
        glassView = ShinGlass.makeGlassView(
            style: .regular, theme: theme, radius: 28, shape: .capsuleMax(28), interactive: true,
            environment: environment)
        progressRing = NextStepProgressRing(theme: theme, done: pill.done, total: pill.total)
        progressRing.accessibilityIdentifier = "nextStep.ring"
        let count = StartLabel(pill.progressText, role: .caption, color: theme.textSecondary,
                               identifier: "nextStep.count")
        count.accessibilityLabel = L10n.Onboarding.pillCount(pill.done, pill.total)
        progressLabel = count
        actionButton = ShinTextAction(theme: theme, title: pill.actionTitle, link: true) { onAction(pill.stepID) }
        actionButton.accessibilityIdentifier = "nextStep.action"
        actionButton.accessibilityHint = L10n.Onboarding.pillNext(pill.title)
        closeButton = ShinIconButton(theme: theme, systemImage: "xmark", label: L10n.Onboarding.pillDismiss, onTap: onDismiss)
        closeButton.accessibilityIdentifier = "nextStep.close"

        super.init(frame: .zero)
        accessibilityIdentifier = "nextStep.pill"
        addSubview(glassView)
        NSLayoutConstraint.activate([
            glassView.topAnchor.constraint(equalTo: topAnchor),
            glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        progressRow.axis = .horizontal
        progressRow.alignment = .center
        progressRow.spacing = CGFloat(ShinSpacing.xs)
        progressRow.addArrangedSubview(progressRing)
        progressRow.addArrangedSubview(progressLabel)
        progressRow.setContentHuggingPriority(.required, for: .horizontal)
        progressRow.setContentCompressionResistancePriority(.required, for: .horizontal)

        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        closeButton.setContentHuggingPriority(.required, for: .horizontal)
        closeButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        // One line: ring, count, the action, close. At accessibility sizes the action takes its own line under
        // the count and the close button, so nothing is squeezed or clipped (F3).
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.sm)
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = 0
        column.addArrangedSubview(row)
        column.translatesAutoresizingMaskIntoConstraints = false
        glassView.contentView.addSubview(column)
        let padL = CGFloat(ShinSpacing.md)
        let padR = CGFloat(ShinSpacing.xs)
        let padV = CGFloat(ShinSpacing.xs)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: glassView.contentView.topAnchor, constant: padV),
            column.bottomAnchor.constraint(equalTo: glassView.contentView.bottomAnchor, constant: -padV),
            column.leadingAnchor.constraint(equalTo: glassView.contentView.leadingAnchor, constant: padL),
            column.trailingAnchor.constraint(equalTo: glassView.contentView.trailingAnchor, constant: -padR)
        ])
        refreshAxis()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshAxis()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if stacked != PairingPageSupport.effectiveCategory(for: self).isAccessibilityCategory { refreshAxis() }
        // A capsule on one line; a card once the action has its own line (a two-line capsule is a blob).
        let shape: ShinGlassShape = stacked == true ? .rounded(ShinRadius.cardContinuous) : .capsule
        if ShinGlass.isOpaqueFallback(glassView) {
            let radius = CGFloat(shape.radius(forHeight: Double(bounds.height)))
            if glassView.layer.cornerRadius != radius {
                ShinGlass.applyContinuousCorners(to: glassView, radius: radius)
                glassView.contentView.layer.cornerRadius = radius
                glassView.contentView.clipsToBounds = true
            }
        } else if appliedGlassShape != shape {
            // Glass: the native corner configuration, never a clipped layer radius.
            appliedGlassShape = shape
            ShinGlass.updateShape(shape, of: glassView)
        }
    }

    private var stacked: Bool?
    private var appliedGlassShape: ShinGlassShape?

    func refreshAxis() {
        let large = PairingPageSupport.effectiveCategory(for: self).isAccessibilityCategory
        guard stacked != large else { return }
        stacked = large
        [progressRow, spacer, actionButton, closeButton].forEach { $0.removeFromSuperview() }
        if large {
            [progressRow, spacer, closeButton].forEach(row.addArrangedSubview)
            column.addArrangedSubview(actionButton)
            actionButton.contentHorizontalAlignment = .leading
            actionButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        } else {
            [progressRow, spacer, actionButton, closeButton].forEach(row.addArrangedSubview)
            actionButton.contentHorizontalAlignment = .center
            actionButton.setContentHuggingPriority(.required, for: .horizontal)
        }
        setNeedsLayout()
    }
}
#endif
