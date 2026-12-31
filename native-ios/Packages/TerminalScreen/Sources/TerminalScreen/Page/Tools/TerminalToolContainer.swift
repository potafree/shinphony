#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// Supplies the content of the page's tools other than the terminal. Files, Git and Web packages implement it; the
/// page embeds what it returns in the canvas.
@MainActor
public protocol TerminalToolProvider: AnyObject {
    /// The tools to offer, in order. The page always puts Terminal first.
    var tools: [TerminalTool] { get }
    /// The content for `tool`, made once and kept while the page lives.
    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController
}

/// Offers every tool and shows a placeholder for the ones whose packages are not there yet.
@MainActor
public final class PlaceholderToolProvider: TerminalToolProvider {
    public let tools: [TerminalTool]

    public init(tools: [TerminalTool] = TerminalTool.allCases) {
        self.tools = tools
    }

    public func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController {
        TerminalToolPlaceholderViewController(tool: tool, theme: theme)
    }
}

/// A tool that has no content yet: its symbol and name on the canvas.
@MainActor
public final class TerminalToolPlaceholderViewController: UIViewController {
    public let tool: TerminalTool
    private let theme: ShinTheme

    public init(tool: TerminalTool, theme: ShinTheme) {
        self.tool = tool
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.canvas.uiColor
        view.accessibilityIdentifier = "terminal-tool-placeholder-\(tool.rawValue)"
        let image = UIImageView(image: UIImage(systemName: tool.systemImage))
        image.tintColor = theme.textSecondary.uiColor
        image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title2)
        let title = UILabel()
        title.text = tool.label
        title.font = ShinTypography.font(for: .title, category: traitCollection.preferredContentSizeCategory)
        title.textColor = theme.text.uiColor
        let note = UILabel()
        note.text = L10n.Terminal.toolUnavailable
        note.font = ShinTypography.font(for: .secondary, category: traitCollection.preferredContentSizeCategory)
        note.textColor = theme.textSecondary.uiColor
        note.numberOfLines = 0
        note.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [image, title, note])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = CGFloat(ShinSpacing.sm)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.layoutMarginsGuide.trailingAnchor)
        ])
    }
}
#endif
