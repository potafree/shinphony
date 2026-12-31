import Foundation
#if canImport(UIKit)
import AppCore
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import MigrationUI

/// R2a (#670 item 9): a centred recovery layout (56pt symbol, title2, body, one primary + one secondary) that
/// follows the app appearance live.
@MainActor
final class MigrationUnreadableR2aTests: XCTestCase {
    private func diagnostic() -> MigrationDiagnosticRecord {
        MigrationDiagnosticRecord(statuses: [.serverProfiles: .unreadable(reason: "malformed")])
    }

    func testCentredRecoveryLayout() throws {
        let vc = MigrationUnreadableViewController(theme: .appLight, diagnostic: diagnostic())
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light)
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.iconPointSize, 56)
        XCTAssertGreaterThanOrEqual(vc.iconView.bounds.height, 56)
        XCTAssertEqual(vc.titleLabel.font.pointSize, ShinTypography.font(for: .title2, category: .large).pointSize, accuracy: 0.5)
        XCTAssertEqual(vc.messageLabel.font.pointSize, ShinTypography.font(for: .body, category: .large).pointSize, accuracy: 0.5)
        XCTAssertEqual(vc.titleLabel.textAlignment, .center)
        XCTAssertEqual(vc.messageLabel.textAlignment, .center)
        let geometry = HostRender.geometry(of: vc.view)
        let midX = vc.view.bounds.midX
        for id in ["migration.unreadable.icon", "migration.unreadable.title", "migration.unreadable.add-computer"] {
            let frame = try XCTUnwrap(geometry[id]?.frame, id)
            XCTAssertEqual(frame.midX, midX, accuracy: 1, id)
        }
        XCTAssertTrue(vc.addButton is ShinGlassButton)
        XCTAssertEqual((vc.addButton as? ShinGlassButton)?.prominent, true)
        XCTAssertEqual((vc.sendButton as? ShinGlassButton)?.prominent, false)
    }

    func testAppliesThemeLive() throws {
        var adds = 0
        let vc = MigrationUnreadableViewController(theme: .appLight, diagnostic: diagnostic(), onAddComputer: { adds += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light)
        vc.apply(theme: .appDark)
        XCTAssertEqual(vc.theme, .appDark)
        XCTAssertEqual(vc.view.backgroundColor, ShinTheme.appDark.canvas.uiColor)
        XCTAssertEqual(vc.titleLabel.textColor, ShinTheme.appDark.text.uiColor)
        XCTAssertEqual(vc.messageLabel.textColor, ShinTheme.appDark.textSecondary.uiColor)
        XCTAssertEqual(vc.addButton.componentTheme, .appDark)
        vc.addButton.tapForTesting()
        XCTAssertEqual(adds, 1)
    }

    func testRendersLightAndDark() throws {
        for (name, theme, hostTheme) in [("light", ShinTheme.appLight, HostRender.Theme.light), ("dark", .appDark, .dark)] {
            // Glass is not drawn by layer rendering: the review render uses the opaque fallback (glass pending B).
            let opaque = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
            let vc = MigrationUnreadableViewController(theme: theme, diagnostic: diagnostic(), glassEnvironment: opaque)
            let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme)
            XCTAssertGreaterThan(data.count, 5000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "r2a-migration-unreadable-\(name)", to: directory)
            }
        }
    }
}
#endif
