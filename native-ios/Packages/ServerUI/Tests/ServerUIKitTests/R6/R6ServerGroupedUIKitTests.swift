#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import ServerUI
import ShinConnect
import ShinKit
import ShinModels
import ShinStore

/// R6 (#699), DESIGN D3 "分组页": grouped pages in App Light sit on the surface-raised page (#F4F4F4) with borderless
/// white cards (`listGroupedCell`, no stroke); inputs inside cards are white with a hairline. Dark keeps the canvas
/// page and raised cards.
@MainActor
final class R6ServerGroupedUIKitTests: XCTestCase {
    private func host(_ vc: UIViewController, theme: ShinTheme) {
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: theme.isDark ? .dark : .light)
        nav.view.layoutIfNeeded()
    }

    private func editor(theme: ShinTheme) -> ServerEditorViewController {
        ServerEditorViewController(
            theme: theme,
            original: ServerProfile(id: "srv-example", name: "Example", host: "192.0.2.10", port: 22,
                                   username: "alex", authMethod: .password, colorTag: .blue),
            storedKeys: [StoredSshKey(id: "key-1", name: "laptop")],
            defaultUsername: "alex", savedPassword: "", onSave: { _ in }, onCancel: {})
    }

    private func walk(_ view: UIView, _ visit: (UIView) -> Void) {
        visit(view)
        view.subviews.forEach { walk($0, visit) }
    }

    private func groupedPages(theme: ShinTheme) -> [(String, UIViewController, UITableView)] {
        let editor = editor(theme: theme)
        let known = KnownHostsViewController(theme: theme, model: KnownHostsListModel(entries: []))
        let jump = JumpHostEditorViewController(theme: theme, draft: JumpHostDraft(jump: SshJumpHost(name: "Bastion", host: "192.0.2.1", username: "alex")), onSave: { _ in })
        return [("editor", editor, editor.tableView), ("known-hosts", known, known.tableView), ("jump", jump, jump.tableView)]
    }

    func testAppLightGroupedPagesUseSurfaceRaisedPageAndBorderlessWhiteCards() throws {
        let theme = ShinTheme.appLight
        for (name, vc, table) in groupedPages(theme: theme) {
            host(vc, theme: theme)
            XCTAssertEqual(table.backgroundColor, theme.surfaceRaised.uiColor, "\(name) page")
            XCTAssertEqual(vc.view.backgroundColor, theme.surfaceRaised.uiColor, "\(name) behind the table (iPad margins)")
            var cells = 0
            for cell in table.visibleCells {
                let background = try XCTUnwrap(cell.backgroundConfiguration, "\(name) cell uses listGroupedCell")
                XCTAssertEqual(background.backgroundColor, theme.raised.uiColor, "\(name) white card")
                XCTAssertEqual(background.strokeWidth, 0, "\(name) cards have no stroke")
                cells += 1
            }
            if name != "known-hosts" { XCTAssertGreaterThan(cells, 0, name) }
        }
    }

    func testAppDarkGroupedPagesKeepCanvasPageAndRaisedCards() throws {
        let theme = ShinTheme.appDark
        for (name, vc, table) in groupedPages(theme: theme) {
            host(vc, theme: theme)
            XCTAssertEqual(table.backgroundColor, theme.canvas.uiColor, "\(name) page")
            for cell in table.visibleCells {
                let background = try XCTUnwrap(cell.backgroundConfiguration)
                XCTAssertEqual(background.backgroundColor, theme.raised.uiColor, "\(name) card")
                XCTAssertEqual(background.strokeWidth, 0, "\(name) cards have no stroke")
            }
        }
    }

    func testInputsInsideAppLightCardsAreWhiteWithAHairline() {
        let theme = ShinTheme.appLight
        let vc = editor(theme: theme)
        host(vc, theme: theme)
        var fields: [ShinTextField] = []
        walk(vc.tableView) { if let field = $0 as? ShinTextField { fields.append(field) } }
        XCTAssertFalse(fields.isEmpty)
        for field in fields {
            XCTAssertEqual(field.textField.backgroundColor, theme.canvas.uiColor, "white, not grey")
            XCTAssertEqual(field.textField.layer.borderWidth, 0.5)
            XCTAssertEqual(field.textField.layer.borderColor, theme.hairline.uiColor.cgColor)
        }
    }
}
#endif
