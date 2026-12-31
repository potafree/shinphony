#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// Explains OSC 133 shell markers and offers the setup snippets to copy,
/// shown when the shell emits no marks yet. "Copy setup snippet" copies the
/// snippet for that shell.
@MainActor
public final class CommandOutputSetupViewController: UIViewController {
    public let componentTheme: ShinTheme
    public let copyBashButton = UIButton(type: .system)
    public let copyZshButton = UIButton(type: .system)
    private let writeClipboard: (String) -> Void
    private let copiedLabel = UILabel()

    public init(theme: ShinTheme, writeClipboard: @escaping (String) -> Void) {
        componentTheme = theme
        self.writeClipboard = writeClipboard
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = componentTheme.canvas.uiColor
        view.accessibilityIdentifier = "terminal-command-output-setup"
        title = L10n.Terminal.outputSetupTitle
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.shinNeverMinimizeBar()
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done, target: self, action: #selector(doneTapped))
        navigationItem.rightBarButtonItem?.tintColor = componentTheme.accent.uiColor
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "command-output-setup-done"

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.md)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        stack.addArrangedSubview(bodyLabel(
            L10n.Terminal.outputSetupBody))
        stack.addArrangedSubview(bodyLabel(
            L10n.Terminal.outputSetupBash))

        stack.addArrangedSubview(section(title: "Bash", snippet: Osc133Setup.bash, button: copyBashButton,
                                         identifier: "terminal.commandOutputSetup.copyBash"))
        stack.addArrangedSubview(section(title: "Zsh", snippet: Osc133Setup.zsh, button: copyZshButton,
                                         identifier: "terminal.commandOutputSetup.copyZsh"))

        copiedLabel.font = ShinTypography.font(for: .caption)
        copiedLabel.textColor = componentTheme.textSecondary.uiColor
        copiedLabel.isHidden = true
        copiedLabel.accessibilityIdentifier = "command-output-setup-copied"
        stack.addArrangedSubview(copiedLabel)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: CGFloat(ShinSpacing.md)),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -2 * CGFloat(ShinSpacing.md)),
        ])
        copyBashButton.addAction(UIAction { [weak self] _ in self?.copyBashForTesting() }, for: .touchUpInside)
        copyZshButton.addAction(UIAction { [weak self] _ in self?.copyZsh() }, for: .touchUpInside)
    }

    @objc private func doneTapped() {
        dismiss(animated: true)
    }

    /// Copies the Bash snippet; also the test seam for the button.
    public func copyBashForTesting() {
        writeClipboard(Osc133Setup.bash)
        copiedLabel.text = L10n.Terminal.bashSetupCopied
        copiedLabel.isHidden = false
    }

    public func copyZsh() {
        writeClipboard(Osc133Setup.zsh)
        copiedLabel.text = L10n.Terminal.zshSetupCopied
        copiedLabel.isHidden = false
    }

    private func bodyLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = ShinTypography.font(for: .body)
        label.textColor = componentTheme.text.uiColor
        label.numberOfLines = 0
        return label
    }

    private func section(title: String, snippet: String, button: UIButton, identifier: String) -> UIView {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = ShinTypography.font(for: .title)
        titleLabel.textColor = componentTheme.text.uiColor
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping

        var buttonConfig = UIButton.Configuration.plain()
        buttonConfig.title = L10n.Terminal.copySetupSnippet
        buttonConfig.baseForegroundColor = componentTheme.accent.uiColor
        buttonConfig.titleLineBreakMode = .byWordWrapping
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        button.configuration = buttonConfig
        button.tintColor = componentTheme.accent.uiColor
        button.titleLabel?.font = ShinTypography.font(for: .body)
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.lineBreakMode = .byWordWrapping
        button.accessibilityIdentifier = identifier
        button.accessibilityLabel = L10n.Terminal.copySetupSnippetFor(title)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)).isActive = true

        let stacking = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let header = UIStackView(arrangedSubviews: [titleLabel, button])
        header.axis = stacking ? .vertical : .horizontal
        header.spacing = CGFloat(ShinSpacing.sm)
        header.alignment = stacking ? .fill : .center
        header.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        // The snippet follows Dynamic Type (it scrolls sideways, so a larger size never wraps a command).
        let codeFont = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            compatibleWith: UITraitCollection(
                preferredContentSizeCategory: traitCollection.preferredContentSizeCategory))
        let code = UILabel()
        code.text = snippet
        code.font = codeFont
        code.textColor = componentTheme.text.uiColor
        code.numberOfLines = 0
        code.lineBreakMode = .byCharWrapping
        code.preferredMaxLayoutWidth = .greatestFiniteMagnitude
        code.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInset = UIEdgeInsets(
            top: CGFloat(ShinSpacing.sm), left: CGFloat(ShinSpacing.sm),
            bottom: CGFloat(ShinSpacing.sm), right: CGFloat(ShinSpacing.sm))
        scroll.accessibilityIdentifier = "command-output-setup-code-\(title)"
        scroll.addSubview(code)
        let box = UIView()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.backgroundColor = componentTheme.raised.uiColor
        box.layer.cornerRadius = CGFloat(ShinRadius.control)
        box.layer.borderWidth = 1
        box.layer.borderColor = componentTheme.textSecondary.withAlpha(0.3).uiColor.cgColor
        box.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: box.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            scroll.heightAnchor.constraint(equalTo: code.heightAnchor, constant: 2 * CGFloat(ShinSpacing.sm)),
            code.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            code.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            code.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            code.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            code.widthAnchor.constraint(equalToConstant: (snippet.components(separatedBy: "\n").map {
                ($0 as NSString).size(withAttributes: [.font: codeFont]).width
            }.max() ?? 0).rounded(.up)),
        ])

        let sectionStack = UIStackView(arrangedSubviews: [header, box])
        sectionStack.axis = .vertical
        sectionStack.spacing = CGFloat(ShinSpacing.sm)
        sectionStack.translatesAutoresizingMaskIntoConstraints = false
        return sectionStack
    }
}
#endif
