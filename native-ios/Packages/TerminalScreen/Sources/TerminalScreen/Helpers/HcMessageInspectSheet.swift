#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// A read-only presentation of a captured selection. No actions are derived from sender or reach.
@MainActor
public final class HcMessageInspectSheet: UIViewController, UIAdaptivePresentationControllerDelegate {
    private let reader: HcMessageReader
    private let theme: ShinTheme
    public let bodyView = UITextView()
    private let reachView = UILabel()
    public var onEscape: (() -> Void)?

    public var copyBodyText: String { reader.body }
    public var copyOriginalText: String { reader.original }

    public init?(text: String, theme: ShinTheme) {
        let reader = HcMessageReader(text)
        guard !reader.messages.isEmpty else { return nil }
        self.reader = reader
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        sheetPresentationController?.detents = [.medium(), .large()]
        sheetPresentationController?.prefersGrabberVisible = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor
        let column = UIStackView()
        column.axis = .vertical
        column.spacing = CGFloat(ShinSpacing.md)
        column.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(column)
        let sender = UILabel()
        sender.numberOfLines = 0
        sender.font = ShinTypography.font(for: .headline, category: traitCollection.preferredContentSizeCategory)
        sender.textColor = theme.text.uiColor
        let senderText = reader.messages.count == 1 ? reader.messages[0].sender : ""
        sender.text = senderText.isEmpty ? L10n.Terminal.readMessage : senderText
        sender.accessibilityTraits.insert(.header)
        let close = ShinTextAction(theme: theme, title: L10n.Common.done, confirm: true) { [weak self] in self?.close() }
        close.setContentSizeCategory(traitCollection.preferredContentSizeCategory)
        close.setContentHuggingPriority(.required, for: .horizontal)
        close.setContentCompressionResistancePriority(.required, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [sender, close])
        header.alignment = .center
        header.spacing = CGFloat(ShinSpacing.sm)
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)
        let margins = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            header.topAnchor.constraint(equalTo: margins.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: margins.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: margins.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            column.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            column.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        bodyView.isEditable = false
        bodyView.isScrollEnabled = false
        bodyView.isSelectable = true
        bodyView.dataDetectorTypes = []
        bodyView.backgroundColor = theme.raised.uiColor
        bodyView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        bodyView.textContainer.lineFragmentPadding = 0
        ShinGlass.applyContinuousCorners(to: bodyView, radius: ShinRadius.controlContinuous)
        bodyView.layer.borderColor = theme.hairline.uiColor.cgColor
        bodyView.layer.borderWidth = 0.5
        bodyView.textColor = theme.text.uiColor
        bodyView.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        bodyView.text = reader.messages.count == 1 ? reader.body : reader.formatted
        column.addArrangedSubview(bodyView)
        let reach = reader.messages.map(\.reach).filter { !$0.isEmpty }.joined(separator: "\n")
        if !reach.isEmpty {
            reachView.text = reach
            reachView.numberOfLines = 0
            reachView.font = ShinTypography.font(for: .caption, category: traitCollection.preferredContentSizeCategory)
            reachView.textColor = theme.textSecondary.uiColor
            reachView.isHidden = true
            let disclosure = HerdrPanelDisclosureButton(title: L10n.Terminal.reachDetails, theme: theme,
                                                        category: traitCollection.preferredContentSizeCategory)
            disclosure.addAction(UIAction { [weak self, weak disclosure] _ in
                guard let self else { return }
                reachView.isHidden.toggle()
                disclosure?.setExpanded(!reachView.isHidden)
            }, for: .touchUpInside)
            column.addArrangedSubview(disclosure)
            column.addArrangedSubview(reachView)
        }
        column.addArrangedSubview(button(L10n.Terminal.copyBody, style: .primary) { [weak self] in UIPasteboard.general.string = self?.copyBodyText })
        column.addArrangedSubview(button(L10n.Terminal.copyOriginal, style: .secondary) { [weak self] in UIPasteboard.general.string = self?.copyOriginalText })
        navigationItem.shinNeverMinimizeBar()
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentationController?.delegate = self
        UIAccessibility.post(notification: .screenChanged, argument: bodyView)
    }

    private func button(_ title: String, style: HerdrPanelButtonStyle, action: @escaping () -> Void) -> UIButton {
        style.make(title: title, theme: theme, category: traitCollection.preferredContentSizeCategory, action: action)
    }

    private func close() {
        let restore = onEscape
        dismiss(animated: true) { restore?() }
    }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { onEscape?() }

    override public func accessibilityPerformEscape() -> Bool { close(); return true }
    override public var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
    }
    @objc private func escape() { close() }
}
#endif
