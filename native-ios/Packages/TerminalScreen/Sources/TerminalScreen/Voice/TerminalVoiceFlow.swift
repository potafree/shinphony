#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinL10n
import ShinVoice
import UIKit

/// Wires the key-bar microphone, the recording capsule, the controller and the
/// transcript preview to one terminal page (NR-53b). The app (NR-100) owns the
/// controller's services and settings; this type owns the gestures and the
/// order: record → transcribe → preview → insert (or insert directly when the
/// user turned the preview off). A failed insert keeps the text in the sheet.
@MainActor
public final class TerminalVoiceFlow {
    public let controller: VoiceInputController
    public let micButton: VoiceMicButton
    public let capsule: VoiceCapsuleView

    /// Why recording could not start (missing key, Pro, microphone); the app
    /// shows it as a notice.
    public var onError: (String) -> Void = { _ in }
    /// Additive observer for voice busy transitions (so KeyBar Switcher can cancel cleanly without replacing `controller.onChange`).
    public var onBusyStateChanged: ((Bool) -> Void)?
    private var lastReportedBusy = false

    private weak var page: TerminalPageViewController?
    private let service: any VoiceCloudServing
    private let target: () -> String
    private let presentOverride: ((UIViewController) -> Void)?
    private var preview: VoicePreviewSheetViewController?
    private var installed = false

    public init(
        page: TerminalPageViewController,
        controller: VoiceInputController,
        service: any VoiceCloudServing,
        target: @escaping () -> String,
        present: ((UIViewController) -> Void)? = nil
    ) {
        self.page = page
        self.controller = controller
        self.service = service
        self.target = target
        presentOverride = present
        micButton = VoiceMicButton(theme: page.theme, controller: controller, prominent: true)
        capsule = VoiceCapsuleView(theme: page.theme, controller: controller)
    }

    public func install() {
        guard !installed else { return }
        installed = true
        micButton.onTap = { [weak self] in Task { @MainActor [weak self] in await self?.tap() } }
        micButton.onHoldStart = { [weak self] in Task { @MainActor [weak self] in await self?.holdStart() } }
        micButton.onRelease = { [weak self] in Task { @MainActor [weak self] in await self?.release() } }
        capsule.onCancel = { [weak self] in Task { @MainActor [weak self] in await self?.cancel() } }
        capsule.onDone = { [weak self] in Task { @MainActor [weak self] in await self?.finishRecording() } }
        page?.keyBar.setVoiceButton(micButton)
        controller.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    public func uninstall() {
        guard installed else { return }
        installed = false
        controller.onChange = nil
        page?.keyBar.setVoiceButton(nil)
        page?.hideVoiceCapsule(animated: false)
        micButton.removeFromSuperview()
    }

    // MARK: - Gestures

    public func holdStart() async {
        await start(hold: true)
    }

    public func tap() async {
        if controller.busy {
            await finishRecording()
        } else {
            await start(hold: false)
        }
    }

    public func release() async {
        if controller.cancelArmed {
            await cancel()
        } else {
            await finishRecording()
        }
    }

    public func cancel() async {
        await controller.cancel()
        refresh()
    }

    private func start(hold: Bool) async {
        do {
            try await controller.begin(hold: hold)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } catch {
            onError((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            refresh()
        }
    }

    private func finishRecording() async {
        do {
            guard let result = try await controller.finish() else {
                refresh()
                return
            }
            refresh()
            // A note means the text may be wrong or incomplete: the user checks it first (#740).
            if result.settings.skipPreview, result.note.isEmpty {
                guard let page else { return }
                if let failure = page.insertVoiceText(result.text, andEnter: false) {
                    showPreview(result, note: failure)
                }
            } else {
                showPreview(result)
            }
        } catch {
            onError((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            refresh()
        }
    }

    // MARK: - Preview and insert

    public func showPreview(_ result: VoiceResult, note: String = "") {
        guard let page else { return }
        var result = result
        if result.note.isEmpty, !note.isEmpty { result.note = note }
        let sheet = VoicePreviewSheetViewController(
            theme: page.theme, result: result, service: service, target: target(),
            onInsert: { [weak self] text, action in
                guard let page = self?.page else {
                    return L10n.Terminal.voiceSessionGone
                }
                return page.insertVoiceText(text, andEnter: action == .insertAndEnter)
            })
        preview = sheet
        sheet.onFinished = { [weak self] in self?.preview = nil }
        let navigation = sheet.makePresentation()
        if let presentOverride {
            presentOverride(navigation)
        } else {
            page.present(navigation, animated: page.view.window != nil)
        }
    }

    public var visiblePreview: VoicePreviewSheetViewController? { preview }

    // MARK: - State

    private func refresh() {
        micButton.refreshAppearance()
        capsule.refresh()
        let busy = controller.busy
        if busy != lastReportedBusy {
            lastReportedBusy = busy
            onBusyStateChanged?(busy)
        }
        if busy {
            page?.showVoiceCapsule(capsule)
        } else {
            page?.hideVoiceCapsule(animated: true)
        }
    }
}
#endif
