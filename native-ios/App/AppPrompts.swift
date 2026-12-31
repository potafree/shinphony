import AppShell
import AppWiring
import ServerUI
import ShinAuth
import ShinConnect
import ShinDesign
import ShinKit
import ShinL10n
import UIKit

/// The prompts a connect may show: host key, password and key passphrase. Each one is a sheet over the top page and
/// answers once; a dismissed sheet is a cancel (or a reject for a host key).
@MainActor
final class AppPrompts: SecretPrompting {
    weak var host: UIViewController?
    var theme: ShinTheme = ShinTheme.appDark

    nonisolated static func unlockReason(_ purpose: UnlockPurpose) -> String {
        switch purpose {
        case .turnOn: L10n.App.unlockTurnOn
        case .keepUnlocked: L10n.App.unlockKeep
        case .unlockKey: L10n.App.unlockKey
        case .relaxSettings: L10n.App.changeFaceId
        }
    }

    func decideHostKey(_ model: HostKeyConfirmationModel) async -> HostKeyDecision {
        ConnectLog.note("trust page requested")
        return await withCheckedContinuation { continuation in
            var answered = false
            let sheet = SheetHandle()
            @MainActor func answer(_ decision: HostKeyDecision) {
                guard !answered else { return }
                answered = true
                sheet.dismiss()
                continuation.resume(returning: decision)
            }
            let controller = HostKeyConfirmationViewController(
                theme: theme, model: model,
                onTrust: { answer(.trust) }, onReject: { answer(.reject) })
            let modal = AppSheet(root: controller) { answer(.reject) }
            Task { @MainActor in
                sheet.attach(modal)
                let shown = await self.show(modal, kind: "trust page")
                if !shown { answer(.reject) }
            }
        }
    }

    func ask(_ kind: SecretKind, for hop: Hop) async -> TypedSecret? {
        ConnectLog.note("secret page requested")
        let label = kind == .password ? "\(hop.username)@\(hop.host)" : L10n.App.keyPassphrase(hop.username, hop.host)
        return await withCheckedContinuation { continuation in
            var answered = false
            let sheet = SheetHandle()
            @MainActor func answer(_ value: TypedSecret?) {
                guard !answered else { return }
                answered = true
                sheet.dismiss()
                continuation.resume(returning: value)
            }
            let controller = PasswordEntryViewController(
                theme: theme, model: PasswordEntryModel(protectOnly: false), targetLabel: label,
                onSubmit: { value, save in answer(TypedSecret(value, save: save)) }, onCancel: { answer(nil) })
            let modal = AppSheet(root: controller) { answer(nil) }
            Task { @MainActor in
                sheet.attach(modal)
                let shown = await self.show(modal, kind: "secret page")
                if !shown { answer(nil) }
            }
        }
    }

    /// Presents `sheet` over the top page once no other page is coming or going. A presentation UIKit refuses (another
    /// one in progress, a page leaving the window) is tried again for up to 5 s; after that the prompt answers as
    /// dismissed, so a connect never waits on a page that is not on screen (NR-98c).
    private func show(_ sheet: UIViewController, kind: String) async -> Bool {
        for attempt in 1...25 {
            guard let presenter = topPresenter() else {
                ConnectLog.note("\(kind) not shown: no window (attempt \(attempt))")
                try? await Task.sleep(for: .milliseconds(200))
                continue
            }
            if presenter.isBeingPresented || presenter.isBeingDismissed || presenter.view.window == nil {
                ConnectLog.note("\(kind) waits: \(type(of: presenter)) in transition (attempt \(attempt))")
                try? await Task.sleep(for: .milliseconds(200))
                continue
            }
            presenter.present(sheet, animated: true)
            if sheet.presentingViewController != nil {
                ConnectLog.note("\(kind) shown over \(type(of: presenter)) (attempt \(attempt))")
                return true
            }
            ConnectLog.note("\(kind) refused by \(type(of: presenter)) (attempt \(attempt))")
            try? await Task.sleep(for: .milliseconds(200))
        }
        ConnectLog.note("\(kind) never shown: answered as dismissed")
        return false
    }

    private func topPresenter() -> UIViewController? {
        var top = host
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

/// A form sheet whose swipe-down dismissal reports once through `onDismiss`.
@MainActor
final class AppSheet: UINavigationController, UIAdaptivePresentationControllerDelegate {
    private let onDismiss: () -> Void

    init(root: UIViewController, onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        super.init(rootViewController: root)
        modalPresentationStyle = .formSheet
        presentationController?.delegate = self
        // Roots that bring their own header (e.g. the server editor) show no
        // empty navigation bar above it; other sheets keep their bar.
        hideNavigationBarIfRootOwnsSheetHeader()
    }

    required init?(coder: NSCoder) { fatalError() }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onDismiss()
    }
}
