#if canImport(UIKit)
import Foundation
import HostRender
import ServerUI
import ShinDesign
import ShinKit
import UIKit
import XCTest

@MainActor
final class HostKeyAtlasRenderTests: XCTestCase {
    func testHostKeyChangedRefusedDarkLightDefaultAX3() throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraLarge),
        ]

        for (tName, theme, hostTheme) in themes {
            for (cName, category) in categories {
                let model = HostKeyConfirmationModel(
                    question: HostKeyQuestion(
                        host: "prod.example.internal",
                        port: 22,
                        hop: .target,
                        algorithm: "ssh-ed25519",
                        fingerprint: "SHA256:Zz99UnexpectedHostKeyFingerprintPresentedNow42",
                        change: .replaces(previousFingerprint: "SHA256:9xKm3pQ8rV2wY5zB7nC4dF1gH6jL0mN3pQ8rS2tU5vW")
                    ),
                    note: .none
                )
                let vc = HostKeyConfirmationViewController(theme: theme, model: model, onTrust: {}, onReject: {})
                let name = "atlas-server-host-key-changed-\(tName)-\(cName)"
                _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category)
                vc.tableView.reloadData()
                vc.tableView.layoutIfNeeded()
                vc.view.layoutIfNeeded()
                let data = try HostRender.png(
                    of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category
                )
                XCTAssertGreaterThan(data.count, 3000, name)
                if let dir = HostRender.outputDirectory {
                    try HostRender.write(data, name: name, to: dir)
                }
            }
        }
    }
}
#endif
