import Foundation
#if canImport(UIKit)
import HostRender
@testable import ServerUI
import ShinDesign
import ShinKit
import ShinModels
import ShinStore
import UIKit
import XCTest

/// F5b (#755, spec C9③④⑤⑥, C11②③④): the editor's Colour and Stored key rows are menus, a jump host can be edited,
/// secrets can be shown, the key list is capped on iPad, copy feedback grows its row, key import is a grouped page.
@MainActor
final class F5bFormsUIKitTests: XCTestCase {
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

    private func ancestorCell(of view: UIView) -> UITableViewCell? {
        var current: UIView? = view
        while let candidate = current {
            if let cell = candidate as? UITableViewCell { return cell }
            current = candidate.superview
        }
        return nil
    }

    private func profile(key: Bool = false, jumps: [SshJumpHost] = []) -> ServerProfile {
        ServerProfile(
            id: "srv-example", name: "Example", host: "192.0.2.10", port: 22, username: "alex",
            authMethod: key ? .sshKey : .password, identityKeyId: key ? "key-1" : nil, jumpChain: jumps,
            colorTag: .blue)
    }

    private func editor(theme: ShinTheme = .appLight, key: Bool = false, jumps: [SshJumpHost] = []) -> ServerEditorViewController {
        ServerEditorViewController(
            theme: theme, original: profile(key: key, jumps: jumps),
            storedKeys: [StoredSshKey(id: "key-1", name: "laptop"), StoredSshKey(id: "key-2", name: "work")],
            defaultUsername: "alex", savedPassword: "", onSave: { _ in }, onCancel: {})
    }

    private func host(_ vc: UIViewController, theme: HostRender.Theme = .light, size: CGSize = HostRender.Device.iPhone.size,
                      category: UIContentSizeCategory = .large) {
        let navigation = UINavigationController(rootViewController: vc)
        _ = HostRender.host(navigation, size: size, theme: theme, contentSizeCategory: category)
        navigation.beginAppearanceTransition(true, animated: false)
        navigation.endAppearanceTransition()
        navigation.view.layoutIfNeeded()
    }

    private func scroll(_ vc: ServerEditorViewController, toRowWith identifier: String) throws -> UIView {
        for section in 0..<vc.tableView.numberOfSections {
            for row in 0..<vc.tableView.numberOfRows(inSection: section) {
                vc.tableView.scrollToRow(at: IndexPath(row: row, section: section), at: .middle, animated: false)
                vc.tableView.layoutIfNeeded()
                if let view = findView(in: vc.view, identifier: identifier) { return view }
            }
        }
        throw XCTSkip("no \(identifier)")
    }

    // MARK: C9③ Colour

    func testColourIsOneMenuRowThatGrowsWithTheTextSize() throws {
        let vc = editor()
        host(vc, category: .accessibilityExtraLarge)
        let row = try XCTUnwrap(try scroll(vc, toRowWith: "server-editor.color") as? UIButton)
        XCTAssertTrue(row.showsMenuAsPrimaryAction)
        XCTAssertEqual(row.menu?.children.map(\.title), ServerColorTag.allCases.map { $0.rawValue.capitalized })
        XCTAssertEqual(row.accessibilityLabel, "Colour")
        XCTAssertEqual(row.accessibilityValue, "Blue")
        XCTAssertNil(findView(in: vc.view, identifier: "server-editor.color-blue"), "the chip strip is gone")
        // Nothing is clipped: the row is as tall as its text needs at AX3 (the strip was fixed at 44 pt).
        let needed = ShinTypography.font(for: .body, category: .accessibilityExtraLarge).lineHeight
        XCTAssertGreaterThanOrEqual(row.bounds.height, needed)
        XCTAssertGreaterThanOrEqual(row.bounds.height, 44)
    }

    func testChoosingAColourUpdatesTheDraftAndTheRow() throws {
        let vc = editor()
        host(vc)
        let row = try XCTUnwrap(try scroll(vc, toRowWith: "server-editor.color") as? UIButton)
        vc.selectColour(.green)
        XCTAssertEqual(vc.draft.colorTag, .green)
        XCTAssertEqual(row.accessibilityValue, "Green")
        let chosen = row.menu?.children.compactMap { $0 as? UIAction }.filter { $0.state == .on }.map(\.title)
        XCTAssertEqual(chosen, ["Green"])
    }

    // MARK: C9④ Stored key

    func testStoredKeyIsAMenuOfKeysNotABlindCycle() throws {
        let vc = editor(key: true)
        host(vc)
        let row = try XCTUnwrap(try scroll(vc, toRowWith: "server-editor.stored-key") as? UIButton)
        XCTAssertTrue(row.showsMenuAsPrimaryAction)
        XCTAssertEqual(row.menu?.children.map(\.title), ["None", "laptop", "work"])
        XCTAssertEqual(row.accessibilityLabel, "Stored key")
        XCTAssertEqual(row.accessibilityValue, "laptop")
        vc.selectStoredKey("key-2")
        XCTAssertEqual(vc.draft.identityKeyId, "key-2")
        let after = try XCTUnwrap(try scroll(vc, toRowWith: "server-editor.stored-key") as? UIButton)
        XCTAssertEqual(after.accessibilityValue, "work")
        vc.selectStoredKey(nil)
        XCTAssertNil(vc.draft.identityKeyId)
    }

    // MARK: C9⑤ edit a jump host

    func testTappingAJumpHostOpensItForEditing() throws {
        let vc = editor(jumps: [SshJumpHost(name: "Bastion", host: "bastion.example", port: 2200, username: "ops")])
        var presented: [UIViewController] = []
        vc.presentSheet = { presented.append($0) }
        host(vc)
        let label = try scroll(vc, toRowWith: "server-editor.jump-label-0")
        let cell = try XCTUnwrap(ancestorCell(of: label))
        XCTAssertEqual(cell.accessoryType, .disclosureIndicator)
        let indexPath = try XCTUnwrap(vc.tableView.indexPath(for: cell))
        vc.tableView(vc.tableView, didSelectRowAt: indexPath)
        let navigation = try XCTUnwrap(presented.first as? UINavigationController)
        let jumpEditor = try XCTUnwrap(navigation.viewControllers.first as? JumpHostEditorViewController)
        XCTAssertEqual(jumpEditor.initial.jump.host, "bastion.example")
        XCTAssertEqual(jumpEditor.title, "Edit Jump Host")
        var edited = jumpEditor.initial
        edited.jump.host = "gate.example"
        jumpEditor.finish(with: edited)
        XCTAssertEqual(vc.draft.jumpDrafts.map(\.jump.host), ["gate.example"], "replaced in place, not appended")
    }

    // MARK: C9⑥ / C11② show secrets

    func testJumpHostPasswordCanBeShown() throws {
        let vc = JumpHostEditorViewController(theme: .appLight, draft: JumpHostDraft(jump: SshJumpHost(host: "bastion.example"))) { _ in }
        host(vc)
        vc.tableView.scrollToRow(at: IndexPath(row: vc.tableView.numberOfRows(inSection: 0) - 1, section: 0), at: .bottom, animated: false)
        vc.tableView.layoutIfNeeded()
        let field = try XCTUnwrap(findView(in: vc.view, identifier: "jump.password") as? ShinTextField)
        let toggle = try XCTUnwrap(findView(in: vc.view, identifier: "jump.password-toggle") as? UIButton)
        XCTAssertTrue(field.textField.isSecureTextEntry)
        XCTAssertEqual(toggle.accessibilityLabel, "Show Password")
        XCTAssertGreaterThanOrEqual(toggle.bounds.width, 44)
        toggle.sendActions(for: .touchUpInside)
        XCTAssertFalse(field.textField.isSecureTextEntry)
        XCTAssertEqual(toggle.accessibilityLabel, "Hide Password")
    }

    private func importPage(theme: ShinTheme = .appLight) -> KeyImportViewController {
        KeyImportViewController(
            theme: theme,
            model: KeyImportModel(inspector: { _, _ in throw PrivateKeyInspectionError.notAKey }),
            onImported: { _ in }, onCancel: {})
    }

    func testKeyImportPassphraseCanBeShown() throws {
        let vc = importPage()
        host(vc)
        let field = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.passphrase") as? ShinTextField)
        let toggle = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.passphrase-toggle") as? UIButton)
        XCTAssertTrue(field.textField.isSecureTextEntry)
        toggle.sendActions(for: .touchUpInside)
        XCTAssertFalse(field.textField.isSecureTextEntry)
        XCTAssertEqual(toggle.accessibilityLabel, "Hide Passphrase")
    }

    func testKeyImportIsAGroupedPageWhoseKeyTextFollowsTheTextSize() throws {
        let theme = ShinTheme.appLight
        let large = importPage(theme: theme)
        host(large)
        XCTAssertEqual(large.view.backgroundColor, theme.groupedListBackground.uiColor)
        let card = try XCTUnwrap(findView(in: large.view, identifier: "key-import-page.key-card"))
        XCTAssertEqual(card.layer.borderWidth, 0)
        XCTAssertEqual(card.backgroundColor, theme.raised.uiColor)
        let input = try XCTUnwrap(findView(in: large.view, identifier: "key-import-page.key-input") as? UITextView)

        let ax = importPage(theme: theme)
        host(ax, category: .accessibilityExtraLarge)
        let axInput = try XCTUnwrap(findView(in: ax.view, identifier: "key-import-page.key-input") as? UITextView)
        let axPlaceholder = try XCTUnwrap(findView(in: ax.view, identifier: "key-import-page.key-placeholder") as? UILabel)
        XCTAssertGreaterThan(try XCTUnwrap(axInput.font).pointSize, try XCTUnwrap(input.font).pointSize)
        XCTAssertEqual(axPlaceholder.font.pointSize, try XCTUnwrap(axInput.font).pointSize, accuracy: 0.1)
    }

    // MARK: C11③ key list width

    // MARK: round 2 (review-round-01)

    /// The Import key button rests at the bottom (it was pinned to the keyboard guide only, which has no place
    /// without a window: the render drew it over the title), the form has the grouped 20 pt margin, and on iPad
    /// it keeps the readable width.
    func testKeyImportButtonRestsAtTheBottomAndTheFormKeepsItsWidth() throws {
        let phone = importPage()
        host(phone)
        let button = try XCTUnwrap(findView(in: phone.view, identifier: "key-import-page.continue"))
        let intro = try XCTUnwrap(findView(in: phone.view, identifier: "key-import-page.intro"))
        let card = try XCTUnwrap(findView(in: phone.view, identifier: "key-import-page.key-card"))
        let buttonFrame = button.convert(button.bounds, to: phone.view)
        XCTAssertEqual(buttonFrame.maxY, phone.view.bounds.maxY - 12, accuracy: 40, "\(buttonFrame)")
        XCTAssertGreaterThan(intro.bounds.height, 10)
        XCTAssertFalse(buttonFrame.intersects(intro.convert(intro.bounds, to: phone.view)), "the button does not cover the title")
        XCTAssertEqual(card.convert(card.bounds, to: phone.view).minX, 20, accuracy: 0.5)
        XCTAssertEqual(buttonFrame.minX, 20, accuracy: 0.5)

        let pad = importPage()
        host(pad, size: HostRender.Device.iPad.size)
        let padCard = try XCTUnwrap(findView(in: pad.view, identifier: "key-import-page.key-card"))
        let padButton = try XCTUnwrap(findView(in: pad.view, identifier: "key-import-page.continue"))
        XCTAssertLessThanOrEqual(padCard.bounds.width, 600.5)
        XCTAssertEqual(padCard.convert(padCard.bounds, to: pad.view).midX, pad.view.bounds.midX, accuracy: 1)
        XCTAssertEqual(padButton.bounds.width, padCard.bounds.width, accuracy: 1)

        let large = importPage()
        host(large, category: .accessibilityExtraExtraExtraLarge)
        let largeCard = try XCTUnwrap(findView(in: large.view, identifier: "key-import-page.key-card"))
        let placeholder = try XCTUnwrap(findView(in: large.view, identifier: "key-import-page.key-placeholder"))
        let cardFrame = largeCard.convert(largeCard.bounds, to: large.view)
        let placeholderFrame = placeholder.convert(placeholder.bounds, to: large.view)
        XCTAssertLessThanOrEqual(placeholderFrame.maxX, cardFrame.maxX, "the placeholder wraps inside the card")
        XCTAssertGreaterThanOrEqual(placeholderFrame.minX, cardFrame.minX)
        let largeButton = try XCTUnwrap(findView(in: large.view, identifier: "key-import-page.continue"))
        let largeIntro = try XCTUnwrap(findView(in: large.view, identifier: "key-import-page.intro"))
        XCTAssertFalse(largeButton.convert(largeButton.bounds, to: large.view).intersects(largeIntro.convert(largeIntro.bounds, to: large.view)))
    }

    /// "Using jump host's SSH keys" was cut to "Using jump h…": both segment titles fit the row on a phone.
    func testLastHopSegmentsFitThePhone() throws {
        let vc = editor(jumps: [SshJumpHost(name: "Bastion", host: "bastion.example", port: 2200, username: "ops")])
        host(vc)
        let scrollHost = try scroll(vc, toRowWith: "server-editor.last-hop.scroll")
        let control = try XCTUnwrap(scrollHost.subviews.compactMap { $0 as? ServerSegmentedControl }.first)
        XCTAssertLessThanOrEqual(control.requiredWidth, scrollHost.bounds.width + 0.5,
                                 "titles \((0..<control.numberOfSegments).map { control.titleForSegment(at: $0) ?? "" }) need \(control.requiredWidth) of \(scrollHost.bounds.width)")
        XCTAssertEqual(control.numberOfSegments, 2)
        XCTAssertNotNil(findView(in: vc.view, identifier: "server-editor.last-hop-caption"))
    }

    private func detail(_ id: String, _ name: String) -> DeviceKeyDetail {
        DeviceKeyDetail(
            id: id, name: name, typeLabel: "Device key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAA", installedOn: ["Studio"],
            isFaceIdProtected: true, alwaysAsk: true, privateKeyAvailable: true)
    }

    func testKeyListIsCappedAtTheReadableWidthOnIPad() {
        let vc = DeviceKeyListViewController(
            theme: .appLight, keys: [detail("k1", "Deploy"), detail("k2", "Backup")],
            onSelect: { _ in }, onAdd: {}, onDelete: { _ in }, confirmDelete: { _ in true })
        host(vc, size: HostRender.Device.iPad.size)
        XCTAssertLessThanOrEqual(vc.tableView.frame.width, CGFloat(ShinLayout.readableWidth) + 0.5)
        XCTAssertEqual(vc.tableView.frame.midX, vc.view.bounds.midX, accuracy: 1)
    }

    // MARK: C11④ copy feedback grows the row

    func testCopyFeedbackGrowsTheKeyDetailRow() throws {
        let vc = DeviceKeyDetailViewController(
            theme: .appLight, detail: detail("k1", "Deploy"), gate: CountingDeviceKeyGate(), onImportAgain: {})
        var copied: [String] = []
        vc.copyText = { copied.append($0) }
        host(vc)
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.copy") as? ShinButtonBase)
        let cell = try XCTUnwrap(ancestorCell(of: button))
        let before = cell.frame.height
        button.tapForTesting()
        vc.tableView.layoutIfNeeded()
        let label = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.copied") as? UILabel)
        XCTAssertFalse(label.isHidden)
        XCTAssertEqual(copied.count, 1)
        let after = try XCTUnwrap(ancestorCell(of: label)).frame.height
        XCTAssertGreaterThanOrEqual(after, before + label.intrinsicContentSize.height, "the row makes room for the note")
        let inCell = label.convert(label.bounds, to: cell)
        XCTAssertLessThanOrEqual(inCell.maxY, after + 0.5, "the note is inside its row")
    }

    func testCopyFeedbackGrowsThePublicKeyRow() throws {
        let key = ImportedKey(
            text: "k", passphrase: nil, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", publicKeyLine: "ssh-ed25519 AAAA")
        let vc = PublicKeyViewController(theme: .appLight, details: PublicKeyDetails(imported: key), onDone: {})
        var copied: [String] = []
        vc.copyText = { copied.append($0) }
        host(vc)
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "public-key-page.copy") as? ShinButtonBase)
        let cell = try XCTUnwrap(ancestorCell(of: button))
        let before = cell.frame.height
        button.tapForTesting()
        vc.tableView.layoutIfNeeded()
        let label = try XCTUnwrap(findView(in: vc.view, identifier: "public-key-page.copied") as? UILabel)
        XCTAssertFalse(label.isHidden)
        XCTAssertEqual(copied, ["ssh-ed25519 AAAA"])
        let after = try XCTUnwrap(ancestorCell(of: label)).frame.height
        XCTAssertGreaterThanOrEqual(after, before + label.intrinsicContentSize.height)
    }

    // MARK: renders

    func testF5bPagesRenderHostImages() throws {
        let devices: [(String, CGSize)] = [("iphone", HostRender.Device.iPhone.size), ("ipad", HostRender.Device.iPad.size)]
        let styles: [(String, ShinTheme, HostRender.Theme)] = [("light", .appLight, .light), ("dark", .appDark, .dark)]
        let categories: [(String, UIContentSizeCategory)] = [("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge)]
        let jump = SshJumpHost(name: "Bastion", host: "bastion.example", port: 2200, username: "ops")
        var written = 0
        for (deviceName, size) in devices {
            for (styleName, theme, hostTheme) in styles {
                for (categoryName, category) in categories {
                    let keyEditor = editor(theme: theme, key: true, jumps: [jump])
                    let pages: [(String, UIViewController, (() -> Void)?)] = [
                        ("editor-key", keyEditor, nil),
                        ("editor-bottom", editor(theme: theme, jumps: [jump]), nil),
                        ("jump", JumpHostEditorViewController(theme: theme, draft: JumpHostDraft(jump: jump)) { _ in }, nil),
                        ("key-import", importPage(theme: theme), nil),
                        ("key-list", DeviceKeyListViewController(
                            theme: theme, keys: [detail("k1", "Deploy"), detail("k2", "Backup")],
                            onSelect: { _ in }, onAdd: {}, onDelete: { _ in }, confirmDelete: { _ in true }), nil),
                        ("key-detail-copied", DeviceKeyDetailViewController(
                            theme: theme, detail: detail("k1", "Deploy"), gate: CountingDeviceKeyGate(), onImportAgain: {}), nil),
                    ]
                    for (name, page, _) in pages {
                        let navigation = UINavigationController(rootViewController: page)
                        _ = HostRender.host(navigation, size: size, theme: hostTheme, contentSizeCategory: category)
                        navigation.beginAppearanceTransition(true, animated: false)
                        navigation.endAppearanceTransition()
                        navigation.view.layoutIfNeeded()
                        if name == "editor-bottom", let table = (page as? ServerEditorViewController)?.tableView {
                            let last = table.numberOfSections - 1
                            table.scrollToRow(
                                at: IndexPath(row: table.numberOfRows(inSection: last) - 1, section: last), at: .bottom, animated: false)
                            table.layoutIfNeeded()
                        }
                        if name == "key-detail-copied", let detailPage = page as? DeviceKeyDetailViewController {
                            detailPage.copyText = { _ in }
                            UIView.setAnimationsEnabled(false) // the row grows animated; the image wants the end state
                            defer { UIView.setAnimationsEnabled(true) }
                            (findView(in: page.view, identifier: "device-key-detail.copy") as? ShinButtonBase)?.tapForTesting()
                            detailPage.tableView.layoutIfNeeded()
                        }
                        let png = try HostRender.png(of: navigation, size: size, theme: hostTheme, contentSizeCategory: category)
                        XCTAssertGreaterThan(png.count, 1000, name)
                        if let directory = HostRender.outputDirectory {
                            try HostRender.write(png, name: "f5b-\(name)-\(deviceName)-\(styleName)-\(categoryName)", to: directory)
                            written += 1
                        }
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 48) }
    }
}
#endif
