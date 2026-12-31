#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinStore
import UIKit
import XCTest
@testable import ServerUI

@MainActor
private final class AtlasStubDeviceKeyGate: DeviceKeyGate {
    func authenticate(reason: String) -> Bool { true }
    func setAlwaysAsk(_ value: Bool, forKeyID keyID: String) {}
}

@MainActor
final class AtlasP0P1ServerUIKitTests: XCTestCase {
    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func label(withId id: String, in root: UIView) -> UILabel? {
        descendants(of: root).compactMap { $0 as? UILabel }.first { $0.accessibilityIdentifier == id }
    }

    /// P1-1: ServerUI DeviceKeyListViewController and DeviceKeyDetailViewController adapt copy to iPad on .pad idiom.
    func testP1_1_ServerUIUsesIPadCopyOnPadIdiom() throws {
        let emptyList = DeviceKeyListViewController(
            theme: .appDark, keys: [], onSelect: { _ in }, onAdd: {}, onDelete: { _ in })
        emptyList.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(emptyList, size: CGSize(width: 834, height: 1194), theme: .dark)
        let emptyMsg = try XCTUnwrap(label(withId: "device-key-list.empty-message", in: emptyList.view)?.text)
        XCTAssertTrue(emptyMsg.contains("this iPad"), "DeviceKeyList empty message should say this iPad: \(emptyMsg)")
        XCTAssertFalse(emptyMsg.contains("iPhone"), "DeviceKeyList empty message must not say iPhone: \(emptyMsg)")

        let gate = AtlasStubDeviceKeyGate()
        let missingKey = DeviceKeyDetail(
            id: "k1", name: "Work", typeLabel: "Device key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAA", installedOn: ["Studio"],
            isFaceIdProtected: false, alwaysAsk: false, privateKeyAvailable: false)
        let missingVC = DeviceKeyDetailViewController(
            theme: .appDark, detail: missingKey, gate: gate, onImportAgain: {})
        missingVC.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(missingVC, size: CGSize(width: 834, height: 1194), theme: .dark)
        missingVC.tableView.reloadData()
        missingVC.tableView.layoutIfNeeded()
        let explanation = try XCTUnwrap(
            label(withId: "device-key-detail.needs-reimport-explanation", in: missingVC.view)?.text)
        XCTAssertTrue(explanation.contains("this iPad"), "Missing-key explanation should say this iPad: \(explanation)")
        XCTAssertFalse(explanation.contains("iPhone"), "Missing-key explanation must not say iPhone: \(explanation)")

        let unprotected = DeviceKeyDetail(
            id: "k2", name: "Work", typeLabel: "Device key",
            fingerprint: "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
            publicKeyLine: "ssh-ed25519 BBBB", installedOn: ["Studio"],
            isFaceIdProtected: false, alwaysAsk: false, privateKeyAvailable: true)
        let unprotectedVC = DeviceKeyDetailViewController(
            theme: .appDark, detail: unprotected, gate: gate, onImportAgain: {})
        unprotectedVC.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(unprotectedVC, size: CGSize(width: 834, height: 1194), theme: .dark)
        unprotectedVC.tableView.reloadData()
        unprotectedVC.tableView.layoutIfNeeded()
        let allTexts = descendants(of: unprotectedVC.view).compactMap { ($0 as? UILabel)?.text }.joined(separator: " ")
        XCTAssertTrue(allTexts.contains("this iPad"), "Unprotected Face ID caption should say this iPad: \(allTexts)")
        XCTAssertFalse(allTexts.contains("this iPhone"), "Unprotected Face ID caption must not say this iPhone: \(allTexts)")
    }

    /// P1-4: ServerDesign.pinGroupedTable pins insetGrouped UITableView to view.leadingAnchor/trailingAnchor
    /// so UIKit preserves 16pt continuous card corners on iPhone Duo.
    func testP1_4_ServerGroupedTablePinsToViewHorizontalEdgesNotSafeArea() {
        let entries = [
            KnownHostEntry(
                host: "prod.example.internal", port: 22, keyType: "ssh-ed25519",
                fingerprint: "SHA256:9xKm3pQ8rV2wY5zB7nC4dF1gH6jL0mN3pQ8rS2tU5vW",
                trustedAt: "2026-12-18T10:15:00Z"),
        ]
        let vc = KnownHostsViewController(theme: .appDark, model: KnownHostsListModel(entries: entries))
        _ = HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        vc.view.layoutIfNeeded()

        let safeGuide = vc.view.safeAreaLayoutGuide
        let horizontal = vc.view.constraints.filter { c in
            let involvesTable = (c.firstItem as AnyObject? === vc.tableView || c.secondItem as AnyObject? === vc.tableView)
            let isHorizontal = [.leading, .trailing, .left, .right, .centerX].contains(c.firstAttribute)
            return involvesTable && isHorizontal
        }
        let pinsToRawView = horizontal.filter {
            ($0.firstItem as AnyObject? === vc.view) || ($0.secondItem as AnyObject? === vc.view)
        }
        let pinsToSafeArea = horizontal.filter {
            ($0.firstItem as AnyObject? === safeGuide) || ($0.secondItem as AnyObject? === safeGuide)
        }
        XCTAssertGreaterThanOrEqual(
            pinsToRawView.count, 2,
            "insetGrouped tableView must pin horizontal edges to view (not safeAreaLayoutGuide) so Duo keeps 16pt corners")
        XCTAssertTrue(
            pinsToSafeArea.isEmpty,
            "insetGrouped tableView must not pin horizontal edges to safeAreaLayoutGuide (found \(pinsToSafeArea))")
    }

    /// P1-7: KnownHostsViewController formats ISO-8601 trustedAt as a concise human date ("Dec 18, 2026")
    /// instead of raw "2026-12-18T10:15:00Z".
    func testP1_7_KnownHostsFormatsIsoTimestampAsHumanDate() throws {
        let entries = [
            KnownHostEntry(
                host: "prod.example.internal", port: 22, keyType: "ssh-ed25519",
                fingerprint: "SHA256:9xKm3pQ8rV2wY5zB7nC4dF1gH6jL0mN3pQ8rS2tU5vW",
                trustedAt: "2026-12-18T10:15:00Z"),
            KnownHostEntry(
                host: "staging.example.internal", port: 22, keyType: "ssh-ed25519",
                fingerprint: "SHA256:2aBc4dEf6gHi8jKl0mNo2pQr4sTu6vWx8yZa0bCd2eF",
                trustedAt: "2026-12-19T14:30:00Z"),
        ]
        let vc = KnownHostsViewController(theme: .appDark, model: KnownHostsListModel(entries: entries))
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.tableView.reloadData()
        vc.view.layoutIfNeeded()

        let time0 = try XCTUnwrap(label(withId: "known-hosts.row-0.time", in: vc.view))
        let time1 = try XCTUnwrap(label(withId: "known-hosts.row-1.time", in: vc.view))
        XCTAssertEqual(time0.text, "Dec 18, 2026")
        XCTAssertEqual(time1.text, "Dec 19, 2026")
        XCTAssertFalse((time0.text ?? "").contains("T10:15:00Z"))

        if let dir = HostRender.outputDirectory {
            for (name, style, theme) in [("dark", HostRender.Theme.dark, ShinTheme.appDark),
                                         ("light", HostRender.Theme.light, ShinTheme.appLight)] {
                let renderVC = KnownHostsViewController(theme: theme, model: KnownHostsListModel(entries: entries))
                let png = try HostRender.png(of: renderVC, size: HostRender.Device.iPhone.size, theme: style)
                try HostRender.write(png, name: "atlas-server-known-hosts-\(name)", to: dir)
            }
        }
    }
}
#endif
