#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinL10n
import UIKit

/// How loud a reading is. Status colour is always paired with a word (DESIGN.md D3): never colour alone.
public enum HostMonitorSeverity: Equatable, Sendable {
    case normal
    case high
    case critical

    /// CPU and memory: High from 75 %, Critical from 90 %.
    public static func usage(percent: Double) -> HostMonitorSeverity {
        percent >= 90 ? .critical : (percent >= 75 ? .high : .normal)
    }

    /// Disk: High from 85 %, Full (critical) from 95 %.
    public static func disk(percent: Double) -> HostMonitorSeverity {
        percent >= 95 ? .critical : (percent >= 85 ? .high : .normal)
    }

    func word(critical: String = L10n.Settings.HostMonitor.critical) -> String? {
        switch self {
        case .normal: return nil
        case .high: return L10n.Settings.HostMonitor.high
        case .critical: return critical
        }
    }

    func ink(_ theme: ShinTheme) -> ShinColor {
        switch self {
        case .normal: return theme.text
        case .high: return theme.warning
        case .critical: return theme.danger
        }
    }
}

enum HostMonitorFormat {
    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    static func bytes(_ value: UInt64) -> String {
        let v = Double(value)
        let gib = 1_073_741_824.0
        if v >= 1_099_511_627_776 { return String(format: "%.1f TiB", v / 1_099_511_627_776) }
        if v >= gib { return String(format: "%.1f GiB", v / gib) }
        if v >= 1_048_576 { return String(format: "%.1f MiB", v / 1_048_576) }
        if v >= 1_024 { return String(format: "%.0f KiB", v / 1_024) }
        return "\(value) B"
    }

    static func rate(_ value: Double?) -> String {
        guard let value else { return "…" }
        if value >= 1_000_000 { return String(format: "%.1f MB/s", value / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1f KB/s", value / 1_000) }
        return String(format: "%.0f B/s", value)
    }

    static func uptime(_ seconds: Double?) -> String? {
        guard let seconds, seconds >= 0 else { return nil }
        let total = Int(seconds)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        return days > 0
            ? L10n.Settings.HostMonitor.uptimeDays(days, hours, minutes)
            : L10n.Settings.HostMonitor.uptime(hours, minutes)
    }

    /// Tabular figures at a role's scaled size, so `9% → 10% → 100%` never jitters on a 3 s tick.
    @MainActor
    static func digitsFont(_ role: ShinTextRole, category: UIContentSizeCategory) -> UIFont {
        let spec = ShinTypography.spec(role)
        let weight: UIFont.Weight = spec.weight >= 700 ? .bold : (spec.weight >= 600 ? .semibold : .regular)
        let base = UIFont.monospacedDigitSystemFont(ofSize: spec.baseSize, weight: weight)
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        return UIFontMetrics(forTextStyle: role.uiTextStyle).scaledFont(for: base, compatibleWith: traits)
    }
}

/// The 6-pt continuous usage bar (memory, disk).
@MainActor
public final class HostMonitorBarView: UIView {
    public static let height: CGFloat = 6
    public private(set) var fraction: Double = 0
    public private(set) var fillColor: UIColor?
    private let fill = UIView()

    public init(track: UIColor) {
        super.init(frame: .zero)
        isAccessibilityElement = false
        isUserInteractionEnabled = false
        backgroundColor = track
        layer.masksToBounds = true
        layer.cornerCurve = .continuous
        fill.layer.cornerCurve = .continuous
        fill.layer.masksToBounds = true
        addSubview(fill)
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public func update(fraction: Double, ink: UIColor) {
        self.fraction = min(1, max(0, fraction))
        fillColor = ink
        fill.backgroundColor = ink
        setNeedsLayout()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        if UIAccessibility.isReduceMotionEnabled { CATransaction.setDisableActions(true) }
        layer.cornerRadius = bounds.height / 2
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(fraction), height: bounds.height)
        fill.layer.cornerRadius = bounds.height / 2
        CATransaction.commit()
    }
}

/// A rounded surface the Host Monitor sections sit on: `theme.raised`, 16-pt continuous corners, Light card border.
@MainActor
func hostMonitorStyleCard(_ view: UIView, theme: ShinTheme) {
    view.backgroundColor = theme.raised.uiColor
    view.layer.cornerRadius = CGFloat(ShinRadius.cardContinuous)
    view.layer.cornerCurve = .continuous
    view.layer.borderWidth = theme.cardBorder.alpha > 0 ? 0.5 : 0
    view.layer.borderColor = theme.cardBorder.uiColor.cgColor
}

/// One Bento card: title and big value on a header row, an optional "High"/"Critical" word, an optional graphic
/// (sparkline or bar) and monospaced detail lines.
@MainActor
public final class HostMonitorCardView: UIView {
    public let titleLabel = UILabel()
    public let valueLabel = UILabel()
    public let statusLabel = UILabel()
    public let detailLabel = UILabel()
    public private(set) var sparkline: HostMonitorSparklineView?
    public private(set) var bar: HostMonitorBarView?

    private let theme: ShinTheme
    private let header = UIStackView()
    private let valueRole: ShinTextRole
    /// Pushed in by the view controller: a view outside a window does not inherit its controller's traits.
    public private(set) var contentSizeCategory: UIContentSizeCategory = .large

    public enum Graphic { case none, sparkline, bar }

    public init(theme: ShinTheme, identifier: String, title: String, graphic: Graphic, valueRole: ShinTextRole = .title2) {
        self.theme = theme
        self.valueRole = valueRole
        super.init(frame: .zero)
        accessibilityIdentifier = identifier
        hostMonitorStyleCard(self, theme: theme)
        titleLabel.text = title
        titleLabel.textColor = theme.textSecondary.uiColor
        valueLabel.textColor = theme.text.uiColor
        valueLabel.textAlignment = .right
        statusLabel.isHidden = true
        detailLabel.textColor = theme.textSecondary.uiColor
        for label in [titleLabel, valueLabel, statusLabel, detailLabel] {
            label.numberOfLines = 0
            label.lineBreakMode = .byWordWrapping
        }
        titleLabel.accessibilityIdentifier = "\(identifier).title"
        valueLabel.accessibilityIdentifier = "\(identifier).value"
        statusLabel.accessibilityIdentifier = "\(identifier).status"
        detailLabel.accessibilityIdentifier = "\(identifier).detail"
        valueLabel.setContentHuggingPriority(UILayoutPriority(900), for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(UILayoutPriority(900), for: .horizontal)

        header.axis = .horizontal
        header.alignment = .firstBaseline
        header.spacing = CGFloat(ShinSpacing.sm)
        header.addArrangedSubview(titleLabel)
        header.addArrangedSubview(valueLabel)

        let stack = UIStackView(arrangedSubviews: [header, statusLabel])
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.xs)
        switch graphic {
        case .none: break
        case .sparkline:
            let sparkline = HostMonitorSparklineView()
            sparkline.accessibilityIdentifier = "\(identifier).sparkline"
            self.sparkline = sparkline
            stack.addArrangedSubview(sparkline)
        case .bar:
            let bar = HostMonitorBarView(track: theme.surfaceRaised.uiColor)
            bar.accessibilityIdentifier = "\(identifier).bar"
            self.bar = bar
            stack.addArrangedSubview(bar)
        }
        stack.addArrangedSubview(detailLabel)
        stack.setCustomSpacing(CGFloat(ShinSpacing.sm), after: statusLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let inset = CGFloat(ShinSpacing.lg)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            // Top-aligned: the row's equal height may exceed this card's content, never the other way round.
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -inset),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
        ])
        isAccessibilityElement = false
        refreshFonts()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Sets the headline reading, an optional alarm word and the ink for the graphic.
    func show(value: String, severity: HostMonitorSeverity, word: String?, detail: String?) {
        valueLabel.text = value
        statusLabel.isHidden = word == nil
        statusLabel.text = word
        statusLabel.textColor = severity.ink(theme).uiColor
        detailLabel.text = detail
        detailLabel.isHidden = detail == nil
        let spoken = [titleLabel.text, value, word, detail].compactMap { $0 }.joined(separator: ", ")
        isAccessibilityElement = true
        accessibilityLabel = spoken
    }

    public func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != contentSizeCategory else { return }
        contentSizeCategory = category
        refreshFonts()
    }

    private func refreshFonts() {
        let category = contentSizeCategory
        titleLabel.font = ShinTypography.font(for: .subheadline, category: category)
        valueLabel.font = HostMonitorFormat.digitsFont(valueRole, category: category)
        statusLabel.font = ShinTypography.font(for: .footnote, category: category)
        detailLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        header.axis = category.isAccessibilityCategory ? .vertical : .horizontal
        header.alignment = category.isAccessibilityCategory ? .leading : .firstBaseline
        valueLabel.textAlignment = category.isAccessibilityCategory ? .left : .right
    }
}

/// The identity card plus the 2×2 Bento grid (1 column from AX1): everything above Top Processes.
@MainActor
public final class HostMonitorCardsView: UIView {
    public let identityControl = UIControl()
    public let cpuCard: HostMonitorCardView
    public let memoryCard: HostMonitorCardView
    public let networkCard: HostMonitorCardView
    public let diskCard: HostMonitorCardView
    public let statusLabel = UILabel()
    public let addressLabel = UILabel()
    public let resumeButton = UIButton(type: .system)
    public private(set) var cpuSamples: [Double] = []
    /// `1` at AX1+ Dynamic Type, otherwise `2`.
    public var columnCount: Int { rows.first?.axis == .vertical ? 1 : 2 }

    public var onCopyAddress: (() -> Void)?
    public var onResume: (() -> Void)?

    private let theme: ShinTheme
    private let dot = UIView()
    private let dotHolder = UIView()
    private let rows = [UIStackView(), UIStackView()]
    private let root = UIStackView()
    private let identityTop = UIStackView()
    public private(set) var contentSizeCategory: UIContentSizeCategory = .large

    public init(theme: ShinTheme) {
        self.theme = theme
        cpuCard = HostMonitorCardView(theme: theme, identifier: "hostMonitor.cpu", title: "CPU", graphic: .sparkline)
        memoryCard = HostMonitorCardView(theme: theme, identifier: "hostMonitor.memory", title: L10n.Settings.HostMonitor.memory, graphic: .bar)
        networkCard = HostMonitorCardView(theme: theme, identifier: "hostMonitor.network", title: L10n.Settings.HostMonitor.network, graphic: .none, valueRole: .footnote)
        diskCard = HostMonitorCardView(theme: theme, identifier: "hostMonitor.disk", title: L10n.Settings.HostMonitor.disk, graphic: .bar)
        super.init(frame: .zero)
        buildIdentity()

        for (row, cards) in zip(rows, [[cpuCard, memoryCard], [networkCard, diskCard]]) {
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.alignment = .fill
            row.spacing = CGFloat(ShinSpacing.md)
            cards.forEach(row.addArrangedSubview)
        }
        root.axis = .vertical
        root.spacing = CGFloat(ShinSpacing.md)
        root.translatesAutoresizingMaskIntoConstraints = false
        root.addArrangedSubview(identityControl)
        root.addArrangedSubview(resumeButton)
        rows.forEach(root.addArrangedSubview)
        addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor),
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        refreshCategory()
        showPending()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func buildIdentity() {
        identityControl.accessibilityIdentifier = "hostMonitor.identity"
        hostMonitorStyleCard(identityControl, theme: theme)
        identityControl.addAction(UIAction { [weak self] _ in self?.onCopyAddress?() }, for: .touchUpInside)

        dot.backgroundColor = theme.textSecondary.uiColor
        dot.isUserInteractionEnabled = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8),
        ])
        let dotHolder = self.dotHolder
        dotHolder.isUserInteractionEnabled = false
        dotHolder.addSubview(dot)
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: dotHolder.leadingAnchor),
            dot.trailingAnchor.constraint(equalTo: dotHolder.trailingAnchor),
            dot.centerYAnchor.constraint(equalTo: dotHolder.centerYAnchor),
            dotHolder.widthAnchor.constraint(equalToConstant: 8),
        ])

        statusLabel.accessibilityIdentifier = "hostMonitor.status"
        addressLabel.accessibilityIdentifier = "hostMonitor.address"
        for label in [statusLabel, addressLabel] {
            label.numberOfLines = 0
            label.lineBreakMode = .byWordWrapping
            label.isUserInteractionEnabled = false
        }
        statusLabel.textColor = theme.text.uiColor
        addressLabel.textColor = theme.textSecondary.uiColor

        identityTop.axis = .horizontal
        identityTop.alignment = .center
        identityTop.spacing = CGFloat(ShinSpacing.sm)
        identityTop.isUserInteractionEnabled = false
        identityTop.addArrangedSubview(dotHolder)
        identityTop.addArrangedSubview(statusLabel)

        var config = UIButton.Configuration.plain()
        config.title = L10n.Settings.HostMonitor.resume
        config.baseForegroundColor = theme.text.uiColor
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
        resumeButton.configuration = config
        resumeButton.accessibilityIdentifier = "hostMonitor.resume"
        resumeButton.isHidden = true
        resumeButton.contentHorizontalAlignment = .leading
        resumeButton.addAction(UIAction { [weak self] _ in self?.onResume?() }, for: .touchUpInside)
        resumeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)).isActive = true

        let stack = UIStackView(arrangedSubviews: [identityTop, addressLabel])
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.xs)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        identityControl.addSubview(stack)
        let inset = CGFloat(ShinSpacing.lg)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: identityControl.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: identityControl.bottomAnchor, constant: -inset),
            stack.leadingAnchor.constraint(equalTo: identityControl.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: identityControl.trailingAnchor, constant: -inset),
            identityControl.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
        ])
        identityControl.accessibilityTraits = [.button]
        identityControl.isAccessibilityElement = true
    }

    // MARK: content

    func showCopied() {
        statusLabel.text = L10n.Common.copied
    }

    /// Card titles and the Resume button in the current UI language (#906); values follow the next update.
    func applyLanguage() {
        memoryCard.titleLabel.text = L10n.Settings.HostMonitor.memory
        networkCard.titleLabel.text = L10n.Settings.HostMonitor.network
        diskCard.titleLabel.text = L10n.Settings.HostMonitor.disk
        var config = resumeButton.configuration ?? .plain()
        config.title = L10n.Settings.HostMonitor.resume
        resumeButton.configuration = config
    }

    func showPending() {
        statusLabel.text = L10n.Settings.HostMonitor.connecting
        dot.backgroundColor = theme.textSecondary.uiColor
        cpuSamples = []
        cpuCard.sparkline?.update(samples: [], ink: theme.text.uiColor)
        memoryCard.bar?.update(fraction: 0, ink: theme.text.uiColor)
        diskCard.bar?.update(fraction: 0, ink: theme.text.uiColor)
        for card in [cpuCard, memoryCard, diskCard] { card.show(value: "…", severity: .normal, word: nil, detail: nil) }
        networkCard.show(value: "", severity: .normal, word: nil, detail: "↓ …\n↑ …")
    }

    /// Live link state for the identity card.
    func showLink(address: String, hasSnapshot: Bool, error: String?, canResume: Bool) {
        if !hasSnapshot { addressLabel.text = address }
        resumeButton.isHidden = !canResume
        if let error {
            statusLabel.text = error
            dot.backgroundColor = theme.danger.uiColor
        }
        identityControl.accessibilityLabel = [statusLabel.text, address, L10n.Settings.HostMonitor.copiesAddress]
            .compactMap { $0 }.joined(separator: ", ")
    }

    func update(snapshot: HostMonitorSnapshot, recordSample: Bool, address: String, copied: Bool) {
        if recordSample, let cpu = snapshot.cpuPercent {
            cpuSamples.append(cpu)
            cpuSamples = Array(cpuSamples.suffix(HostMonitorSparklineView.maxSamples))
        }
        statusLabel.text = [L10n.Settings.HostMonitor.online, HostMonitorFormat.uptime(snapshot.uptimeSeconds)].compactMap { $0 }.joined(separator: " · ")
        dot.backgroundColor = theme.success.uiColor
        if copied { statusLabel.text = L10n.Common.copied }
        addressLabel.text = "\(address) · \(snapshot.platformDescription) · \(snapshot.cores == 1 ? L10n.Settings.HostMonitor.oneCore : L10n.Settings.HostMonitor.cores(snapshot.cores))"
        identityControl.accessibilityLabel = L10n.Settings.HostMonitor.identitySpoken(statusLabel.text ?? "", snapshot.cores, address, snapshot.platformDescription)

        // CPU
        let cpuSeverity = snapshot.cpuPercent.map(HostMonitorSeverity.usage(percent:)) ?? .normal
        let loadText = snapshot.load.map { L10n.Settings.HostMonitor.load($0.one, $0.five, $0.fifteen) }
        cpuCard.show(
            value: snapshot.cpuPercent.map(HostMonitorFormat.percent) ?? "…", severity: cpuSeverity,
            word: cpuSeverity.word(), detail: loadText)
        cpuCard.sparkline?.update(samples: cpuSamples, ink: cpuSeverity.ink(theme).uiColor)

        // Memory
        if let memory = snapshot.memory {
            let percent = memory.usedFraction * 100
            let severity = HostMonitorSeverity.usage(percent: percent)
            var detail = "\(HostMonitorFormat.bytes(memory.usedBytes)) / \(HostMonitorFormat.bytes(memory.totalBytes))"
            if let swapUsed = memory.swapUsedBytes, memory.swapTotalBytes != nil {
                detail += " · " + L10n.Settings.HostMonitor.swap(swapUsed == 0 ? "0" : HostMonitorFormat.bytes(swapUsed))
            }
            memoryCard.show(value: HostMonitorFormat.percent(percent), severity: severity, word: severity.word(), detail: detail)
            memoryCard.bar?.update(fraction: memory.usedFraction, ink: severity.ink(theme).uiColor)
        } else {
            memoryCard.show(value: "…", severity: .normal, word: nil, detail: nil)
            memoryCard.bar?.update(fraction: 0, ink: theme.text.uiColor)
        }

        // Network
        networkCard.titleLabel.text = L10n.Settings.HostMonitor.network
        networkCard.show(
            value: snapshot.network.interfaceName ?? "", severity: .normal, word: nil,
            detail: "↓ \(HostMonitorFormat.rate(snapshot.network.rxBytesPerSecond))\n↑ \(HostMonitorFormat.rate(snapshot.network.txBytesPerSecond))")

        // Disk: "/" (else the largest volume) is primary; further physical mounts are listed under it.
        let primary = snapshot.disks.first { $0.mount == "/" } ?? snapshot.disks.max { $0.totalBytes < $1.totalBytes }
        if let primary {
            let percent = primary.usedFraction * 100
            let severity = HostMonitorSeverity.disk(percent: percent)
            var detail = L10n.Settings.HostMonitor.diskDetail(HostMonitorFormat.bytes(primary.usedBytes), HostMonitorFormat.bytes(primary.totalBytes), HostMonitorFormat.bytes(primary.availableBytes))
            for extra in snapshot.disks where extra.mount != primary.mount {
                detail += L10n.Settings.HostMonitor.extraDisk(extra.mount, HostMonitorFormat.percent(extra.usedFraction * 100), HostMonitorFormat.bytes(extra.totalBytes))
            }
            diskCard.titleLabel.text = L10n.Settings.HostMonitor.diskMount(primary.mount)
            diskCard.show(
                value: HostMonitorFormat.percent(percent), severity: severity,
                word: severity.word(critical: L10n.Settings.HostMonitor.full), detail: detail)
            diskCard.bar?.update(fraction: primary.usedFraction, ink: severity.ink(theme).uiColor)
        } else {
            diskCard.titleLabel.text = L10n.Settings.HostMonitor.disk
            diskCard.show(value: "…", severity: .normal, word: nil, detail: nil)
            diskCard.bar?.update(fraction: 0, ink: theme.text.uiColor)
        }
    }

    // MARK: layout

    /// Pushed in by the view controller (a view outside a window does not inherit its controller's traits).
    public func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != contentSizeCategory else { return }
        contentSizeCategory = category
        refreshCategory()
        [cpuCard, memoryCard, networkCard, diskCard].forEach { $0.setContentSizeCategory(category) }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        dot.layer.cornerRadius = dot.bounds.height / 2
    }

    private func refreshCategory() {
        let category = contentSizeCategory
        let ax = category.isAccessibilityCategory
        for row in rows {
            row.axis = ax ? .vertical : .horizontal
            row.distribution = ax ? .fill : .fillEqually
        }
        statusLabel.font = ShinTypography.font(for: .headline, category: category)
        addressLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        resumeButton.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attrs in
            var attrs = attrs
            attrs.font = ShinTypography.font(for: .subheadline, category: category)
            return attrs
        }
        identityTop.axis = ax ? .vertical : .horizontal
        // At AX sizes the stacked dot floats alone; the word "Online" already carries the state.
        dotHolder.isHidden = ax
    }
}
#endif
