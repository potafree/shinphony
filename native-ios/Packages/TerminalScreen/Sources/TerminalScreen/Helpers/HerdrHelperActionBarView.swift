#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// One action in the helper sheet's bar (#913 §2.3).
public enum HerdrHelperAction: String, Sendable, CaseIterable {
    case openTerminalToRespond
    case openTerminal
    case copyOutput
    case newSessionInFolder
    case send
    case interrupt
    case kill
    case removeRecord

    public var title: String {
        switch self {
        case .openTerminalToRespond: return L10n.Terminal.openTerminalToRespond
        case .openTerminal: return L10n.Terminal.openTerminal
        case .copyOutput: return L10n.Terminal.copyOutput
        case .newSessionInFolder: return L10n.Terminal.newSessionInFolder
        case .send: return L10n.Terminal.sendEllipsis
        case .interrupt: return L10n.Terminal.interrupt
        case .kill: return L10n.Terminal.killHelper
        case .removeRecord: return L10n.Terminal.removeRecord
        }
    }

    public var systemImage: String {
        switch self {
        case .openTerminalToRespond, .openTerminal: return "arrow.up.forward.app"
        case .copyOutput: return "doc.on.doc"
        case .newSessionInFolder: return "folder.badge.plus"
        case .send: return "paperplane"
        case .interrupt: return "stop.circle"
        case .kill: return "xmark.octagon"
        case .removeRecord: return "trash"
        }
    }

    /// Shown red in the ⋯ menu (Kill asks first; Remove Record only drops a finished record).
    public var isDestructive: Bool { self == .kill || self == .removeRecord }
}

/// The state-driven function-layer bar under the transcript: at most one prominent glass action (D3), secondary
/// glass actions beside it, and a trailing ⋯ for the rest. Horizontal at standard sizes, stacked at accessibility
/// sizes so "Open Terminal to Respond" wraps instead of truncating.
@MainActor
public final class HerdrHelperActionBarView: UIView {
    public private(set) var buttons: [HerdrHelperAction: ShinGlassButton] = [:]
    public private(set) var moreButton: ShinGlassButton?
    public var onAction: ((HerdrHelperAction) -> Void)?

    private let theme: ShinTheme
    private let glassEnvironment: ShinGlassEnvironment?
    private let stack = UIStackView()
    private var category: UIContentSizeCategory = .large
    private var primary: HerdrHelperAction?
    private var secondary: [HerdrHelperAction] = []
    private var overflow: [HerdrHelperAction] = []
    /// Stacked with a trailing ⋯: the titled actions still span the bar.
    private var stackedWidths: [NSLayoutConstraint] = []

    init(theme: ShinTheme, glassEnvironment: ShinGlassEnvironment?) {
        self.theme = theme
        self.glassEnvironment = glassEnvironment
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "helpers-action-bar"
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.spacing = CGFloat(ShinSpacing.sm)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        applyAxis()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public var axis: NSLayoutConstraint.Axis { stack.axis }
    public var primaryButton: ShinGlassButton? { primary.flatMap { buttons[$0] } }
    public var prominentCount: Int { buttons.values.filter(\.prominent).count }
    public var visibleActions: [HerdrHelperAction] { (primary.map { [$0] } ?? []) + secondary }
    public var overflowActions: [HerdrHelperAction] { overflow }

    /// `primary` is drawn prominent; `overflow` goes behind ⋯.
    func setActions(primary: HerdrHelperAction?, secondary: [HerdrHelperAction], overflow: [HerdrHelperAction]) {
        guard primary != self.primary || secondary != self.secondary || overflow != self.overflow
            || stack.arrangedSubviews.isEmpty else { return }
        self.primary = primary
        self.secondary = secondary
        self.overflow = overflow
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttons = [:]
        moreButton = nil
        for action in (primary.map { [$0] } ?? []) + secondary {
            let button = ShinGlassButton(theme: theme, title: action.title, systemImage: action.systemImage,
                                         prominent: action == primary, environment: glassEnvironment) { [weak self] in
                self?.onAction?(action)
            }
            button.accessibilityIdentifier = "helpers-action-\(action.rawValue)"
            button.setContentSizeCategory(category)
            buttons[action] = button
            stack.addArrangedSubview(button)
        }
        if !overflow.isEmpty {
            let more = ShinGlassButton(theme: theme, title: "", systemImage: "ellipsis", prominent: false,
                                       environment: glassEnvironment)
            more.accessibilityIdentifier = "helpers-action-more"
            more.accessibilityLabel = L10n.Terminal.moreActions
            more.showsMenuAsPrimaryAction = true
            more.menu = UIMenu(children: overflow.map { action in
                UIAction(title: action.title, image: UIImage(systemName: action.systemImage),
                         attributes: action.isDestructive ? .destructive : []) { [weak self] _ in
                    self?.onAction?(action)
                }
            })
            more.setContentSizeCategory(category)
            more.setContentHuggingPriority(.required, for: .horizontal)
            moreButton = more
            stack.addArrangedSubview(more)
        }
        applyAxis()
    }

    func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        for button in buttons.values { button.setContentSizeCategory(category) }
        moreButton?.setContentSizeCategory(category)
        applyAxis()
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let before = stack.axis
        applyAxis()
        if stack.axis != before {
            superview?.setNeedsLayout()
            super.layoutSubviews()
        }
    }

    /// The narrowest the one titled action may get beside an icon-only ⋯ before the row stacks; its title wraps.
    static let minimumCompressedTitleWidth: CGFloat = 140

    /// Vertical at accessibility sizes, or whenever the actions' own widths do not fit side by side. One titled
    /// action beside an icon-only ⋯ stays on one row and lets its title wrap first. Stacked, ⋯ keeps its icon size
    /// at the trailing edge instead of becoming a full-width blank bar.
    private func applyAxis() {
        let arranged = stack.arrangedSubviews
        let needed = arranged.reduce(CGFloat(0)) { $0 + $1.intrinsicContentSize.width }
            + stack.spacing * CGFloat(max(0, arranged.count - 1))
        let fits = bounds.width <= 0 || needed <= bounds.width
        let titled = arranged.filter { $0 !== moreButton }
        var compressible = false
        if !fits, titled.count == 1, let more = moreButton, arranged.contains(more) {
            let room = bounds.width - more.intrinsicContentSize.width - stack.spacing
            compressible = room >= Self.minimumCompressedTitleWidth
        }
        let vertical = category.isAccessibilityCategory || !(fits || compressible)
        stack.axis = vertical ? .vertical : .horizontal
        stack.alignment = vertical && moreButton != nil ? .trailing : .fill
        stack.distribution = .fill
        for (index, view) in arranged.enumerated() {
            let flexible = index == 0 && view !== moreButton
            view.setContentHuggingPriority(flexible ? .defaultLow : .required, for: .horizontal)
            view.setContentCompressionResistancePriority(
                flexible ? .defaultHigh - 1 : .required, for: .horizontal)
        }
        let wanted = vertical && moreButton != nil ? titled : []
        let current = stackedWidths.compactMap { $0.firstItem as? UIView }
        guard current.count != wanted.count || zip(current, wanted).contains(where: { $0 !== $1 }) else { return }
        NSLayoutConstraint.deactivate(stackedWidths)
        stackedWidths = wanted.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) }
        NSLayoutConstraint.activate(stackedWidths)
    }
}
#endif
