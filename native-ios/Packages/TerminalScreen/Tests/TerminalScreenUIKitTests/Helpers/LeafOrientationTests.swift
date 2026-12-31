#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class LeafOrientationTests: XCTestCase {
    func testTopBarLineageAddsZeroResizeOrRpc() throws {
        let page = try PageFixtures.page(theme: .appDark, session: HerdrHelpersFixtures.session(manager: .hc))
        HostRender.host(page, size: CGSize(width: 393, height: 669), theme: .dark)
        PageFixtures.settle(page.view)
        let height = page.topBar.bounds.height
        let rows = page.terminalView.terminal.rows
        var resize = 0
        page.terminalView.controller.onDidReportResize = { _, _ in resize += 1 }
        page.topBar.setLineage(.init(parentTitle: "Parent", rootTitle: "Root", hostTitle: "Host"))
        PageFixtures.settle(page.view)
        XCTAssertEqual(page.topBar.bounds.height, height, accuracy: 0.5)
        XCTAssertEqual(page.terminalView.terminal.rows, rows)
        XCTAssertEqual(resize, 0)
        XCTAssertEqual(page.topBar.titleButton.subtitleLabel.text, "↳ Root › Parent")
    }

    func testIntermediateExposesBothParentReturnAndOwnHelpers() {
        let bar = TerminalTopBar(theme: .appDark, header: HerdrHelpersFixtures.longHeader, tools: [.terminal])
        bar.setHelpers(.parentBreadcrumb(parentTitle: "Parent", parentAddress: "t1", blockedSiblings: 1))
        bar.setOwnHelpersBadge(.init(count: 2))
        XCTAssertFalse(bar.helpersButton.isHidden)
        XCTAssertFalse(bar.ownHelpersButton.isHidden)
    }

    func testActivityWaterfallUsesBoundedSanitizedMetadata() {
        XCTAssertEqual(HerdrOrientationContext.activity(brief: nil, title: nil, message: "<hc>Done.</hc>",
                                                       rowTitle: "Worker", template: "agent", folder: "repo"), "Done.")
        XCTAssertEqual(HerdrOrientationContext.activity(brief: "Brief", title: "Title", message: "Message",
                                                       rowTitle: nil, template: nil, folder: nil), "Brief")
    }
    func testOrientationRenderMatrix() throws {
        guard let directory = HostRender.outputDirectory else { return }
        let store = HerdrTreeStore()
        let target = HerdrHelpersFixtures.grandchild
        store.record(rows: HcProvider.parseListJSON(#"{"terminals":[{"address":"t2sh","name":"Coordinator"},{"address":"devbox/t6x","name":"Review","parent":"t2sh"},{"address":"devbox/t6y","name":"Test helper","parent":"devbox/t6x"},{"address":"t8","name":"Sibling","parent":"devbox/t6x"}]}"#),
                     for: target, serverID: "fixture", source: .helpersViewer, startedEpoch: store.beginEpoch(),
                     entries: HerdrHelpersFixtures.list.entries)
        let context = HerdrOrientationContext(target: target, serverID: "fixture", treeStore: store,
                                              labels: ["hc.brief": "Review the updated build results"])
        for appearance in HostRender.Theme.allCases {
            let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
            for (name, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge)] {
                let panel = HerdrOrientationPopoverController(context: context, theme: theme)
                let data = try HostRender.png(of: panel, size: CGSize(width: 420, height: 480), theme: appearance, contentSizeCategory: category)
                try HostRender.write(data, name: "pr2b-orientation-\(appearance.rawValue)-\(name)", to: directory)
                let scroll = try XCTUnwrap(panel.view.subviews.compactMap { $0 as? UIScrollView }.first)
                let last = try XCTUnwrap(panel.view.allSubviews.compactMap { $0 as? UIButton }
                    .first { $0.accessibilityLabel == "Return & Close Helper Tab" })
                if category.isAccessibilityCategory {
                    scroll.setContentOffset(CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)), animated: false)
                    let footer = try HostRender.png(of: panel, size: CGSize(width: 420, height: 480),
                                                    theme: appearance, contentSizeCategory: category)
                    try HostRender.write(footer, name: "pr2b-orientation-\(appearance.rawValue)-\(name)-footer", to: directory)
                }
                XCTAssertGreaterThanOrEqual(last.bounds.height, 44)
                XCTAssertLessThanOrEqual(last.convert(last.bounds, to: panel.view).maxY, panel.view.bounds.maxY - 8)

                let page = try PageFixtures.page(theme: theme, session: HerdrHelpersFixtures.session(manager: .hc, address: "devbox/t6y", parent: "devbox/t6x"))
                page.setHelpers(.parentBreadcrumb(parentTitle: "Review", parentAddress: "devbox/t6x", blockedSiblings: 1))
                page.topBar.setLineage(.init(parentTitle: "Review", rootTitle: "Coordinator", hostTitle: "Mac"))
                let pageData = try HostRender.png(of: page, size: HostRender.Device.iPhone.size, theme: appearance, contentSizeCategory: category)
                try HostRender.write(pageData, name: "pr2b-lineage-\(appearance.rawValue)-\(name)", to: directory)
            }
        }
    }

}
#endif
