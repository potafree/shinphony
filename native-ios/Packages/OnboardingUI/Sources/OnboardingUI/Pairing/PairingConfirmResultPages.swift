import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinPairing
import UIKit

/// Page 4 — Confirm: the verified computer's name, address, port and user (read-only until a login
/// check fails), its pinned host fingerprints, and the six-digit code when the flow has reached it.
/// "Allow this phone" is blocked while any reviewed value is invalid; a failure turns it into
/// "Try again", and a reachability failure also offers "Save and verify later".
@MainActor
public final class PairingConfirmViewController: UIViewController {
    public let theme: ShinTheme
    public let model: PairingFlowModel
    public private(set) var candidate: PairingCandidate
    private let onConfirm: (PairingReviewValues) -> Void
    private let onSaveLater: () -> Void

    public let nameField: ShinTextField
    public let addressField: ShinTextField
    public let portField: ShinTextField
    public let userField: ShinTextField
    public let fingerprintLabel: UILabel
    public let sasLabel: UILabel
    public let errorLabel: UILabel
    public let validationLabel: UILabel
    public let allowButton: ShinGlassButton
    public let saveLaterButton: ShinGlassButton
    /// "Copy" beside the fingerprint; "Copied" for a moment after a tap.
    public let fingerprintStatusLabel: UILabel
    /// Where the fingerprint goes on a tap (tests record it).
    public var copyText: (String) -> Void = { UIPasteboard.general.string = $0 }
    /// Called from `viewDidDisappear` when this page is popped off its navigation stack (`isMovingFromParent`).
    public var onPopped: (() -> Void)?
    public var tableView: UITableView { form.tableView }
    private let form: OnboardingForm
    private weak var introLabel: UILabel?
    private var showingError = false
    private var isBusy = false
    private var lastIdiom: UIUserInterfaceIdiom?

    public init(theme: ShinTheme, model: PairingFlowModel, candidate: PairingCandidate,
                onConfirm: @escaping (PairingReviewValues) -> Void, onSaveLater: @escaping () -> Void) {
        self.theme = theme
        self.model = model
        self.candidate = candidate
        self.onConfirm = onConfirm
        self.onSaveLater = onSaveLater
        nameField = ShinTextField(theme: theme, label: L10n.Common.name, text: candidate.name)
        nameField.accessibilityIdentifier = "pairing.confirm.name"
        addressField = ShinTextField(theme: theme, label: L10n.Onboarding.address, text: candidate.address)
        addressField.accessibilityIdentifier = "pairing.confirm.address"
        addressField.textField.autocorrectionType = .no
        portField = ShinTextField(theme: theme, label: L10n.Onboarding.port, text: "\(candidate.port)")
        portField.accessibilityIdentifier = "pairing.confirm.port"
        portField.textField.keyboardType = .numberPad
        // Same field style as Name/Address/Port; read-only (disabled) until a failed login check
        // makes the User editable on the rebuilt page.
        userField = ShinTextField(theme: theme, label: L10n.Onboarding.user, text: candidate.username)
        if !model.userEditable { userField.textField.isEnabled = false }
        userField.accessibilityIdentifier = model.userEditable ? "pairing.confirm.userField" : "pairing.confirm.user"
        fingerprintLabel = PairingPageSupport.label(
            candidate.pins.joined(separator: "\n"), theme: theme, role: .monoMeta, identifier: "pairing.confirm.fingerprint")
        fingerprintLabel.isAccessibilityElement = true
        sasLabel = PairingPageSupport.label(candidate.groupedSasCode ?? "", theme: theme, role: .title1,
                                            identifier: "pairing.confirm.sas")
        sasLabel.isHidden = candidate.sasCode == nil
        if let sas = candidate.sasCode {
            sasLabel.accessibilityLabel = L10n.Onboarding.confirmationCode(sas.map { String($0) }.joined(separator: " "))
        }
        errorLabel = PairingPageSupport.errorLabel(theme: theme, identifier: "pairing.confirm.error")
        validationLabel = PairingPageSupport.errorLabel(theme: theme, identifier: "pairing.confirm.validation")
        allowButton = PairingPageSupport.primaryButton(
            theme: theme, title: L10n.Onboarding.allowThis(OnboardingDeviceCopy.currentDeviceName),
            identifier: "pairing.confirm.allow", onTap: {})
        saveLaterButton = PairingPageSupport.secondaryButton(theme: theme, title: L10n.Onboarding.saveAndVerifyLater, identifier: "pairing.confirm.saveLater", onTap: onSaveLater)
        saveLaterButton.isHidden = true
        fingerprintStatusLabel = PairingPageSupport.label(L10n.Common.copy, theme: theme, role: .subheadline,
                                                          color: theme.textSecondary, identifier: "pairing.confirm.fingerprint.copy")
        form = OnboardingForm(theme: theme, identifier: "pairing.confirm.table")
        super.init(nibName: nil, bundle: nil)
        title = L10n.Onboarding.confirmComputer
        navigationItem.largeTitleDisplayMode = .always
        allowButton.onTap = { [weak self] in
            guard let self, let review = currentReview() else { return }
            onConfirm(review)
        }
        for field in [nameField, addressField, portField, userField] {
            field.textField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)
        }
        refreshValidation()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The reviewed values, with the hello's user/port as fallbacks for a half-edited field (the Dart page's rule).
    public func currentReview() -> PairingReviewValues? {
        let typedUser = (userField.textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let username = typedUser.isEmpty ? candidate.username : typedUser
        let port = Int((portField.textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? candidate.port
        return PairingReviewValues(
            name: (nameField.textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            username: PairingUser.plainUser(username, computerNames: [candidate.name, candidate.address]),
            address: (addressField.textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            port: port)
    }

    /// Recomputes field problems; Allow/Try again stays disabled while the review is invalid.
    public func refreshValidation() {
        var problem = PairingReviewValidator.nameProblem(nameField.textField.text ?? "")
        if problem == nil { problem = PairingReviewValidator.addressProblem(addressField.textField.text ?? "") }
        if problem == nil { problem = PairingReviewValidator.portProblem(portField.textField.text ?? "") }
        if problem == nil, model.userEditable {
            problem = PairingReviewValidator.userProblem(userField.textField.text ?? "")
        }
        validationLabel.text = problem
        validationLabel.isHidden = problem == nil
        allowButton.isEnabled = !isBusy && problem == nil
        saveLaterButton.isEnabled = !isBusy && problem == nil
        if isViewLoaded { form.layoutAccessories() }
    }

    /// Enables editing the User field in place after a failed login check without losing edited values or scroll position.
    public func enableUserEditing() {
        userField.textField.isEnabled = true
        userField.accessibilityIdentifier = "pairing.confirm.userField"
        refreshValidation()
    }

    /// Shows or clears the in-flight busy state so Allow/Try again cannot be tapped twice and
    /// validation updates cannot re-enable it while a request is running.
    public func setBusy(_ busy: Bool) {
        isBusy = busy
        var configuration = allowButton.configuration
        configuration?.showsActivityIndicator = busy
        if busy {
            configuration?.imagePadding = CGFloat(ShinSpacing.sm)
        }
        allowButton.configuration = configuration
        refreshValidation()
    }

    /// Reveals or updates the six-digit SAS confirmation section after the phone sends its public key.
    public func showSasCode(_ sasCode: String) {
        candidate = PairingCandidate(
            name: candidate.name,
            username: candidate.username,
            address: candidate.address,
            port: candidate.port,
            pins: candidate.pins,
            sasCode: sasCode)
        sasLabel.text = candidate.groupedSasCode
        sasLabel.textAlignment = .center
        sasLabel.isHidden = false
        let announcement = L10n.Onboarding.confirmationCode(sasCode.map { String($0) }.joined(separator: " "))
        sasLabel.accessibilityLabel = announcement
        if isViewLoaded {
            if let existingIndex = form.sections.firstIndex(where: { $0.id == "pairing.confirm.sasSection" }) {
                if tableView.window != nil {
                    tableView.scrollToRow(at: IndexPath(row: 0, section: existingIndex), at: .middle, animated: true)
                }
            } else {
                let sasSection = OnboardingForm.Section(
                    id: "pairing.confirm.sasSection",
                    header: L10n.Onboarding.confirmOnComputer,
                    footer: L10n.Onboarding.typeCode,
                    cells: [form.cell(sasLabel, identifier: "pairing.confirm.sasRow")])
                let newIndex = form.sections.count
                form.sections.append(sasSection)
                if tableView.window != nil {
                    tableView.layoutIfNeeded()
                    tableView.scrollToRow(at: IndexPath(row: 0, section: newIndex), at: .middle, animated: true)
                }
            }
            form.layoutAccessories()
        }
        UIAccessibility.post(notification: .announcement, argument: announcement)
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if lastIdiom != traitCollection.userInterfaceIdiom {
            refreshIdiomCopy()
        }
        form.layoutAccessories()
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent {
            onPopped?()
        }
    }

    private func refreshIdiomCopy() {
        lastIdiom = traitCollection.userInterfaceIdiom
        let device = OnboardingDeviceCopy.deviceName(for: traitCollection)
        introLabel?.text = L10n.Onboarding.confirmBody(device)
        if !showingError {
            let buttonTitle = L10n.Onboarding.allowThis(device)
            var configuration = allowButton.configuration
            configuration?.title = buttonTitle
            allowButton.configuration = configuration
            allowButton.accessibilityLabel = buttonTitle
        }
    }

    @objc private func editingChanged() { refreshValidation() }

    /// A service failure: the primary action becomes "Try again"; Save for later only for reachability.
    public func showError(_ message: String?, canSaveLater: Bool = false) {
        showingError = message != nil
        errorLabel.text = message
        errorLabel.isHidden = message == nil
        if message != nil {
            var configuration = allowButton.configuration
            configuration?.title = L10n.Common.tryAgain
            allowButton.configuration = configuration
            allowButton.accessibilityLabel = L10n.Common.tryAgain
        } else {
            refreshIdiomCopy()
        }
        saveLaterButton.isHidden = !canSaveLater
        if isViewLoaded { form.layoutAccessories() }
    }

    private func copyFingerprint() {
        copyText(candidate.pins.joined(separator: "\n"))
        fingerprintStatusLabel.text = L10n.Common.copied
        UIAccessibility.post(notification: .announcement, argument: L10n.Onboarding.fingerprintCopied)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.fingerprintStatusLabel.text = L10n.Common.copy
        }
    }

    @objc func endEditingNow() {
        view.endEditing(true)
    }

    @objc func endEditingFromTap(_ tap: UITapGestureRecognizer) {
        view.endEditing(true)
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        // The number pad has no return key: Done above it, and a tap outside any field, end editing (NR-99).
        let bar = UIToolbar()
        bar.sizeToFit()
        let done = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(endEditingNow))
        done.accessibilityIdentifier = "pairing.confirm.port.done"
        bar.items = [UIBarButtonItem(systemItem: .flexibleSpace), done]
        portField.textField.inputAccessoryView = bar
        let tap = UITapGestureRecognizer(target: self, action: #selector(endEditingFromTap(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        // F3 (A8⑤): a grouped form like every other form page, not a bare stack on the canvas.
        form.install(in: self)
        let intro = PairingPageSupport.label(
            L10n.Onboarding.confirmBody(OnboardingDeviceCopy.deviceName(for: traitCollection)),
            theme: theme, role: .subheadline, color: theme.textSecondary, identifier: "pairing.confirm.intro")
        introLabel = intro
        registerForTraitChanges([UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.refreshIdiomCopy()
            self.form.layoutAccessories()
        }
        refreshIdiomCopy()
        var sections: [OnboardingForm.Section] = [
            .init(id: "pairing.confirm.computer", header: L10n.Onboarding.computer, footer: nil, cells: [
                form.fieldCell(nameField, identifier: "pairing.confirm.nameRow"),
                form.fieldCell(addressField, identifier: "pairing.confirm.addressRow"),
                form.fieldCell(portField, identifier: "pairing.confirm.portRow"),
                form.fieldCell(userField, identifier: "pairing.confirm.userRow"),
            ]),
        ]
        fingerprintStatusLabel.setContentHuggingPriority(.required, for: .horizontal)
        fingerprintStatusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        fingerprintStatusLabel.isAccessibilityElement = false
        fingerprintLabel.isAccessibilityElement = false
        let fingerprintRow = UIStackView(arrangedSubviews: [fingerprintLabel, fingerprintStatusLabel])
        fingerprintRow.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        fingerprintRow.alignment = fingerprintRow.axis == .vertical ? .leading : .center
        fingerprintRow.spacing = CGFloat(ShinSpacing.sm)
        let fingerprintCell = form.cell(fingerprintRow, identifier: "pairing.confirm.fingerprintRow")
        fingerprintCell.selectionStyle = .default
        fingerprintCell.isAccessibilityElement = true
        fingerprintCell.accessibilityTraits = .button
        fingerprintCell.accessibilityLabel = L10n.Onboarding.fingerprintValue(candidate.pins.joined(separator: ", "))
        fingerprintCell.accessibilityHint = L10n.Onboarding.copiesFingerprint
        sections.append(.init(id: "pairing.confirm.fingerprintSection", header: L10n.Onboarding.sshHostFingerprint,
                              footer: L10n.Onboarding.tapToCopy, cells: [fingerprintCell]))
        if candidate.sasCode != nil {
            sasLabel.textAlignment = .center
            sections.append(.init(
                id: "pairing.confirm.sasSection", header: L10n.Onboarding.confirmOnComputer,
                footer: L10n.Onboarding.typeCode,
                cells: [form.cell(sasLabel, identifier: "pairing.confirm.sasRow")]))
        }
        let actions = UIStackView(arrangedSubviews: [errorLabel, validationLabel, allowButton, saveLaterButton])
        actions.axis = .vertical
        actions.spacing = CGFloat(ShinSpacing.md)
        form.setAccessories(header: intro, footer: actions)
        form.onSelect = { [weak self] cell in
            if cell.accessibilityIdentifier == "pairing.confirm.fingerprintRow" { self?.copyFingerprint() }
        }
        form.sections = sections
    }
}

/// Page 5 — Connected: a check, the computer and its address, then one primary action (Done).
/// The notification hand-off is offered here unless the Hook already asked for that setup.
@MainActor
public final class PairingConnectedViewController: UIViewController {
    public let theme: ShinTheme
    public let model: PairingFlowModel
    public let connected: ConnectedComputer
    private let onDone: () -> Void
    private let onOpenTerminal: (() -> Void)?

    public let readyLabel: UILabel
    public let addressLabel: UILabel
    public let doneButton: ShinGlassButton
    public let notificationsButton: ShinGlassButton?
    public let openTerminalButton: ShinGlassButton?

    public init(theme: ShinTheme, model: PairingFlowModel, connected: ConnectedComputer,
                onDone: @escaping () -> Void, onOpenTerminal: (() -> Void)? = nil,
                onNotifications: @escaping () -> Void) {
        self.theme = theme
        self.model = model
        self.connected = connected
        self.onDone = onDone
        self.onOpenTerminal = onOpenTerminal
        readyLabel = PairingPageSupport.label(L10n.Onboarding.isReady(connected.name), theme: theme, role: .title2, identifier: "pairing.connected.ready")
        addressLabel = PairingPageSupport.label(connected.summary, theme: theme, role: .monoMeta, color: theme.textSecondary, identifier: "pairing.connected.address")
        doneButton = PairingPageSupport.primaryButton(theme: theme, title: L10n.Onboarding.done, identifier: "pairing.connected.done", onTap: onDone)
        if model.showsNotificationButton {
            notificationsButton = PairingPageSupport.secondaryButton(theme: theme, title: L10n.Onboarding.turnOnNotifications, identifier: "pairing.connected.notifications", onTap: onNotifications)
        } else {
            notificationsButton = nil
        }
        if let onOpenTerminal {
            openTerminalButton = PairingPageSupport.secondaryButton(theme: theme, title: L10n.Onboarding.openTerminal, identifier: "pairing.connected.openTerminal", onTap: onOpenTerminal)
        } else {
            openTerminalButton = nil
        }
        super.init(nibName: nil, bundle: nil)
        title = L10n.Onboarding.connected
        navigationItem.largeTitleDisplayMode = .always
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let stack = PairingPageSupport.scrollStack(in: view, theme: theme)
        let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        check.tintColor = theme.success.uiColor
        check.contentMode = .scaleAspectFit
        check.accessibilityIdentifier = "pairing.connected.check"
        check.accessibilityLabel = L10n.Onboarding.connected
        check.isAccessibilityElement = true
        check.translatesAutoresizingMaskIntoConstraints = false
        check.widthAnchor.constraint(equalToConstant: 28).isActive = true
        check.heightAnchor.constraint(equalToConstant: 28).isActive = true
        check.setContentHuggingPriority(.required, for: .horizontal)
        let heading = UIStackView(arrangedSubviews: [check, readyLabel])
        heading.axis = .horizontal
        heading.spacing = CGFloat(ShinSpacing.sm)
        heading.alignment = .center
        stack.addArrangedSubview(heading)
        // The address lines up under the name it belongs to (past the check), not under the icon.
        let addressRow = UIStackView()
        addressRow.axis = .horizontal
        addressRow.spacing = CGFloat(ShinSpacing.sm)
        let spacer = UIView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(equalToConstant: 28).isActive = true
        spacer.setContentHuggingPriority(.required, for: .horizontal)
        addressRow.addArrangedSubview(spacer)
        addressRow.addArrangedSubview(addressLabel)
        stack.addArrangedSubview(addressRow)
        if let openTerminalButton { stack.addArrangedSubview(openTerminalButton) }
        if let notificationsButton { stack.addArrangedSubview(notificationsButton) }
        stack.addArrangedSubview(doneButton)
    }
}

/// Page 6 — Notification settings hand-off: the settings page itself is NR-68's; this page hands off to
/// the existing settings entry and, per M32, returning goes back to this flow (the connected page).
@MainActor
public final class PairingNotificationHandoffViewController: UIViewController {
    public let theme: ShinTheme
    public let model: PairingFlowModel
    private let onOpenSettings: () -> Void

    public let openButton: ShinGlassButton

    public init(theme: ShinTheme, model: PairingFlowModel, onOpenSettings: @escaping () -> Void) {
        self.theme = theme
        self.model = model
        self.onOpenSettings = onOpenSettings
        openButton = PairingPageSupport.primaryButton(theme: theme, title: L10n.Onboarding.openNotificationSettings, identifier: "pairing.notify.open", onTap: onOpenSettings)
        super.init(nibName: nil, bundle: nil)
        title = L10n.Onboarding.notifications
        navigationItem.largeTitleDisplayMode = .always
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let stack = PairingPageSupport.scrollStack(in: view, theme: theme)
        stack.addArrangedSubview(PairingPageSupport.label(
            L10n.Onboarding.notificationsReturn,
            theme: theme, role: .body, identifier: "pairing.notify.body"))
        stack.addArrangedSubview(openButton)
    }
}
#endif
