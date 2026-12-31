import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinDesign
import UIKit
import XCTest

@MainActor
final class DeviceKeyListUIKitTests: XCTestCase {
    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func findView(in root: UIView, identifier: String) -> UIView? {
        findViews(in: root, identifier: identifier).first
    }

    private func key(
        id: String = "deploy-key",
        name: String = "Deploy",
        comment: String? = "prod",
        importedDateText: String? = "2024-01-02",
        privateKeyAvailable: Bool = true
    ) -> DeviceKeyDetail {
        DeviceKeyDetail(
            id: id,
            name: name,
            typeLabel: "Imported key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 \(KeyImportFixtures.ed25519PublicLineBase64)",
            installedOn: [],
            isFaceIdProtected: false,
            alwaysAsk: false,
            privateKeyAvailable: privateKeyAvailable,
            comment: comment,
            importedDateText: importedDateText)
    }

    private func listVC(
        keys: [DeviceKeyDetail],
        onSelect: @escaping (DeviceKeyDetail) -> Void = { _ in },
        onAdd: @escaping () -> Void = {},
        onDelete: @escaping (DeviceKeyDetail) -> Void = { _ in },
        confirmDelete: @escaping (DeviceKeyDetail) -> Bool = { _ in true }
    ) -> DeviceKeyListViewController {
        DeviceKeyListViewController(
            theme: .shinphonyDark,
            keys: keys,
            onSelect: onSelect,
            onAdd: onAdd,
            onDelete: onDelete,
            confirmDelete: confirmDelete)
    }

    func testKeyListShowsEmptyState() throws {
        let vc = listVC(keys: [])
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-list.empty-title") as? UILabel)
        XCTAssertFalse(title.isHidden)
        XCTAssertEqual(title.text, "No keys yet")
        let message = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-list.empty-message") as? UILabel)
        XCTAssertTrue(message.text?.contains("sign you in") ?? false)
        XCTAssertTrue(vc.tableView.isHidden)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 0)
        let add = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-list.add") as? ShinButtonBase)
        XCTAssertGreaterThanOrEqual(add.bounds.height, 44)
        XCTAssertNil(findView(in: vc.view, identifier: "device-key-row.deploy-key"))
    }

    func testKeyListShowsCommentAndImportDate() throws {
        var selected: [String] = []
        let vc = listVC(keys: [key()], onSelect: { selected.append($0.id) })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let indexPath = IndexPath(row: 0, section: 0)
        let cell = try XCTUnwrap(vc.tableView.cellForRow(at: indexPath))
        XCTAssertEqual(cell.textLabel?.text, "Deploy")
        XCTAssertEqual(cell.detailTextLabel?.text, "prod\nAdded 2024-01-02")
        XCTAssertEqual(cell.accessoryType, .disclosureIndicator)
        XCTAssertEqual(cell.accessibilityIdentifier, "device-key-row.deploy-key")
        let empty = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-list.empty"))
        XCTAssertTrue(empty.isHidden)
        vc.tableView(vc.tableView, didSelectRowAt: indexPath)
        XCTAssertEqual(selected, ["deploy-key"])
        XCTAssertNil(vc.tableView.indexPathForSelectedRow)
    }

    func testKeyListDeletesKeyAndRefreshes() throws {
        var deleted: [String] = []
        let vc = listVC(keys: [key()], onDelete: { deleted.append($0.id) })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let indexPath = IndexPath(row: 0, section: 0)
        XCTAssertNotNil(vc.tableView.cellForRow(at: indexPath))
        let config = try XCTUnwrap(vc.tableView(vc.tableView, trailingSwipeActionsConfigurationForRowAt: indexPath))
        let action = try XCTUnwrap(config.actions.first)
        XCTAssertEqual(action.title, "Delete")
        XCTAssertEqual(action.style, .destructive)
        var completed: Bool?
        action.handler(action, vc.tableView) { completed = $0 }
        XCTAssertEqual(completed, true)
        XCTAssertEqual(deleted, ["deploy-key"])
        XCTAssertEqual(vc.storedKeys.map(\.id), [])
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 0)
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-list.empty-title") as? UILabel)
        XCTAssertFalse(title.isHidden)
        XCTAssertTrue(vc.tableView.isHidden)
    }

    func testKeyListEditingDeleteDrivesCommit() throws {
        var deleted: [String] = []
        let vc = listVC(keys: [key(), key(id: "backup-key", name: "Backup")], onDelete: { deleted.append($0.id) })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertNil(vc.navigationItem.leftBarButtonItem)
        XCTAssertEqual(vc.navigationItem.rightBarButtonItems?.map(\.accessibilityIdentifier), ["device-key-list.add-nav", "device-key-list.edit"])
        vc.setEditing(true, animated: false)
        XCTAssertTrue(vc.tableView.isEditing)
        XCTAssertTrue(vc.tableView(vc.tableView, canEditRowAt: IndexPath(row: 0, section: 0)))
        XCTAssertEqual(vc.tableView(vc.tableView, editingStyleForRowAt: IndexPath(row: 0, section: 0)), .delete)
        vc.tableView(vc.tableView, commit: .delete, forRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(deleted, ["deploy-key"])
        XCTAssertEqual(vc.storedKeys.map(\.id), ["backup-key"])
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 1)
        XCTAssertFalse(vc.tableView.isHidden)
    }

    func testInvalidPrivateKeyRejectedBeforeSaving() throws {
        var saved = 0
        let inspector: PrivateKeyInspector = { _, _ in throw PrivateKeyInspectionError.notAKey }
        let vc = KeyImportViewController(
            theme: .shinphonyDark,
            model: KeyImportModel(inspector: inspector),
            onImported: { _ in saved += 1 },
            onCancel: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let keyInput = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.key-input") as? UITextView)
        keyInput.text = "not a key"
        vc.keyTextChangedForTesting()
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.continue") as? ShinButtonBase)
        cont.tapForTesting()
        XCTAssertEqual(saved, 0)
        let error = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.error") as? UILabel)
        XCTAssertFalse(error.isHidden)
        XCTAssertTrue(error.text?.contains("private key") ?? false)
    }

    func testKeyListPagesRenderFourHostImages() throws {
        var written = 0
        func render(_ name: String, _ keys: [DeviceKeyDetail], _ theme: ShinTheme, _ style: HostRender.Theme) throws {
            let vc = DeviceKeyListViewController(
                theme: theme, keys: keys,
                onSelect: { _ in }, onAdd: {}, onDelete: { _ in },
                confirmDelete: { _ in true })
            let nav = UINavigationController(rootViewController: UIViewController())
            nav.navigationBar.prefersLargeTitles = true
            nav.pushViewController(vc, animated: false)
            _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: style)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            XCTAssertNil(vc.navigationItem.leftBarButtonItem, name)
            XCTAssertEqual(vc.navigationItem.rightBarButtonItems?.first?.accessibilityIdentifier, "device-key-list.add-nav", name)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: style, contentSizeCategory: .large)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "device-key-list-\(name)", to: directory)
            }
            written += 1
        }
        let rows = [key(), key(id: "backup-key", name: "Backup", comment: nil, importedDateText: nil, privateKeyAvailable: false)]
        try render("empty-dark", [], .shinphonyDark, .dark)
        try render("empty-light", [], .solarizedLight, .light)
        try render("rows-dark", rows, .shinphonyDark, .dark)
        try render("rows-light", rows, .solarizedLight, .light)
        XCTAssertEqual(written, 4)
    }
}
#endif
