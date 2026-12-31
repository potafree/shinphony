#if canImport(UIKit)
import AppCore
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import MigrationUI

/// Wave F3a (#753, A10②): the recovery list is a grouped list on the safe area, not a bare stack with a fixed
/// 64 pt top gap and `frame`-coloured cards that vanish into the Dark page.
@MainActor
final class F3RecoveryListUIKitTests: XCTestCase {
    private func items() -> [MigrationRecoveryItem] {
        MigrationRecoveryItem.Kind.allCases.map { MigrationRecoveryItem(kind: $0) }
    }

    func testRecoveryListIsInsetGrouped() throws {
        for (theme, host) in [(ShinTheme.appDark, HostRender.Theme.dark), (ShinTheme.appLight, HostRender.Theme.light)] {
            var picked: [MigrationRecoveryItem] = []
            let all = items()
            let vc = MigrationRecoveryListViewController(theme: theme, items: all, onSelect: { picked.append($0) })
            _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: host)
            vc.view.layoutIfNeeded()
            XCTAssertEqual(vc.tableView.style, .insetGrouped)
            XCTAssertEqual(vc.tableView.backgroundColor, theme.groupedListBackground.uiColor)
            XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), all.count)
            let cell = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 0)))
            XCTAssertEqual(cell.backgroundConfiguration?.backgroundColor, theme.raised.uiColor)
            XCTAssertEqual(vc.banners.first?.backgroundColor, .clear, "the grouped cell is the card")
            vc.tableView(vc.tableView, didSelectRowAt: IndexPath(row: 1, section: 0))
            XCTAssertEqual(picked, [all[1]])
            XCTAssertEqual(vc.subtitleLabel.text, MigrationRecoveryScreen.recoveryListSubtitle)
            let top = vc.subtitleLabel.convert(vc.subtitleLabel.bounds, to: vc.view).minY
            XCTAssertLessThan(top, 64, "no fixed 64 pt gap above the text")
        }
    }

    func testF3RecoveryRenders() throws {
        guard let dir = HostRender.outputDirectory else { return }
        for (themeName, theme, host) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                         ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            for (device, size) in [("iphone", HostRender.Device.iPhone.size), ("ipad", CGSize(width: 704, height: 995))] {
                for (sizeName, category) in [("default", UIContentSizeCategory.large),
                                             ("ax3", UIContentSizeCategory.accessibilityExtraExtraExtraLarge)] {
                    let vc = MigrationRecoveryListViewController(theme: theme, items: items(), onSelect: { _ in })
                    let png = try HostRender.png(of: UINavigationController(rootViewController: vc), size: size, theme: host,
                                                 contentSizeCategory: category)
                    _ = try HostRender.write(png, name: "f3-recovery-\(device)-\(themeName)-\(sizeName)", to: dir)
                }
            }
        }
    }
}
#endif
