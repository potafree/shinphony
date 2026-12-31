#if canImport(UIKit)
import UIKit

/// R7 (#702): SSH passwords and passphrases are stored in Shinphony's own keychain, never in iCloud Keychain, so the
/// system "Save Password?" sheet must not appear when a credential form leaves the screen.
///
/// iOS offers to save when a form with a secure field (and a username-looking field) leaves the window while the
/// secure field holds text. Two guards, both public API:
/// 1. every secret field sets `textContentType = .oneTimeCode`, which takes it out of Password AutoFill (no save
///    offer, no password suggestions in the QuickType bar); no field in these forms claims `.username`/`.password`;
/// 2. when the page is dismissed or popped, the secret fields are emptied in `viewWillDisappear` — the value has
///    already been handed to `onSave`/`onSubmit` — so the heuristic finds nothing to save. An interactive dismissal
///    that is cancelled puts the text back.
@MainActor
public enum HostCredentialAutoFill {
    /// Marks `field` as a host secret: out of Password AutoFill.
    public static func optOut(_ field: UITextField) {
        field.textContentType = .oneTimeCode
        field.passwordRules = nil
    }

    /// R8 (#710): marks a user-name field in a host credential form out of Password AutoFill too, so the system
    /// offer has no username-looking field next to the secret. Side effect accepted by the user: no username
    /// suggestions in the QuickType bar on these fields.
    public static func optOutUser(_ field: UITextField) {
        field.textContentType = .oneTimeCode
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
    }

    /// Every host-secret text field under `root`. R8 (#710): user-name fields also opt out with `.oneTimeCode`, so
    /// only secure fields are secrets to clear.
    static func secretFields(in root: UIView) -> [UITextField] {
        var found: [UITextField] = []
        if let field = root as? UITextField, field.isSecureTextEntry, field.textContentType == .oneTimeCode {
            found.append(field)
        }
        for subview in root.subviews { found += secretFields(in: subview) }
        return found
    }

    /// Empties every host-secret field under `root`; returns what was there, for `restore`.
    @discardableResult
    public static func clearSecrets(in root: UIView) -> [(UITextField, String)] {
        let fields = secretFields(in: root)
        let saved = fields.compactMap { field -> (UITextField, String)? in
            guard let text = field.text, !text.isEmpty else { return nil }
            return (field, text)
        }
        for field in fields { field.text = "" }
        return saved
    }

    /// Whether `controller` is leaving for good (dismissed, popped, or inside a sheet being dismissed) rather than
    /// covered by a pushed page.
    static func isLeaving(_ controller: UIViewController) -> Bool {
        controller.isBeingDismissed || controller.isMovingFromParent
            || (controller.navigationController?.isBeingDismissed ?? false)
    }

    /// Call from `viewWillDisappear`: clears the secrets when the page is leaving; a cancelled interactive
    /// dismissal restores them.
    public static func pageWillDisappear(_ controller: UIViewController) {
        guard controller.isViewLoaded, isLeaving(controller) else { return }
        let saved = clearSecrets(in: controller.view)
        guard !saved.isEmpty, let coordinator = controller.transitionCoordinator else { return }
        coordinator.animate(alongsideTransition: nil) { context in
            guard context.isCancelled else { return }
            for (field, text) in saved { field.text = text }
        }
    }
}
#endif
