#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import ShinModels
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

/// F6 (#756, spec B7): the attachment sheets are system sheets holding an
/// inset-grouped table and a native segmented control; the voice preview has
/// a navigation bar, a segmented style control and glass buttons that stack
/// at accessibility sizes; the capsule's Done is a 44 pt target.
@MainActor
final class F6SheetsUIKitTests: XCTestCase {
    private func offer(_ stored: ShinFiles.AttachmentQuality = .smaller, video: String? = "20 MB → about 7 MB")
        -> AttachmentQualityOffer {
        AttachmentQualityOffer(stored: stored, videoSizeLine: video, fileCount: 3)
    }

    private func identifiers(in view: UIView) -> Set<String> {
        var result: Set<String> = []
        if let id = view.accessibilityIdentifier, !id.isEmpty { result.insert(id) }
        for subview in view.subviews { result.formUnion(identifiers(in: subview)) }
        return result
    }

    // MARK: - Attachment sheets

    func testAttachmentSheetsAreSystemSheetsWithoutAHandMadeDimLayer() throws {
        let sheets: [AttachmentSheetViewController] = [
            AttachmentPickerSheetViewController(theme: .appLight, hasClipboardImage: true),
            AttachmentQualitySheetViewController(theme: .appLight, offer: offer())
        ]
        for sheet in sheets {
            let nav = sheet.makePresentation()
            XCTAssertTrue(nav.viewControllers.first === sheet)
            XCTAssertNotEqual(nav.modalPresentationStyle, .overFullScreen)
            let controller = try XCTUnwrap(nav.sheetPresentationController, "\(type(of: sheet))")
            XCTAssertTrue(controller.prefersGrabberVisible)
            XCTAssertFalse(controller.detents.isEmpty)
            HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .light)
            XCTAssertFalse(identifiers(in: nav.view).contains("terminal.attachment.sheet.dim"))
            XCTAssertEqual(sheet.tableView.style, .insetGrouped)
            XCTAssertEqual(sheet.view.backgroundColor, ShinTheme.appLight.groupedListBackground.uiColor)
            XCTAssertNotNil(sheet.navigationItem.leftBarButtonItem, "Cancel")
        }
    }

    func testTheSheetHeightFitsItsContent() throws {
        let picker = AttachmentPickerSheetViewController(theme: .appLight, hasClipboardImage: false)
        let nav = picker.makePresentation()
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .light)
        let height = picker.fittingSheetHeight(width: HostRender.Device.iPhone.size.width)
        XCTAssertGreaterThan(height, 150)
        XCTAssertLessThan(height, HostRender.Device.iPhone.size.height * 0.55, "two rows do not need half the screen")
    }

    func testThePickerListsOneRowPerSourceAndChoosesTheTappedOne() throws {
        let sheet = AttachmentPickerSheetViewController(theme: .appDark, hasClipboardImage: true)
        var selected: [AttachmentPickerSource] = []
        var dismissed = 0
        sheet.onSelect = { selected.append($0) }
        sheet.onDismiss = { dismissed += 1 }
        HostRender.host(sheet.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(sheet.title, "Attach to Terminal")
        XCTAssertEqual(sheet.tableView.numberOfRows(inSection: 0), 4)
        for (index, item) in sheet.items.enumerated() {
            let cell = try XCTUnwrap(sheet.tableView.cellForRow(at: IndexPath(row: index, section: 0)))
            XCTAssertEqual(cell.accessibilityIdentifier, "terminal.attachment.picker.\(item.source.rawValue)")
            XCTAssertGreaterThanOrEqual(cell.bounds.height, 44)
            let content = try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
            XCTAssertEqual(content.text, item.title)
            XCTAssertEqual(content.secondaryText, item.detail)
            XCTAssertNotNil(content.image, item.title)
        }
        sheet.tableView(sheet.tableView, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(selected, [.photos])
        XCTAssertEqual(dismissed, 0, "a choice is not a dismissal")
    }

    func testCancelOnEitherSheetReportsADismissal() throws {
        let picker = AttachmentPickerSheetViewController(theme: .appDark, hasClipboardImage: false)
        let quality = AttachmentQualitySheetViewController(theme: .appDark, offer: offer())
        for sheet in [picker, quality] as [AttachmentSheetViewController] {
            var dismissed = 0
            sheet.onDismiss = { dismissed += 1 }
            HostRender.host(sheet.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark)
            sheet.dismissSheet()
            XCTAssertEqual(dismissed, 1, "\(type(of: sheet))")
        }
    }

    func testTheQualitySheetUsesANativeSegmentedControlWithCancelAndDone() throws {
        let sheet = AttachmentQualitySheetViewController(theme: .appLight, offer: offer(.original))
        var chosen: [ShinFiles.AttachmentQuality] = []
        sheet.onChoose = { chosen.append($0) }
        HostRender.host(sheet.makePresentation(), size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(sheet.title, "Photo & Video Size")
        let control: UISegmentedControl = sheet.qualityControl
        XCTAssertEqual(
            control.titleTextAttributes(for: .normal)?[.foregroundColor] as? UIColor,
            ShinTheme.appLight.textSecondary.uiColor, "titles are readable in the theme, not the system default")
        XCTAssertEqual(control.numberOfSegments, 2)
        XCTAssertEqual(control.titleForSegment(at: 0), "Smaller")
        XCTAssertEqual(control.titleForSegment(at: 1), "Original")
        XCTAssertEqual(control.selectedSegmentIndex, 1)
        XCTAssertEqual(control.accessibilityIdentifier, "terminal.attachment.quality.control")
        XCTAssertEqual(sheet.detailLabel.text, "Exactly what you picked, location included.")
        XCTAssertEqual(sheet.videoLabel.text, "20 MB → about 7 MB")

        control.selectedSegmentIndex = 0
        control.sendActions(for: .valueChanged)
        XCTAssertEqual(sheet.selection, .smaller)
        XCTAssertTrue(sheet.detailLabel.text?.contains("JPEG") ?? false)

        XCTAssertEqual(sheet.navigationItem.leftBarButtonItem?.accessibilityIdentifier,
                       "terminal.attachment.quality.cancel")
        XCTAssertEqual(sheet.navigationItem.rightBarButtonItem?.accessibilityIdentifier,
                       "terminal.attachment.quality.done")
        sheet.confirm()
        XCTAssertEqual(chosen, [.smaller])
    }

    // MARK: - Voice preview

    private func preview(
        theme: ShinTheme = .appDark, settings: VoiceSettings = VoiceFixtures.settings(post: true)
    ) -> VoicePreviewSheetViewController {
        VoicePreviewSheetViewController(
            theme: theme, result: VoiceFixtures.result(settings: settings), service: FakeVoiceService(),
            target: "Mac mini · shell", onInsert: { _, _ in nil })
    }

    func testThePreviewHasANavigationBarTitleAndCancelInsteadOfACustomHeader() throws {
        let vc = preview()
        let nav = vc.makePresentation()
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(nav.viewControllers.first === vc)
        XCTAssertEqual(vc.title, "Voice Input")
        let cancel = try XCTUnwrap(vc.navigationItem.leftBarButtonItem)
        XCTAssertEqual(cancel.accessibilityIdentifier, "voice.preview.close")
        XCTAssertEqual(cancel.accessibilityLabel, "Discard")
        XCTAssertNil(VoiceFixtures.label("Voice input", in: vc.view), "no hand-made title in the content")
        XCTAssertEqual(vc.view.backgroundColor, ShinTheme.appDark.groupedListBackground.uiColor)
        let controller = try XCTUnwrap(nav.sheetPresentationController)
        XCTAssertTrue(controller.prefersGrabberVisible)
    }

    func testStylesAreANativeSegmentedControl() async throws {
        let vc = preview()
        HostRender.host(vc.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark)
        let control: UISegmentedControl = vc.styleControl
        let styles = VoiceFixtures.settings(post: true).availableStyles
        XCTAssertEqual(control.numberOfSegments, styles.count)
        XCTAssertEqual(control.titleForSegment(at: 0), styles[0].name)
        XCTAssertEqual(control.selectedSegmentIndex, 0)
        XCTAssertEqual(control.accessibilityIdentifier, "voice.preview.styles")
        XCTAssertFalse(control.isHidden)
        await vc.selectStyle(styles[1].id)
        XCTAssertEqual(control.selectedSegmentIndex, 1)

        let plain = preview(settings: VoiceFixtures.settings(post: false))
        HostRender.host(plain.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(plain.styleControl.isHidden, "only Original: no style control")
    }

    func testInsertButtonsAreGlassAndStackAtAccessibilitySizes() throws {
        let regular = preview()
        HostRender.host(regular.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark)
        let insert: ShinGlassButton = regular.insertButton
        let insertAndEnter: ShinGlassButton = regular.insertAndEnterButton
        XCTAssertTrue(insert.prominent)
        XCTAssertFalse(insertAndEnter.prominent)
        XCTAssertEqual(regular.buttonsRow.axis, .horizontal)
        XCTAssertGreaterThanOrEqual(insert.bounds.height, 44)

        let large = preview()
        HostRender.host(large.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark,
                        contentSizeCategory: .accessibilityExtraLarge)
        XCTAssertEqual(large.buttonsRow.axis, .vertical)
        XCTAssertTrue(large.buttonsRow.arrangedSubviews.first === large.insertButton,
                      "stacked: the primary action comes first")
        XCTAssertGreaterThanOrEqual(large.insertButton.bounds.width, large.buttonsRow.bounds.width - 1)
    }

    func testTheCapsuleDoneButtonIsAFortyFourPointTarget() async throws {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceFixtures.controller(recorder: recorder)
        try await controller.begin(hold: false)
        await VoiceFixtures.settleAsync()
        let capsule = VoiceCapsuleView(theme: .appDark, controller: controller)
        let host = UIViewController()
        host.view.addSubview(capsule)
        NSLayoutConstraint.activate([
            capsule.centerXAnchor.constraint(equalTo: host.view.centerXAnchor),
            capsule.centerYAnchor.constraint(equalTo: host.view.centerYAnchor),
            capsule.widthAnchor.constraint(equalToConstant: 360)
        ])
        HostRender.host(host, size: HostRender.Device.iPhone.size, theme: .dark)
        capsule.refresh()
        host.view.layoutIfNeeded()
        XCTAssertFalse(capsule.doneButton.isHidden)
        XCTAssertGreaterThanOrEqual(capsule.doneButton.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(capsule.doneButton.bounds.width, 44)
        await controller.cancel()
    }

    func testStyleNamesAreNeverTruncatedAtAccessibilitySizes() throws {
        let vc = preview()
        HostRender.host(vc.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark,
                        contentSizeCategory: .accessibilityExtraLarge)
        vc.view.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(vc.styleControl.bounds.width, vc.styleControl.naturalWidth() - 1,
                                    "the control is as wide as its titles and scrolls")
        XCTAssertGreaterThan(vc.styleControl.bounds.width, vc.stylesRow.bounds.width)
    }

    // MARK: round 2 (review-round-01)

    private func labels(in view: UIView) -> [UILabel] {
        view.subviews.flatMap { ($0 as? UILabel).map { [$0] } ?? labels(in: $0) }
    }

    /// Four styles do not fit a phone: the row scrolls, and the edge with more styles fades out so a cut name
    /// ("To Englis") reads as "there is more", not as a clipped label.
    func testStyleRowFadesTheEdgeThatHasMoreStyles() throws {
        let vc = preview()
        HostRender.host(vc.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertGreaterThan(vc.styleControl.bounds.width, vc.stylesRow.bounds.width, "fixture: the styles overflow")
        XCTAssertTrue(vc.stylesFadeTrailing, "more styles to the right")
        XCTAssertFalse(vc.stylesFadeLeading, "nothing to the left at rest")
        XCTAssertNotNil(vc.stylesRow.layer.mask)
        for label in labels(in: vc.styleControl) where !(label.text ?? "").isEmpty {
            XCTAssertGreaterThanOrEqual(label.bounds.width, label.intrinsicContentSize.width - 1, label.text ?? "")
        }

        let ipad = preview()
        HostRender.host(ipad.makePresentation(), size: HostRender.Device.iPad.size, theme: .dark)
        ipad.view.layoutIfNeeded()
        XCTAssertFalse(ipad.stylesFadeTrailing, "everything fits: no fade")
        XCTAssertNil(ipad.stylesRow.layer.mask)
    }

    /// The two actions follow Dynamic Type up to the glass buttons' cap, and no style name is cut inside its
    /// segment at the largest size.
    func testInsertTitlesAndStyleNamesFollowDynamicType() throws {
        let regular = preview()
        HostRender.host(regular.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark)
        let large = preview()
        HostRender.host(large.makePresentation(), size: HostRender.Device.iPhone.size, theme: .dark,
                        contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        large.view.layoutIfNeeded()
        let cap = ShinGlassButton.maximumContentSizeCategory
        for (small, big, role) in [(regular.insertButton, large.insertButton, ShinTextRole.headline),
                                   (regular.insertAndEnterButton, large.insertAndEnterButton, .body)] {
            let wanted = ShinTypography.font(for: role, category: cap).pointSize
            let smallSize = try XCTUnwrap(small.titleLabel?.font.pointSize)
            let bigSize = try XCTUnwrap(big.titleLabel?.font.pointSize)
            XCTAssertEqual(bigSize, wanted, accuracy: 0.5, "title font at the cap")
            XCTAssertGreaterThan(bigSize, smallSize + 2)
            let title = try XCTUnwrap(big.titleLabel)
            XCTAssertGreaterThanOrEqual(title.bounds.height, title.font.lineHeight - 1, "drawn at that size")
        }
        for label in labels(in: large.styleControl) where !(label.text ?? "").isEmpty {
            XCTAssertGreaterThanOrEqual(label.bounds.width, label.intrinsicContentSize.width - 1, label.text ?? "")
        }
    }

    func testSheetFootersAreNotTruncatedAtAccessibilitySizes() throws {
        for width in [320.0, 393.0] {
            let picker = AttachmentPickerSheetViewController(theme: .appDark, hasClipboardImage: true)
            // Tall enough that the footer under four AX3 rows is laid out.
            HostRender.host(picker, size: CGSize(width: width, height: 2400), theme: .dark,
                            contentSizeCategory: .accessibilityExtraLarge)
            let footer = try XCTUnwrap(picker.tableView(picker.tableView, viewForFooterInSection: 0))
            let label = try XCTUnwrap(footer.subviews.first as? UILabel)
            let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
            XCTAssertGreaterThan(label.bounds.width, 0)
            XCTAssertGreaterThanOrEqual(label.bounds.height, needed - 0.5, "width \(width)")
        }
    }

    // MARK: - Tier A renders

    func testHostRendersTheSheetsOnPhoneAndPadInBothThemesAndSizes() throws {
        var written: Set<String> = []
        for device in [HostRender.Device.iPhone, .iPad] {
            for theme in [ShinTheme.appLight, .appDark] {
                for (sizeName, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraExtraExtraLarge)] {
                    let host: HostRender.Theme = theme.isDark ? .dark : .light
                    let picker = AttachmentPickerSheetViewController(theme: theme, hasClipboardImage: true)
                    let quality = AttachmentQualitySheetViewController(theme: theme, offer: offer())
                    let voice = VoicePreviewSheetViewController(
                        theme: theme,
                        result: VoiceFixtures.result(
                            original: "deploy the release branch to staging and ping me",
                            text: "Deploy the release branch to staging and ping me.",
                            style: VoiceSettings.builtInStyles[1],
                            settings: VoiceFixtures.settings(post: true)),
                        service: FakeVoiceService(), target: "Mac mini · shell",
                        glassEnvironment: ShinGlassEnvironment(
                            glassAvailable: false, reduceTransparency: false, increaseContrast: false),
                        onInsert: { _, _ in nil })
                    let scenes: [(String, F6SheetScene)] = [
                        ("attach-picker", F6SheetScene(sheet: picker.makePresentation()) {
                            picker.fittingSheetHeight(width: $0)
                        }),
                        ("attach-quality", F6SheetScene(sheet: quality.makePresentation()) {
                            quality.fittingSheetHeight(width: $0)
                        }),
                        ("voice-preview", F6SheetScene(sheet: voice.makePresentation()) {
                            voice.fittingSheetHeight(width: $0)
                        })
                    ]
                    for (sceneName, scene) in scenes {
                        let data = try HostRender.png(
                            of: scene, size: device.size, theme: host, contentSizeCategory: category)
                        XCTAssertGreaterThan(data.count, 5000)
                        let name = "f6-\(sceneName)-\(device.name)-\(host.rawValue)-\(sizeName)"
                        if let directory = HostRender.outputDirectory {
                            try HostRender.write(data, name: name, to: directory)
                        }
                        written.insert(name)
                    }
                }
            }
        }
        XCTAssertEqual(written.count, 24)
    }
}
#endif
