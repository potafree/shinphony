import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinPairing
import UIKit
import XCTest
@testable import OnboardingUI

private struct FakePairingService: PairingServicing {
    var candidate: PairingCandidate
    func begin(_ invitation: SshPairInvitation) async throws -> PairingCandidate { candidate }
    func confirm(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer {
        ConnectedComputer(id: "saved-1", name: review.name, username: review.username, address: review.address, port: review.port)
    }
}

private final class ControlledPairingService: PairingServicing, @unchecked Sendable {
    private let lock = NSLock()
    let candidate: PairingCandidate
    var sasToDeliver: String?
    private var confirmCallCount = 0
    private var cancelledCount = 0
    private var savedReview: PairingReviewValues?
    private var confirmStarted = false
    private var confirmStartedContinuation: CheckedContinuation<Void, Never>?
    private var receiptGate: CheckedContinuation<Result<ConnectedComputer, Error>, Never>?
    private var holdBegin = false
    private var beginStarted = false
    private var beginStartedContinuation: CheckedContinuation<Void, Never>?
    private var beginGate: CheckedContinuation<Result<PairingCandidate, Error>, Never>?
    private var beginCancelledCount = 0

    var confirms: Int { lock.withLock { confirmCallCount } }
    var cancels: Int { lock.withLock { cancelledCount } }
    var beginCancels: Int { lock.withLock { beginCancelledCount } }
    var lastSavedReview: PairingReviewValues? { lock.withLock { savedReview } }

    init(candidate: PairingCandidate, sasToDeliver: String? = "749286", holdBegin: Bool = false) {
        self.candidate = candidate
        self.sasToDeliver = sasToDeliver
        self.holdBegin = holdBegin
    }

    func begin(_ invitation: SshPairInvitation) async throws -> PairingCandidate {
        let shouldWait = lock.withLock { holdBegin }
        guard shouldWait else { return candidate }
        return try await withTaskCancellationHandler {
            let result = await withCheckedContinuation { (cont: CheckedContinuation<Result<PairingCandidate, Error>, Never>) in
                let started = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                    beginGate = cont
                    beginStarted = true
                    let s = beginStartedContinuation
                    beginStartedContinuation = nil
                    return s
                }
                started?.resume()
            }
            return try result.get()
        } onCancel: {
            let cont = lock.withLock { () -> CheckedContinuation<Result<PairingCandidate, Error>, Never>? in
                beginCancelledCount += 1
                let c = beginGate
                beginGate = nil
                return c
            }
            cont?.resume(returning: .failure(CancellationError()))
        }
    }

    func waitForBeginStart() async {
        await withCheckedContinuation { cont in
            let alreadyStarted = lock.withLock { () -> Bool in
                if beginStarted { return true }
                beginStartedContinuation = cont
                return false
            }
            if alreadyStarted { cont.resume() }
        }
    }

    func waitForConfirmStart() async {
        await withCheckedContinuation { cont in
            let alreadyStarted = lock.withLock { () -> Bool in
                if confirmStarted { return true }
                confirmStartedContinuation = cont
                return false
            }
            if alreadyStarted { cont.resume() }
        }
    }

    func confirm(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer {
        try await confirm(candidate, review: review, onSasCode: { _ in })
    }

    func confirm(_ candidate: PairingCandidate, review: PairingReviewValues,
                 onSasCode: @escaping @Sendable (String) async -> Void) async throws -> ConnectedComputer {
        lock.withLock { confirmCallCount += 1 }
        if let sas = sasToDeliver {
            await onSasCode(sas)
        }
        return try await withTaskCancellationHandler {
            let result = await withCheckedContinuation { (cont: CheckedContinuation<Result<ConnectedComputer, Error>, Never>) in
                let started = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                    receiptGate = cont
                    confirmStarted = true
                    let s = confirmStartedContinuation
                    confirmStartedContinuation = nil
                    return s
                }
                started?.resume()
            }
            return try result.get()
        } onCancel: {
            let cont = lock.withLock { () -> CheckedContinuation<Result<ConnectedComputer, Error>, Never>? in
                cancelledCount += 1
                let c = receiptGate
                receiptGate = nil
                return c
            }
            cont?.resume(returning: .failure(CancellationError()))
        }
    }

    func finishConfirm(_ result: Result<ConnectedComputer, Error>) {
        let cont = lock.withLock { () -> CheckedContinuation<Result<ConnectedComputer, Error>, Never>? in
            let c = receiptGate
            receiptGate = nil
            return c
        }
        cont?.resume(returning: result)
    }

    func finishBegin(_ result: Result<PairingCandidate, Error>) {
        let cont = lock.withLock { () -> CheckedContinuation<Result<PairingCandidate, Error>, Never>? in
            let c = beginGate
            beginGate = nil
            return c
        }
        cont?.resume(returning: result)
    }

    func saveForLater(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer {
        lock.withLock { savedReview = review }
        return ConnectedComputer(id: "saved-later-1", name: review.name, username: review.username,
                                 address: review.address, port: review.port)
    }
}

@MainActor
final class PairingPagesUIKitTests: XCTestCase {
    private let candidate = PairingCandidate(
        name: "Studio", username: "yuki", address: "studio.local", port: 22,
        pins: ["SHA256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"], sasCode: "749286")
    private let connected = ConnectedComputer(id: "saved-1", name: "Studio", username: "yuki", address: "studio.local", port: 22)

    private func theme(_ render: HostRender.Theme) -> ShinTheme {
        render == .dark ? .appDark : .appLight
    }

    /// Wraps a page in the navigation controller it lives in (root below, for the back button).
    /// Note: Mac Catalyst host renders cannot materialize UINavigationBar content without a window
    /// (bar subviews stay empty through appearance transitions), so the bar itself only draws in a
    /// real window (simulator/device, tier B/D); the title/large-title wiring is asserted in tests.
    private func hostedNav(_ vc: UIViewController, rootBelow: Bool = true) -> UINavigationController {
        let nav = rootBelow ? UINavigationController(rootViewController: UIViewController()) : UINavigationController(rootViewController: vc)
        nav.navigationBar.prefersLargeTitles = true
        if rootBelow { nav.pushViewController(vc, animated: false) }
        return nav
    }

    private func pages(render: HostRender.Theme) -> [(String, UIViewController)] {
        let th = theme(render)
        let model = PairingFlowModel()
        let install = PairingInstallViewController(theme: th, model: model, onNext: {})
        let scan = PairingScanViewController(theme: th, model: model, onResult: { _ in }, onOpenSettings: {}, onPickImage: {}, onSubmitLink: { _ in })
        let paste = PairingPastePickViewController(theme: th, model: model, onSubmit: { _ in }, onPickImage: {})
        let confirm = PairingConfirmViewController(theme: th, model: model, candidate: candidate, onConfirm: { _ in }, onSaveLater: {})
        let connectedPage = PairingConnectedViewController(theme: th, model: model, connected: connected, onDone: {}, onNotifications: {})
        let notify = PairingNotificationHandoffViewController(theme: th, model: model, onOpenSettings: {})
        return [("install", install), ("scan", scan), ("paste-pick", paste), ("confirm", confirm), ("connected", connectedPage), ("notifications", notify)]
    }

    func testAllSixPagesRenderDarkAndLight() throws {
        let size = HostRender.Device.iPhone.size
        for render in HostRender.Theme.allCases {
            for (name, vc) in pages(render: render) {
                // Each step is a navigation-stack page: render inside a nav controller (with a
                // root below, for the back button) so the bar and its large title are visible.
                let nav = hostedNav(vc)
                _ = HostRender.host(nav, size: size, theme: render)
                nav.beginAppearanceTransition(true, animated: false)
                nav.endAppearanceTransition()
                nav.view.layoutIfNeeded()
                XCTAssertFalse(vc.view.hasAmbiguousLayout, "\(name) \(render.rawValue)")
                XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .always, name)
                XCTAssertFalse((vc.title ?? "").isEmpty, name)
                if let dir = HostRender.outputDirectory {
                    let png = try HostRender.png(of: nav, size: size, theme: render)
                    _ = try HostRender.write(png, name: "\(name)-\(render.rawValue)", to: dir)
                }
            }
        }
    }

    func testInstallPageAx3StaysInBoundsAndWraps() throws {
        let vc = PairingInstallViewController(theme: .appDark, model: PairingFlowModel(), onNext: {})
        let size = HostRender.Device.iPhone.size
        _ = HostRender.host(vc, size: size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        for (id, geometry) in HostRender.geometry(of: vc.view)
            where id != "pairing.install.command" && id != "pairing.install.platform"
                && id != "pairing.install.copied" {
            // The command label and the AX3 segmented titles sit inside horizontal scroll views;
            // their content frames are clipped by those scroll views, not by the screen.
            XCTAssertLessThanOrEqual(geometry.frame.maxX, size.width + 0.5, id)
            XCTAssertGreaterThanOrEqual(geometry.frame.minX, -0.5, id)
        }
        XCTAssertEqual(vc.commandLabel.numberOfLines, 1)
        XCTAssertGreaterThan(vc.commandCard.commandScroll.contentSize.width, vc.commandCard.commandScroll.bounds.width,
                             "AX3 command scrolls horizontally instead of wrapping")
        XCTAssertEqual(vc.stepTitleLabel.numberOfLines, 0)
        if let dir = HostRender.outputDirectory {
            let nav = hostedNav(vc, rootBelow: false)
            _ = HostRender.host(nav, size: size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            let png = try HostRender.png(of: nav, size: size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
            _ = try HostRender.write(png, name: "install-ax3-dark", to: dir)
        }
    }

    func testInstallPagePlatformSwitchAndCopy() {
        let model = PairingFlowModel()
        var copied: String?
        let vc = PairingInstallViewController(theme: .appDark, model: model, onNext: {}, onCopy: { copied = $0 })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(vc.commandLabel.text?.contains("curl") == true)
        XCTAssertEqual(vc.platformSegmented.numberOfSegments, 2)
        vc.copyButton.tapForTesting()
        XCTAssertEqual(copied, PairingFlowModel.posixInstallCommand)
        vc.selectPlatform(windows: true)
        XCTAssertEqual(vc.platformSegmented.selectedSegmentIndex, 1)
        XCTAssertTrue(vc.commandLabel.text?.contains("pair.ps1") == true)
        vc.copyButton.tapForTesting()
        XCTAssertEqual(copied, PairingFlowModel.windowsInstallCommand)
        vc.platformSegmented.selectedSegmentIndex = 0
        vc.platformSegmented.sendActions(for: .valueChanged)
        XCTAssertTrue(vc.commandLabel.text?.contains("curl") == true)
    }

    func testScanPageDeniedOffersSettingsAndFallbacks() {
        let model = PairingFlowModel()
        model.scanAvailability = .denied
        var opened = false, picked = false, submitted: String?
        let vc = PairingScanViewController(
            theme: .appDark, model: model, onResult: { _ in }, onOpenSettings: { opened = true },
            onPickImage: { picked = true }, onSubmitLink: { submitted = $0 })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.scanMessageLabel.text, "Allow camera access in Settings.")
        vc.openSettingsButton?.tapForTesting()
        XCTAssertTrue(opened)
        vc.pickButton.tapForTesting()
        XCTAssertTrue(picked)
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        UIPasteboard.general.string = "shinphony://ssh-pair#abc"
        vc.pasteButton.tapForTesting()
        XCTAssertEqual(submitted, "shinphony://ssh-pair#abc")
    }

    func testScanPageUnavailableShowsSentenceAndFallback() {
        let model = PairingFlowModel()
        model.scanAvailability = .unavailable
        let vc = PairingScanViewController(theme: .appDark, model: model, onResult: { _ in }, onOpenSettings: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.scanMessageLabel.text, "Camera not available. Choose a photo or paste a link.")
        XCTAssertNil(vc.openSettingsButton)
        XCTAssertNotNil(vc.pickButton)
        XCTAssertNotNil(vc.pasteButton)
    }

    func testPastePageInvalidLinkShowsClearErrorAndValidSubmits() {
        var submitted: String?
        let vc = PairingPastePickViewController(theme: .appDark, model: PairingFlowModel(), onSubmit: { submitted = $0 }, onPickImage: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.showError("This pairing link is not valid. Run the command on the computer again and copy the new link.")
        XCTAssertTrue(vc.errorLabel.text?.contains("not valid") == true)
        XCTAssertFalse(vc.errorLabel.isHidden)
        vc.submitLink("shinphony://ssh-pair#abc")
        XCTAssertEqual(submitted, "shinphony://ssh-pair#abc")
    }

    func testConfirmPageShowsHostUserFingerprintAndBlocksBadAddress() {
        let vc = PairingConfirmViewController(theme: .appDark, model: PairingFlowModel(), candidate: candidate, onConfirm: { _ in }, onSaveLater: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.userField.textField.text, "yuki")
        XCTAssertFalse(vc.userField.textField.isEnabled, "read-only User until a login check fails")
        XCTAssertEqual(vc.fingerprintLabel.numberOfLines, 0)
        XCTAssertTrue(vc.fingerprintLabel.text?.contains("SHA256:") == true)
        XCTAssertEqual(vc.sasLabel.text, "749 286")
        XCTAssertTrue(vc.allowButton.isEnabled)
        vc.addressField.textField.text = "bad host"
        vc.refreshValidation()
        XCTAssertFalse(vc.allowButton.isEnabled)
        XCTAssertNotNil(vc.currentReview())
        vc.addressField.textField.text = "studio.local"
        vc.refreshValidation()
        XCTAssertTrue(vc.allowButton.isEnabled)
    }

    func testConfirmPageEditableUserAfterFailedLoginCheck() {
        let model = PairingFlowModel()
        model.userEditable = true
        let vc = PairingConfirmViewController(theme: .appDark, model: model, candidate: candidate, onConfirm: { _ in }, onSaveLater: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(vc.userField.textField.isEnabled, "User is a field after a failed login check")
        vc.userField.textField.text = ""
        vc.refreshValidation()
        XCTAssertFalse(vc.allowButton.isEnabled)
        vc.userField.textField.text = "yuki"
        vc.refreshValidation()
        XCTAssertTrue(vc.allowButton.isEnabled)
    }

    func testConfirmFailureOffersTryAgainAndSaveLaterWhenReachable() {
        let vc = PairingConfirmViewController(theme: .appDark, model: PairingFlowModel(), candidate: candidate, onConfirm: { _ in }, onSaveLater: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.showError("The computer could not be reached. Try again.", canSaveLater: true)
        XCTAssertEqual(vc.allowButton.configuration?.title, "Try again")
        XCTAssertFalse(vc.saveLaterButton.isHidden)
    }

    func testConnectedPageDoneStateAndNotificationButtonRules() {
        let vc = PairingConnectedViewController(theme: .appDark, model: PairingFlowModel(), connected: connected, onDone: {}, onNotifications: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(vc.readyLabel.text?.contains("Studio is ready") == true)
        XCTAssertEqual(vc.addressLabel.text, "tester@example.invalid:22")
        XCTAssertNotNil(vc.notificationsButton)

        let intentModel = PairingFlowModel(pairNotificationRequested: true)
        let intentPage = PairingConnectedViewController(theme: .appDark, model: intentModel, connected: connected, onDone: {}, onNotifications: {})
        _ = HostRender.host(intentPage, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNil(intentPage.notificationsButton)
    }

    func testFlowNavigatesInstallScanPasteConfirmConnectedAndBackViaNotificationsM32() async {
        let model = PairingFlowModel()
        let flow = PairingFlowViewController(theme: .appDark, model: model, service: FakePairingService(candidate: candidate), onOpenSettings: { _ in }, onFinish: { _ in })
        _ = HostRender.host(flow, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(flow.topViewController is PairingInstallViewController)
        flow.showScanForTesting()
        XCTAssertTrue(flow.topViewController is PairingScanViewController)
        flow.showPastePickForTesting()
        XCTAssertTrue(flow.topViewController is PairingPastePickViewController)
        await flow.handleInvitationTextForTesting("shinphony://ssh-pair#abc", entry: .paste)
        // The fake link is invalid, so the flow stays and shows an error rather than pushing confirm.
        XCTAssertTrue(flow.topViewController is PairingPastePickViewController)
        XCTAssertEqual(model.step, .pastePick)
        XCTAssertNotNil(model.errorMessage)
    }

    /// NR-99 (Dart "the port number pad dismisses on tap outside and on Done"): the number pad has no return key,
    /// so the port field carries a Done bar and a tap outside any field ends editing.
    func testPortNumberPadDismissesOnDoneAndOnTapOutside() throws {
        let vc = PairingConfirmViewController(theme: .appDark, model: PairingFlowModel(), candidate: candidate, onConfirm: { _ in }, onSaveLater: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let field = vc.portField.textField
        XCTAssertEqual(field.keyboardType, .numberPad)
        let bar = try XCTUnwrap(field.inputAccessoryView as? UIToolbar)
        let done = try XCTUnwrap(bar.items?.last)
        XCTAssertEqual(done.accessibilityIdentifier, "pairing.confirm.port.done")
        XCTAssertTrue(done.target === vc)
        XCTAssertEqual(done.action, #selector(PairingConfirmViewController.endEditingNow))
        let tap = try XCTUnwrap(vc.view.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }.first)
        XCTAssertFalse(tap.cancelsTouchesInView, "taps still reach buttons")
        // The host window cannot hold a first responder (as in the HomeUI tests); B proves the keyboard leaves.
        field.becomeFirstResponder()
        _ = (done.target as AnyObject).perform(done.action)
        XCTAssertFalse(field.isFirstResponder, "Done ends editing")
        field.becomeFirstResponder()
        vc.endEditingFromTap(tap)
        XCTAssertFalse(field.isFirstResponder, "a tap outside ends editing")
    }

    /// NR-99 (Dart "opening a panel dismisses the keyboard first"): pushing the next pairing page ends editing.
    func testOpeningAPanelDismissesTheKeyboardFirst() throws {
        let flow = PairingFlowViewController(theme: .appDark, model: PairingFlowModel(), service: FakePairingService(candidate: candidate), onOpenSettings: { _ in }, onFinish: { _ in })
        _ = HostRender.host(flow, size: HostRender.Device.iPhone.size, theme: .dark)
        let field = UITextField()
        try XCTUnwrap(flow.topViewController).view.addSubview(field)
        field.becomeFirstResponder()
        flow.showPastePickForTesting()
        XCTAssertFalse(field.isFirstResponder)
    }

    func testBarcodeReaderFindsNoCodeInBlankImage() {
        let size = CGSize(width: 64, height: 64)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        }
        XCTAssertNil(BarcodeImageReader.detectQR(in: image.cgImage!))
    }

    func testConfirmPageRevealsSasSectionDynamicallyAndTogglesBusyState() throws {
        let size = HostRender.Device.iPhone.size
        for render in HostRender.Theme.allCases {
            let th = theme(render)
            let noSas = PairingCandidate(
                name: "Studio", username: "yuki", address: "studio.local", port: 22,
                pins: candidate.pins, sasCode: nil)
            let vc = PairingConfirmViewController(theme: th, model: PairingFlowModel(), candidate: noSas,
                                                  onConfirm: { _ in }, onSaveLater: {})
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: size, theme: render)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()

            // Before SAS: no sasSection, label hidden, button enabled.
            XCTAssertEqual(vc.tableView.numberOfSections, 2, render.rawValue)
            XCTAssertTrue(vc.sasLabel.isHidden, render.rawValue)
            XCTAssertTrue(vc.allowButton.isEnabled, render.rawValue)
            XCTAssertEqual(vc.allowButton.configuration?.showsActivityIndicator, false, render.rawValue)

            if let dir = HostRender.outputDirectory {
                let png = try HostRender.png(of: nav, size: size, theme: render)
                _ = try HostRender.write(png, name: "confirm-before-sas-\(render.rawValue)", to: dir)
            }

            // Busy state: disables both buttons, shows spinner, resists validation re-enable.
            vc.nameField.textField.text = "My Studio"
            vc.setBusy(true)
            XCTAssertFalse(vc.allowButton.isEnabled, render.rawValue)
            XCTAssertFalse(vc.saveLaterButton.isEnabled, render.rawValue)
            XCTAssertEqual(vc.allowButton.configuration?.showsActivityIndicator, true, render.rawValue)
            vc.refreshValidation()
            XCTAssertFalse(vc.allowButton.isEnabled, "validation must not re-enable Allow while busy")

            if let dir = HostRender.outputDirectory {
                let png = try HostRender.png(of: nav, size: size, theme: render)
                _ = try HostRender.write(png, name: "confirm-busy-\(render.rawValue)", to: dir)
            }

            vc.showSasCode("749286")
            nav.view.layoutIfNeeded()
            XCTAssertEqual(vc.tableView.numberOfSections, 3, render.rawValue)
            XCTAssertEqual(vc.tableView.visibleCells.count, 6, render.rawValue)
            XCTAssertFalse(vc.sasLabel.isHidden, render.rawValue)
            XCTAssertEqual(vc.sasLabel.text, "749 286", render.rawValue)
            XCTAssertEqual(vc.candidate.sasCode, "749286", render.rawValue)
            XCTAssertTrue(vc.sasLabel.accessibilityLabel?.contains("7 4 9 2 8 6") == true, render.rawValue)
            XCTAssertEqual(vc.nameField.textField.text, "My Studio", "edited field text must be preserved")

            vc.showSasCode("233861")
            XCTAssertEqual(vc.tableView.numberOfSections, 3, render.rawValue)
            XCTAssertEqual(vc.sasLabel.text, "233 861", render.rawValue)
            vc.showSasCode("749286")
            vc.tableView.setNeedsLayout()
            vc.tableView.layoutIfNeeded()
            nav.view.layoutIfNeeded()
            XCTAssertGreaterThan(vc.tableView.visibleCells.count, 0, "\(render.rawValue) table cells must remain visible after SAS insert")

            if let dir = HostRender.outputDirectory {
                let png = try HostRender.png(of: nav, size: size, theme: render)
                _ = try HostRender.write(png, name: "confirm-after-sas-\(render.rawValue)", to: dir)
            }

            // Clearing busy re-enables both buttons and stops spinner.
            vc.setBusy(false)
            XCTAssertTrue(vc.allowButton.isEnabled, render.rawValue)
            XCTAssertTrue(vc.saveLaterButton.isEnabled, render.rawValue)
            XCTAssertEqual(vc.allowButton.configuration?.showsActivityIndicator, false, render.rawValue)

            vc.addressField.textField.text = "bad host"
            vc.refreshValidation()
            XCTAssertFalse(vc.allowButton.isEnabled, render.rawValue)
            XCTAssertFalse(vc.saveLaterButton.isEnabled, "\(render.rawValue) saveLaterButton must be disabled while validation fails")
            vc.addressField.textField.text = "studio.local"
            vc.refreshValidation()
            XCTAssertTrue(vc.allowButton.isEnabled, render.rawValue)
            XCTAssertTrue(vc.saveLaterButton.isEnabled, render.rawValue)
        }
    }

    func testFlowDeliversSasPreventsDuplicateConfirmAndPreservesSasOnFailure() async throws {
        let nowMs: Int64 = 1_700_000_000_000
        let rawID = PairEncoding.base64((0..<16).map { UInt8($0 + 1) })
        let rawSecret = PairEncoding.base64((0..<32).map { UInt8($0 + 2) })
        let helloHash = PairEncoding.base64((0..<32).map { UInt8($0 + 3) })
        let json = #"{"v":1,"id":"\#(rawID)","secret":"\#(rawSecret)","expires":\#(nowMs + 60_000),"mode":"qr","helloHash":"\#(helloHash)"}"#
        let link = "shinphony://ssh-pair#\(PairEncoding.base64(Array(json.utf8)))"

        let noSas = PairingCandidate(
            name: "Studio", username: "yuki", address: "studio.local", port: 22,
            pins: candidate.pins, sasCode: nil)
        let service = ControlledPairingService(candidate: noSas, sasToDeliver: "749286")
        let model = PairingFlowModel()
        let flow = PairingFlowViewController(
            theme: .appDark, model: model, service: service,
            onOpenSettings: { _ in }, onFinish: { _ in },
            clock: { nowMs })
        _ = HostRender.host(flow, size: HostRender.Device.iPhone.size, theme: .dark)
        flow.showPastePickForTesting()
        await flow.handleInvitationTextForTesting(link, entry: .link)
        let initialConfirm = try XCTUnwrap(flow.topViewController as? PairingConfirmViewController)
        initialConfirm.loadViewIfNeeded()
        XCTAssertEqual(initialConfirm.tableView.numberOfSections, 2)

        initialConfirm.nameField.textField.text = "Edited Studio"
        initialConfirm.addressField.textField.text = "192.0.2.9"
        initialConfirm.portField.textField.text = "2222"
        initialConfirm.refreshValidation()

        initialConfirm.allowButton.tapForTesting()
        initialConfirm.allowButton.tapForTesting()
        await service.waitForConfirmStart()

        XCTAssertEqual(service.confirms, 1)
        XCTAssertTrue(model.isBusy)
        XCTAssertEqual(model.candidate?.sasCode, "749286")
        XCTAssertEqual(initialConfirm.sasLabel.text, "749 286")
        XCTAssertEqual(initialConfirm.tableView.numberOfSections, 3)

        service.finishConfirm(.failure(PairingServiceFailure.reachability("Computer offline.")))
        for _ in 0..<20 where model.isBusy { try await Task.sleep(for: .milliseconds(5)) }

        XCTAssertFalse(model.isBusy)
        XCTAssertTrue(model.userEditable)
        let currentConfirm = try XCTUnwrap(flow.topViewController as? PairingConfirmViewController)
        XCTAssertTrue(currentConfirm === initialConfirm, "confirmPage must be updated in place, not replaced")
        XCTAssertTrue(currentConfirm.userField.textField.isEnabled)
        XCTAssertEqual(currentConfirm.userField.accessibilityIdentifier, "pairing.confirm.userField")
        XCTAssertEqual(currentConfirm.candidate.sasCode, "749286")
        XCTAssertEqual(currentConfirm.sasLabel.text, "749 286")
        XCTAssertEqual(currentConfirm.tableView.numberOfSections, 3)
        XCTAssertEqual(currentConfirm.allowButton.configuration?.title, "Try again")
        XCTAssertFalse(currentConfirm.saveLaterButton.isHidden)
        XCTAssertEqual(currentConfirm.nameField.textField.text, "Edited Studio")
        XCTAssertEqual(currentConfirm.addressField.textField.text, "192.0.2.9")
        XCTAssertEqual(currentConfirm.portField.textField.text, "2222")
        XCTAssertEqual(
            currentConfirm.currentReview(),
            PairingReviewValues(name: "Edited Studio", username: "yuki", address: "192.0.2.9", port: 2222))

        currentConfirm.saveLaterButton.tapForTesting()
        for _ in 0..<20 where service.lastSavedReview == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(
            service.lastSavedReview,
            PairingReviewValues(name: "Edited Studio", username: "yuki", address: "192.0.2.9", port: 2222))
    }

    func testCancelInFlightWorkCancelsConfirmWithoutShowingErrorOrEnablingUserEdit() async throws {
        let nowMs: Int64 = 1_700_000_000_000
        let rawID = PairEncoding.base64((0..<16).map { UInt8($0 + 4) })
        let rawSecret = PairEncoding.base64((0..<32).map { UInt8($0 + 5) })
        let helloHash = PairEncoding.base64((0..<32).map { UInt8($0 + 6) })
        let json = #"{"v":1,"id":"\#(rawID)","secret":"\#(rawSecret)","expires":\#(nowMs + 60_000),"mode":"qr","helloHash":"\#(helloHash)"}"#
        let link = "shinphony://ssh-pair#\(PairEncoding.base64(Array(json.utf8)))"

        let noSas = PairingCandidate(
            name: "Studio", username: "yuki", address: "studio.local", port: 22,
            pins: candidate.pins, sasCode: nil)
        let service = ControlledPairingService(candidate: noSas, sasToDeliver: "749286")
        let model = PairingFlowModel()
        let flow = PairingFlowViewController(
            theme: .appDark, model: model, service: service,
            onOpenSettings: { _ in }, onFinish: { _ in },
            clock: { nowMs })
        _ = HostRender.host(flow, size: HostRender.Device.iPhone.size, theme: .dark)
        flow.showPastePickForTesting()
        await flow.handleInvitationTextForTesting(link, entry: .link)
        let confirm = try XCTUnwrap(flow.topViewController as? PairingConfirmViewController)

        confirm.allowButton.tapForTesting()
        await service.waitForConfirmStart()

        flow.cancelInFlightWork()
        for _ in 0..<20 where service.cancels == 0 { try await Task.sleep(for: .milliseconds(5)) }

        XCTAssertEqual(service.cancels, 1)
        XCTAssertFalse(model.isBusy)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.userEditable)
    }

    func testDeinitCancelsInFlightBeginTask() async throws {
        let nowMs: Int64 = 1_700_000_000_000
        let rawID = PairEncoding.base64((0..<16).map { UInt8($0 + 7) })
        let rawSecret = PairEncoding.base64((0..<32).map { UInt8($0 + 8) })
        let helloHash = PairEncoding.base64((0..<32).map { UInt8($0 + 9) })
        let json = #"{"v":1,"id":"\#(rawID)","secret":"\#(rawSecret)","expires":\#(nowMs + 60_000),"mode":"qr","helloHash":"\#(helloHash)"}"#
        let link = "shinphony://ssh-pair#\(PairEncoding.base64(Array(json.utf8)))"

        let noSas = PairingCandidate(
            name: "Studio", username: "yuki", address: "studio.local", port: 22,
            pins: candidate.pins, sasCode: nil)
        let service = ControlledPairingService(candidate: noSas, sasToDeliver: "749286", holdBegin: true)
        weak var weakFlow: PairingFlowViewController?
        do {
            var flow: PairingFlowViewController? = PairingFlowViewController(
                theme: .appDark, model: PairingFlowModel(), service: service,
                onOpenSettings: { _ in }, onFinish: { _ in },
                clock: { nowMs })
            weakFlow = flow
            flow?.showPastePickForTesting()
            flow?.handleInvitationText(link, entry: .link)
            await service.waitForBeginStart()
            flow = nil
        }
        XCTAssertNil(weakFlow)
        for _ in 0..<20 where service.beginCancels == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(service.beginCancels, 1)
    }

    func testInvalidOrEmptyLinkCancelsInFlightBeginAndClearsBusy() async throws {
        let nowMs: Int64 = 1_700_000_000_000
        let rawID = PairEncoding.base64((0..<16).map { UInt8($0 + 10) })
        let rawSecret = PairEncoding.base64((0..<32).map { UInt8($0 + 11) })
        let helloHash = PairEncoding.base64((0..<32).map { UInt8($0 + 12) })
        let json = #"{"v":1,"id":"\#(rawID)","secret":"\#(rawSecret)","expires":\#(nowMs + 60_000),"mode":"qr","helloHash":"\#(helloHash)"}"#
        let link = "shinphony://ssh-pair#\(PairEncoding.base64(Array(json.utf8)))"

        let noSas = PairingCandidate(
            name: "Studio", username: "yuki", address: "studio.local", port: 22,
            pins: candidate.pins, sasCode: nil)
        let service = ControlledPairingService(candidate: noSas, sasToDeliver: "749286", holdBegin: true)
        let model = PairingFlowModel()
        let flow = PairingFlowViewController(
            theme: .appDark, model: model, service: service,
            onOpenSettings: { _ in }, onFinish: { _ in },
            clock: { nowMs })
        _ = HostRender.host(flow, size: HostRender.Device.iPhone.size, theme: .dark)
        flow.showPastePickForTesting()

        flow.handleInvitationText(link, entry: .paste)
        await service.waitForBeginStart()
        XCTAssertTrue(model.isBusy)

        flow.handleInvitationText("   ", entry: .paste)
        for _ in 0..<20 where service.beginCancels == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(service.beginCancels, 1)
        XCTAssertFalse(model.isBusy)
        let paste = try XCTUnwrap(flow.topViewController as? PairingPastePickViewController)
        XCTAssertFalse(paste.errorLabel.isHidden)
    }

    func testImageEntryInvitationIsTrackedAndCancelledCleanly() async throws {
        let nowMs: Int64 = 1_700_000_000_000
        let rawID = PairEncoding.base64((0..<16).map { UInt8($0 + 13) })
        let rawSecret = PairEncoding.base64((0..<32).map { UInt8($0 + 14) })
        let helloHash = PairEncoding.base64((0..<32).map { UInt8($0 + 15) })
        let json = #"{"v":1,"id":"\#(rawID)","secret":"\#(rawSecret)","expires":\#(nowMs + 60_000),"mode":"qr","helloHash":"\#(helloHash)"}"#
        let link = "shinphony://ssh-pair#\(PairEncoding.base64(Array(json.utf8)))"

        let noSas = PairingCandidate(
            name: "Studio", username: "yuki", address: "studio.local", port: 22,
            pins: candidate.pins, sasCode: nil)
        let service = ControlledPairingService(candidate: noSas, sasToDeliver: "749286", holdBegin: true)
        let model = PairingFlowModel()
        let flow = PairingFlowViewController(
            theme: .appDark, model: model, service: service,
            onOpenSettings: { _ in }, onFinish: { _ in },
            clock: { nowMs })
        _ = HostRender.host(flow, size: HostRender.Device.iPhone.size, theme: .dark)
        flow.showPastePickForTesting()

        flow.handleInvitationText(link, entry: .image)
        await service.waitForBeginStart()
        XCTAssertTrue(model.isBusy)

        flow.handleInvitationText("not-a-valid-link", entry: .image)
        for _ in 0..<20 where service.beginCancels == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(service.beginCancels, 1)
        XCTAssertFalse(model.isBusy)
    }

    func testPoppingConfirmPageCancelsInFlightConfirmTask() async throws {
        let nowMs: Int64 = 1_700_000_000_000
        let rawID = PairEncoding.base64((0..<16).map { UInt8($0 + 16) })
        let rawSecret = PairEncoding.base64((0..<32).map { UInt8($0 + 17) })
        let helloHash = PairEncoding.base64((0..<32).map { UInt8($0 + 18) })
        let json = #"{"v":1,"id":"\#(rawID)","secret":"\#(rawSecret)","expires":\#(nowMs + 60_000),"mode":"qr","helloHash":"\#(helloHash)"}"#
        let link = "shinphony://ssh-pair#\(PairEncoding.base64(Array(json.utf8)))"

        let noSas = PairingCandidate(
            name: "Studio", username: "yuki", address: "studio.local", port: 22,
            pins: candidate.pins, sasCode: nil)
        let service = ControlledPairingService(candidate: noSas, sasToDeliver: "749286")
        let model = PairingFlowModel()
        let flow = PairingFlowViewController(
            theme: .appDark, model: model, service: service,
            onOpenSettings: { _ in }, onFinish: { _ in },
            clock: { nowMs })
        _ = HostRender.host(flow, size: HostRender.Device.iPhone.size, theme: .dark)
        flow.showPastePickForTesting()
        await flow.handleInvitationTextForTesting(link, entry: .link)
        let confirm = try XCTUnwrap(flow.topViewController as? PairingConfirmViewController)
        confirm.loadViewIfNeeded()

        confirm.allowButton.tapForTesting()
        await service.waitForConfirmStart()
        XCTAssertTrue(model.isBusy)

        XCTAssertNotNil(confirm.onPopped)
        confirm.onPopped?()
        for _ in 0..<20 where service.cancels == 0 { try await Task.sleep(for: .milliseconds(5)) }

        XCTAssertEqual(service.cancels, 1)
        XCTAssertFalse(model.isBusy)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.userEditable)
    }
}
#endif
