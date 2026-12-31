#if canImport(UIKit)
import ShinDesign
import ShinL10n
import ShinVoice
import UIKit

/// The recording waveform: centred bars, newest on the right, eased so the
/// motion reads as a voice print rather than a meter (the system dictation
/// look). Ported from the Dart `VoiceWaveformPainter`.
public final class VoiceWaveformView: UIView {
    public var levels: [Double] = [] {
        didSet { setNeedsDisplay() }
    }
    public var barColor: UIColor = .label {
        didSet { setNeedsDisplay() }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isOpaque = false
        backgroundColor = .clear
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var intrinsicContentSize: CGSize {
        CGSize(width: 120, height: 36)
    }

    public override func draw(_ rect: CGRect) {
        guard !levels.isEmpty, let context = UIGraphicsGetCurrentContext() else { return }
        let size = bounds.size
        let mid = size.height / 2
        context.setLineCap(.round)
        context.setLineWidth(3)
        let step = size.width / CGFloat(levels.count)
        for (index, level) in levels.enumerated() {
            let age = CGFloat(index) / CGFloat(max(levels.count - 1, 1))
            let eased = pow(CGFloat(min(max(level, 0), 1)), 0.8)
            let height = max(2, eased * (size.height - 4) * (0.55 + 0.45 * age))
            let x = CGFloat(index) * step + step / 2
            context.setStrokeColor(barColor.withAlphaComponent(0.35 + 0.65 * age).cgColor)
            context.move(to: CGPoint(x: x, y: mid - height / 2))
            context.addLine(to: CGPoint(x: x, y: mid + height / 2))
            context.strokePath()
        }
    }
}

/// The floating recording capsule above the key bar: a clock, the live
/// waveform, live transcript (Apple engine), the gesture hint and a cancel
/// button. Same silhouette as the upload capsule; its pill radius is clamped
/// to half its height (NR09).
@MainActor
public final class VoiceCapsuleView: UIView {
    public static let maxWidth: CGFloat = ShinCapsuleSurface.maxWidth
    public static let minimumWidth: CGFloat = 160
    public static let keyBarSpacing: CGFloat = ShinCapsuleSurface.barSpacing

    public let componentTheme: ShinTheme
    public let controller: VoiceInputController
    /// The shared glass capsule (R3a) the content sits on; taller than a pill, its radius clamps to the sheet radius.
    public let surface: ShinCapsuleSurface
    public let clockLabel = UILabel()
    public let waveformView = VoiceWaveformView()
    public let partialLabel = UILabel()
    public let hintLabel = UILabel()
    public let cancelButton = UIButton(type: .custom)
    public let doneButton = UIButton(type: .system)

    public var onCancel: (() -> Void)?
    public var onDone: (() -> Void)?

    private let content = UIStackView()
    private let partialRow = UIStackView()
    private let hintRow = UIStackView()
    private(set) var ticker: Timer?
    private var isAttachedToWindow = false

    public init(theme: ShinTheme, controller: VoiceInputController) {
        componentTheme = theme
        self.controller = controller
        surface = ShinCapsuleSurface(theme: theme)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear

        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)

        content.axis = .vertical
        content.spacing = 6
        content.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(content)

        clockLabel.text = "0:00"
        clockLabel.font = ShinTypography.font(for: .monoMeta)
        clockLabel.textColor = theme.textSecondary.uiColor
        clockLabel.adjustsFontForContentSizeCategory = true
        clockLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        waveformView.barColor = theme.accent.uiColor
        waveformView.setContentHuggingPriority(.defaultLow, for: .horizontal)

        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.tintColor = theme.textSecondary.uiColor
        cancelButton.setImage(UIImage(systemName: "xmark"), for: .normal)
        cancelButton.accessibilityLabel = L10n.Terminal.voiceCancel
        cancelButton.accessibilityIdentifier = "voice.cancel"
        cancelButton.isAccessibilityElement = true
        cancelButton.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        NSLayoutConstraint.activate([
            cancelButton.widthAnchor.constraint(equalToConstant: ShinHitSize.touch),
            cancelButton.heightAnchor.constraint(equalToConstant: ShinHitSize.touch),
        ])

        let row = UIStackView(arrangedSubviews: [clockLabel, waveformView, cancelButton])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.sm)

        partialLabel.font = ShinTypography.font(for: .body)
        partialLabel.textColor = theme.text.uiColor
        partialLabel.numberOfLines = 3
        partialLabel.lineBreakMode = .byTruncatingTail
        partialLabel.adjustsFontForContentSizeCategory = true
        partialLabel.isHidden = true
        partialRow.axis = .vertical
        partialRow.addArrangedSubview(partialLabel)

        hintLabel.font = ShinTypography.font(for: .subheadline)
        hintLabel.textColor = theme.textSecondary.uiColor
        hintLabel.numberOfLines = 0
        hintLabel.adjustsFontForContentSizeCategory = true
        doneButton.setTitle(L10n.Common.done, for: .normal)
        doneButton.titleLabel?.font = ShinTypography.font(for: .subheadline)
        doneButton.setTitleColor(theme.accent.uiColor, for: .normal)
        doneButton.accessibilityLabel = L10n.Terminal.voiceFinish
        doneButton.isAccessibilityElement = true
        doneButton.addAction(UIAction { [weak self] _ in self?.onDone?() }, for: .touchUpInside)
        doneButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        doneButton.isHidden = true
        doneButton.accessibilityIdentifier = "voice.done"
        NSLayoutConstraint.activate([
            doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            doneButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        hintRow.axis = .horizontal
        hintRow.alignment = .center
        hintRow.spacing = CGFloat(ShinSpacing.sm)
        hintRow.addArrangedSubview(hintLabel)
        hintRow.addArrangedSubview(doneButton)

        content.addArrangedSubview(row)
        content.addArrangedSubview(partialRow)
        content.addArrangedSubview(hintRow)

        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: ShinCapsuleSurface.contentInsets.leading),
            content.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -ShinCapsuleSurface.contentInsets.trailing),
            content.topAnchor.constraint(equalTo: surface.topAnchor, constant: ShinCapsuleSurface.contentInsets.top),
            content.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -ShinCapsuleSurface.contentInsets.bottom),
            widthAnchor.constraint(lessThanOrEqualToConstant: Self.maxWidth),
            widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumWidth),
            waveformView.heightAnchor.constraint(equalToConstant: 36),
        ])

        accessibilityIdentifier = "voice.capsule"
        isAccessibilityElement = false
        // The live status line is the element VoiceOver keeps announcing; the
        // cancel and Done buttons stay reachable as their own elements.
        hintLabel.isAccessibilityElement = true
        hintLabel.accessibilityTraits = .updatesFrequently

        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var isHidden: Bool {
        didSet { updateTicker() }
    }

    public override func removeFromSuperview() {
        stopTicker()
        super.removeFromSuperview()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        updateTicker(attached: window != nil)
    }

    /// BL-3/PW-7: the clock only ticks while the capsule is on screen and recording. A hidden or idle capsule
    /// used to keep a 2 Hz timer alive for the rest of the process. `attached` is passed by `didMoveToWindow`;
    /// the Catalyst host tests have no window, so they set the attachment state explicitly instead.
    func updateTicker(attached: Bool? = nil) {
        if let attached { isAttachedToWindow = attached }
        guard !isHidden, isAttachedToWindow, controller.phase == .recording else {
            stopTicker()
            return
        }
        guard ticker == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshClock() }
        }
        timer.tolerance = 0.05
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    /// Reads the controller and applies the phase, levels and live transcript.
    public func refresh() {
        let phase = controller.phase
        let working = phase == .transcribing || phase == .polishing
        waveformView.isHidden = working
        waveformView.levels = controller.levels
        waveformView.barColor = controller.cancelArmed
            ? componentTheme.error.uiColor
            : componentTheme.accent.uiColor

        partialLabel.text = controller.partial
        partialLabel.isHidden = controller.partial.isEmpty
        hintLabel.text = hintText
        hintLabel.textColor = controller.cancelArmed
            ? componentTheme.error.uiColor
            : componentTheme.textSecondary.uiColor
        doneButton.isHidden = !(controller.toggled && phase == .recording)
        cancelButton.isHidden = working
        refreshClock()
        updateTicker()

        hintLabel.accessibilityLabel = controller.recording
            ? L10n.Terminal.voiceRecording(hintText)
            : hintText
    }

    public var hintText: String {
        switch controller.phase {
        case .transcribing: return L10n.Terminal.transcribing
        case .polishing: return L10n.Terminal.applyingStyle(controller.settings.defaultStyle.displayName)
        default:
            if controller.cancelArmed { return L10n.Terminal.releaseToCancel }
            if controller.toggled { return L10n.Terminal.tapToFinish }
            return L10n.Terminal.releaseToFinish
        }
    }

    private func refreshClock() {
        let elapsed: TimeInterval
        if let startedAt = controller.startedAt {
            elapsed = max(0, Date().timeIntervalSince(startedAt))
        } else {
            elapsed = 0
        }
        let seconds = Int(elapsed)
        clockLabel.text = "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}
#endif
