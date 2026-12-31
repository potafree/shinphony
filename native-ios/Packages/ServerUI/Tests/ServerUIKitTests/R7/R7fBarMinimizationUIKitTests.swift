#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import ServerUI

/// R7f (#708): the real cause of R7e's missing Save. iOS 27 minimizes a navigation bar on scroll by default
/// (`navigationBarMinimization`, `.automatic`), and a minimized bar drops its title and horizontal bar items. Pages whose
/// commit or exit is a bar button opt out.
@MainActor
final class R7fBarMinimizationUIKitTests: XCTestCase {
    func pages() -> [UIViewController] {
        [
            ServerEditorViewController(theme: .appLight, original: nil, storedKeys: [], defaultUsername: "",
                                       savedPassword: "", onSave: { _ in }, onCancel: {}),
            JumpHostEditorViewController(
                theme: .appLight, draft: JumpHostDraft(jump: SshJumpHost(name: "Bastion", host: "192.0.2.1", username: "alex")),
                onSave: { _ in }),
            PasswordEntryViewController(theme: .appLight, model: PasswordEntryModel(protectOnly: false),
                                        targetLabel: "192.0.2.10:22", onSubmit: { _, _ in }, onCancel: {}),
            KeyboardInteractiveViewController(
                theme: .appLight, targetLabel: "192.0.2.10:22",
                drafts: KeyboardInteractiveDrafts.make([(text: "Password: ", echo: false)]),
                onSubmit: { _ in }, onCancel: {}),
            KeyImportViewController(
                theme: .appLight, model: KeyImportModel(inspector: { _, _ in throw PrivateKeyInspectionError.notAKey }),
                onImported: { _ in }, onCancel: {}),
        ]
    }

    func testBarButtonSheetsNeverMinimizeTheirBar() throws {
        #if compiler(>=6.4)
        guard #available(iOS 27.0, macCatalyst 27.0, *) else { throw XCTSkip("bar minimization is iOS 27+") }
        for vc in pages() {
            let nav = UINavigationController(rootViewController: vc)
            HostRender.host(nav, size: CGSize(width: 450, height: 670), theme: .light)
            nav.view.layoutIfNeeded()
            XCTAssertEqual(vc.navigationItem.navigationBarMinimization.minimizationBehavior, .never, "\(type(of: vc))")
        }
        #else
        throw XCTSkip("bar minimization requires iOS 27 SDK (Swift 6.4+)")
        #endif
    }
}
#endif
