#if os(iOS)
import UIKit

/// NR-49a item 4: every paste path (edit menu, ⌘V, the key bar's paste
/// key) goes through `requestPaste`, which asks before a multi-line paste
/// that the program did not bracket (`PasteSafety`).
extension TerminalView {
    /// Whether a paste can go out now: the clipboard has text and the terminal takes input.
    var canPaste: Bool { !hardwareKeyboard.isReadOnly && services.pasteboardHasStrings() }

    /// Pastes text into the terminal, asking first when `PasteSafety`
    /// says so. A read-only terminal sends nothing; while one question is
    /// open, further pastes are dropped.
    public func requestPaste(_ text: String) {
        guard !hardwareKeyboard.isReadOnly, !wiring.pasteAsking else { return }
        switch PasteSafety.decide(text: text, bracketed: terminal.bracketedPaste) {
        case .empty:
            return
        case .send:
            sendPaste(text)
        case .needsConfirmation:
            wiring.pasteAsking = true
            var decided = false
            services.confirmPaste(text, self) { [weak self] send in
                guard !decided else { return }
                decided = true
                self?.wiring.pasteAsking = false
                if send { self?.sendPaste(text) }
            }
        }
    }

    /// `PasteSafety.bytes`: libghostty's paste encoding, or xterm's rules
    /// for CRLF and control characters; like typing, it returns to the
    /// newest output. The bytes leave through the controller, like typing: the app's session bridge takes
    /// `controller.onSend` and never sets the view's own `onSend` (F1, #751: paste used to call only the view's
    /// handler, so in the app every paste was dropped).
    func sendPaste(_ text: String) {
        guard let bytes = try? PasteSafety.bytes(text: text, bracketed: terminal.bracketedPaste), !bytes.isEmpty
        else { return }
        if !controller.follow.isFollowing || !terminal.viewportAtBottom { scrollToBottom(animated: false) }
        controller.onSend?(Data(bytes))
    }

    /// Pastes the pasteboard's text through `requestPaste`.
    public func pasteFromPasteboard() {
        guard let text = services.readPasteboard() else { return }
        requestPaste(text)
    }
}
#endif
