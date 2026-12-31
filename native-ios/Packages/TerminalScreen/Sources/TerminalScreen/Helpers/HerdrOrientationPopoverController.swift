#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// Presents already cached topology. Only explicit actions call into the page owner.
@MainActor
public final class HerdrOrientationPopoverController: UIViewController, UIAdaptivePresentationControllerDelegate {
    public let context: HerdrOrientationContext
    private let theme: ShinTheme
    public var onPeek: (() -> Void)?
    public var onReturn: (() -> Void)?
    public var onReturnAndClose: (() -> Void)?
    public var onPin: (() -> Void)?
    public var onSibling: ((String) -> Void)?
    public var onEscape: (() -> Void)?

    public init(context: HerdrOrientationContext, theme: ShinTheme) {
        self.context = context
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 420, height: 480)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public func configurePresentation(anchor: UIView, isPad: Bool, lowerHalfHeight: CGFloat? = nil) {
        if isPad && lowerHalfHeight == nil {
            modalPresentationStyle = .popover
            popoverPresentationController?.sourceView = anchor
            popoverPresentationController?.sourceRect = anchor.bounds
        } else {
            modalPresentationStyle = .pageSheet
            if let lowerHalfHeight {
                sheetPresentationController?.detents = [.custom(identifier: .init("lower-half")) { context in
                    min(lowerHalfHeight, context.maximumDetentValue)
                }]
            } else {
                sheetPresentationController?.detents = [.medium(), .large()]
            }
            sheetPresentationController?.prefersGrabberVisible = true
        }
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Terminal.helperContext
        navigationItem.shinNeverMinimizeBar()
        view.backgroundColor = theme.groupedListBackground.uiColor
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let column = UIStackView()
        column.axis = .vertical
        column.spacing = CGFloat(ShinSpacing.sm)
        column.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(column)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            column.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            column.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            column.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        let titleLabel = label(L10n.Terminal.helperContext, heading: true)
        let done = ShinTextAction(theme: theme, title: L10n.Common.done, confirm: true) { [weak self] in
            self?.finish(self?.onEscape ?? {})
        }
        done.setContentSizeCategory(traitCollection.preferredContentSizeCategory)
        done.setContentHuggingPriority(.required, for: .horizontal)
        let heading = UIStackView(arrangedSubviews: [titleLabel, done])
        heading.alignment = .center
        heading.spacing = CGFloat(ShinSpacing.sm)
        column.addArrangedSubview(heading)

        let lineage = section()
        for (index, row) in context.ancestry.reversed().enumerated() {
            let text = (index == 0 ? "" : "↳ ") + (row.name ?? row.address)
            lineage.addArrangedSubview(label(text))
        }
        lineage.addArrangedSubview(label("↳ " + context.currentTitle, heading: true))
        if context.isStale { lineage.addArrangedSubview(label(L10n.Terminal.incompleteSource)) }
        column.addArrangedSubview(lineage)
        if let activity = context.activity {
            let details = section()
            details.addArrangedSubview(label(L10n.Terminal.currentActivity, heading: true))
            details.addArrangedSubview(label(activity))
            column.addArrangedSubview(details)
        }
        if !context.siblings.isEmpty {
            let siblings = section()
            siblings.addArrangedSubview(label(L10n.Terminal.siblings, heading: true))
            for row in context.siblings {
                siblings.addArrangedSubview(button(row.name ?? row.address, style: .disclosure) { [weak self] in
                    guard let self else { return }
                    let callback = onSibling
                    finish { callback?(row.address) }
                })
            }
            column.addArrangedSubview(siblings)
        }
        let actions = section()
        actions.addArrangedSubview(button(L10n.Terminal.returnParent, style: .primary) { [weak self] in self?.finish(self?.onReturn ?? {}) })
        actions.addArrangedSubview(button(L10n.Terminal.peek, style: .secondary) { [weak self] in self?.finish(self?.onPeek ?? {}) })
        actions.addArrangedSubview(button(L10n.Home.pin, style: .secondary) { [weak self] in self?.finish(self?.onPin ?? {}) })
        actions.addArrangedSubview(button(L10n.Terminal.returnAndCloseHelper, style: .destructive) { [weak self] in self?.finish(self?.onReturnAndClose ?? {}) })
        column.addArrangedSubview(actions)
    }

    private func section() -> UIStackView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.xs)
        return stack
    }

    private func label(_ text: String, heading: Bool = false) -> UILabel {
        let label = UILabel()
        label.text = text
        label.numberOfLines = 0
        label.font = ShinTypography.font(for: heading ? .headline : .body, category: traitCollection.preferredContentSizeCategory)
        label.textColor = (heading ? theme.text : theme.textSecondary).uiColor
        if heading { label.accessibilityTraits.insert(.header) }
        return label
    }

    private func button(_ title: String, style: HerdrPanelButtonStyle, action: @escaping () -> Void) -> UIButton {
        style.make(title: title, theme: theme, category: traitCollection.preferredContentSizeCategory, action: action)
    }

    private func finish(_ action: @escaping () -> Void) {
        dismiss(animated: true, completion: action)
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentationController?.delegate = self
        UIAccessibility.post(notification: .screenChanged, argument: view)
    }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { onEscape?() }

    override public func accessibilityPerformEscape() -> Bool {
        let restore = onEscape
        finish { restore?() }
        return true
    }
}
#endif
