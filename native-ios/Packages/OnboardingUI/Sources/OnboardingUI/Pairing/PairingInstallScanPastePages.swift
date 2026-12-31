import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit
#if canImport(VisionKit)
import VisionKit
#endif

/// Step 1 of the pairing sheet: the install command on a one-line scrolling mono card with a
/// trailing 44 pt copy icon inside the card (doc.on.doc → checkmark + "Copied" 1.5 s + success
/// haptic), the OS choice as a native `UISegmentedControl`, one primary **Next** to step 2, and
/// the quiet manual-SSH link.
@MainActor
public final class PairingInstallViewController: UIViewController {
    public let theme: ShinTheme
    public let model: PairingFlowModel
    private let onNext: () -> Void
    private let onManualSSH: (() -> Void)?

    public let stepTitleLabel: UILabel
    public let platformSegmented: UISegmentedControl
    private let platformScroll: PlatformSegmentedScrollView
    public let commandCard: PairingCommandCardView
    public let nextButton: ShinGlassButton
    public let manualSSHButton: ShinTextAction
    public let errorLabel: UILabel

    public var commandLabel: UILabel { commandCard.commandLabel }
    public var commandScroll: UIScrollView { commandCard.commandScroll }
    public var copyButton: ShinIconButton { commandCard.copyButton }
    public var copiedLabel: UILabel { commandCard.copiedLabel }
    /// Success haptic on copy; tests inject a counter.
    public var feedback: @MainActor () -> Void {
        get { commandCard.feedback }
        set { commandCard.feedback = newValue }
    }
    /// How long the "Copied" state stays (DESIGN D5: 1.5 s).
    public var copiedDuration: TimeInterval {
        get { commandCard.copiedDuration }
        set { commandCard.copiedDuration = newValue }
    }

    public init(theme: ShinTheme, model: PairingFlowModel,
                onNext: @escaping () -> Void,
                onCopy: ((String) -> Void)? = nil,
                onManualSSH: (() -> Void)? = nil) {
        self.theme = theme
        self.model = model
        self.onNext = onNext
        self.onManualSSH = onManualSSH
        stepTitleLabel = PairingPageSupport.label(
            L10n.Onboarding.step1of2, theme: theme, role: .title3, identifier: "pairing.install.step1")
        let platform = PairingPageSupport.platformSegmented(
            theme: theme, windows: model.windowsCommand, identifier: "pairing.install.platform")
        platformScroll = platform
        platformSegmented = platform.control
        commandCard = PairingCommandCardView(
            theme: theme, command: model.installCommand, identifierPrefix: "pairing.install", onCopy: onCopy)
        nextButton = PairingPageSupport.primaryButton(
            theme: theme, title: L10n.Common.next, identifier: "pairing.install.next", onTap: {})
        manualSSHButton = ShinTextAction(theme: theme, title: L10n.Onboarding.sshInstead, link: true) {
            onManualSSH?()
        }
        manualSSHButton.accessibilityIdentifier = "pairing.install.manualSSH"
        manualSSHButton.accessibilityTraits.insert(.link)
        errorLabel = PairingPageSupport.errorLabel(theme: theme, identifier: "pairing.install.error")
        super.init(nibName: nil, bundle: nil)
        title = L10n.Onboarding.pairComputer
        navigationItem.largeTitleDisplayMode = .always
        nextButton.onTap = { [weak self] in self?.onNext() }
        platformSegmented.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            selectPlatform(windows: platformSegmented.selectedSegmentIndex == 1)
        }, for: .valueChanged)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Switches the one-liner between POSIX and Windows (the choice is the computer's shell, not this phone's).
    public func selectPlatform(windows: Bool) {
        model.windowsCommand = windows
        platformSegmented.selectedSegmentIndex = windows ? 1 : 0
        commandCard.setCommand(model.installCommand)
    }

    public func showError(_ message: String?) {
        errorLabel.text = message
        errorLabel.isHidden = message == nil
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .always
        let stack = PairingPageSupport.scrollStack(in: view, theme: theme)
        stack.addArrangedSubview(stepTitleLabel)
        stack.addArrangedSubview(PairingPageSupport.label(
            L10n.Onboarding.installBody,
            theme: theme, role: .subheadline))
        stack.addArrangedSubview(platformScroll)
        stack.addArrangedSubview(commandCard)
        stack.addArrangedSubview(nextButton)
        stack.addArrangedSubview(manualSSHButton)
        stack.addArrangedSubview(errorLabel)
    }
}

/// Step 2 of the pairing sheet: Scan code (primary) / Choose photo / Paste link, then live
/// connection confirm. When the camera is denied or missing, a sentence replaces the scan action
/// and the photo/paste fallbacks stay.
@MainActor
public final class PairingScanViewController: UIViewController {
    public let theme: ShinTheme
    public let model: PairingFlowModel
    private let onResult: (String) -> Void
    private let onOpenSettings: () -> Void
    private let onPickImageHandler: (() -> Void)?
    private let onSubmitLinkHandler: ((String) -> Void)?

    public let stepTitleLabel: UILabel
    public let scanMessageLabel: UILabel
    public let openSettingsButton: ShinGlassButton?
    public let actionButton: ShinGlassButton?
    public let pickButton: ShinGlassButton
    public let pasteButton: ShinGlassButton
    public let errorLabel: UILabel

    public init(theme: ShinTheme, model: PairingFlowModel,
                onResult: @escaping (String) -> Void, onOpenSettings: @escaping () -> Void,
                onPickImage: (() -> Void)? = nil, onSubmitLink: ((String) -> Void)? = nil) {
        self.theme = theme
        self.model = model
        self.onResult = onResult
        self.onOpenSettings = onOpenSettings
        onPickImageHandler = onPickImage
        onSubmitLinkHandler = onSubmitLink
        stepTitleLabel = PairingPageSupport.label(
            L10n.Onboarding.step2of2Scan, theme: theme, role: .title3, identifier: "pairing.scan.step2")
        switch model.scanAvailability {
        case .denied:
            scanMessageLabel = PairingPageSupport.label(L10n.Onboarding.cameraDenied, theme: theme, role: .subheadline, identifier: "pairing.scan.message")
            openSettingsButton = PairingPageSupport.secondaryButton(theme: theme, title: L10n.Common.openSettings, identifier: "pairing.scan.openSettings", onTap: onOpenSettings)
            actionButton = nil
        case .unavailable:
            scanMessageLabel = PairingPageSupport.label(L10n.Onboarding.cameraUnavailable, theme: theme, role: .subheadline, identifier: "pairing.scan.message")
            openSettingsButton = nil
            actionButton = nil
        case .available:
            scanMessageLabel = PairingPageSupport.label(L10n.Onboarding.pointCamera, theme: theme, role: .subheadline, identifier: "pairing.scan.message")
            openSettingsButton = nil
            actionButton = PairingPageSupport.primaryButton(theme: theme, title: L10n.Onboarding.scanCode, identifier: "pairing.scan.action", onTap: {})
        }
        pickButton = PairingPageSupport.secondaryButton(theme: theme, title: L10n.Onboarding.choosePhoto, identifier: "pairing.scan.pickImage", onTap: {})
        pasteButton = PairingPageSupport.secondaryButton(theme: theme, title: L10n.Onboarding.pasteLink, identifier: "pairing.scan.paste", onTap: {})
        errorLabel = PairingPageSupport.errorLabel(theme: theme, identifier: "pairing.scan.error")
        super.init(nibName: nil, bundle: nil)
        title = L10n.Onboarding.scanOrPaste
        navigationItem.largeTitleDisplayMode = .always
        actionButton?.onTap = { [weak self] in self?.startScanning() }
        pickButton.onTap = { [weak self] in self?.onPickImageHandler?() }
        pasteButton.onTap = { [weak self] in
            guard let self else { return }
            let text = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                showError(L10n.Onboarding.copyLinkFirst)
                return
            }
            showError(nil)
            onSubmitLinkHandler?(text)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    public func showError(_ message: String?) {
        errorLabel.text = message
        errorLabel.isHidden = message == nil
    }

    /// Presents the native scanner when supported; on a host/device without it, falls back to the sentence.
    /// The scanner starts looking at once, has a Cancel button, and takes the first code it sees (no tap needed).
    public func startScanning() {
        scanAnswered = false
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
            let scanner = DataScannerViewController(
                recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                isHighlightingEnabled: true)
            scanner.delegate = self
            scanner.title = L10n.Onboarding.scanCode
            let cancel = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            })
            cancel.accessibilityIdentifier = "pairing.scanner.cancel"
            scanner.navigationItem.leftBarButtonItem = cancel
            scanner.navigationItem.largeTitleDisplayMode = .never
            scanner.navigationItem.shinNeverMinimizeBar()
            let sheet = UINavigationController(rootViewController: scanner)
            sheet.modalPresentationStyle = .fullScreen
            present(sheet, animated: true) { [weak self, weak scanner] in
                do {
                    try scanner?.startScanning()
                } catch {
                    self?.dismiss(animated: true) {
                        self?.showError(L10n.Onboarding.cameraUnavailable)
                    }
                }
            }
            return
        }
        #endif
        showError(L10n.Onboarding.cameraUnavailable)
    }

    private var scanAnswered = false

    /// The scanner saw these codes (in a frame, or under a tap): the first one answers, once per scan.
    public func scannerRecognised(_ payloads: [String]) {
        guard !scanAnswered, let payload = payloads.first(where: { !$0.isEmpty }) else { return }
        scanAnswered = true
        if presentedViewController != nil {
            dismiss(animated: true) { [weak self] in self?.onResult(payload) }
        } else {
            onResult(payload)
        }
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let stack = PairingPageSupport.scrollStack(in: view, theme: theme)
        // Section titles/labels wrap within bounds at AX3 (M25): every label here is numberOfLines 0.
        stack.addArrangedSubview(stepTitleLabel)
        stack.addArrangedSubview(scanMessageLabel)
        if let actionButton { stack.addArrangedSubview(actionButton) }
        if let openSettingsButton { stack.addArrangedSubview(openSettingsButton) }
        stack.addArrangedSubview(pickButton)
        stack.addArrangedSubview(pasteButton)
        stack.addArrangedSubview(errorLabel)
    }
}

#if canImport(VisionKit) && !targetEnvironment(macCatalyst)
extension PairingScanViewController: DataScannerViewControllerDelegate {
    private static func payloads(_ items: [RecognizedItem]) -> [String] {
        items.compactMap { item in
            if case let .barcode(barcode) = item { return barcode.payloadStringValue }
            return nil
        }
    }

    public func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                            allItems: [RecognizedItem]) {
        scannerRecognised(Self.payloads(addedItems))
    }

    public func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
        scannerRecognised(Self.payloads([item]))
    }

    public func dataScanner(_ dataScanner: DataScannerViewController,
                            becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        dismiss(animated: true) { [weak self] in
            self?.showError(L10n.Onboarding.cameraUnavailable)
        }
    }
}
#endif

/// Step 2 fallback page — Paste / pick: paste a pairing link (or a `shinphony://ssh-pair` link), or pick
/// a screenshot of the code (`PHPickerViewController` + `VNDetectBarcodesRequest`, presented by the flow).
@MainActor
public final class PairingPastePickViewController: UIViewController {
    public let theme: ShinTheme
    public let model: PairingFlowModel
    private let onSubmit: (String) -> Void

    public let stepTitleLabel: UILabel
    public let linkField: ShinTextField
    public let errorLabel: UILabel
    public let submitButton: ShinGlassButton
    public let pickButton: ShinGlassButton
    public let pasteButton: ShinGlassButton

    public init(theme: ShinTheme, model: PairingFlowModel,
                onSubmit: @escaping (String) -> Void, onPickImage: @escaping () -> Void) {
        self.theme = theme
        self.model = model
        self.onSubmit = onSubmit
        stepTitleLabel = PairingPageSupport.label(
            L10n.Onboarding.step2of2Paste, theme: theme, role: .title3, identifier: "pairing.paste.step2")
        linkField = ShinTextField(theme: theme, label: L10n.Onboarding.pairingLink, placeholder: "shinphony://ssh-pair#…")
        linkField.accessibilityIdentifier = "pairing.paste.field"
        errorLabel = PairingPageSupport.errorLabel(theme: theme, identifier: "pairing.paste.error")
        submitButton = PairingPageSupport.primaryButton(theme: theme, title: L10n.Onboarding.usePastedLink, identifier: "pairing.paste.submit", onTap: {})
        pickButton = PairingPageSupport.secondaryButton(theme: theme, title: L10n.Onboarding.chooseCodeImage, identifier: "pairing.paste.pickImage", onTap: onPickImage)
        pasteButton = PairingPageSupport.secondaryButton(theme: theme, title: L10n.Onboarding.pasteFromClipboard, identifier: "pairing.paste.clipboard", onTap: {})
        super.init(nibName: nil, bundle: nil)
        title = L10n.Onboarding.pasteALink
        navigationItem.largeTitleDisplayMode = .always
        submitButton.onTap = { [weak self] in
            guard let self else { return }
            submitLink(linkField.textField.text ?? "")
        }
        pasteButton.onTap = { [weak self] in
            guard let self else { return }
            linkField.textField.text = UIPasteboard.general.string ?? ""
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    public func submitLink(_ text: String) {
        onSubmit(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func showError(_ message: String?) {
        errorLabel.text = message
        errorLabel.isHidden = message == nil
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let stack = PairingPageSupport.scrollStack(in: view, theme: theme)
        stack.addArrangedSubview(stepTitleLabel)
        stack.addArrangedSubview(PairingPageSupport.label(
            L10n.Onboarding.pasteBody,
            theme: theme, role: .subheadline))
        stack.addArrangedSubview(linkField)
        stack.addArrangedSubview(errorLabel)
        stack.addArrangedSubview(submitButton)
        stack.addArrangedSubview(pasteButton)
        stack.addArrangedSubview(pickButton)
    }
}
#endif
