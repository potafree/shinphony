import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class HomeListThemeTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_763_200_000)

    private func entry(_ id: String, state: AgentState = .question) -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(id: id, title: "fix tap routing", mux: "hc", group: AgentGroup(name: "shinphony"),
                                            directory: "/Users/me/repos/Shinphony", agent: "claude", state: state,
                                            stateSource: .hook, since: Self.now.addingTimeInterval(-120), message: "Which branch?"),
            hostId: "s1", hostName: "Mac mini", asOf: Self.now.addingTimeInterval(-600)
        )
    }

    private func machine() -> TreeMachine {
        TreeMachine(
            server: ServerProfile(id: "s1", name: "Mac mini", host: "h", port: 22, username: "me"),
            connected: true, stateLabel: "Connected", groups: [])
    }

    private func labeledView(tag: Int, in view: UIView) -> UIView? {
        if view.tag == tag { return view }
        for subview in view.subviews {
            if let found = labeledView(tag: tag, in: subview) { return found }
        }
        return nil
    }

    private func cell(_ vc: HomeListViewController, id: String) -> HomeListCell? {
        guard let indexPath = vc.indexPath(ofItemId: id) else { return nil }
        return vc.collectionView.cellForItem(at: indexPath) as? HomeListCell
    }

    private func titleColor(in cell: HomeListCell) -> UIColor? {
        (labeledView(tag: 101, in: cell.contentView) as? UILabel)?.textColor
    }

    private func line2Color(in cell: HomeListCell) -> UIColor? {
        (labeledView(tag: 105, in: cell.contentView) as? UILabel)?.textColor
    }

    private func assertSurface(_ vc: HomeListViewController, _ theme: ShinTheme, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(vc.theme, theme, file: file, line: line)
        XCTAssertEqual(vc.view.backgroundColor, theme.canvas.uiColor, file: file, line: line)
        XCTAssertEqual(vc.collectionView.backgroundColor, theme.canvas.uiColor, file: file, line: line)
        XCTAssertEqual(vc.listBackgroundViewColor(), theme.canvas.uiColor, file: file, line: line)
    }

    private func assertGroupSurfaces(_ vc: HomeListViewController, _ theme: ShinTheme, file: StaticString = #filePath, line: UInt = #line) {
        vc.view.layoutIfNeeded()
        let groups = vc.collectionView.subviews.compactMap { $0 as? HomeGroupBackgroundView }
        XCTAssertFalse(groups.isEmpty, file: file, line: line)
        for group in groups {
            XCTAssertEqual(group.backgroundColor, theme.raised.uiColor, file: file, line: line)
            XCTAssertEqual(group.layer.borderColor, theme.cardBorder.uiColor.cgColor, file: file, line: line)
        }
    }

    func testApplyThemeRecoloursBackgroundHeaderCellsAndEmptyState() throws {
        let vc = HomeListViewController(theme: .lightModern)
        var input = HomeListInput(entries: [entry("a")], tree: ConversationTree(machines: [machine()]), now: Self.now, expandedMachines: ["s1"])
        input.layout = .list
        vc.apply(input)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light)

        let light = ShinTheme.lightModern
        assertSurface(vc, light)
        let lightRow = try XCTUnwrap(cell(vc, id: "needsyou:s1/a"))
        let lightComputerHeader = try XCTUnwrap(cell(vc, id: "computer:s1"))
        XCTAssertEqual(titleColor(in: lightRow), light.text.uiColor)
        XCTAssertEqual(titleColor(in: lightComputerHeader), light.text.uiColor)
        // D4: rows are clear on their computer's bordered group surface.
        XCTAssertEqual(lightRow.contentView.backgroundColor, .clear)
        assertGroupSurfaces(vc, light)

        if let directory = HostRender.outputDirectory {
            let before = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: .light)
            XCTAssertGreaterThan(before.count, 3000)
            try HostRender.write(before, name: "issue664-home-light-before", to: directory)
        }

        let dark = ShinTheme.shinphonyDark
        vc.apply(theme: dark)
        vc.collectionView.layoutIfNeeded()
        assertSurface(vc, dark)
        let darkRow = try XCTUnwrap(cell(vc, id: "needsyou:s1/a"))
        let darkComputerHeader = try XCTUnwrap(cell(vc, id: "computer:s1"))
        XCTAssertEqual(titleColor(in: darkRow), dark.text.uiColor)
        XCTAssertEqual(titleColor(in: darkComputerHeader), dark.text.uiColor)
        // D4: rows are clear on their computer's bordered group surface.
        XCTAssertEqual(darkRow.contentView.backgroundColor, .clear)
        assertGroupSurfaces(vc, dark)

        if let directory = HostRender.outputDirectory {
            let after = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertGreaterThan(after.count, 3000)
            try HostRender.write(after, name: "issue664-home-dark-after", to: directory)
        }

        vc.apply(HomeListInput(now: Self.now))
        vc.collectionView.layoutIfNeeded()
        let darkEmpty = try XCTUnwrap(cell(vc, id: "empty-home"))
        XCTAssertEqual(titleColor(in: darkEmpty), dark.accent.uiColor)
        XCTAssertEqual(line2Color(in: darkEmpty), dark.textSecondary.uiColor)
        XCTAssertEqual(darkEmpty.contentView.backgroundColor, .clear)

        vc.apply(theme: light)
        vc.collectionView.layoutIfNeeded()
        assertSurface(vc, light)
        let lightEmpty = try XCTUnwrap(cell(vc, id: "empty-home"))
        XCTAssertEqual(titleColor(in: lightEmpty), light.accent.uiColor)
        XCTAssertEqual(line2Color(in: lightEmpty), light.textSecondary.uiColor)
        XCTAssertEqual(lightEmpty.contentView.backgroundColor, .clear)

        vc.apply(input)
        vc.collectionView.layoutIfNeeded()
        let lightRowAgain = try XCTUnwrap(cell(vc, id: "needsyou:s1/a"))
        let lightComputerHeaderAgain = try XCTUnwrap(cell(vc, id: "computer:s1"))
        XCTAssertEqual(titleColor(in: lightRowAgain), light.text.uiColor)
        XCTAssertEqual(titleColor(in: lightComputerHeaderAgain), light.text.uiColor)
        // D4: rows are clear on their computer's bordered group surface.
        XCTAssertEqual(lightRowAgain.contentView.backgroundColor, .clear)
        assertGroupSurfaces(vc, light)
    }
}
#endif
