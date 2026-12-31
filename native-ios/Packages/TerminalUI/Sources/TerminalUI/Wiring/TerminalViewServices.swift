#if os(iOS)
import ShinL10n
import UIKit

/// The system boundaries `TerminalView` reaches through for selection,
/// paste, links and marked text (NR-49a). `system` uses the general
/// pasteboard, `UIApplication.open`, the nearest view controller and a
/// system alert; tests swap in recorders.
@MainActor
public struct TerminalViewServices {
    public var readPasteboard: () -> String?
    /// Whether the pasteboard holds text, without reading it (no paste
    /// permission prompt just to build a menu).
    public var pasteboardHasStrings: () -> Bool
    public var writePasteboard: (String) -> Void
    /// Opens a link outside the app (browser, Files).
    public var openURL: (URL) -> Void
    /// Presents a sheet over the view (Clean Up & Copy).
    public var present: (UIViewController, UIView) -> Void
    /// Asks before a multi-line paste is sent without bracketed paste;
    /// calls the decision once (true: send).
    public var confirmPaste: (String, UIView, @escaping (Bool) -> Void) -> Void
    /// Overrides where marked (IME composing) text goes: the text (nil to
    /// remove it) and the grid cell it starts at. Nil: the view's renderer.
    public var drawMarkedText: ((String?, Int, Int) -> Void)?

    public init(readPasteboard: @escaping () -> String?,
                pasteboardHasStrings: @escaping () -> Bool,
                writePasteboard: @escaping (String) -> Void,
                openURL: @escaping (URL) -> Void,
                present: @escaping (UIViewController, UIView) -> Void,
                confirmPaste: @escaping (String, UIView, @escaping (Bool) -> Void) -> Void,
                drawMarkedText: ((String?, Int, Int) -> Void)? = nil) {
        self.readPasteboard = readPasteboard
        self.pasteboardHasStrings = pasteboardHasStrings
        self.writePasteboard = writePasteboard
        self.openURL = openURL
        self.present = present
        self.confirmPaste = confirmPaste
        self.drawMarkedText = drawMarkedText
    }

    public static var system: TerminalViewServices {
        TerminalViewServices(
            readPasteboard: { UIPasteboard.general.string },
            pasteboardHasStrings: { UIPasteboard.general.hasStrings },
            writePasteboard: { UIPasteboard.general.string = $0 },
            openURL: { UIApplication.shared.open($0) },
            present: { controller, view in presenter(for: view)?.present(controller, animated: true) },
            confirmPaste: { text, view, decide in
                guard let presenter = presenter(for: view) else { return decide(false) }
                presenter.present(pasteConfirmationAlert(text: text, decide: decide), animated: true)
            })
    }

    /// The system alert for a multi-line paste (plan §1.1 U-2: system
    /// confirmation style): Cancel, then "Paste anyway".
    public static func pasteConfirmationAlert(text: String, decide: @escaping (Bool) -> Void) -> UIAlertController {
        let alert = UIAlertController(title: PasteSafety.confirmationTitle,
                                      message: L10n.TerminalKit.linesWillBeSent(lineCount(text)),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel) { _ in decide(false) })
        alert.addAction(UIAlertAction(title: PasteSafety.confirmationAction, style: .default) { _ in decide(true) })
        return alert
    }

    static func lineCount(_ text: String) -> Int {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.last?.isEmpty == true ? lines.count - 1 : lines.count
    }

    /// The topmost view controller presented over the one showing `view`.
    static func presenter(for view: UIView) -> UIViewController? {
        var responder: UIResponder? = view
        while let current = responder, !(current is UIViewController) { responder = current.next }
        var controller = (responder as? UIViewController) ?? view.window?.rootViewController
        while let presented = controller?.presentedViewController, !presented.isBeingDismissed {
            controller = presented
        }
        return controller
    }
}
#endif
