#if canImport(UIKit)
import HostRender
import ShinDesign
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class HcMessageInspectSheetUIKitTests: XCTestCase {
    func testMenuOffersReadMessageOnlyForHcSelection() throws {
        for (text, expected) in [("plain", false), ("<hc>Done</hc>", true)] {
            let page = try PageFixtures.page(theme: .appDark)
            PageFixtures.host(page, device: .iPhone)
            page.terminalView.feed(Data(text.utf8))
            page.terminalView.controller.selectAll()
            let interaction = try XCTUnwrap(page.terminalView.interactions.compactMap { $0 as? UIEditMenuInteraction }.first)
            let menu = page.terminalView.editMenuInteraction(interaction,
                menuFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero), suggestedActions: [])
            XCTAssertEqual(menu?.children.contains { $0.title == "Read Message" }, expected)
        }
    }

    func testInspectSheetCopiesCleanBodyOrOriginalWithoutUntrustedActions() throws {
        let raw = "<hc from='t7 review' reach='later'>Done.</hc>"
        let sheet = try XCTUnwrap(HcMessageInspectSheet(text: raw, theme: .appDark))
        XCTAssertEqual(sheet.copyBodyText, "Done.")
        XCTAssertEqual(sheet.copyOriginalText, raw)
        sheet.loadViewIfNeeded()
        XCTAssertEqual(sheet.bodyView.dataDetectorTypes, [])
    }
    func testInspectRenderMatrix() throws {
        guard let directory = HostRender.outputDirectory else { return }
        for appearance in HostRender.Theme.allCases {
            for (name, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge)] {
                let raw = "<hc from='t7 review' reach='Contact the sender for details'>Please review the updated implementation and confirm the tests.</hc>"
                let sheet = try XCTUnwrap(HcMessageInspectSheet(text: raw, theme: appearance == .dark ? .appDark : .appLight))
                let data = try HostRender.png(of: sheet, size: CGSize(width: 393, height: 500), theme: appearance, contentSizeCategory: category)
                try HostRender.write(data, name: "pr2b-inspect-\(appearance.rawValue)-\(name)", to: directory)
                let disclosure = try XCTUnwrap(sheet.view.allSubviews.compactMap { $0 as? HerdrPanelDisclosureButton }.first)
                disclosure.sendActions(for: .touchUpInside)
                sheet.view.layoutIfNeeded()
                XCTAssertTrue(sheet.view.allSubviews.compactMap { $0 as? UILabel }
                    .contains { $0.text == "Contact the sender for details" && !$0.isHidden })
                if category.isAccessibilityCategory {
                    let scroll = try XCTUnwrap(sheet.view.subviews.compactMap { $0 as? UIScrollView }.first)
                    scroll.setContentOffset(CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)), animated: false)
                }
                let expanded = try HostRender.png(of: sheet, size: CGSize(width: 393, height: 500),
                                                 theme: appearance, contentSizeCategory: category)
                try HostRender.write(expanded, name: "pr2b-inspect-\(appearance.rawValue)-\(name)-expanded", to: directory)

            }
        }
    }

}
#endif
