import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinDesign
import ShinKit
import ShinKitTesting
import ShinModels
import UIKit
import XCTest

@MainActor
final class ServerEditorUIKitTests: XCTestCase {
    private func exampleProfile() -> ServerProfile {
        ServerProfile(
            id: "srv-example", name: "Example", host: "192.0.2.10", port: 22,
            username: "alex", authMethod: .password, colorTag: .blue)
    }

    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func findView(in root: UIView, identifier: String) -> UIView? {
        findViews(in: root, identifier: identifier).first
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        UINavigationController(rootViewController: vc)
    }

    private func hostNav(
        _ vc: UIViewController, size: CGSize = HostRender.Device.iPhone.size,
        theme: HostRender.Theme = .dark, category: UIContentSizeCategory = .large
    ) -> UINavigationController {
        let nav = hostedNav(vc)
        _ = HostRender.host(nav, size: size, theme: theme, contentSizeCategory: category)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()
        return nav
    }

    private func editor(theme: ShinTheme) -> ServerEditorViewController {
        ServerEditorViewController(
            theme: theme,
            original: exampleProfile(),
            storedKeys: [StoredSshKey(id: "key-1", name: "laptop")],
            defaultUsername: "alex",
            savedPassword: "",
            onSave: { _ in },
            onCancel: {})
    }

    func testEditorHeaderActionsAreFullyShownAtAX3() throws {
        let vc = editor(theme: .shinphonyDark)
        hostNav(vc, size: CGSize(width: 320, height: 852), theme: .dark, category: .accessibilityExtraLarge)
        let cancel = try XCTUnwrap(vc.navigationItem.leftBarButtonItem)
        let save = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(cancel.title, "Cancel")
        XCTAssertEqual(cancel.style, .plain)
        XCTAssertEqual(cancel.accessibilityIdentifier, "server-editor.cancel")
        XCTAssertEqual(save.title, "Save")
        XCTAssertEqual(save.style, .done)
        XCTAssertEqual(save.accessibilityIdentifier, "server-editor.save")
        let title = try XCTUnwrap(vc.navigationItem.titleView as? UILabel)
        XCTAssertEqual(title.text, "Edit Computer")
        XCTAssertEqual(title.accessibilityIdentifier, "server-editor.title")
        XCTAssertEqual(title.numberOfLines, 0)
    }

    func testLongEditorTitleYieldsToCompleteActions() throws {
        let longName = "A deliberately long editor title for a narrow screen"
        let profile = ServerProfile(
            id: "srv-long", name: longName, host: "192.0.2.10", port: 22, username: "alex")
        let vc = ServerEditorViewController(
            theme: .shinphonyDark, original: profile, storedKeys: [], defaultUsername: "alex",
            savedPassword: "", onSave: { _ in }, onCancel: {})
        hostNav(vc, size: CGSize(width: 320, height: 700), theme: .dark, category: .accessibilityExtraLarge)
        XCTAssertNotNil(vc.navigationItem.leftBarButtonItem)
        XCTAssertNotNil(vc.navigationItem.rightBarButtonItem)
        let name = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.name") as? ShinTextField)
        XCTAssertEqual(name.textField.text, longName)
        XCTAssertLessThanOrEqual(name.bounds.width, 320)
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
    }

    func testServerFormRemainsUsableWithKeyboardAtWidths() throws {
        for width in [320.0, 393.0, 768.0] {
            let vc = editor(theme: .shinphonyDark)
            hostNav(vc, size: CGSize(width: width, height: 524), theme: .dark)
            let host = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.host") as? ShinTextField)
            XCTAssertTrue(host.bounds.width > 100)
            XCTAssertNotNil(vc.navigationItem.rightBarButtonItem)
            XCTAssertEqual(host.textField.text, "192.0.2.10")
        }
    }

    func testPasswordSuffixActionStaysItsOwnAccessibleControl() throws {
        let vc = editor(theme: .shinphonyDark)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let toggle = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.password-toggle"))
        XCTAssertTrue(toggle.isAccessibilityElement)
        XCTAssertGreaterThanOrEqual(toggle.bounds.height, 44)
        let field = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.password"))
        XCTAssertGreaterThanOrEqual(field.bounds.height, 44)
        (toggle as? UIButton)?.sendActions(for: .touchUpInside)
    }

    func testStoredKeySelectorIsLabelledWithoutTextField() throws {
        var draftProfile = exampleProfile()
        draftProfile = draftProfile.copying(authMethod: .sshKey, identityKeyId: "key-1")
        let vc = ServerEditorViewController(
            theme: .shinphonyDark, original: draftProfile,
            storedKeys: [StoredSshKey(id: "key-1", name: "laptop")],
            defaultUsername: "alex", savedPassword: "", onSave: { _ in }, onCancel: {})
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let selector = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.stored-key"))
        XCTAssertEqual(selector.accessibilityLabel, "Stored key")
    }

    func testEditorRendersEightHostImages() throws {
        var written = 0
        func render(_ name: String, _ profile: ServerProfile?, _ size: CGSize, _ style: HostRender.Theme, _ category: UIContentSizeCategory) throws {
            let theme: ShinTheme = style == .dark ? .shinphonyDark : .solarizedLight
            let vc = ServerEditorViewController(
                theme: theme, original: profile,
                storedKeys: [StoredSshKey(id: "key-1", name: "laptop")],
                defaultUsername: "alex", savedPassword: profile == nil ? "" : "saved-secret", onSave: { _ in }, onCancel: {})
            let png = try HostRender.png(of: vc, size: size, theme: style, contentSizeCategory: category)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "server-editor-\(name)", to: directory)
            }
            written += 1
        }
        let edit = exampleProfile()
        try render("iphone-edit-dark", edit, HostRender.Device.iPhone.size, .dark, .large)
        try render("iphone-edit-light", edit, HostRender.Device.iPhone.size, .light, .large)
        try render("iphone-ax3-dark", edit, CGSize(width: 320, height: 852), .dark, .accessibilityExtraLarge)
        try render("iphone-ax3-light", edit, CGSize(width: 320, height: 852), .light, .accessibilityExtraLarge)
        try render("iphone-add-dark", nil, HostRender.Device.iPhone.size, .dark, .large)
        try render("iphone-add-light", nil, HostRender.Device.iPhone.size, .light, .large)
        try render("ipad640-edit-dark", edit, CGSize(width: 640, height: 1024), .dark, .large)
        try render("ipad640-edit-light", edit, CGSize(width: 640, height: 1024), .light, .large)
        XCTAssertEqual(written, 8)
    }

    func testHeaderActionsShareAffordanceAndOnlySaveIsEmphasised() throws {
        let vc = editor(theme: .shinphonyDark)
        hostNav(vc)
        let cancel = try XCTUnwrap(vc.navigationItem.leftBarButtonItem)
        let save = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(cancel.title, "Cancel")
        XCTAssertEqual(cancel.style, .plain)
        XCTAssertEqual(save.title, "Save")
        XCTAssertEqual(save.style, .done)
        let prominent = findViews(in: vc.view, identifier: "server-editor.save").compactMap { $0 as? ShinGlassButton }.filter(\.prominent)
        XCTAssertTrue(prominent.isEmpty)
    }

    func testAuthChoiceIsOneSegmentedControl() throws {
        let vc = editor(theme: .shinphonyDark)
        hostNav(vc)
        let segmented = try XCTUnwrap(findViews(in: vc.view, identifier: "server-editor.auth-segmented").first as? UISegmentedControl)
        XCTAssertEqual(segmented.numberOfSegments, 2)
        XCTAssertEqual(segmented.titleForSegment(at: 0), "Password")
        XCTAssertEqual(segmented.titleForSegment(at: 1), "SSH Key")
        XCTAssertEqual(segmented.selectedSegmentIndex, 0)
        segmented.selectedSegmentIndex = 1
        segmented.sendActions(for: .valueChanged)
        XCTAssertEqual(segmented.selectedSegmentIndex, 1)
        XCTAssertEqual(vc.draft.authMethod, .sshKey)
        vc.view.layoutIfNeeded()
        vc.tableView.scrollToRow(at: IndexPath(row: 0, section: 1), at: .middle, animated: false)
        vc.tableView.layoutIfNeeded()
        let storedKey = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.stored-key"))
        XCTAssertFalse(storedKey.isHidden)
    }

    /// #776 P2: at accessibility sizes the Password/SSH Key and This device/The jump host segments become a
    /// vertical stack of full-width multiline rows, so no title is cut to "Th…".
    func testSegmentOptionsStackWithoutTruncationAtAccessibilitySizes() throws {
        let profile = ServerProfile(
            id: "srv-jump", name: "Example", host: "192.0.2.10", port: 22, username: "alex",
            authMethod: .password, jumpChain: [SshJumpHost(host: "bastion.example.com")], colorTag: .blue)
        let vc = ServerEditorViewController(
            theme: .appDark, original: profile, storedKeys: [], defaultUsername: "alex",
            savedPassword: "", onSave: { _ in }, onCancel: {})
        hostNav(vc, size: CGSize(width: 320, height: 852), theme: .dark, category: .accessibilityExtraExtraExtraLarge)
        vc.tableView.scrollToRow(at: IndexPath(row: 0, section: 1), at: .middle, animated: false)
        vc.tableView.layoutIfNeeded()
        try assertSegmentOptionsStacked("server-editor.auth-segmented", in: vc)
        let jumpRows = vc.tableView.numberOfRows(inSection: 2)
        XCTAssertGreaterThan(jumpRows, 0)
        vc.tableView.scrollToRow(at: IndexPath(row: jumpRows - 1, section: 2), at: .middle, animated: false)
        vc.tableView.layoutIfNeeded()
        try assertSegmentOptionsStacked("server-editor.last-hop", in: vc)
    }

    private func assertSegmentOptionsStacked(_ id: String, in vc: ServerEditorViewController) throws {
        let stack = try XCTUnwrap(findView(in: vc.view, identifier: "\(id).stack"), id)
        XCTAssertFalse(stack.isHidden, "\(id): the stacked options are shown at AX")
        let scroll = try XCTUnwrap(findView(in: vc.view, identifier: "\(id).scroll"), id)
        XCTAssertTrue(scroll.isHidden, "\(id): the horizontal scroll is hidden at AX")
        let first = try XCTUnwrap(findView(in: vc.view, identifier: "\(id).option.0"), id)
        let second = try XCTUnwrap(findView(in: vc.view, identifier: "\(id).option.1"), id)
        let firstFrame = first.convert(first.bounds, to: vc.view)
        let secondFrame = second.convert(second.bounds, to: vc.view)
        XCTAssertGreaterThanOrEqual(secondFrame.minY, firstFrame.maxY - 1, "\(id): options stack vertically")
        for (index, option) in [first, second].enumerated() {
            let label = try XCTUnwrap(findView(in: vc.view, identifier: "\(id).option.\(index).label") as? UILabel, id)
            XCTAssertEqual(label.numberOfLines, 0, "\(id) #\(index): wraps instead of truncating")
            XCTAssertNotEqual(label.lineBreakMode, .byTruncatingTail, "\(id) #\(index)")
            XCTAssertEqual(label.text, option.accessibilityLabel, "\(id) #\(index): the whole title is kept")
            XCTAssertGreaterThan(option.bounds.width, 100, id)
        }
    }

    func testUsernameAndPortStackAtAccessibilitySizes() throws {
        let vc = editor(theme: .shinphonyDark)
        hostNav(vc, size: CGSize(width: 320, height: 852), theme: .dark, category: .accessibilityExtraLarge)
        vc.tableView.scrollToRow(at: IndexPath(row: 3, section: 0), at: .bottom, animated: false)
        vc.tableView.layoutIfNeeded()
        let username = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.username"))
        let port = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.port"))
        let usernameFrame = username.convert(username.bounds, to: vc.view)
        let portFrame = port.convert(port.bounds, to: vc.view)
        XCTAssertGreaterThanOrEqual(usernameFrame.minY, portFrame.maxY - 1)
        XCTAssertGreaterThan(portFrame.width, 100)
        let regular = editor(theme: .shinphonyDark)
        hostNav(regular)
        let regularUser = try XCTUnwrap(findView(in: regular.view, identifier: "server-editor.username"))
        let regularPort = try XCTUnwrap(findView(in: regular.view, identifier: "server-editor.port"))
        let regularUserFrame = regularUser.convert(regularUser.bounds, to: regular.view)
        let regularPortFrame = regularPort.convert(regularPort.bounds, to: regular.view)
        XCTAssertGreaterThanOrEqual(regularUserFrame.minY, regularPortFrame.maxY - 1)
        XCTAssertGreaterThan(regularPortFrame.width, 100)
    }

    func testSavedPasswordPlaceholderShowsSavedState() throws {
        let vc = ServerEditorViewController(
            theme: .shinphonyDark, original: exampleProfile(), storedKeys: [],
            defaultUsername: "alex", savedPassword: "saved-secret", onSave: { _ in }, onCancel: {})
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let field = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.password") as? ShinTextField)
        XCTAssertEqual(field.textField.placeholder, "Saved. Leave empty to keep.")
        XCTAssertEqual(field.textField.text, "")
    }

    /// NR-98d: a failed save keeps the sheet and says why, in the inline error style (DESIGN.md §7).
    func testAFailedSaveShowsTheFailureInlineAndASecondSaveClearsIt() throws {
        var saves = 0
        let vc = ServerEditorViewController(
            theme: .shinphonyDark, original: exampleProfile(), storedKeys: [], defaultUsername: "alex",
            savedPassword: "", onSave: { _ in saves += 1 }, onCancel: {})
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(findView(in: vc.view, identifier: "server-editor.save-failure")?.isHidden ?? true)
        vc.showSaveFailure("Could not save the password.")
        vc.view.layoutIfNeeded()
        let failure = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.save-failure") as? ShinErrorMessage)
        XCTAssertFalse(failure.isHidden)
        XCTAssertEqual(failure.accessibilityLabel, "Could not save the password.")
        XCTAssertGreaterThan(failure.bounds.height, 0)
        let save = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertTrue(save.isEnabled)
        vc.saveForTesting()
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(saves, 1)
        XCTAssertNil(findView(in: vc.view, identifier: "server-editor.save-failure"), "a new attempt clears the old failure")
    }

    func testFocusedPasswordFieldStaysAboveKeyboard() throws {
        let vc = ServerEditorViewController(
            theme: .shinphonyDark, original: nil, storedKeys: [], defaultUsername: "",
            savedPassword: "", onSave: { _ in }, onCancel: {})
        HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        let password = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.password") as? ShinTextField)
        // Offscreen on the Catalyst host a field cannot become first
        // responder (no window/NSApplication), so focus is the
        // editingDidBegin event real focus fires, sent directly.
        _ = password.textField.becomeFirstResponder()
        vc.textFieldDidBeginEditing(password.textField)
        // Keyboard covers the bottom 336 pt of the 393x852 window.
        let keyboardFrame = CGRect(x: 0, y: 852 - 336, width: 393, height: 336)
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: keyboardFrame,
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
            ])
        vc.view.layoutIfNeeded()
        let frameInWindow = password.convert(password.bounds, to: vc.view)
        XCTAssertLessThanOrEqual(frameInWindow.maxY, 852 - 336 - 8, "password field must end at least 8 pt above the keyboard top, got maxY \(frameInWindow.maxY)")
    }

    func testEditorSheetHeaderIsAtTopOfSheet() throws {
        let vc = editor(theme: .shinphonyDark)
        let nav = hostNav(vc, size: CGSize(width: 393, height: 852))
        XCTAssertFalse(nav.isNavigationBarHidden, "the editor uses its navigation bar for Cancel/Save")
        XCTAssertFalse(nav.navigationBar.isHidden)
        let title = try XCTUnwrap(vc.navigationItem.titleView as? UILabel)
        XCTAssertEqual(title.text, "Edit Computer")
        XCTAssertGreaterThan(nav.navigationBar.frame.height, 0)
    }

    func testAddServerWithKeyboardUpRendersForReview() throws {
        for (name, theme, style) in [("nr98b-addserver-keyboard-dark", ShinTheme.shinphonyDark, HostRender.Theme.dark), ("nr98b-addserver-keyboard-light", ShinTheme.solarizedLight, HostRender.Theme.light)] {
            let vc = ServerEditorViewController(
                theme: theme, original: nil, storedKeys: [], defaultUsername: "",
                savedPassword: "", onSave: { _ in }, onCancel: {})
            HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: style)
            let password = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.password") as? ShinTextField)
            _ = password.textField.becomeFirstResponder()
            password.textField.sendActions(for: .editingDidBegin)
            NotificationCenter.default.post(
                name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
                userInfo: [
                    UIResponder.keyboardFrameEndUserInfoKey: CGRect(x: 0, y: 852 - 336, width: 393, height: 336),
                    UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                    UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
                ])
            // Draw the keyboard the sheet sits above, so the render shows the
            // form as it appears on device with the keyboard up.
            let keyboard = UIView()
            keyboard.accessibilityIdentifier = "nr98b.fake-keyboard"
            keyboard.backgroundColor = theme.raised.uiColor
            keyboard.frame = CGRect(x: 0, y: 852 - 336, width: 393, height: 336)
            vc.view.addSubview(keyboard)
            let png = try HostRender.png(of: vc, size: CGSize(width: 393, height: 852), theme: style)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: name, to: directory)
            }
        }
    }

    func testDeletePanelRevokesBeforeDeletingAndHonoursCancel() async throws {
        let confirmation = DeleteComputerConfirmation(
            server: exampleProfile(), hasDeviceKey: .yes, notificationsConfigured: false)
        var deleted = 0
        let entry = CountingRevocationEntry(hasDeviceKey: ["srv-example": .yes], outcome: .revoked)
        let vc = DeleteComputerViewController(
            theme: .shinphonyDark, confirmation: confirmation, serverID: "srv-example",
            revocation: entry, onDelete: { deleted += 1 }, onCancel: {})
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        await vc.tapRevokeForTesting()
        let recorded = await entry.revokedServerIDs
        XCTAssertEqual(recorded, ["srv-example"])
        XCTAssertEqual(deleted, 1)

        var deletedAfterCancel = 0
        let cancelEntry = CountingRevocationEntry(hasDeviceKey: ["srv-example": .yes], outcome: .cancelled)
        let vc2 = DeleteComputerViewController(
            theme: .shinphonyDark, confirmation: confirmation, serverID: "srv-example",
            revocation: cancelEntry, onDelete: { deletedAfterCancel += 1 }, onCancel: {})
        HostRender.host(vc2, size: HostRender.Device.iPhone.size, theme: .dark)
        await vc2.tapRevokeForTesting()
        XCTAssertEqual(deletedAfterCancel, 0)
    }
}
#endif
