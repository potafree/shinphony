import Foundation
#if canImport(UIKit)
import HostRender
@testable import ServerUI
import ShinConnect
import ShinDesign
import ShinKit
import ShinModels
import ShinStore
import UIKit
import XCTest

@MainActor
final class R5bServerUIKitTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            ServerDesign.glassEnvironmentOverride = ShinGlassEnvironment(
                glassAvailable: false, reduceTransparency: false, increaseContrast: false)
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated { ServerDesign.glassEnvironmentOverride = nil }
        super.tearDown()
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

    private func allViews(in root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { allViews(in: $0) }
    }

    private func profile() -> ServerProfile {
        ServerProfile(
            id: "srv-example", name: "Example", host: "192.0.2.10", port: 22,
            username: "alex", authMethod: .password, colorTag: .blue)
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .formSheet
        return nav
    }

    private func hostNav(
        _ vc: UIViewController, size: CGSize = HostRender.Device.iPhone.size,
        theme: HostRender.Theme = .dark, category: UIContentSizeCategory = .large
    ) {
        let nav = hostedNav(vc)
        _ = HostRender.host(nav, size: size, theme: theme, contentSizeCategory: category)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()
    }

    private func editor(theme: ShinTheme = .appDark) -> ServerEditorViewController {
        ServerEditorViewController(
            theme: theme,
            original: profile(),
            storedKeys: [StoredSshKey(id: "key-1", name: "laptop")],
            defaultUsername: "alex",
            savedPassword: "",
            onSave: { _ in },
            onCancel: {})
    }

    func testEditorUsesInsetGroupedFormNativeAuthSegmentedSingleNavSaveAndDestructiveLast() throws {
        var deleted = 0
        let vc = editor()
        vc.onDelete = { deleted += 1 }
        hostNav(vc)

        XCTAssertEqual(vc.tableView.style, .insetGrouped)
        XCTAssertGreaterThanOrEqual(vc.tableView.numberOfSections, 5)

        let save = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(save.title, "Save")
        XCTAssertEqual(save.style, .done)
        XCTAssertEqual(save.accessibilityIdentifier, "server-editor.save")
        let cancel = try XCTUnwrap(vc.navigationItem.leftBarButtonItem)
        XCTAssertEqual(cancel.title, "Cancel")
        XCTAssertEqual(cancel.style, .plain)
        XCTAssertEqual(cancel.accessibilityIdentifier, "server-editor.cancel")

        let segmented = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.auth-segmented") as? UISegmentedControl)
        XCTAssertEqual(segmented.numberOfSegments, 2)
        XCTAssertEqual(segmented.titleForSegment(at: 0), "Password")
        XCTAssertEqual(segmented.titleForSegment(at: 1), "SSH Key")
        XCTAssertEqual(segmented.selectedSegmentIndex, 0)
        segmented.selectedSegmentIndex = 1
        segmented.sendActions(for: .valueChanged)
        XCTAssertEqual(vc.draft.authMethod, .sshKey)

        for (id, label) in [
            ("server-editor.name", "Name"),
            ("server-editor.host", "Address"),
            ("server-editor.port", "Port"),
            ("server-editor.username", "User"),
        ] {
            let field = try XCTUnwrap(findView(in: vc.view, identifier: id) as? ShinTextField, id)
            XCTAssertEqual(field.labelView.text, label, id)
            let labelFrame = field.labelView.convert(field.labelView.bounds, to: field)
            let inputFrame = field.textField.convert(field.textField.bounds, to: field)
            XCTAssertLessThanOrEqual(labelFrame.maxY, inputFrame.minY + 0.5, "\(id) label sits above input")
        }

        let lastSection = vc.tableView.numberOfSections - 1
        vc.tableView.scrollToRow(at: IndexPath(row: 0, section: lastSection), at: .bottom, animated: false)
        vc.tableView.layoutIfNeeded()
        let remove = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.remove-computer"))
        var ancestor: UIView? = remove
        while let current = ancestor, !(current is UITableViewCell) { ancestor = current.superview }
        let removeCell = try XCTUnwrap(ancestor as? UITableViewCell)
        let removeIndex = try XCTUnwrap(vc.tableView.indexPath(for: removeCell))
        XCTAssertEqual(removeIndex.section, vc.tableView.numberOfSections - 1, "Remove Computer is its own last section")
        (remove as? UIControl)?.sendActions(for: .touchUpInside)
        XCTAssertEqual(deleted, 1)

        let prominent = allViews(in: vc.view).compactMap { $0 as? ShinGlassButton }.filter(\.prominent)
        XCTAssertTrue(prominent.isEmpty, "the nav bar Save is the only primary action")

        let add = ServerEditorViewController(
            theme: .appDark, original: nil, storedKeys: [], defaultUsername: "",
            savedPassword: "", onSave: { _ in }, onCancel: {})
        hostNav(add)
        XCTAssertNil(findView(in: add.view, identifier: "server-editor.remove-computer"))
    }

    func testEditorOnIPadIsACentredFormSheetAtMost640() throws {
        for size in [CGSize(width: 1366, height: 1024), CGSize(width: 834, height: 1194)] {
            let vc = editor(theme: .appLight)
            hostNav(vc, size: size, theme: .light)
            let table = vc.tableView
            XCTAssertLessThanOrEqual(table.frame.width, 640.5)
            XCTAssertGreaterThanOrEqual(table.frame.width, 600, "iPad uses a readable-width form, not a phone sliver")
            XCTAssertEqual(table.frame.midX, size.width / 2, accuracy: 1.5)
        }
    }

    func testFailureCardIsCentredSymbolTitle2BodyOnePrimaryOneSecondary() throws {
        let model = ConnectionFailureModel(
            failure: ConnectFailure(hop: .target, stage: .session, cause: .hostKeyChanged))
        let vc = ConnectionFailureViewController(theme: .appDark, model: model)
        hostNav(vc, theme: .dark)
        let symbol = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.symbol") as? UIImageView)
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.title") as? UILabel)
        XCTAssertEqual(title.font.pointSize, ShinTypography.font(for: .title2, category: .large).pointSize, accuracy: 0.5)
        XCTAssertEqual(symbol.convert(symbol.bounds, to: vc.view).midX, vc.view.bounds.midX, accuracy: 2)
        XCTAssertEqual(title.textAlignment, .center)
        let primaries = allViews(in: vc.view).compactMap { $0 as? ShinGlassButton }.filter(\.prominent)
        let secondaries = allViews(in: vc.view).compactMap { $0 as? ShinGlassButton }.filter { !$0.prominent }
        XCTAssertEqual(primaries.count, 1)
        XCTAssertEqual(secondaries.count, 1)
        XCTAssertNotNil(findView(in: vc.view, identifier: "failure-page.primary"))
        XCTAssertNotNil(findView(in: vc.view, identifier: "failure-page.close"))
        XCTAssertNotNil(findView(in: vc.view, identifier: "failure-page.diagnostics"))

    }

    func testDeleteComputerIsARecoveryCardWithOnePrimaryAndSecondary() throws {
        let vc = DeleteComputerViewController(
            theme: .appDark,
            confirmation: DeleteComputerConfirmation(
                server: profile(), hasDeviceKey: .yes, notificationsConfigured: true),
            serverID: "srv-example", revocation: StubRevocation(), onDelete: {}, onCancel: {})
        hostNav(vc, theme: .dark)
        let symbol = try XCTUnwrap(findView(in: vc.view, identifier: "delete.symbol") as? UIImageView)
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "delete.title") as? UILabel)
        XCTAssertEqual(title.font.pointSize, ShinTypography.font(for: .title2, category: .large).pointSize, accuracy: 0.5)
        XCTAssertEqual(symbol.convert(symbol.bounds, to: vc.view).midX, vc.view.bounds.midX, accuracy: 2)
        let confirm = try XCTUnwrap(findView(in: vc.view, identifier: "delete.confirm"))
        let cancel = try XCTUnwrap(findView(in: vc.view, identifier: "delete.cancel") as? ShinGlassButton)
        XCTAssertGreaterThanOrEqual(confirm.bounds.height, 44)
        XCTAssertFalse(cancel.prominent)
        XCTAssertNotNil(findView(in: vc.view, identifier: "delete.revoke"))
    }

    func testHostKeysAndTrustPagesUseInsetGroupedWithMonoMetaValues() throws {
        let detail = DeviceKeyDetail(
            id: "device-key-1", name: "iPhone key", typeLabel: "Device key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAA", installedOn: ["Studio"],
            isFaceIdProtected: true, alwaysAsk: true, privateKeyAvailable: true)
        let keyDetail = DeviceKeyDetailViewController(
            theme: .appDark, detail: detail, gate: CountingDeviceKeyGate(), onImportAgain: {})
        hostNav(keyDetail, theme: .dark)
        XCTAssertEqual(keyDetail.tableView.style, .insetGrouped)
        let keyFingerprint = try XCTUnwrap(findView(in: keyDetail.view, identifier: "device-key-detail.fingerprint") as? UILabel)
        XCTAssertEqual(keyFingerprint.font.fontName, ShinTypography.font(for: .monoMeta).fontName)

        let question = HostKeyQuestion(
            host: "192.0.2.10", port: 2222, hop: .target, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", change: .firstSeen)
        let trust = HostKeyConfirmationViewController(
            theme: .appDark,
            model: HostKeyConfirmationModel(question: question, note: .none),
            onTrust: {}, onReject: {})
        hostNav(trust, theme: .dark)
        XCTAssertEqual(trust.tableView.style, .insetGrouped)
        let trustFingerprint = try XCTUnwrap(findView(in: trust.view, identifier: "trust-page.fingerprint") as? UILabel)
        XCTAssertEqual(trustFingerprint.font.fontName, ShinTypography.font(for: .monoMeta).fontName)
        let trustPrimary = try XCTUnwrap(findView(in: trust.view, identifier: "trust-page.trust") as? ShinGlassButton)
        XCTAssertTrue(trustPrimary.prominent)
        let trustSecondary = try XCTUnwrap(findView(in: trust.view, identifier: "trust-page.reject") as? ShinGlassButton)
        XCTAssertFalse(trustSecondary.prominent)

        let entries = [
            KnownHostEntry(
                host: "a.example", port: 22, keyType: "ssh-ed25519",
                fingerprint: "SHA256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", trustedAt: "2026-12-11"),
        ]
        let known = KnownHostsViewController(theme: .appDark, model: KnownHostsListModel(entries: entries))
        hostNav(known, theme: .dark)
        XCTAssertEqual(known.tableView.style, .insetGrouped)
        let knownFingerprint = try XCTUnwrap(findView(in: known.view, identifier: "known-hosts.row-0.fingerprint") as? UILabel)
        XCTAssertEqual(knownFingerprint.font.fontName, ShinTypography.font(for: .monoMeta).fontName)

        let imported = ImportedKey(
            text: KeyImportFixtures.ed25519OpenSSH, passphrase: nil, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAA")
        let publicKey = PublicKeyViewController(
            theme: .appDark, details: PublicKeyDetails(imported: imported), onDone: {})
        hostNav(publicKey, theme: .dark)
        XCTAssertEqual(publicKey.tableView.style, .insetGrouped)
        let publicFingerprint = try XCTUnwrap(findView(in: publicKey.view, identifier: "public-key-page.fingerprint") as? UILabel)
        XCTAssertEqual(publicFingerprint.font.fontName, ShinTypography.font(for: .monoMeta).fontName)

        let password = PasswordEntryViewController(
            theme: .appDark, model: PasswordEntryModel(protectOnly: false),
            targetLabel: "192.0.2.10:22", onSubmit: { _, _ in }, onCancel: {})
        hostNav(password, theme: .dark)
        XCTAssertEqual(password.tableView.style, .insetGrouped)
        XCTAssertEqual(allViews(in: password.view).compactMap { $0 as? ShinGlassButton }.filter(\.prominent).count, 1)

        let keyboard = KeyboardInteractiveViewController(
            theme: .appDark, targetLabel: "192.0.2.10:22",
            drafts: KeyboardInteractiveDrafts.make([(text: "Password: ", echo: false)]),
            onSubmit: { _ in }, onCancel: {})
        hostNav(keyboard, theme: .dark)
        XCTAssertEqual(keyboard.tableView.style, .insetGrouped)
        XCTAssertEqual(allViews(in: keyboard.view).compactMap { $0 as? ShinGlassButton }.filter(\.prominent).count, 1)

        let setup = HostKeySetupViewController(
            theme: .appDark,
            snapshot: {
                HostKeySetupSnapshot(
                    id: "studio", name: "Studio Mac mini", loginMethod: .password,
                    usesDeviceKey: false, supported: true, biometricName: "Face ID",
                    deviceKeyName: "iPhone key", routes: [])
            },
            onEnroll: {}, onConnectionSettings: {})
        hostNav(setup, theme: .dark)
        XCTAssertEqual(setup.tableView.style, .insetGrouped)
    }

    func testJumpHostEditorIsAGroupedCentredFormWithSingleNavSave() throws {
        let vc = JumpHostEditorViewController(
            theme: .appDark,
            draft: JumpHostDraft(jump: SshJumpHost(name: "Bastion", host: "192.0.2.1", username: "alex")),
            onSave: { _ in })
        hostNav(vc, size: CGSize(width: 1366, height: 1024), theme: .dark)
        XCTAssertEqual(vc.tableView.style, .insetGrouped)
        XCTAssertLessThanOrEqual(vc.tableView.frame.width, 640.5)
        XCTAssertEqual(vc.tableView.frame.midX, 683, accuracy: 1.5)
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.title, "Save")
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.style, .done)
        XCTAssertTrue(allViews(in: vc.view).compactMap { $0 as? ShinGlassButton }.filter(\.prominent).isEmpty)
    }

    func testR5bServerRendersMatrix() throws {
        var written = 0
        let devices: [(String, CGSize)] = [
            ("iphone", HostRender.Device.iPhone.size),
            ("ipad-landscape", CGSize(width: 1366, height: 1024)),
            ("ipad-portrait", CGSize(width: 834, height: 1194)),
        ]
        let styles: [(String, ShinTheme, HostRender.Theme)] = [
            ("appLight", .appLight, .light),
            ("appDark", .appDark, .dark),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraExtraExtraLarge),
        ]
        let question = HostKeyQuestion(
            host: "192.0.2.10", port: 2222, hop: .target, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", change: .firstSeen)
        let detail = DeviceKeyDetail(
            id: "device-key-1", name: "iPhone key", typeLabel: "Device key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAA", installedOn: ["Studio"],
            isFaceIdProtected: true, alwaysAsk: true, privateKeyAvailable: true)
        let entries = [
            KnownHostEntry(
                host: "studio.example", port: 22, keyType: "ssh-ed25519",
                fingerprint: "SHA256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", trustedAt: "2026-12-11"),
        ]
        let failure = ConnectionFailureModel(
            failure: ConnectFailure(hop: .target, stage: .session, cause: .hostKeyChanged))

        func render(
            _ name: String, themeStyle: (String, ShinTheme, HostRender.Theme),
            category: (String, UIContentSizeCategory), device: (String, CGSize),
            make: (ShinTheme, HostRender.Theme) -> UIViewController
        ) throws {
            let (styleName, theme, hostTheme) = themeStyle
            let (categoryName, contentCategory) = category
            let (deviceName, size) = device
            let vc = make(theme, hostTheme)
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: size, theme: hostTheme, contentSizeCategory: contentCategory)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            let png = try HostRender.png(of: nav, size: size, theme: hostTheme, contentSizeCategory: contentCategory)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "r5b-\(name)-\(deviceName)-\(styleName)-\(categoryName)", to: directory)
                written += 1
            }
        }

        for device in devices {
            for style in styles {
                for category in categories {
                    try render("editor", themeStyle: style, category: category, device: device) { theme, _ in
                        ServerEditorViewController(
                            theme: theme, original: self.profile(),
                            storedKeys: [StoredSshKey(id: "key-1", name: "laptop")],
                            defaultUsername: "alex", savedPassword: "", onSave: { _ in }, onCancel: {})
                    }
                    try render("failure", themeStyle: style, category: category, device: device) { theme, _ in
                        ConnectionFailureViewController(theme: theme, model: failure)
                    }
                    try render("delete", themeStyle: style, category: category, device: device) { theme, _ in
                        DeleteComputerViewController(
                            theme: theme,
                            confirmation: DeleteComputerConfirmation(
                                server: self.profile(), hasDeviceKey: .yes, notificationsConfigured: true),
                            serverID: "srv-example", revocation: nil, onDelete: {}, onCancel: {})
                    }
                    try render("host-key", themeStyle: style, category: category, device: device) { theme, _ in
                        HostKeyConfirmationViewController(
                            theme: theme,
                            model: HostKeyConfirmationModel(question: question, note: .none),
                            onTrust: {}, onReject: {})
                    }
                    try render("device-key", themeStyle: style, category: category, device: device) { theme, _ in
                        DeviceKeyDetailViewController(
                            theme: theme, detail: detail, gate: CountingDeviceKeyGate(), onImportAgain: {})
                    }
                    try render("known-hosts", themeStyle: style, category: category, device: device) { theme, _ in
                        KnownHostsViewController(theme: theme, model: KnownHostsListModel(entries: entries))
                    }
                    try render("password", themeStyle: style, category: category, device: device) { theme, _ in
                        PasswordEntryViewController(
                            theme: theme, model: PasswordEntryModel(protectOnly: false),
                            targetLabel: "alex@192.0.2.10", onSubmit: { _, _ in }, onCancel: {})
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil {
            XCTAssertEqual(written, 7 * 3 * 2 * 2)
        }
    }

    private func ancestorCell(of view: UIView) -> UITableViewCell? {
        var current: UIView? = view
        while let candidate = current {
            if let cell = candidate as? UITableViewCell { return cell }
            current = candidate.superview
        }
        return nil
    }

    private func visibleLabels(text: String, in root: UIView) -> [UILabel] {
        func walk(_ view: UIView) -> [UILabel] {
            var found: [UILabel] = []
            if let label = view as? UILabel, !label.isHidden, label.text == text { found.append(label) }
            for sub in view.subviews { found += walk(sub) }
            return found
        }
        return walk(root).filter { !$0.isHidden && $0.attributedText?.string != nil || $0.text == text }
            .filter { label in
                var current: UIView? = label
                while let view = current {
                    if view.isHidden { return false }
                    current = view.superview
                }
                return true
            }
    }

    func testThreeRowGroupedSectionUsesSystemGroupedBackgroundCornersAndHeaderIsNotACell() throws {
        let detail = DeviceKeyDetail(
            id: "device-key-1", name: "iPhone key", typeLabel: "Device key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAA", installedOn: ["Studio"],
            isFaceIdProtected: true, alwaysAsk: true, privateKeyAvailable: true)
        let vc = DeviceKeyDetailViewController(
            theme: .appLight, detail: detail, gate: CountingDeviceKeyGate(), onImportAgain: {})
        hostNav(vc, theme: .light)
        let keySection = 0
        XCTAssertEqual(vc.tableView(vc.tableView, numberOfRowsInSection: keySection), 3)
        var cells: [UITableViewCell] = []
        for row in 0..<3 {
            let cell = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: row, section: keySection)), "row \(row)")
            XCTAssertNotNil(cell.backgroundConfiguration, "grouped cell uses UIBackgroundConfiguration")
            cells.append(cell)
        }
        XCTAssertEqual(cells[0].layer.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner], "first cell rounds top corners")
        XCTAssertEqual(cells[1].layer.maskedCorners, [], "middle cell has no corner rounding")
        XCTAssertEqual(cells[2].layer.maskedCorners, [.layerMinXMaxYCorner, .layerMaxXMaxYCorner], "last cell rounds bottom corners")
        let header = try XCTUnwrap(vc.tableView.headerView(forSection: keySection), "section header view")
        let headerLabel = try XCTUnwrap(findView(in: header, identifier: "device-key-detail.section-header") as? UILabel)
        XCTAssertEqual(headerLabel.text, "Key")
        let headerInView = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.section-header"))
        XCTAssertNil(ancestorCell(of: headerInView), "section header is not inside a cell")
    }

    func testHostKeyConfirmationBottomBarIsFullWidthEqualHeightAndStacksAtAX() throws {
        let question = HostKeyQuestion(
            host: "192.0.2.10", port: 2222, hop: .target, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", change: .firstSeen)
        let make: (ShinTheme) -> HostKeyConfirmationViewController = { theme in
            HostKeyConfirmationViewController(
                theme: theme,
                model: HostKeyConfirmationModel(question: question, note: .none),
                onTrust: {}, onReject: {})
        }
        let ipad = make(.appLight)
        hostNav(ipad, size: CGSize(width: 1366, height: 1024), theme: .light)
        let reject = try XCTUnwrap(findView(in: ipad.view, identifier: "trust-page.reject") as? ShinGlassButton)
        let trust = try XCTUnwrap(findView(in: ipad.view, identifier: "trust-page.trust") as? ShinGlassButton)
        XCTAssertEqual(trust.rendering, .opaqueFilled)
        XCTAssertEqual(trust.configuration?.baseForegroundColor, ShinTheme.appLight.onAccent.uiColor)
        XCTAssertEqual(trust.configuration?.background.backgroundColor, ShinTheme.appLight.accent.uiColor)
        XCTAssertEqual(reject.rendering, .opaqueSurface)
        let rf = reject.convert(reject.bounds, to: ipad.view)
        let tf = trust.convert(trust.bounds, to: ipad.view)
        XCTAssertGreaterThanOrEqual(max(rf.maxX, tf.maxX) - min(rf.minX, tf.minX), 600, "iPad bottom bar uses readable width")
        XCTAssertLessThanOrEqual(max(rf.maxX, tf.maxX) - min(rf.minX, tf.minX), 640.5)
        XCTAssertEqual(rf.height, tf.height, accuracy: 1)
        XCTAssertLessThanOrEqual(rf.maxX, tf.minX + 1, "Reject left of Trust at default size")

        let phone = make(.appDark)
        hostNav(phone, size: CGSize(width: 393, height: 852), theme: .dark, category: .accessibilityExtraExtraExtraLarge)
        let axReject = try XCTUnwrap(findView(in: phone.view, identifier: "trust-page.reject") as? ShinGlassButton)
        let axTrust = try XCTUnwrap(findView(in: phone.view, identifier: "trust-page.trust") as? ShinGlassButton)
        let arf = axReject.convert(axReject.bounds, to: phone.view)
        let atf = axTrust.convert(axTrust.bounds, to: phone.view)
        XCTAssertLessThanOrEqual(arf.maxY, atf.minY + 1, "Trust stacks below Reject at AX")
        XCTAssertGreaterThanOrEqual(arf.width, 300, "stacked buttons use full readable width")
        XCTAssertEqual(arf.width, atf.width, accuracy: 1)
        XCTAssertEqual(arf.height, atf.height, accuracy: 1)
    }

    func testHostKeyConfirmationShowsPresentedNowOnce() throws {
        let question = HostKeyQuestion(
            host: "192.0.2.10", port: 2222, hop: .target, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", change: .firstSeen)
        let vc = HostKeyConfirmationViewController(
            theme: .appDark,
            model: HostKeyConfirmationModel(question: question, note: .none),
            onTrust: {}, onReject: {})
        hostNav(vc, theme: .dark)
        XCTAssertEqual(visibleLabels(text: "Presented now", in: vc.view).count, 1)
    }

    func testEditorColourChipsHaveOwnSectionHeader() throws {
        let vc = editor(theme: .appLight)
        hostNav(vc, theme: .light)
        let colorSection = try XCTUnwrap((0..<vc.tableView.numberOfSections).first { section in
            let header = vc.tableView.headerView(forSection: section)
            return findViews(in: header ?? UIView(), identifier: "server-editor.section-header").contains { ($0 as? UILabel)?.text == "Colour" }
        } ?? vc.tableView.numberOfSections - 1)
        vc.tableView.scrollToRow(at: IndexPath(row: 0, section: colorSection), at: .middle, animated: false)
        vc.tableView.layoutIfNeeded()
        let chip = try XCTUnwrap(findView(in: vc.view, identifier: "server-editor.color"))
        let cell = try XCTUnwrap(ancestorCell(of: chip))
        let indexPath = try XCTUnwrap(vc.tableView.indexPath(for: cell))
        let header = try XCTUnwrap(vc.tableView.headerView(forSection: indexPath.section))
        let headers = findViews(in: header, identifier: "server-editor.section-header").compactMap { $0 as? UILabel }
        XCTAssertEqual(headers.map(\.text), ["Colour"])
    }

    func testFailureMetricRowsStackAtAccessibilitySizes() throws {
        let model = ConnectionFailureModel(
            failure: ConnectFailure(hop: .target, stage: .session, cause: .hostKeyChanged))
        let axVC = ConnectionFailureViewController(theme: .appDark, model: model)
        hostNav(axVC, size: CGSize(width: 393, height: 852), theme: .dark, category: .accessibilityExtraExtraExtraLarge)
        let axHop = try XCTUnwrap(findView(in: axVC.view, identifier: "failure-page.hop"))
        let axStack = try XCTUnwrap(axHop.superview as? UIStackView)
        XCTAssertEqual(axStack.axis, .vertical)

        let regular = ConnectionFailureViewController(theme: .appLight, model: model)
        hostNav(regular, theme: .light)
        let hop = try XCTUnwrap(findView(in: regular.view, identifier: "failure-page.hop"))
        let stack = try XCTUnwrap(hop.superview as? UIStackView)
        XCTAssertEqual(stack.axis, .horizontal)
    }

}
#endif
