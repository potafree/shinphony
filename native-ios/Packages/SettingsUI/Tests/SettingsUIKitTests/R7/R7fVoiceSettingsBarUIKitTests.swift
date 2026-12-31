#if canImport(UIKit)
import HostRender
import UIKit
import XCTest
@testable import SettingsUI

/// R7f (#708): Voice settings saves with a bar button, so its bar never minimizes on scroll (iOS 27+).
@MainActor
final class R7fVoiceSettingsBarUIKitTests: XCTestCase {
    func testVoiceSettingsBarNeverMinimizes() async throws {
        #if compiler(>=6.4)
        guard #available(iOS 27.0, macCatalyst 27.0, *) else { throw XCTSkip("bar minimization is iOS 27+") }
        let (model, _) = await VoiceSettingsFixtures.model()
        let vc = VoiceSettingsViewController(theme: .appLight, model: model)
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: CGSize(width: 450, height: 670), theme: .light)
        nav.view.layoutIfNeeded()
        XCTAssertEqual(vc.navigationItem.navigationBarMinimization.minimizationBehavior, .never)
        #else
        throw XCTSkip("bar minimization requires iOS 27 SDK (Swift 6.4+)")
        #endif
    }
}
#endif
