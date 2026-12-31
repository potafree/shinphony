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

/// F5a (#755, spec C9②, C10, C11⑥): separators in list tables, no empty bar over the confirmation sheets, grouped
/// pages without stroked cards, fingerprints that can be copied, no dead Revoke button.
@MainActor
final class F5aSheetsUIKitTests: XCTestCase {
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

    private func profile() -> ServerProfile {
        ServerProfile(
            id: "srv-example", name: "Example", host: "192.0.2.10", port: 22,
            username: "alex", authMethod: .password, colorTag: .blue)
    }

    private let fingerprint = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
    private let previous = "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"

    private func hostKey(theme: ShinTheme = .appDark, change: HostKeyChange = .firstSeen) -> HostKeyConfirmationViewController {
        HostKeyConfirmationViewController(
            theme: theme,
            model: HostKeyConfirmationModel(
                question: HostKeyQuestion(
                    host: "192.0.2.10", port: 2222, hop: .target, algorithm: "ssh-ed25519",
                    fingerprint: fingerprint, change: change),
                note: .none),
            onTrust: {}, onReject: {})
    }

    private func knownHosts(theme: ShinTheme = .appDark) -> KnownHostsViewController {
        KnownHostsViewController(theme: theme, model: KnownHostsListModel(entries: [
            KnownHostEntry(host: "studio.example", port: 22, keyType: "ssh-ed25519",
                           fingerprint: "SHA256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", trustedAt: "2026-12-11"),
            KnownHostEntry(host: "lab.example", port: 2222, keyType: "ecdsa-sha2-nistp256",
                           fingerprint: "SHA256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", trustedAt: "2026-12-12"),
        ]))
    }

    private func delete(theme: ShinTheme = .appDark, hasDeviceKey: Tri = .yes,
                        revocation: (any RevocationEntry)? = nil) -> DeleteComputerViewController {
        DeleteComputerViewController(
            theme: theme,
            confirmation: DeleteComputerConfirmation(
                server: profile(), hasDeviceKey: hasDeviceKey, notificationsConfigured: false,
                revokesOnDelete: revocation == nil),
            serverID: "srv-example", revocation: revocation, onDelete: {}, onCancel: {})
    }

    private func failure(theme: ShinTheme = .appDark, onShowDiagnostics: (() -> Void)? = nil) -> ConnectionFailureViewController {
        ConnectionFailureViewController(
            theme: theme,
            model: ConnectionFailureModel(failure: ConnectFailure(hop: .target, stage: .session, cause: .hostKeyChanged)),
            onShowDiagnostics: onShowDiagnostics)
    }

    private func host(_ vc: UIViewController, theme: HostRender.Theme = .dark, size: CGSize = HostRender.Device.iPhone.size,
                      category: UIContentSizeCategory = .large) {
        _ = HostRender.host(vc, size: size, theme: theme, contentSizeCategory: category)
        vc.view.layoutIfNeeded()
    }

    // MARK: C9② / C11⑥ separators

    func testListTablesDrawHairlineSeparators() {
        let pages: [(String, UITableView, ShinTheme)] = {
            let theme = ShinTheme.appLight
            let known = knownHosts(theme: theme)
            let trust = hostKey(theme: theme)
            host(known, theme: .light)
            host(trust, theme: .light)
            return [("known hosts", known.tableView, theme), ("host key", trust.tableView, theme)]
        }()
        for (name, table, theme) in pages {
            XCTAssertEqual(table.separatorStyle, .singleLine, name)
            XCTAssertEqual(table.separatorColor, theme.hairline.uiColor, name)
        }
    }

    func testFieldFormsKeepBorderedFieldsWithoutSeparators() {
        // The editor's rows are labelled, bordered fields (labels above, user decision 2026-11-13): a line between
        // two bordered fields is noise, so these tables stay without separators.
        let editor = ServerEditorViewController(
            theme: .appLight, original: profile(), storedKeys: [], defaultUsername: "alex", savedPassword: "",
            onSave: { _ in }, onCancel: {})
        host(editor, theme: .light)
        XCTAssertEqual(editor.tableView.separatorStyle, .none)
        let password = PasswordEntryViewController(
            theme: .appLight, model: PasswordEntryModel(protectOnly: false), targetLabel: "alex@192.0.2.10",
            onSubmit: { _, _ in }, onCancel: {})
        host(password, theme: .light)
        XCTAssertEqual(password.tableView.separatorStyle, .none)
    }

    // MARK: C10① no empty bar

    func testConfirmationSheetsBringTheirOwnHeaderSoNoEmptyBarShows() {
        let roots: [(String, UIViewController)] = [
            ("delete", delete()), ("failure", failure()), ("host key", hostKey()),
        ]
        for (name, root) in roots {
            let navigation = UINavigationController(rootViewController: root)
            navigation.hideNavigationBarIfRootOwnsSheetHeader()
            XCTAssertTrue(navigation.isNavigationBarHidden, "\(name): an untitled bar above the page's own title")
        }
    }

    // MARK: C10② grouped pages

    func testFailureDeleteAndDiagnosticsAreGroupedPagesWithBorderlessCards() throws {
        let theme = ShinTheme.appLight
        let failurePage = failure(theme: theme)
        let deletePage = delete(theme: theme)
        let diagnostics = DiagnosticsSummaryViewController(theme: theme, summaryText: "platform=iOS")
        for page in [failurePage, deletePage, diagnostics] as [UIViewController] {
            host(page, theme: .light)
            XCTAssertEqual(page.view.backgroundColor, theme.groupedListBackground.uiColor, "\(type(of: page))")
        }
        for (page, id) in [(failurePage as UIViewController, "failure-page.info-card"), (diagnostics, "diagnostics.card")] {
            let card = try XCTUnwrap(findView(in: page.view, identifier: id))
            XCTAssertEqual(card.layer.borderWidth, 0, id)
            XCTAssertEqual(card.backgroundColor, theme.raised.uiColor, id)
        }
    }

    // MARK: C10③ revoke entry

    func testDeleteShowsNoRevokeButtonWhenNothingCanRunIt() throws {
        let page = delete(hasDeviceKey: .yes, revocation: nil)
        host(page)
        XCTAssertNil(findView(in: page.view, identifier: "delete.revoke"), "a button that does nothing")
        let message = try XCTUnwrap(findView(in: page.view, identifier: "delete.message") as? UILabel)
        XCTAssertFalse(message.text?.contains("start the revoke flow") ?? true, message.text ?? "")
        XCTAssertTrue(message.text?.contains("device key") ?? false, message.text ?? "")
    }

    func testDeleteKeepsTheRevokeButtonWhenARevocationIsWired() throws {
        let page = delete(hasDeviceKey: .yes, revocation: StubRevocation())
        host(page)
        XCTAssertNotNil(findView(in: page.view, identifier: "delete.revoke"))
        let message = try XCTUnwrap(findView(in: page.view, identifier: "delete.message") as? UILabel)
        XCTAssertTrue(message.text?.contains("start the revoke flow") ?? false, message.text ?? "")
    }

    func testDeleteButtonTitleIsCentredLikeCancel() throws {
        let page = delete(theme: .appLight)
        host(page, theme: .light)
        let confirm = try XCTUnwrap(findView(in: page.view, identifier: "delete.confirm") as? UIButton)
        let title = try XCTUnwrap(confirm.titleLabel)
        confirm.layoutIfNeeded()
        let centre = title.convert(title.bounds, to: confirm).midX
        XCTAssertEqual(centre, confirm.bounds.midX, accuracy: 2, "title sits at \(centre) in \(confirm.bounds.width)")
    }

    // MARK: C10④ diagnostics

    func testFailurePageOpensTheSharedDiagnosticsPageWhenWired() throws {
        var opened = 0
        let page = failure(onShowDiagnostics: { opened += 1 })
        host(page)
        let button = try XCTUnwrap(findView(in: page.view, identifier: "failure-page.diagnostics") as? ShinButtonBase)
        button.tapForTesting()
        XCTAssertEqual(opened, 1)
        XCTAssertNil(page.presentedViewController)
    }

    func testDiagnosticsCopySaysCopied() throws {
        var copied: String?
        let page = DiagnosticsSummaryViewController(theme: .appDark, summaryText: "platform=iOS", onCopy: { copied = $0 })
        host(page)
        let status = try XCTUnwrap(findView(in: page.view, identifier: "diagnostics.copied") as? UILabel)
        XCTAssertTrue(status.isHidden)
        let copy = try XCTUnwrap(findView(in: page.view, identifier: "diagnostics.copy") as? ShinButtonBase)
        copy.tapForTesting()
        XCTAssertEqual(copied, "platform=iOS")
        XCTAssertFalse(status.isHidden)
        XCTAssertEqual(status.text, "Copied")
    }

    // MARK: C10⑤ fingerprints can be copied

    func testHostKeyFingerprintsCopyTheUnwrappedText() throws {
        let page = hostKey(change: .replaces(previousFingerprint: previous))
        var copied: [String] = []
        page.copyText = { copied.append($0) }
        host(page)
        let rows = page.fingerprintRows
        XCTAssertEqual(rows.count, 2, "presented and previously trusted")
        for row in rows {
            XCTAssertEqual(page.copyActionTitles(at: row), ["Copy Fingerprint"])
            XCTAssertNotNil(page.tableView(page.tableView, contextMenuConfigurationForRowAt: row, point: .zero))
            page.copyFingerprint(at: row)
        }
        XCTAssertEqual(copied, [fingerprint, previous])
        let hostRow = IndexPath(row: 0, section: 1)
        XCTAssertFalse(rows.contains(hostRow))
        XCTAssertNil(page.tableView(page.tableView, contextMenuConfigurationForRowAt: hostRow, point: .zero))
    }

    func testKnownHostRowsCopyTheirFingerprint() {
        let page = knownHosts()
        var copied: [String] = []
        page.copyText = { copied.append($0) }
        host(page)
        let row = IndexPath(row: 1, section: 0)
        XCTAssertEqual(page.copyActionTitles(at: row), ["Copy Fingerprint"])
        XCTAssertNotNil(page.tableView(page.tableView, contextMenuConfigurationForRowAt: row, point: .zero))
        page.copyFingerprint(at: row)
        XCTAssertEqual(copied, [page.model.rows[1].fingerprint])
        XCTAssertTrue(copied.first?.hasPrefix("SHA256:") ?? false)
    }

    func testKnownHostRowStacksTitleAndDateAtAccessibilitySizes() throws {
        let page = knownHosts()
        host(page, category: .accessibilityExtraLarge)
        let title = try XCTUnwrap(findView(in: page.view, identifier: "known-hosts.row-0.title") as? UILabel)
        let time = try XCTUnwrap(findView(in: page.view, identifier: "known-hosts.row-0.time") as? UILabel)
        let row = try XCTUnwrap(findView(in: page.view, identifier: "known-hosts.row-0"))
        let titleFrame = title.convert(title.bounds, to: row)
        let timeFrame = time.convert(time.bounds, to: row)
        XCTAssertGreaterThanOrEqual(timeFrame.minY, titleFrame.maxY - 1, "the date sits under the host, not beside it")
        XCTAssertGreaterThan(titleFrame.width, row.bounds.width * 0.7, "the host name gets the row's width")
    }

    // MARK: round 2: the password page (review-round-01)

    private func passwordPage(theme: ShinTheme, onSubmit: @escaping (String, Bool) -> Void = { _, _ in }) -> PasswordEntryViewController {
        PasswordEntryViewController(
            theme: theme, model: PasswordEntryModel(protectOnly: false), targetLabel: "tester@example.invalid",
            onSubmit: onSubmit, onCancel: {})
    }

    private func labels(in root: UIView) -> [UILabel] {
        root.subviews.flatMap { (($0 as? UILabel).map { [$0] } ?? []) + labels(in: $0) }
    }

    /// The switch stays off by default and says what off means; "Require biometrics" no longer sits in the card
    /// like a second setting: the note about Face ID is the section's footer.
    func testSavePasswordSwitchSaysWhatOffMeans() throws {
        var submitted: [Bool] = []
        let page = passwordPage(theme: .appLight) { _, save in submitted.append(save) }
        let navigation = UINavigationController(rootViewController: page)
        _ = HostRender.host(navigation, size: HostRender.Device.iPhone.size, theme: .light)
        page.tableView.layoutIfNeeded()
        let row = try XCTUnwrap(findView(in: page.view, identifier: "password-page.save") as? ShinSwitchRow)
        XCTAssertFalse(row.isRowOn, "default off (#723)")
        let texts = labels(in: row).compactMap(\.text)
        XCTAssertEqual(texts.first, "Save on this device")
        XCTAssertEqual(texts.count, 2, "\(texts)")
        let subtitle = try XCTUnwrap(texts.last)
        XCTAssertTrue(subtitle.contains("asked again at the next connect"), subtitle)
        XCTAssertTrue(subtitle.contains("background reconnect waits for you"), subtitle)
        XCTAssertTrue(row.accessibilityLabel?.contains("asked again") ?? false)

        let cell = try XCTUnwrap(page.tableView.cellForRow(at: IndexPath(row: 0, section: 1)))
        XCTAssertFalse(labels(in: cell).contains { $0.text == "Require biometrics" }, "not a second setting in the card")
        let footer = try XCTUnwrap(findView(in: page.view, identifier: "password-page.save-footer") as? UILabel)
        XCTAssertTrue(footer.text?.contains("Face ID") ?? false, footer.text ?? "")
        XCTAssertFalse(cell.contentView.bounds.contains(footer.convert(footer.bounds, to: cell.contentView)), "below the card")

        let header = try XCTUnwrap(findView(in: page.view, identifier: "password-page.header") as? UILabel)
        let host = try XCTUnwrap(findView(in: page.view, identifier: "password-page.host"))
        XCTAssertEqual(header.convert(header.bounds, to: page.view).minX, host.convert(host.bounds, to: page.view).minX, accuracy: 1,
                       "the header shares the rows' leading edge")
        XCTAssertGreaterThanOrEqual(host.bounds.height, 14, "the user@host row is shown: \(host.frame)")
        XCTAssertGreaterThan(host.bounds.width, 80)
    }

    // MARK: renders

    func testF5aPagesRenderHostImages() throws {
        let devices: [(String, CGSize)] = [("iphone", HostRender.Device.iPhone.size), ("ipad", HostRender.Device.iPad.size)]
        let styles: [(String, ShinTheme, HostRender.Theme)] = [("light", .appLight, .light), ("dark", .appDark, .dark)]
        let categories: [(String, UIContentSizeCategory)] = [("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge)]
        var written = 0
        for (deviceName, size) in devices {
            for (styleName, theme, hostTheme) in styles {
                for (categoryName, category) in categories {
                    let pages: [(String, UIViewController)] = [
                        ("delete", delete(theme: theme)),
                        ("delete-plain", delete(theme: theme, hasDeviceKey: .no)),
                        ("failure", failure(theme: theme)),
                        ("diagnostics", DiagnosticsSummaryViewController(
                            theme: theme, summaryText: "platform=iOS\nbuild=debug\nssh.stage=session timeout x1")),
                        ("host-key", hostKey(theme: theme, change: .replaces(previousFingerprint: previous))),
                        ("known-hosts", knownHosts(theme: theme)),
                        ("password", passwordPage(theme: theme)),
                        ("password-error", {
                            let page = passwordPage(theme: theme)
                            page.showFeedback(PasswordFeedback(cause: .authRejected, hop: .target))
                            return page
                        }()),
                    ]
                    for (name, page) in pages {
                        let navigation = UINavigationController(rootViewController: page)
                        navigation.hideNavigationBarIfRootOwnsSheetHeader()
                        _ = HostRender.host(navigation, size: size, theme: hostTheme, contentSizeCategory: category)
                        navigation.beginAppearanceTransition(true, animated: false)
                        navigation.endAppearanceTransition()
                        navigation.view.layoutIfNeeded()
                        let png = try HostRender.png(of: navigation, size: size, theme: hostTheme, contentSizeCategory: category)
                        XCTAssertGreaterThan(png.count, 1000, name)
                        if let directory = HostRender.outputDirectory {
                            try HostRender.write(png, name: "f5a-\(name)-\(deviceName)-\(styleName)-\(categoryName)", to: directory)
                            written += 1
                        }
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 64) }
    }
}

struct StubRevocation: RevocationEntry {
    func hasDeviceKey(serverID: String) async -> Tri { .yes }
    func revoke(serverID: String) async -> RevocationOutcome { .cancelled }
}
#endif
