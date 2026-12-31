import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinConnect
import ShinDesign
import ShinKit
import ShinStore
import UIKit
import XCTest

@MainActor
final class TrustUIKitTests: XCTestCase {
    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func findView(in root: UIView, identifier: String) -> UIView? {
        findViews(in: root, identifier: identifier).first
    }

    private func question(change: HostKeyChange = .firstSeen, hop: HopScope = .target,
                          algorithm: String = "ssh-ed25519") -> HostKeyQuestion {
        HostKeyQuestion(
            host: "192.0.2.10", port: 2222, hop: hop, algorithm: algorithm,
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            change: change)
    }

    private func hostKeyVC(theme: ShinTheme = .shinphonyDark, note: KnownHostsNote = .none, change: HostKeyChange = .firstSeen, algorithm: String = "ssh-ed25519", onTrust: @escaping () -> Void = {}, onReject: @escaping () -> Void = {}) -> HostKeyConfirmationViewController {
        HostKeyConfirmationViewController(
            theme: theme,
            model: HostKeyConfirmationModel(question: question(change: change, algorithm: algorithm), note: note),
            onTrust: onTrust, onReject: onReject)
    }

    private func passwordVC(theme: ShinTheme = .shinphonyDark, onSubmit: @escaping (String, Bool) -> Void = { _, _ in }, onCancel: @escaping () -> Void = {}, onRetry: @escaping () -> Void = {}, onSetJumpPassword: @escaping () -> Void = {}) -> PasswordEntryViewController {
        PasswordEntryViewController(
            theme: theme, model: PasswordEntryModel(protectOnly: false),
            targetLabel: "192.0.2.10:22", onSubmit: onSubmit, onCancel: onCancel,
            onRetry: onRetry, onSetJumpPassword: onSetJumpPassword)
    }

    func testHostKeyFirstSeenShowsFingerprintAndTrustReject() throws {
        var trusted = 0
        let vc = hostKeyVC(onTrust: { trusted += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let fingerprint = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.fingerprint") as? UILabel)
        XCTAssertEqual(fingerprint.text?.replacingOccurrences(of: "\n", with: ""), "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        let presentedLabel = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.presented-label") as? UILabel)
        XCTAssertEqual(presentedLabel.text, "Presented now")
        let trust = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.trust") as? ShinButtonBase)
        let reject = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.reject"))
        XCTAssertGreaterThanOrEqual(trust.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(reject.bounds.height, 44)
        XCTAssertFalse(trust.frame.intersects(reject.frame))
        trust.tapForTesting()
        XCTAssertEqual(trusted, 1)
        XCTAssertNil(findView(in: vc.view, identifier: "trust-page.previous"))
        XCTAssertNil(findView(in: vc.view, identifier: "trust-page.note"))
    }

    func testHostKeyChangedRefusesWithNoTrustAction() throws {
        let vc = hostKeyVC(change: .replaces(previousFingerprint: "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"))
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNil(findView(in: vc.view, identifier: "trust-page.trust"))
        let previous = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.previous") as? UILabel)
        XCTAssertTrue(previous.text?.contains("BBBB") ?? false)
        XCTAssertNotNil(findView(in: vc.view, identifier: "trust-page.reject"))
    }

    /// #733: a known host that shows a new key type shows both keys (previous type + fingerprint, presented
    /// type + fingerprint) and still offers Trust, with no default-trust shortcut.
    func testHostKeyNewTypeShowsBothTypesAndFingerprintsAndOffersTrust() throws {
        let previous = "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"
        let vc = hostKeyVC(change: .newType(previousAlgorithm: "ssh-ed25519", previousFingerprint: previous),
                           algorithm: "ecdsa-sha2-nistp256")
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let previousType = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.previous-type") as? UILabel)
        XCTAssertEqual(previousType.text, "ssh-ed25519")
        let presentedType = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.type") as? UILabel)
        XCTAssertEqual(presentedType.text, "ecdsa-sha2-nistp256")
        XCTAssertNotEqual(previousType.text, presentedType.text, "the page names two different types")
        let previousFingerprint = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.previous") as? UILabel)
        XCTAssertEqual(previousFingerprint.text?.replacingOccurrences(of: "\n", with: ""), previous)
        let fingerprint = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.fingerprint") as? UILabel)
        XCTAssertEqual(fingerprint.text?.replacingOccurrences(of: "\n", with: ""),
                       "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        XCTAssertNotNil(findView(in: vc.view, identifier: "trust-page.trust"))
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.title") as? UILabel)
        XCTAssertEqual(title.text, "Host Key Type Changed")
    }

    func testBrandNewHostKeepsTheFirstSeenCopy() throws {
        let vc = hostKeyVC()
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNil(findView(in: vc.view, identifier: "trust-page.previous"))
        XCTAssertNil(findView(in: vc.view, identifier: "trust-page.previous-type"))
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.title") as? UILabel)
        XCTAssertEqual(title.text, "Trust Host Key")
    }

    func testChangedPageLabelsBothKeysAndUsesNeutralButton() throws {
        let vc = hostKeyVC(change: .replaces(previousFingerprint: "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"))
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let previousLabel = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.previous-label") as? UILabel)
        XCTAssertEqual(previousLabel.text, "Previously trusted")
        let presentedLabel = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.presented-label") as? UILabel)
        XCTAssertEqual(presentedLabel.text, "Presented now")
        let understood = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.reject") as? ShinGlassButton)
        XCTAssertFalse(understood.prominent)
        if understood.rendering == .opaqueSurface {
            XCTAssertEqual(understood.configuration?.background.backgroundColor, vc.theme.raised.uiColor)
        }
        XCTAssertNotEqual(understood.configuration?.background.backgroundColor, vc.theme.accent.uiColor)
        let fingerprint = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.fingerprint") as? UILabel)
        let lines = (fingerprint.text ?? "").components(separatedBy: "\n")
        XCTAssertEqual(lines.map(\.count), [25, 25])
    }

    func testHideKeyboardButtonHasVisibleTextLabel() throws {
        let vc = passwordVC()
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        let hide = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(hide.title, "Hide keyboard")
        XCTAssertEqual(hide.accessibilityIdentifier, "password-page.hide-keyboard")
        XCTAssertTrue(hide.isHidden)
    }

    func testDisabledContinueButtonKeepsReadableDisabledStyle() throws {
        let vc = passwordVC(theme: .solarizedLight)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light)
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.continue") as? ShinButtonBase)
        XCTAssertFalse(cont.isEnabled)
        XCTAssertGreaterThan(cont.alpha, 0.9)
        XCTAssertEqual(cont.configuration?.baseForegroundColor, vc.theme.textSecondary.uiColor)
        let field = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.input") as? ShinTextField)
        field.textField.text = "secret"
        vc.passwordTextChangedForTesting()
        XCTAssertTrue(cont.isEnabled)
        XCTAssertEqual(cont.configuration?.baseForegroundColor, vc.theme.canvas.uiColor)
    }

    /// #776 P2: in the App Light appearance the disabled Continue keeps a neutral surface and a label that reads
    /// (the old style left it white on white, the reported "Import key" bug).
    func testDisabledContinueKeepsReadableStyleInAppLight() throws {
        let vc = passwordVC(theme: .appLight)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light)
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.continue") as? ShinButtonBase)
        XCTAssertFalse(cont.isEnabled)
        XCTAssertGreaterThan(cont.alpha, 0.9, "a disabled primary must not fade")
        XCTAssertEqual(cont.configuration?.baseForegroundColor, ShinTheme.appLight.disabledLabel.uiColor)
        let surface = ShinTheme.appLight.disabledSurface
        XCTAssertGreaterThanOrEqual(
            ShinTheme.appLight.disabledLabel.composited(over: surface).contrast(with: surface), 3.0)
        if (cont as? ShinGlassButton)?.rendering == .opaqueFilled {
            XCTAssertEqual(cont.configuration?.background.backgroundColor, surface.uiColor)
        }
        let field = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.input") as? ShinTextField)
        field.textField.text = "secret"
        vc.passwordTextChangedForTesting()
        XCTAssertTrue(cont.isEnabled)
        XCTAssertEqual(cont.configuration?.baseForegroundColor, ShinTheme.appLight.onAccent.uiColor)
    }

    func testHostKeyUnreadableNoteIsShown() throws {
        let vc = hostKeyVC(note: .recordsUnreadable)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let note = try XCTUnwrap(findView(in: vc.view, identifier: "trust-page.note") as? UILabel)
        XCTAssertTrue(note.text?.contains("could not be read") ?? false)
        XCTAssertNotNil(findView(in: vc.view, identifier: "trust-page.trust"))
    }

    func testTrustPrompterReturnsPresenterDecision() async {
        let prompter = HostKeyTrustPrompter { _ in .trust }
        let decision = await prompter.decide(question(), note: .recordsUnreadable)
        XCTAssertEqual(decision, .trust)
        let rejecting = HostKeyTrustPrompter { _ in .reject }
        let rejected = await rejecting.decide(question(), note: .none)
        XCTAssertEqual(rejected, .reject)
    }

    func testPasswordPageConfirmCancelAndHideKeyboardWithKeyboardUp() throws {
        var submitted: [(String, Bool)] = []
        var cancelled = 0
        let vc = passwordVC(onSubmit: { submitted.append(($0, $1)) }, onCancel: { cancelled += 1 })
        HostRender.host(vc, size: CGSize(width: 393, height: 524), theme: .dark)
        let cancel = try XCTUnwrap(vc.navigationItem.leftBarButtonItem)
        let hide = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(cancel.title, "Cancel")
        XCTAssertEqual(hide.title, "Hide keyboard")
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.continue") as? ShinButtonBase)
        XCTAssertGreaterThanOrEqual(cont.bounds.height, 44)
        XCTAssertTrue(vc.view.bounds.contains(cont.frame), "continue outside")
        XCTAssertFalse(cont.isEnabled)
        let field = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.input") as? ShinTextField)
        field.textField.text = "secret"
        vc.passwordTextChangedForTesting()
        XCTAssertTrue(cont.isEnabled)
        cont.tapForTesting()
        XCTAssertEqual(submitted.map(\.0), ["secret"])
        XCTAssertEqual(submitted.first?.1, false)
        vc.cancelForTesting()
        XCTAssertEqual(cancelled, 1)
    }

    func testPasswordDoneKeyHidesKeyboardWithoutSubmitting() throws {
        var submitted = 0
        let vc = passwordVC(onSubmit: { _, _ in submitted += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let field = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.input") as? ShinTextField)
        field.textField.text = "secret"
        vc.passwordTextChangedForTesting()
        XCTAssertTrue(vc.passwordFieldShouldReturn(field.textField))
        XCTAssertEqual(submitted, 0)
    }

    func testPasswordLocalFailureShowsRetryAndJumpSetAction() throws {
        var retried = 0
        var setJump = 0
        let vc = passwordVC(onRetry: { retried += 1 }, onSetJumpPassword: { setJump += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.showFeedback(PasswordFeedback(cause: .passwordUnavailable, hop: .jump(index: 0)))
        vc.view.layoutIfNeeded()
        let error = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.error") as? UILabel)
        XCTAssertTrue(error.text?.contains("jump") ?? false)
        let retry = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.retry") as? ShinButtonBase)
        retry.tapForTesting()
        XCTAssertEqual(retried, 1)
        let setButton = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.set-jump-password") as? ShinButtonBase)
        setButton.tapForTesting()
        XCTAssertEqual(setJump, 1)
        vc.clearFeedbackForTesting()
        XCTAssertEqual(vc.tableView(vc.tableView, numberOfRowsInSection: 0), 2, "feedback rows are removed")
        XCTAssertNil(findView(in: vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 1, section: 0)).contentView,
                               identifier: "password-page.error"))
    }

    func testPasswordPageAtAX3StaysScrollableWithCompleteActions() throws {
        let vc = passwordVC()
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: CGSize(width: 320, height: 700), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        XCTAssertNotNil(vc.navigationItem.leftBarButtonItem)
        XCTAssertNotNil(vc.navigationItem.rightBarButtonItem)
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.continue"))
        XCTAssertGreaterThanOrEqual(cont.bounds.height, 44)
        XCTAssertTrue(vc.view.bounds.contains(cont.frame))
        let table = try XCTUnwrap(findView(in: vc.view, identifier: "password-page.table") as? UITableView)
        XCTAssertGreaterThan(table.contentSize.height, 0)
    }

    func testKeyboardInteractivePageAnswersInOrder() throws {
        var answers: [[String]] = []
        let drafts = KeyboardInteractiveDrafts.make([
            (text: "Password: ", echo: false),
            (text: "Verification code:", echo: true),
        ])
        let vc = KeyboardInteractiveViewController(
            theme: .shinphonyDark, targetLabel: "192.0.2.10:22", drafts: drafts,
            onSubmit: { answers.append($0) }, onCancel: {})
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let first = try XCTUnwrap(findView(in: vc.view, identifier: "keyboard-page.field-0") as? ShinTextField)
        let second = try XCTUnwrap(findView(in: vc.view, identifier: "keyboard-page.field-1") as? ShinTextField)
        XCTAssertTrue(first.textField.isSecureTextEntry)
        XCTAssertFalse(second.textField.isSecureTextEntry)
        first.textField.text = "pw"
        second.textField.text = "123456"
        vc.keyboardTextChangedForTesting()
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "keyboard-page.continue") as? ShinButtonBase)
        XCTAssertTrue(cont.isEnabled)
        cont.tapForTesting()
        XCTAssertEqual(answers, [["pw", "123456"]])
    }

    func testKnownHostsListShowsRowsAndEmptyState() throws {
        let entries = [
            KnownHostEntry(host: "b.example", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", trustedAt: "2026-12-10"),
            KnownHostEntry(host: "a.example", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", trustedAt: "2026-12-11"),
        ]
        let vc = KnownHostsViewController(theme: .shinphonyDark, model: KnownHostsListModel(entries: entries))
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNotNil(findView(in: vc.view, identifier: "known-hosts.row-0"))
        XCTAssertNotNil(findView(in: vc.view, identifier: "known-hosts.row-1"))
        let firstTitle = try XCTUnwrap(findView(in: vc.view, identifier: "known-hosts.row-0.title") as? UILabel)
        XCTAssertEqual(firstTitle.text, "a.example:22")
        let time = try XCTUnwrap(findView(in: vc.view, identifier: "known-hosts.row-0.time") as? UILabel)
        let fingerprint = try XCTUnwrap(findView(in: vc.view, identifier: "known-hosts.row-0.fingerprint") as? UILabel)
        let row = try XCTUnwrap(findView(in: vc.view, identifier: "known-hosts.row-0"))
        let timeInRow = time.convert(time.bounds, to: row)
        XCTAssertLessThanOrEqual(abs(timeInRow.maxX - row.bounds.maxX), 20)
        XCTAssertGreaterThanOrEqual(fingerprint.frame.minY, firstTitle.frame.maxY - 1)
        XCTAssertEqual(time.textAlignment, .right)

        let empty = KnownHostsViewController(theme: .shinphonyDark, model: KnownHostsListModel(entries: []))
        HostRender.host(empty, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNotNil(findView(in: empty.view, identifier: "known-hosts.empty"))
    }

    func testTrustPagesRenderHostImages() throws {
        var written = 0
        func render(_ name: String, _ vc: UIViewController, _ size: CGSize, _ style: HostRender.Theme, _ category: UIContentSizeCategory) throws {
            let png = try HostRender.png(of: vc, size: size, theme: style, contentSizeCategory: category)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "trust-\(name)", to: directory)
            }
            written += 1
        }
        try render("hostkey-first-dark", hostKeyVC(), HostRender.Device.iPhone.size, .dark, .large)
        try render("hostkey-first-light", hostKeyVC(theme: .solarizedLight), HostRender.Device.iPhone.size, .light, .large)
        try render("hostkey-changed-dark", hostKeyVC(change: .replaces(previousFingerprint: "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB")), HostRender.Device.iPhone.size, .dark, .large)
        let newType = HostKeyChange.newType(previousAlgorithm: "ssh-ed25519",
                                            previousFingerprint: "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB")
        try render("hostkey-newtype-dark", hostKeyVC(change: newType, algorithm: "ecdsa-sha2-nistp256"), HostRender.Device.iPhone.size, .dark, .large)
        try render("hostkey-newtype-light", hostKeyVC(theme: .solarizedLight, change: newType, algorithm: "ecdsa-sha2-nistp256"), HostRender.Device.iPhone.size, .light, .large)
        try render("hostkey-unreadable-light", hostKeyVC(theme: .solarizedLight, note: .recordsUnreadable), HostRender.Device.iPhone.size, .light, .large)
        try render("password-dark", passwordVC(), HostRender.Device.iPhone.size, .dark, .large)
        try render("password-light", passwordVC(theme: .solarizedLight), HostRender.Device.iPhone.size, .light, .large)
        let drafts = KeyboardInteractiveDrafts.make([(text: "Password: ", echo: false), (text: "Verification code:", echo: true)])
        let keyboardLight = KeyboardInteractiveViewController(theme: .solarizedLight, targetLabel: "192.0.2.10:22", drafts: drafts, onSubmit: { _ in }, onCancel: {})
        try render("keyboard-light", keyboardLight, HostRender.Device.iPhone.size, .light, .large)
        let entries = [KnownHostEntry(host: "a.example", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", trustedAt: "2026-12-11")]
        try render("knownhosts-dark", KnownHostsViewController(theme: .shinphonyDark, model: KnownHostsListModel(entries: entries)), HostRender.Device.iPhone.size, .dark, .large)
        XCTAssertEqual(written, 10)
    }
}
#endif
