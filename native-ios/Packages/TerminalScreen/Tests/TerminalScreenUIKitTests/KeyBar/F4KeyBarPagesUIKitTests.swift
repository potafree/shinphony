#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// Wave F4a (#754, B5): the Key Bar editor and the custom action editor are grouped pages whose cards show in Light
/// (they painted page and rows the same white), use the phone's full width, and the custom action editor keeps its
/// bar, closes when it was presented on its own, and has no empty "reason" card.
@MainActor
final class F4KeyBarPagesUIKitTests: XCTestCase {
    private func model() async -> KeyBarSettingsModel {
        let model = KeyBarSettingsModel()
        await model.load(from: R7fKeyBarEditorUIKitTests.Store())
        return model
    }

    private func host(_ vc: UIViewController, theme: ShinTheme, size: CGSize = CGSize(width: 393, height: 760),
                      category: UIContentSizeCategory = .large) -> UINavigationController {
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
        nav.view.layoutIfNeeded()
        return nav
    }

    func testBothPagesAreGroupedPagesWhoseCardsShowInLight() async throws {
        for theme in [ShinTheme.appLight, ShinTheme.appDark] {
            let model = await model()
            let settings = KeyBarSettingsViewController(theme: theme, model: model)
            let editor = CustomActionEditorViewController(theme: theme, model: model, existing: nil)
            for (vc, table) in [(settings as UIViewController & UITableViewDelegate, settings.tableView), (editor, editor.tableView)] {
                _ = host(vc, theme: theme)
                table.layoutIfNeeded()
                XCTAssertEqual(vc.view.backgroundColor, theme.groupedListBackground.uiColor)
                XCTAssertEqual(table.backgroundColor, theme.groupedListBackground.uiColor)
                let cell = try XCTUnwrap(table.visibleCells.first)
                XCTAssertEqual(cell.backgroundConfiguration?.backgroundColor, theme.raised.uiColor)
                XCTAssertNotEqual(theme.groupedListBackground, theme.raised)
                // Section headers take the theme's colour (the system header follows the system appearance).
                let header = try XCTUnwrap(
                    vc.tableView?(table, viewForHeaderInSection: 0) as? ShinGroupedHeaderView, "\(type(of: vc))")
                XCTAssertEqual(header.label.textColor, theme.textSecondary.uiColor)
            }
        }
    }

    func testThePhoneUsesItsFullWidthAndTheIPadStaysReadable() async {
        let model = await model()
        for make in [
            { KeyBarSettingsViewController(theme: .appLight, model: model) as UIViewController },
            { CustomActionEditorViewController(theme: .appLight, model: model, existing: nil) as UIViewController },
        ] {
            let phone = make()
            _ = host(phone, theme: .appLight)
            let phoneTable = phone.view.subviews.compactMap { $0 as? UITableView }.first
            XCTAssertEqual(phoneTable?.frame.width ?? 0, 393, accuracy: 0.5, "the inset-grouped margins are the only inset")
            let pad = make()
            _ = host(pad, theme: .appLight, size: CGSize(width: 1024, height: 768))
            let padTable = pad.view.subviews.compactMap { $0 as? UITableView }.first
            XCTAssertEqual(padTable?.frame.width ?? 0, 640, accuracy: 0.5)
            XCTAssertEqual(padTable?.frame.midX ?? 0, 512, accuracy: 0.5)
        }
    }

    func testCustomActionEditorKeepsItsBarAndHasNoEmptyReasonCard() async {
        let model = await model()
        let editor = CustomActionEditorViewController(theme: .appLight, model: model, existing: nil)
        _ = host(editor, theme: .appLight)
        XCTAssertTrue(editor.navigationItem.shinBarNeverMinimizes, "Cancel and Save stay on screen")
        let reason = editor.numberOfSections(in: editor.tableView) - 1
        XCTAssertEqual(editor.tableView(editor.tableView, numberOfRowsInSection: reason), 0, "no blank card while there is nothing to say")
        editor.reasonLabel.text = "Give the action a name."
        editor.tableView.reloadData()
        XCTAssertEqual(editor.tableView(editor.tableView, numberOfRowsInSection: reason), 1)
    }

    func testSavingAnEditorPresentedOnItsOwnClosesIt() async {
        let model = await model()
        let editor = CustomActionEditorViewController(theme: .appLight, model: model, existing: nil)
        _ = host(editor, theme: .appLight)
        var closed = 0
        var saved = 0
        editor.dismissSelf = { closed += 1 }
        editor.onSaved = { saved += 1 }
        editor.nameField.text = "Deploy"
        editor.textField.text = "make deploy"
        editor.saveTapped()
        XCTAssertEqual(saved, 1)
        XCTAssertEqual(closed, 1, "the root of its own navigation controller: Save dismisses it")
    }

    /// F4 round 2 (review-round-01): the AX3 render of the key bar list was byte-identical to the default one.
    func testKeyBarRowsFollowThePagesSizeCategory() async throws {
        func sizes(_ category: UIContentSizeCategory) async throws -> (row: CGFloat, footer: CGFloat, height: CGFloat) {
            let page = KeyBarSettingsViewController(theme: .appLight, model: await model())
            _ = host(page, theme: .appLight, size: CGSize(width: 393, height: 3000), category: category)
            page.tableView.layoutIfNeeded()
            let cell = try XCTUnwrap(page.tableView.visibleCells.first { $0.textLabel?.text == "Esc" })
            let footer = try XCTUnwrap(page.tableView(page.tableView, viewForFooterInSection: KeyBarSettingsViewController.Section.active.rawValue) as? UITableViewHeaderFooterView)
            let font = try XCTUnwrap((footer.contentConfiguration as? UIListContentConfiguration)?.textProperties.font)
            return (try XCTUnwrap(cell.textLabel).font.pointSize, font.pointSize, cell.bounds.height)
        }
        let regular = try await sizes(.large)
        let large = try await sizes(.accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(regular.row, 17, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(large.row, 36, "body at AX3")
        XCTAssertGreaterThan(large.footer, regular.footer + 6)
        XCTAssertGreaterThan(large.height, regular.height + 16, "rows grow with the text")
    }

    /// F4 round 2: the editor's switch row and headers follow the page's size category too.
    func testCustomActionEditorRowsFollowThePagesSizeCategory() async throws {
        let page = CustomActionEditorViewController(theme: .appDark, model: await model(), existing: nil)
        _ = host(page, theme: .appDark, size: CGSize(width: 393, height: 2000), category: .accessibilityExtraExtraExtraLarge)
        page.tableView.layoutIfNeeded()
        func all<T: UIView>(_ type: T.Type, _ view: UIView) -> [T] {
            view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + all(type, $0) }
        }
        let row = try XCTUnwrap(all(ShinSwitchRow.self, page.tableView).first)
        let label = try XCTUnwrap(all(UILabel.self, row).first { $0.text == "Append Return" })
        XCTAssertGreaterThanOrEqual(label.font.pointSize, 36, "row category=\(row.traitCollection.preferredContentSizeCategory.rawValue)")
        let header = try XCTUnwrap(all(ShinGroupedHeaderView.self, page.tableView).first)
        XCTAssertGreaterThanOrEqual(header.label.font.pointSize, 28)
    }

    func testF4KeyBarRenders() async throws {
        var written = 0
        for (device, size) in [("iphone", CGSize(width: 393, height: 852)), ("ipad", CGSize(width: 820, height: 760))] {
            for (themeName, theme) in [("light", ShinTheme.appLight), ("dark", ShinTheme.appDark)] {
                for (sizeName, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraExtraExtraLarge)] {
                    let model = await model()
                    let pages: [(String, UIViewController)] = [
                        ("keybar", KeyBarSettingsViewController(theme: theme, model: model)),
                        ("keybar-custom", CustomActionEditorViewController(theme: theme, model: model, existing: nil)),
                    ]
                    for (page, vc) in pages {
                        let data = try HostRender.png(of: UINavigationController(rootViewController: vc), size: size,
                                                      theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
                        XCTAssertGreaterThan(data.count, 3000)
                        if let directory = HostRender.outputDirectory {
                            try HostRender.write(data, name: "f4-\(page)-\(device)-\(themeName)-\(sizeName)", to: directory)
                            written += 1
                        }
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 16) }
    }
}
#endif
