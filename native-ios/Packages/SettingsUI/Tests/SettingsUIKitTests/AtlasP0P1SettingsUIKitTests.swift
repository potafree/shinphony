#if canImport(UIKit)
import Foundation
import HostRender
import ShinAuth
import ShinDesign
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

@MainActor
final class AtlasP0P1SettingsUIKitTests: XCTestCase {
    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func labels(in view: UIView) -> [UILabel] {
        descendants(of: view).compactMap { $0 as? UILabel }
    }

    private func findCell(in view: UIView, identifier: String) -> UITableViewCell? {
        descendants(of: view).compactMap { $0 as? UITableViewCell }
            .first { $0.accessibilityIdentifier == identifier }
    }

    /// P0-1: Terminal settings Blink row embeds ShinSwitch inside contentView beside a visible Blink label,
    /// never as cell.accessoryView (which pins the Auto Layout switch at (0,0) on top of "Blink").
    func testP0_1_TerminalBlinkRowEmbedsSwitchInContentViewNotAccessoryView() async throws {
        let model = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())),
            applier: nil)
        await model.load()
        let vc = TerminalSettingsViewController(
            theme: .appDark, model: model, fonts: TerminalFontProvider(fontDirectory: nil))
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.tableView.reloadData()
        vc.tableView.layoutIfNeeded()

        let section = TerminalSettingsViewController.Section.cursor.rawValue
        let indexPath = IndexPath(row: TerminalCursorStyle.allCases.count, section: section)
        let cell = try XCTUnwrap(vc.tableView.cellForRow(at: indexPath))
        cell.layoutIfNeeded()

        XCTAssertNil(cell.accessoryView, "ShinSwitch must not be assigned to cell.accessoryView")
        XCTAssertTrue(vc.blinkSwitch.isDescendant(of: cell.contentView), "blinkSwitch must live in cell.contentView")

        let blinkLabel = try XCTUnwrap(
            labels(in: cell.contentView).first { $0.text == "Blink" },
            "Blink title label must be embedded in cell.contentView")
        let labelFrame = blinkLabel.convert(blinkLabel.bounds, to: cell.contentView)
        let switchFrame = vc.blinkSwitch.convert(vc.blinkSwitch.bounds, to: cell.contentView)
        XCTAssertFalse(labelFrame.intersects(switchFrame), "Blink label and switch must not overlap")
        XCTAssertLessThanOrEqual(labelFrame.maxX, switchFrame.minX + 0.5, "Blink label leads the switch")
        XCTAssertGreaterThan(switchFrame.minX, cell.contentView.bounds.midX, "switch is trailing-aligned")

        let before = model.current.cursorBlink
        vc.blinkSwitch.tapForTesting()
        XCTAssertEqual(model.current.cursorBlink, !before)

        if let dir = HostRender.outputDirectory {
            for (name, style, theme) in [("dark", HostRender.Theme.dark, ShinTheme.appDark),
                                         ("light", HostRender.Theme.light, ShinTheme.appLight)] {
                let renderVC = TerminalSettingsViewController(
                    theme: theme, model: model, fonts: TerminalFontProvider(fontDirectory: nil))
                let png = try HostRender.png(of: renderVC, size: CGSize(width: 393, height: 920), theme: style)
                try HostRender.write(png, name: "atlas-settings-terminal-\(name)", to: dir)
            }
        }
    }

    /// P0-2: LicenceDetailViewController pins its textView horizontally to safeAreaLayoutGuide
    /// so text clears iPhone Duo's ~68pt right system status rail.
    func testP0_2_LicenceDetailTextViewRespectsDuoRightSafeArea() throws {
        let entry = LicenceEntry(
            name: "libghostty-vt",
            text: "MIT License\n\nPermission is hereby granted, free of charge, to any person obtaining a copy of this software.")
        let vc = LicenceDetailViewController(theme: .appDark, entry: entry)
        _ = HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        vc.view.layoutIfNeeded()

        let textView = try XCTUnwrap(descendants(of: vc.view).compactMap { $0 as? UITextView }.first)
        let safeGuide = vc.view.safeAreaLayoutGuide
        let horizontal = vc.view.constraints.filter { c in
            let involvesText = (c.firstItem as AnyObject? === textView || c.secondItem as AnyObject? === textView)
            let isHorizontal = [.leading, .trailing, .left, .right, .centerX, .width].contains(c.firstAttribute)
            return involvesText && isHorizontal
        }
        let pinsToSafeArea = horizontal.filter {
            ($0.firstItem as AnyObject? === safeGuide) || ($0.secondItem as AnyObject? === safeGuide)
        }
        let pinsToRawView = horizontal.filter {
            ($0.firstItem as AnyObject? === vc.view) || ($0.secondItem as AnyObject? === vc.view)
        }
        XCTAssertGreaterThanOrEqual(
            pinsToSafeArea.count, 3,
            "LicenceDetail textView must constrain horizontally to safeAreaLayoutGuide (found \(pinsToSafeArea.count))")
        XCTAssertTrue(
            pinsToRawView.isEmpty,
            "LicenceDetail textView must not pin horizontal edges/width to raw view (found \(pinsToRawView))")
    }

    /// P1-1: Voice, Notifications, NotificationPreview, and Security copy adapts to iPad on .pad idiom.
    func testP1_1_SettingsPagesUseIPadCopyOnPadIdiom() async throws {
        let (voiceModel, _) = await VoiceSettingsFixtures.model()
        let voiceVC = VoiceSettingsViewController(theme: .appDark, model: voiceModel)
        voiceVC.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(voiceVC, size: CGSize(width: 834, height: 1194), theme: .dark)
        voiceVC.tableView.reloadData()
        voiceVC.tableView.layoutIfNeeded()
        let langFooter = voiceVC.tableView(voiceVC.tableView, viewForFooterInSection: 2)
        let langText = langFooter.map { labels(in: $0).compactMap(\.text).joined(separator: " ") } ?? ""
        XCTAssertTrue(langText.contains("iPad"), "Voice language footer should say iPad on pad: \(langText)")
        XCTAssertFalse(langText.contains("iPhone"), "Voice language footer must not say iPhone on pad: \(langText)")

        let notifyModel = NotificationSettingsModel(
            hosts: [], freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true, actions: NotificationSettingsActions())
        let notifyVC = NotificationsViewController(theme: .appDark, model: notifyModel)
        notifyVC.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(notifyVC, size: CGSize(width: 834, height: 1194), theme: .dark)
        notifyVC.tableView.reloadData()
        notifyVC.tableView.layoutIfNeeded()
        let reregister = try XCTUnwrap(findCell(in: notifyVC.view, identifier: "notifications.reregister"))
        let reregisterConfig = try XCTUnwrap(reregister.contentConfiguration as? UIListContentConfiguration)
        XCTAssertEqual(reregisterConfig.text, "Re-register this iPad")

        let previewModel = NotificationPreviewSettingsModel(
            store: KeychainNotificationPreviewStore(store: KeychainStore(backend: InMemoryKeychainBackend())))
        await previewModel.load()
        let previewVC = NotificationPreviewPickerViewController(theme: .appDark, model: previewModel)
        previewVC.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(previewVC, size: CGSize(width: 834, height: 1194), theme: .dark)
        let previewFooter = try XCTUnwrap(previewVC.tableView(previewVC.tableView, titleForFooterInSection: 0))
        XCTAssertTrue(previewFooter.contains("this iPad"), "Preview footer should say this iPad on pad: \(previewFooter)")
        XCTAssertFalse(previewFooter.contains("iPhone"), "Preview footer must not say iPhone on pad: \(previewFooter)")

        let secStore = SecurityMemoryStore(.ok(StoredBiometricValues(enabled: false, policy: .keepWhileOpen)))
        let secModel = SecuritySettingsModel(store: secStore, confirm: { true })
        await secModel.load()
        let secVC = SecurityViewController(theme: .appDark, model: secModel)
        secVC.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(secVC, size: CGSize(width: 834, height: 1194), theme: .dark)
        secVC.tableView.reloadData()
        secVC.tableView.layoutIfNeeded()
        let secFooterView = secVC.tableView(secVC.tableView, viewForFooterInSection: 0)
        let secFooterText = secFooterView.map { labels(in: $0).compactMap(\.text).joined(separator: " ") } ?? ""
        XCTAssertTrue(secFooterText.contains("iPad"), "Security risk footer should say iPad on pad: \(secFooterText)")
        XCTAssertFalse(secFooterText.contains("iPhone"), "Security risk footer must not say iPhone on pad: \(secFooterText)")

        let policyVC = BiometricPolicyViewController(theme: .appDark, model: secModel)
        policyVC.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(policyVC, size: CGSize(width: 834, height: 1194), theme: .dark)
        policyVC.tableView.reloadData()
        policyVC.tableView.layoutIfNeeded()
        let keepCell = policyVC.tableView(policyVC.tableView, cellForRowAt: IndexPath(row: 2, section: 0))
        let keepConfig = try XCTUnwrap(keepCell.contentConfiguration as? UIListContentConfiguration)
        let keepDetail = keepConfig.secondaryText ?? ""
        XCTAssertTrue(keepDetail.contains("this iPad"), "Policy detail should say this iPad on pad: \(keepDetail)")
        XCTAssertFalse(keepDetail.contains("iPhone"), "Policy detail must not say iPhone on pad: \(keepDetail)")
    }

    /// P1-2: VoiceSettingsViewController toggles Save bar button style between .plain (disabled) and .done (enabled).
    func testP1_2_VoiceSettingsDisabledSaveButtonUsesPlainStyle() async {
        let (model, _) = await VoiceSettingsFixtures.model()
        let vc = VoiceSettingsViewController(theme: .appDark, model: model)
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        XCTAssertFalse(vc.saveButton.isEnabled)
        XCTAssertEqual(vc.saveButton.style, .plain, "Disabled Save pill must use .plain style for dark-mode contrast")

        model.setSkipPreview(!model.settings.skipPreview)
        vc.reloadForModelChange()
        XCTAssertTrue(vc.saveButton.isEnabled)
        XCTAssertEqual(vc.saveButton.style, .done, "Enabled Save button restores .done style")
    }
}
#endif
