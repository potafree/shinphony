import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinDesign
import UIKit
import XCTest

@MainActor
final class CountingDeviceKeyGate: DeviceKeyGate {
    private(set) var authenticateCalls = 0
    private(set) var setAlwaysAskCalls: [Bool] = []
    var allowAuthenticate = true

    var totalCalls: Int { authenticateCalls + setAlwaysAskCalls.count }

    func authenticate(reason: String) -> Bool {
        authenticateCalls += 1
        return allowAuthenticate
    }

    func setAlwaysAsk(_ value: Bool, forKeyID keyID: String) {
        setAlwaysAskCalls.append(value)
    }
}

@MainActor
final class DeviceKeyDetailUIKitTests: XCTestCase {
    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func findView(in root: UIView, identifier: String) -> UIView? {
        findViews(in: root, identifier: identifier).first
    }

    private func detail(
        isFaceIdProtected: Bool = true,
        alwaysAsk: Bool = true,
        privateKeyAvailable: Bool = true
    ) -> DeviceKeyDetail {
        DeviceKeyDetail(
            id: "device-key-1",
            name: "iPhone key",
            typeLabel: "Device key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 \(KeyImportFixtures.ed25519PublicLineBase64)",
            installedOn: ["Studio"],
            isFaceIdProtected: isFaceIdProtected,
            alwaysAsk: alwaysAsk,
            privateKeyAvailable: privateKeyAvailable)
    }

    private func makeVC(
        _ detail: DeviceKeyDetail,
        gate: CountingDeviceKeyGate,
        onImportAgain: @escaping () -> Void = {}
    ) -> DeviceKeyDetailViewController {
        DeviceKeyDetailViewController(theme: .shinphonyDark, detail: detail, gate: gate, onImportAgain: onImportAgain)
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.pushViewController(vc, animated: false)
        return nav
    }

    func testOpeningDetailAndCopyingPublicKeyNeverCallsGate() throws {
        let gate = CountingDeviceKeyGate()
        let vc = makeVC(detail(), gate: gate)
        let nav = hostedNav(vc)
        _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()
        XCTAssertEqual(gate.totalCalls, 0)
        XCTAssertEqual(vc.title, "iPhone key")
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .always)
        let publicKey = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.public-key") as? UITextView)
        XCTAssertFalse(publicKey.isEditable)
        XCTAssertTrue(publicKey.isSelectable)
        let copy = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.copy") as? ShinButtonBase)
        copy.tapForTesting()
        XCTAssertEqual(gate.totalCalls, 0)
        XCTAssertEqual(UIPasteboard.general.string, "ssh-ed25519 \(KeyImportFixtures.ed25519PublicLineBase64)")
        let copied = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.copied"))
        XCTAssertFalse(copied.isHidden)
    }

    func testKeyWithoutFaceIDHasNoAlwaysAskSwitch() throws {
        let gate = CountingDeviceKeyGate()
        let vc = makeVC(detail(isFaceIdProtected: false, alwaysAsk: false), gate: gate)
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNil(findView(in: vc.view, identifier: "device-key-detail.always-ask"))
        let caption = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.faceid-caption") as? UILabel)
        XCTAssertTrue(caption.text?.contains("does not ask for Face ID") ?? false)
        XCTAssertEqual(gate.totalCalls, 0)
    }

    func testMissingPrivateKeyShowsNeedsReimportAndImportAgain() throws {
        let gate = CountingDeviceKeyGate()
        var importAgain = 0
        let vc = makeVC(detail(privateKeyAvailable: false), gate: gate, onImportAgain: { importAgain += 1 })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let heading = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.needs-reimport") as? UILabel)
        XCTAssertEqual(heading.text, "Needs re-import")
        let explanation = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.needs-reimport-explanation") as? UILabel)
        XCTAssertTrue(explanation.text?.contains("missing") ?? false)
        XCTAssertNil(findView(in: vc.view, identifier: "device-key-detail.always-ask"))
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.import-again") as? ShinButtonBase)
        XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
        button.tapForTesting()
        XCTAssertEqual(importAgain, 1)
        XCTAssertEqual(gate.totalCalls, 0)
        let row = DeviceKeyListRowView(theme: .shinphonyDark, detail: detail(privateKeyAvailable: false))
        let rowHost = UIViewController()
        rowHost.view.addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: rowHost.view.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: rowHost.view.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: rowHost.view.topAnchor),
        ])
        _ = HostRender.host(rowHost, size: CGSize(width: 393, height: 80), theme: .dark)
        let status = try XCTUnwrap(findView(in: row, identifier: "device-key-row.status") as? UILabel)
        XCTAssertEqual(status.text, "Needs re-import")
    }

    func testFaceIDKeyToggleAsksGateAndRevertsOnDenial() throws {
        let gate = CountingDeviceKeyGate()
        gate.allowAuthenticate = false
        let vc = makeVC(detail(), gate: gate)
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let row = try XCTUnwrap(findView(in: vc.view, identifier: "device-key-detail.always-ask") as? ShinSwitchRow)
        XCTAssertTrue(row.isRowOn)
        row.setRowOn(false)
        XCTAssertEqual(gate.authenticateCalls, 1)
        XCTAssertEqual(gate.setAlwaysAskCalls, [])
        XCTAssertTrue(row.isRowOn)
        gate.allowAuthenticate = true
        row.setRowOn(false)
        XCTAssertEqual(gate.setAlwaysAskCalls, [false])
        XCTAssertFalse(row.isRowOn)
    }

    func testDetailPagesRenderFourHostImagesInNavigationController() throws {
        var written = 0
        func render(_ name: String, _ detail: DeviceKeyDetail, _ theme: ShinTheme, _ style: HostRender.Theme) throws {
            let gate = CountingDeviceKeyGate()
            let vc = DeviceKeyDetailViewController(theme: theme, detail: detail, gate: gate, onImportAgain: {})
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: style)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .always, name)
            XCTAssertEqual(vc.title, "iPhone key", name)
            XCTAssertEqual(gate.totalCalls, 0, name)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: style, contentSizeCategory: .large)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "device-key-\(name)", to: directory)
            }
            written += 1
        }
        try render("faceid-dark", detail(), .shinphonyDark, .dark)
        try render("faceid-light", detail(), .solarizedLight, .light)
        try render("reimport-dark", detail(privateKeyAvailable: false), .shinphonyDark, .dark)
        try render("reimport-light", detail(privateKeyAvailable: false), .solarizedLight, .light)
        XCTAssertEqual(written, 4)
    }
}
#endif
