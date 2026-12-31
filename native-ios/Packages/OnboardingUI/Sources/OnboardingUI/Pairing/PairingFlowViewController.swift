import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinPairing
import UIKit
#if canImport(VisionKit)
import VisionKit
#endif
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(PhotosUI)
import PhotosUI
#endif

/// The public entry point for pairing (NR-99 presents it from + ▸ Add Computer and from URL entry):
/// a navigation stack whose pages are install → scan (or paste/pick) → confirm → connected →
/// notification settings hand-off. The pairing work itself is `PairingServicing` (NR-99 wires it to
/// `SshPairingClient` + `ComputerPairingHook`); this controller only moves pages and shows errors.
@MainActor
public final class PairingFlowViewController: UINavigationController {
    public let theme: ShinTheme
    public let model: PairingFlowModel
    private let service: any PairingServicing
    private let onOpenSettings: (ConnectedComputer) -> Void
    private let onFinish: (ConnectedComputer) -> Void
    private let initialLink: String?
    private let clock: () -> Int64
    /// Manual SSH escape hatch (the sheet's quiet secondary link); App wired through R2a can set this.
    public var onManualSSH: (() -> Void)?

    /// The page the sheet opens on: the install command, or straight at step 2 for someone who already ran it
    /// (the regular-width empty Home shows step 1 inline, so its Scan code / Paste link open step 2).
    public enum Start: Sendable, Equatable {
        case install
        case scan
        case paste
    }

    private weak var scanPage: PairingScanViewController?
    private weak var pastePage: PairingPastePickViewController?
    private weak var confirmPage: PairingConfirmViewController?
    nonisolated(unsafe) private var activeTask: Task<Void, Never>?
    private var activeTaskID: UUID?

    public static let formSheetSize = CGSize(width: 540, height: 640)
    private var explicitPreferredContentSize: CGSize?

    public override var preferredContentSize: CGSize {
        get { explicitPreferredContentSize ?? Self.formSheetSize }
        set {
            explicitPreferredContentSize = newValue
            super.preferredContentSize = newValue
        }
    }

    public init(theme: ShinTheme, model: PairingFlowModel? = nil, service: any PairingServicing,
                onOpenSettings: @escaping (ConnectedComputer) -> Void,
                onFinish: @escaping (ConnectedComputer) -> Void,
                initialLink: String? = nil,
                onManualSSH: (() -> Void)? = nil,
                startAt: Start = .install,
                clock: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }) {
        self.theme = theme
        self.model = model ?? PairingFlowModel()
        self.service = service
        self.onOpenSettings = onOpenSettings
        self.onFinish = onFinish
        self.initialLink = initialLink
        self.onManualSSH = onManualSSH
        self.clock = clock
        super.init(rootViewController: UIViewController())
        modalPresentationStyle = .formSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        navigationBar.prefersLargeTitles = true
        if self.model.scanAvailability == .available {
            self.model.scanAvailability = Self.cameraAvailability()
        }
        let install = makeInstallPage()
        setViewControllers([install], animated: false)
        switch startAt {
        case .install: break
        case .scan:
            if self.model.goToScan() { pushViewController(makeScanPage(), animated: false) }
        case .paste:
            if self.model.goToPastePick() { pushViewController(makePastePage(), animated: false) }
        }
        if startAt == .install, let initialLink, PairingLinkParser.isPairLink(initialLink) {
            // A link that opened the flow begins on the paste page, so a malformed code keeps its fallbacks.
            _ = self.model.goToPastePick()
            let paste = makePastePage()
            pushViewController(paste, animated: false)
            Task { @MainActor [weak self] in self?.handleInvitationText(initialLink, entry: .link) }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        activeTask?.cancel()
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            cancelInFlightWork()
        }
    }

    /// Cancels any in-flight `begin`, `confirm`, or `saveForLater` request and clears busy state.
    public func cancelInFlightWork() {
        activeTaskID = nil
        activeTask?.cancel()
        activeTask = nil
        model.isBusy = false
        confirmPage?.setBusy(false)
    }

    static func cameraAvailability() -> PairingScanAvailability {
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        if !DataScannerViewController.isSupported || !DataScannerViewController.isAvailable {
            return .unavailable
        }
        #endif
        #if canImport(AVFoundation)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted: return .denied
        default: return .available
        }
        #endif
        return .available
    }

    // MARK: - Pages

    private func makeInstallPage() -> PairingInstallViewController {
        PairingInstallViewController(
            theme: theme, model: model,
            onNext: { [weak self] in self?.showScan() },
            onManualSSH: { [weak self] in
                guard let self else { return }
                if let onManualSSH = self.onManualSSH { onManualSSH() } else { self.showPastePick() }
            })
    }

    private func makeScanPage() -> PairingScanViewController {
        let page = PairingScanViewController(
            theme: theme, model: model,
            onResult: { [weak self] text in self?.handleInvitationText(text, entry: .scan) },
            onOpenSettings: { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) },
            onPickImage: { [weak self] in self?.presentImagePicker() },
            onSubmitLink: { [weak self] text in self?.handleInvitationText(text, entry: .paste) })
        scanPage = page
        return page
    }

    private func makePastePage() -> PairingPastePickViewController {
        let page = PairingPastePickViewController(
            theme: theme, model: model,
            onSubmit: { [weak self] text in
                guard let self else { return }
                let entry: PairingEntryKind = PairingLinkParser.isPairLink(text) ? .link : .paste
                self.handleInvitationText(text, entry: entry)
            },
            onPickImage: { [weak self] in self?.presentImagePicker() })
        pastePage = page
        return page
    }

    private func makeConfirmPage(candidate: PairingCandidate) -> PairingConfirmViewController {
        let page = PairingConfirmViewController(
            theme: theme, model: model, candidate: candidate,
            onConfirm: { [weak self] review in self?.confirm(review) },
            onSaveLater: { [weak self] in self?.saveForLater() })
        page.onPopped = { [weak self] in self?.cancelInFlightWork() }
        confirmPage = page
        return page
    }

    private func makeConnectedPage(computer: ConnectedComputer) -> PairingConnectedViewController {
        PairingConnectedViewController(
            theme: theme, model: model, connected: computer,
            onDone: { [weak self] in
                guard let self, let computer = model.connected else { return }
                onFinish(computer)
            },
            onNotifications: { [weak self] in self?.showNotificationHandoff() })
    }

    // MARK: - Navigation

    public func showScan() {
        guard model.goToScan() else { return }
        pushViewController(makeScanPage(), animated: true)
    }

    public func showPastePick() {
        guard model.goToPastePick() else { return }
        pushViewController(makePastePage(), animated: true)
    }

    private func showNotificationHandoff() {
        guard model.openNotificationSettings() else { return }
        let page = PairingNotificationHandoffViewController(theme: theme, model: model) { [weak self] in
            guard let self, let computer = model.connected else { return }
            model.markNotificationsStarted()
            onOpenSettings(computer)
        }
        pushViewController(page, animated: true)
    }

    /// Opening the next page ends editing first, so a keyboard never stays up over a page without a field (NR-99).
    override public func pushViewController(_ viewController: UIViewController, animated: Bool) {
        view.endEditing(true)
        super.pushViewController(viewController, animated: animated)
    }

    override public func popViewController(animated: Bool) -> UIViewController? {
        let popped = super.popViewController(animated: animated)
        if model.step == .notificationHandoff {
            _ = model.returnFromNotificationSettings()
        } else {
            _ = model.back()
        }
        return popped
    }

    // MARK: - Invitation handling

    /// Parses a scanned, pasted, picked or linked invitation and asks the service to begin it.
    /// An invalid link/code keeps the current page and shows the clear message there.
    public func handleInvitationText(_ text: String, entry: PairingEntryKind) {
        cancelInFlightWork()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            showEntryError(L10n.Onboarding.copyLinkFirst)
            return
        }
        switch PairingLinkParser.parse(trimmed, nowMilliseconds: clock()) {
        case let .failure(error):
            let message = PairingLinkParser.message(for: error)
            model.fail(message: message)
            showEntryError(message)
        case let .success(invitation):
            let taskID = UUID()
            activeTaskID = taskID
            let service = service
            model.isBusy = true
            activeTask = Task { @MainActor [weak self] in
                defer {
                    if let self, self.activeTaskID == taskID {
                        self.activeTaskID = nil
                        self.activeTask = nil
                        self.model.isBusy = false
                    }
                }
                do {
                    let candidate = try await service.begin(invitation)
                    guard !Task.isCancelled, let self else { return }
                    if self.model.begin(candidate: candidate, entry: entry) {
                        self.pushViewController(self.makeConfirmPage(candidate: candidate), animated: true)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    let described = PairingErrorMessage.describe(error: error)
                    self.model.fail(message: described.message, diagnostic: described.diagnostic)
                    self.showEntryError(described.message)
                }
            }
        }
    }

    private func beginInvitation(_ text: String, entry: PairingEntryKind) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            showEntryError(L10n.Onboarding.copyLinkFirst)
            return
        }
        switch PairingLinkParser.parse(trimmed, nowMilliseconds: clock()) {
        case let .failure(error):
            let message = PairingLinkParser.message(for: error)
            model.fail(message: message)
            showEntryError(message)
        case let .success(invitation):
            model.isBusy = true
            defer { model.isBusy = false }
            do {
                let candidate = try await service.begin(invitation)
                guard !Task.isCancelled else { return }
                if model.begin(candidate: candidate, entry: entry) {
                    pushViewController(makeConfirmPage(candidate: candidate), animated: true)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let described = PairingErrorMessage.describe(error: error)
                model.fail(message: described.message, diagnostic: described.diagnostic)
                showEntryError(described.message)
            }
        }
    }

    private func showEntryError(_ message: String) {
        if model.step == .scan {
            scanPage?.showError(message)
        } else {
            pastePage?.showError(message)
        }
    }

    // MARK: - Confirm

    private func handleSasCode(_ sasCode: String) {
        model.updateSasCode(sasCode)
        confirmPage?.showSasCode(sasCode)
    }

    private func confirm(_ review: PairingReviewValues) {
        guard !model.isBusy, let candidate = model.candidate else { return }
        confirmPage?.endEditingNow()
        model.isBusy = true
        confirmPage?.setBusy(true)
        activeTask?.cancel()
        let taskID = UUID()
        activeTaskID = taskID
        let service = service
        activeTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.activeTaskID == taskID {
                    self.activeTaskID = nil
                    self.activeTask = nil
                    self.model.isBusy = false
                    self.confirmPage?.setBusy(false)
                }
            }
            do {
                let connected = try await service.confirm(candidate, review: review) { @Sendable [weak self] sasCode in
                    guard !Task.isCancelled else { return }
                    await MainActor.run { [weak self] in
                        self?.handleSasCode(sasCode)
                    }
                }
                guard !Task.isCancelled, let self else { return }
                if self.model.succeed(connected) {
                    self.pushViewController(self.makeConnectedPage(computer: connected), animated: true)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.handleConfirmFailure(error)
            }
        }
    }

    private func saveForLater() {
        guard !model.isBusy, let candidate = model.candidate, let page = confirmPage, let review = page.currentReview() else { return }
        confirmPage?.endEditingNow()
        model.isBusy = true
        confirmPage?.setBusy(true)
        activeTask?.cancel()
        let taskID = UUID()
        activeTaskID = taskID
        let service = service
        activeTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.activeTaskID == taskID {
                    self.activeTaskID = nil
                    self.activeTask = nil
                    self.model.isBusy = false
                    self.confirmPage?.setBusy(false)
                }
            }
            do {
                let connected = try await service.saveForLater(candidate, review: review)
                guard !Task.isCancelled, let self else { return }
                if self.model.saveLater(connected) {
                    self.pushViewController(self.makeConnectedPage(computer: connected), animated: true)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.handleConfirmFailure(error)
            }
        }
    }

    private func handleConfirmFailure(_ error: any Error) {
        let described = PairingErrorMessage.describe(error: error)
        var canSaveLater = false
        if case .reachability = error as? PairingServiceFailure { canSaveLater = true }
        model.fail(message: described.message, diagnostic: described.diagnostic, canSaveLater: canSaveLater)
        model.userEditable = true
        confirmPage?.enableUserEditing()
        confirmPage?.showError(described.message, canSaveLater: canSaveLater)
    }

    // MARK: - Image picking

    private func presentImagePicker() {
        #if canImport(PhotosUI)
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
        #endif
    }

    // MARK: - Test hooks

    public func showScanForTesting() { showScan() }
    public func showPastePickForTesting() { showPastePick() }
    public func handleInvitationTextForTesting(_ text: String, entry: PairingEntryKind) async {
        await beginInvitation(text, entry: entry)
    }
}

#if canImport(PhotosUI)
extension PairingFlowViewController: PHPickerViewControllerDelegate {
    public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            guard let self, let image = object as? UIImage, let cgImage = image.cgImage,
                  let text = BarcodeImageReader.detectQR(in: cgImage) else {
                Task { @MainActor [weak self] in
                    self?.showEntryError(L10n.Onboarding.noCodeInImage)
                }
                return
            }
            Task { @MainActor [weak self] in self?.handleInvitationText(text, entry: .image) }
        }
    }
}
#endif
#endif
