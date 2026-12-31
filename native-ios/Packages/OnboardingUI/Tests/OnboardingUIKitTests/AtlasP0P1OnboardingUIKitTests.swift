#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import ShinPairing
import UIKit
import XCTest
@testable import OnboardingUI

private struct AtlasFakePairingService: PairingServicing {
    let candidate: PairingCandidate
    func begin(_ invitation: SshPairInvitation) async throws -> PairingCandidate { candidate }
    func confirm(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer {
        ConnectedComputer(id: "c1", name: review.name, username: review.username, address: review.address, port: review.port)
    }
}

@MainActor
final class AtlasP0P1OnboardingUIKitTests: XCTestCase {
    private let candidate = PairingCandidate(
        name: "Studio", username: "dev", address: "studio.local", port: 22,
        pins: ["SHA256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"],
        sasCode: "233861")

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func find<T: UIView>(_ id: String, in root: UIView, as _: T.Type = UIView.self) -> T? {
        descendants(of: root).first { $0.accessibilityIdentifier == id } as? T
    }

    /// P1-1: Onboarding hero and pairing confirm screen use iPad copy and ipad.and.arrow.forward on .pad idiom.
    func testP1_1_OnboardingHeroAndPairingConfirmUseIPadCopyAndSymbolOnPadIdiom() throws {
        let model = OnboardingStartModel(
            prefs: MemoryOnboardingPrefs(), computers: 0,
            clock: { Date(timeIntervalSince1970: 1_795_000_000) }, commerce: { nil })
        model.refresh()
        let startVC = OnboardingStartViewController(theme: .appDark, model: model, callbacks: .init())
        startVC.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(startVC, size: CGSize(width: 834, height: 1194), theme: .dark)
        startVC.view.layoutIfNeeded()

        let heroBody = try XCTUnwrap(find("home.hero.body", in: startVC.view, as: UILabel.self))
        XCTAssertTrue((heroBody.text ?? "").contains("this iPad"), "Hero body should say this iPad: \(heroBody.text ?? "")")
        XCTAssertFalse((heroBody.text ?? "").contains("this phone"), "Hero body must not say this phone: \(heroBody.text ?? "")")

        let symbolContainer = try XCTUnwrap(find("home.hero.symbol", in: startVC.view))
        let symbolImageView = try XCTUnwrap(descendants(of: symbolContainer).compactMap { $0 as? UIImageView }.first)
        let imageDesc = String(describing: symbolImageView.image)
        XCTAssertTrue(
            imageDesc.contains("ipad.and.arrow.forward"),
            "Hero symbol on iPad must use ipad.and.arrow.forward, got \(imageDesc)")

        let confirmVC = PairingConfirmViewController(
            theme: .appDark, model: PairingFlowModel(), candidate: candidate,
            onConfirm: { _ in }, onSaveLater: {})
        confirmVC.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(confirmVC, size: CGSize(width: 834, height: 1194), theme: .dark)
        confirmVC.view.layoutIfNeeded()

        XCTAssertEqual(confirmVC.allowButton.configuration?.title, "Allow this iPad")
        let intro = try XCTUnwrap(find("pairing.confirm.intro", in: confirmVC.view, as: UILabel.self))
        XCTAssertTrue((intro.text ?? "").contains("this iPad"), "Confirm intro should say this iPad: \(intro.text ?? "")")
        XCTAssertFalse((intro.text ?? "").contains("this phone"), "Confirm intro must not say this phone: \(intro.text ?? "")")
    }

    /// P1-2: OpenSshImportViewController toggles Import bar button style between .plain (disabled) and .done (enabled).
    func testP1_2_OpenSshImportDisabledButtonUsesPlainStyleAndDoneWhenEnabled() throws {
        let vc = OpenSshImportViewController(
            theme: .appDark, existing: [], text: "", onImport: { _ in }, onCancel: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        let importItem = try XCTUnwrap(vc.importButton)
        XCTAssertFalse(importItem.isEnabled)
        XCTAssertEqual(importItem.style, .plain, "Disabled Import pill must use .plain style")

        vc.loadFile(contents: "Host prod\n  HostName 192.0.2.1\n  User dev\n")
        XCTAssertTrue(importItem.isEnabled)
        XCTAssertEqual(importItem.style, .done, "Enabled Import button restores .done style")

        vc.loadFile(contents: "")
        XCTAssertFalse(importItem.isEnabled)
        XCTAssertEqual(importItem.style, .plain, "Cleared Import button returns to .plain style")
    }

    /// P1-3: ConnectedSheetViewController uses .formSheet (~480x420) with custom fit detent;
    /// PairingFlowViewController uses .formSheet (540x640) and PairingPageSupport.scrollStack caps width at readableWidth.
    func testP1_3_ConnectedSheetAndPairingFlowUseFittedFormSheetAndReadableWidth() throws {
        let connected = ConnectedSheetViewController(
            theme: .appDark, primary: .turnOnNotifications, liveActivities: true) { _ in }
        XCTAssertEqual(connected.modalPresentationStyle, .formSheet)
        XCTAssertEqual(connected.preferredContentSize.width, 480, accuracy: 1)
        XCTAssertGreaterThanOrEqual(connected.preferredContentSize.height, 360)
        XCTAssertLessThanOrEqual(connected.preferredContentSize.height, 480)
        let connectedSheet = try XCTUnwrap(connected.sheetPresentationController)
        XCTAssertTrue(
            connectedSheet.detents.contains { $0.identifier != .medium && $0.identifier != .large },
            "ConnectedSheet should provide a custom fit detent")

        let flow = PairingFlowViewController(
            theme: .appDark, model: PairingFlowModel(),
            service: AtlasFakePairingService(candidate: candidate),
            onOpenSettings: { _ in }, onFinish: { _ in })
        XCTAssertEqual(flow.modalPresentationStyle, .formSheet)
        XCTAssertEqual(flow.preferredContentSize, CGSize(width: 540, height: 640))

        let install = PairingInstallViewController(theme: .appDark, model: PairingFlowModel(), onNext: {})
        _ = HostRender.host(install, size: CGSize(width: 1024, height: 768), theme: .dark)
        install.view.layoutIfNeeded()
        let nextButton = try XCTUnwrap(find("pairing.install.next", in: install.view))
        XCTAssertLessThanOrEqual(
            nextButton.bounds.width, CGFloat(ShinLayout.readableWidth) + 0.5,
            "PairingPageSupport.scrollStack must cap content width at readableWidth on wide canvases")
    }

    /// P1-4: OnboardingForm pins insetGrouped UITableView to view horizontal edges (not safeAreaLayoutGuide)
    /// so Duo preserves 16pt continuous card corners.
    func testP1_4_OnboardingFormPinsGroupedTableToViewHorizontalEdgesNotSafeArea() {
        let confirm = PairingConfirmViewController(
            theme: .appDark, model: PairingFlowModel(), candidate: candidate,
            onConfirm: { _ in }, onSaveLater: {})
        _ = HostRender.host(confirm, size: CGSize(width: 466, height: 678), theme: .dark)
        confirm.view.layoutIfNeeded()

        let safeGuide = confirm.view.safeAreaLayoutGuide
        let horizontal = confirm.view.constraints.filter { c in
            let involvesTable = (c.firstItem as AnyObject? === confirm.tableView || c.secondItem as AnyObject? === confirm.tableView)
            let isHorizontal = [.leading, .trailing, .left, .right, .centerX].contains(c.firstAttribute)
            return involvesTable && isHorizontal
        }
        let pinsToRawView = horizontal.filter {
            ($0.firstItem as AnyObject? === confirm.view) || ($0.secondItem as AnyObject? === confirm.view)
        }
        let pinsToSafeArea = horizontal.filter {
            ($0.firstItem as AnyObject? === safeGuide) || ($0.secondItem as AnyObject? === safeGuide)
        }
        XCTAssertGreaterThanOrEqual(pinsToRawView.count, 2)
        XCTAssertTrue(pinsToSafeArea.isEmpty)
    }

    func testFixB_P1_1_ImportHasExplicitDisabledTitleAttributes() throws {
        let theme = ShinTheme.appDark
        let vc = OpenSshImportViewController(theme: theme, existing: [], text: "", onImport: { _ in }, onCancel: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let item = try XCTUnwrap(vc.importButton)
        let attrs = try XCTUnwrap(item.titleTextAttributes(for: .disabled))
        XCTAssertEqual(attrs[.foregroundColor] as? UIColor, theme.text.withAlpha(0.42).uiColor)
        XCTAssertEqual(item.style, .plain)
    }
}
#endif
