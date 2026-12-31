#if canImport(UIKit)
import Sessions
import ShinDesign
import ShinL10n
import ShinModels
import UIKit

/// How one helper reads in the strip and the header card (#913 §2.3, D3: colour only on the 6 pt dot, always with a
/// word).
public struct HerdrHelperPresentationStatus: Equatable, Sendable {
    public enum Tone: Sendable, Equatable {
        case warning, success, accent, danger, quiet
    }

    public var word: String
    public var tone: Tone

    public init(word: String, tone: Tone) {
        self.word = word
        self.tone = tone
    }

    public init(node: HerdrHelperNode, detail: HcStatusDetail?) {
        let target = node.target
        if target.isHcFinished {
            if let code = target.hcExitCode {
                self.init(word: L10n.Terminal.helperExitedCode(Int(code)), tone: code == 0 ? .quiet : .danger)
            } else if let reason = target.hcReason?.lowercased() {
                self.init(word: reason.contains("kill") ? L10n.Terminal.helperKilled : L10n.Terminal.helperLost, tone: .danger)
            } else {
                self.init(word: L10n.Terminal.helperExited, tone: .quiet)
            }
            return
        }
        switch node.rank {
        case .blocked:
            let kind = (detail?.kind).map { " · " + $0.prefix(1).uppercased() + $0.dropFirst() } ?? ""
            self.init(word: L10n.Terminal.helperNeedsYou + kind, tone: .warning)
        case .failed:
            self.init(word: L10n.Terminal.helperError, tone: .danger)
        case .working:
            self.init(word: L10n.Terminal.helperWorking, tone: .success)
        case .unreadDone:
            self.init(word: L10n.Terminal.helperDone, tone: .accent)
        case .quiet, .recentFinished, .olderFinished:
            self.init(word: target.activity == "done" ? L10n.Terminal.helperDone : L10n.Terminal.helperIdle, tone: .quiet)
        }
    }

    public func color(_ theme: ShinTheme) -> UIColor {
        switch tone {
        case .warning: return theme.warning.uiColor
        case .success: return theme.success.uiColor
        case .accent: return theme.accent.uiColor
        case .danger: return theme.danger.uiColor
        case .quiet: return theme.textTertiary.uiColor
        }
    }
}

/// One helper in the strip: status dot, agent mark and name. Selection is a fill and a 600 weight, never an
/// outline (D3).
@MainActor
public final class HerdrHelperChipControl: UIControl {
    public let address: String
    public let dotView = UIView()
    public let nameLabel = UILabel()
    public private(set) var titleText: String
    private let theme: ShinTheme
    private let fill = UIView()
    private let mark: ShinAgentMark
    private var category: UIContentSizeCategory = .large
    private var minHeight: NSLayoutConstraint?

    init(theme: ShinTheme, node: HerdrHelperNode, status: HerdrHelperPresentationStatus, machineNote: String?) {
        self.theme = theme
        address = node.address
        let lineage = node.lineage.isEmpty ? "" : node.lineage + " "
        titleText = lineage + SessionDisplayTitle.resolve(target: node.target).primary + (machineNote.map { " · \($0)" } ?? "")
        mark = ShinAgentMark(theme: theme, agent: node.target.agent, size: 18)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityIdentifier = "helpers-chip-\(node.address)"
        accessibilityLabel = SessionDisplayTitle.resolve(target: node.target).primary
        accessibilityValue = [status.word, node.depth >= 2 ? L10n.Terminal.childOfLower(node.parentAddress) : nil, machineNote]
            .compactMap { $0 }.joined(separator: ", ")

        fill.translatesAutoresizingMaskIntoConstraints = false
        fill.isUserInteractionEnabled = false
        fill.layer.cornerCurve = .continuous
        addSubview(fill)
        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.isUserInteractionEnabled = false
        dotView.layer.cornerRadius = HerdrHelpersBarButton.dotDiameter / 2
        dotView.backgroundColor = status.color(theme)
        mark.isAccessibilityElement = false
        mark.isUserInteractionEnabled = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.text = titleText
        nameLabel.numberOfLines = 1
        nameLabel.isUserInteractionEnabled = false
        nameLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [dotView, mark, nameLabel])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.sm) - 2
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let height = heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch))
        minHeight = height
        NSLayoutConstraint.activate([
            height,
            widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            fill.leadingAnchor.constraint(equalTo: leadingAnchor),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor),
            fill.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            dotView.widthAnchor.constraint(equalToConstant: HerdrHelpersBarButton.dotDiameter),
            dotView.heightAnchor.constraint(equalToConstant: HerdrHelpersBarButton.dotDiameter),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: CGFloat(ShinSpacing.sm)),
            row.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public var isSelected: Bool {
        didSet { refreshAppearance() }
    }

    override public var isHighlighted: Bool {
        didSet { fill.alpha = isHighlighted ? 0.7 : 1 }
    }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get { isSelected ? [.button, .selected] : [.button] }
        set { super.accessibilityTraits = newValue }
    }

    func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        refreshAppearance()
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        fill.layer.cornerRadius = min(CGFloat(ShinRadius.controlContinuous), fill.bounds.height / 2)
    }

    /// `controlHeight` scales the base size itself: ≥ 44 pt, about 76 pt at AX3 (§4.4).
    static func height(for category: UIContentSizeCategory) -> CGFloat {
        CGFloat(ShinLayout.controlHeight(fontSize: ShinTypography.spec(.subheadline).baseSize,
                                         category: ShinContentSizeCategory(category)))
    }

    private func refreshAppearance() {
        let font = ShinTypography.font(for: .subheadline, category: category)
        nameLabel.font = isSelected ? font.withWeight(.semibold) : font
        nameLabel.textColor = (isSelected ? theme.text : theme.textSecondary).uiColor
        fill.backgroundColor = isSelected ? theme.selectedSurface.uiColor : .clear
        minHeight?.constant = Self.height(for: category)
    }
}

/// The horizontal helper strip (#913 §2.2): chips in canonical order, then one trailing `Finished (N)` chip that
/// expands the folded older finished helpers in place. Scrolls sideways at any text size; nothing truncates.
@MainActor
public final class HerdrHelperStripView: UIView {
    public let scrollView = UIScrollView()
    public private(set) var chips: [HerdrHelperChipControl] = []
    public let finishedToggle = UIButton(type: .system)
    public var onSelect: ((String) -> Void)?
    public var onToggleFinished: (() -> Void)?

    private let theme: ShinTheme
    private let row = UIStackView()
    private var category: UIContentSizeCategory = .large
    private var selected: String?

    init(theme: ShinTheme) {
        self.theme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "helpers-strip"
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.contentInset = UIEdgeInsets(top: 0, left: CGFloat(ShinSpacing.md), bottom: 0,
                                               right: CGFloat(ShinSpacing.md))
        addSubview(scrollView)
        row.axis = .horizontal
        row.alignment = .fill
        row.spacing = CGFloat(ShinSpacing.xs)
        row.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(row)

        finishedToggle.accessibilityIdentifier = "helpers-finished-toggle"
        finishedToggle.translatesAutoresizingMaskIntoConstraints = false
        finishedToggle.isHidden = true
        finishedToggle.addAction(UIAction { [weak self] _ in self?.onToggleFinished?() }, for: .touchUpInside)
        NSLayoutConstraint.activate([
            finishedToggle.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            finishedToggle.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public var chipAddresses: [String] { chips.map(\.address) }

    public func chip(for address: String) -> HerdrHelperChipControl? {
        chips.first { $0.address == address }
    }

    struct Item {
        let node: HerdrHelperNode
        let status: HerdrHelperPresentationStatus
        let machineNote: String?
    }

    func setItems(_ items: [Item], olderFinishedCount: Int, showsOlderFinished: Bool, selected: String?) {
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        chips = items.map { item in
            let chip = HerdrHelperChipControl(theme: theme, node: item.node, status: item.status,
                                              machineNote: item.machineNote)
            chip.setContentSizeCategory(category)
            chip.addAction(UIAction { [weak self] _ in self?.onSelect?(item.node.address) }, for: .touchUpInside)
            row.addArrangedSubview(chip)
            return chip
        }
        finishedToggle.isHidden = olderFinishedCount == 0
        if olderFinishedCount > 0 {
            let title = showsOlderFinished ? L10n.Terminal.hideFinished : L10n.Terminal.finishedCount(olderFinishedCount)
            var configuration = UIButton.Configuration.plain()
            configuration.title = title
            configuration.image = UIImage(systemName: showsOlderFinished ? "chevron.left" : "archivebox")
            configuration.imagePadding = CGFloat(ShinSpacing.xs)
            configuration.baseForegroundColor = theme.textSecondary.uiColor
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
            let font = ShinTypography.font(for: .subheadline, category: category)
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = font
                return outgoing
            }
            finishedToggle.configuration = configuration
            finishedToggle.accessibilityLabel = title
            row.addArrangedSubview(finishedToggle)
        }
        setSelected(selected)
    }

    func setSelected(_ address: String?) {
        selected = address
        for chip in chips { chip.isSelected = chip.address == address }
    }

    func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        chips.forEach { $0.setContentSizeCategory(category) }
    }

    /// Brings the selected chip into view with 16 pt to spare.
    func revealSelected(animated: Bool) {
        guard let chip = chips.first(where: \.isSelected) else { return }
        layoutIfNeeded()
        let frame = chip.convert(chip.bounds, to: row)
        let pad = CGFloat(ShinSpacing.lg)
        let inset = scrollView.adjustedContentInset
        let width = scrollView.bounds.width
        var x = scrollView.contentOffset.x
        if frame.maxX + pad > x + width { x = frame.maxX + pad - width }
        if frame.minX - pad < x { x = frame.minX - pad }
        let maxX = max(-inset.left, scrollView.contentSize.width + inset.right - width)
        x = min(max(x, -inset.left), maxX)
        guard x != scrollView.contentOffset.x else { return }
        scrollView.setContentOffset(CGPoint(x: x, y: scrollView.contentOffset.y), animated: animated)
    }
}
#endif
