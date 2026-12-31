#if os(iOS)
import TerminalCore
import TerminalRenderer
import UIKit

/// Hosts a `TerminalView` above the keyboard: the view's bottom follows
/// `keyboardLayoutGuide`, so keyboard show/hide and rotation resize the
/// grid through ordinary layout (the view reports the new grid via
/// `onResize`). See STATE-SP-04 for the wiring the app shell uses.
public final class TerminalViewController: UIViewController {
    public let terminalView: TerminalView

    public var onSend: ((Data) -> Void)? {
        get { terminalView.onSend }
        set { terminalView.onSend = newValue }
    }
    public var onResize: ((Int, Int) -> Void)? {
        get { terminalView.onResize }
        set { terminalView.onResize = newValue }
    }
    /// The grid last reported through `onResize`; nil until the view has
    /// laid out with a real size. Open a remote at this size (SP-15).
    public var reportedGrid: (cols: Int, rows: Int)? { terminalView.controller.reportedGrid }
    public var configuration: TerminalViewConfiguration {
        get { terminalView.configuration }
        set { terminalView.configuration = newValue }
    }

    public init(terminal: Terminal, renderer: TerminalRenderer,
                configuration: TerminalViewConfiguration = TerminalViewConfiguration()) throws {
        terminalView = try TerminalView(terminal: terminal, renderer: renderer, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = terminalView.backgroundColor
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(terminalView)
        // Full-width pinning (SP-16 item 4): the terminal view reads
        // its own safeAreaInsets and insets the grid by them, so the
        // text never touches the screen edge in any orientation.
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            terminalView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            terminalView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        ])
    }

    /// #979 PW-B: appearance is a presence trigger (tab switch, full-screen covers).
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        terminalView.reevaluatePresence()
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        terminalView.reevaluatePresence()
    }

    /// Remote output. Main thread.
    public func feed(_ data: Data) {
        terminalView.feed(data)
    }

    public func focusInput() {
        terminalView.focusInput()
    }
}
#endif
