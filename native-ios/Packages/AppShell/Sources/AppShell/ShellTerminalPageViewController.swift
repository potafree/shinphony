#if canImport(UIKit)
import ShinDesign
import UIKit

/// The terminal page: the self-drawn `ShellTopBar` over a canvas that hosts the terminal content (UI-3).
@MainActor
public final class ShellTerminalPageViewController: UIViewController, ShellThemeable {
    public private(set) var topBar: ShellTopBar?
    public let content: UIViewController
    private let canvas = UIView()
    private var theme: ShinTheme?
    private var foldsInRoot: [ShellRect] = []
    private weak var foldReference: UIView?

    public init(title: String, content: UIViewController) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let bar = ShellTopBar()
        bar.titleLabel.text = title
        bar.backButton.addAction(UIAction { [weak self] _ in self?.goBack() }, for: .primaryActionTriggered)
        view.addSubview(bar)
        topBar = bar
        canvas.accessibilityIdentifier = "terminal-page.canvas"
        canvas.layer.cornerRadius = ShinRadius.canvas
        canvas.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        canvas.clipsToBounds = true
        view.addSubview(canvas)
        addChild(content)
        canvas.addSubview(content.view)
        content.didMove(toParent: self)
        if let theme = theme ?? shellRoot?.theme {
            apply(theme: theme)
        }
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let root = shellRoot {
            apply(theme: root.theme)
            root.syncFolds(into: self)
        }
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let bar = topBar else { return }
        bar.showsBack = showsBack
        let barHeight = view.safeAreaInsets.top + ShellTopBar.rowHeight
        bar.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: barHeight)
        canvas.frame = CGRect(x: 0, y: barHeight, width: view.bounds.width, height: max(0, view.bounds.height - barHeight))
        content.view.frame = canvas.bounds
        bar.foldsInBar = foldsInBar(bar)
        bar.layoutIfNeeded()
    }

    public func apply(theme: ShinTheme) {
        self.theme = theme
        guard isViewLoaded else { return }
        view.backgroundColor = theme.frame.uiColor
        canvas.backgroundColor = theme.canvas.uiColor
        topBar?.apply(theme: theme)
    }

    func setFolds(_ folds: [ShellRect], in reference: UIView) {
        foldsInRoot = folds
        foldReference = reference
        view.setNeedsLayout()
    }

    private var showsBack: Bool {
        guard let navigation = navigationController else { return false }
        return navigation.viewControllers.first !== self || splitViewController?.isCollapsed == true
    }

    private var shellRoot: ShellRootViewController? {
        sequence(first: parent, next: { $0?.parent }).lazy.compactMap { $0 as? ShellRootViewController }.first
    }

    private func foldsInBar(_ bar: ShellTopBar) -> [ShellRect] {
        guard let reference = foldReference else { return [] }
        return foldsInRoot.map { ShellRect(bar.convert($0.cgRect, from: reference)) }
    }

    private func goBack() {
        navigationController?.popViewController(animated: true)
    }
}
#endif
