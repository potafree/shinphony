import Foundation
#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// R3b (#687): New session is a native UISegmentedControl (New session / New window) over an .insetGrouped form —
/// Computer, Name, Folder (monoMeta value), "Run with" kinds as rows with checkmarks — and one primary glass Start.
/// iPad: a centred form sheet no wider than 640pt.
@MainActor
final class NewSessionR3bUIKitTests: XCTestCase {
    private func panel(kinds: Set<NewSessionKind> = [.herdr, .rex, .tmux], tmuxSessions: [String] = ["main", "work"],
                       creator: FakeNewSessionCreator = FakeNewSessionCreator(),
                       category: UIContentSizeCategory = .large) -> NewSessionViewController {
        let probe = NewSessionProbe(supportedKinds: kinds, herdrSpaces: [HerdrSpace(id: "sp1", name: "proj", live: 1)],
                                    tmuxSessions: tmuxSessions)
        let model = NewSessionModel(probe: probe, operationId: "0123456789abcdef0123456789abcdef",
                                    nowMillis: { 1_763_250_000_000 })
        let vc = NewSessionViewController(theme: .appDark, model: model, creator: creator, computerName: "Mac mini")
        HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark, contentSizeCategory: category)
        vc.view.layoutIfNeeded()
        return vc
    }

    private func cell(_ vc: NewSessionViewController, _ identifier: String) -> UITableViewCell? {
        for section in 0..<vc.tableView.numberOfSections {
            for row in 0..<vc.tableView.numberOfRows(inSection: section) {
                let cell = vc.tableView.dataSource?.tableView(vc.tableView, cellForRowAt: IndexPath(row: row, section: section))
                if cell?.accessibilityIdentifier == identifier { return cell }
            }
        }
        return nil
    }

    func testModeIsANativeSegmentedControlNewSessionNewWindow() {
        let vc = panel()
        XCTAssertEqual(vc.modeControl.numberOfSegments, 2)
        XCTAssertEqual(vc.modeControl.titleForSegment(at: 0), "New session")
        XCTAssertEqual(vc.modeControl.titleForSegment(at: 1), "New window")
        XCTAssertEqual(vc.modeControl.selectedSegmentIndex, 0)
        XCTAssertTrue(vc.modeControl.isEnabledForSegment(at: 1))
        XCTAssertGreaterThanOrEqual(vc.modeControl.frame.height, 44)
        XCTAssertFalse(panel(tmuxSessions: []).modeControl.isEnabledForSegment(at: 1), "no tmux sessions → no window")
        XCTAssertFalse(panel(kinds: [.herdr, .rex]).modeControl.isEnabledForSegment(at: 1), "no tmux → no window")
    }

    func testNewWindowPicksATmuxSessionFromRowsWithCheckmarks() async {
        let creator = FakeNewSessionCreator()
        let vc = panel(creator: creator)
        vc.selectMode(newWindow: true)
        XCTAssertEqual(vc.model.kind, .tmux)
        XCTAssertEqual(vc.model.tmuxMode, .newWindow)
        XCTAssertEqual(cell(vc, "newSession.tmuxSession.main")?.accessoryType, .checkmark)
        XCTAssertEqual(cell(vc, "newSession.tmuxSession.work")?.accessoryType, UITableViewCell.AccessoryType.none)
        XCTAssertNil(cell(vc, "newSession.kind.rex"), "Run with is for new sessions")
        vc.selectTmuxSession("work")
        XCTAssertEqual(cell(vc, "newSession.tmuxSession.work")?.accessoryType, .checkmark)
        await vc.createFromUI()
        XCTAssertEqual(creator.requests.first?.tmuxWindow, true)
        XCTAssertEqual(creator.requests.first?.tmuxSession, "work")
    }

    func testRunWithKindsAreRowsWithACheckmark() {
        let vc = panel()
        XCTAssertEqual(vc.kindRowTitles, ["herdr", "Rex", "tmux"])
        XCTAssertEqual(cell(vc, "newSession.kind.herdr")?.accessoryType, .checkmark)
        vc.tableView(vc.tableView, didSelectRowAt: vc.indexPath(ofKind: .rex)!)
        XCTAssertEqual(vc.model.kind, .rex)
        XCTAssertEqual(cell(vc, "newSession.kind.rex")?.accessoryType, .checkmark)
        XCTAssertEqual(cell(vc, "newSession.kind.herdr")?.accessoryType, UITableViewCell.AccessoryType.none)
        XCTAssertEqual(vc.headerTitle(forSection: 1), "Run with")
    }

    func testComputerAndFolderRowsShowTheirValuesFolderInMonoMeta() throws {
        let vc = panel()
        let computer = try XCTUnwrap(cell(vc, "newSession.computer"))
        let computerContent = try XCTUnwrap(computer.contentConfiguration as? UIListContentConfiguration)
        XCTAssertEqual(computerContent.text, "Computer")
        XCTAssertEqual(computerContent.secondaryText, "Mac mini")
        let folder = try XCTUnwrap(cell(vc, "newSession.folder"))
        let folderContent = try XCTUnwrap(folder.contentConfiguration as? UIListContentConfiguration)
        XCTAssertEqual(folderContent.secondaryText, "~")
        XCTAssertTrue(folderContent.secondaryTextProperties.font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        XCTAssertEqual(folder.accessoryType, .disclosureIndicator)
    }

    func testOnePrimaryGlassStartButton() async {
        let creator = FakeNewSessionCreator()
        let vc = panel(creator: creator)
        XCTAssertTrue(vc.startButton.prominent)
        XCTAssertEqual(vc.startButton.configuration?.title, "Start")
        XCTAssertEqual(vc.startButton.accessibilityIdentifier, "newSession.create")
        XCTAssertGreaterThanOrEqual(vc.startButton.frame.height, 44)
        XCTAssertNil(vc.navigationItem.rightBarButtonItem)
        var prominent = 0
        func walk(_ view: UIView) {
            if let button = view as? ShinGlassButton, button.prominent { prominent += 1 }
            view.subviews.forEach(walk)
        }
        walk(vc.view)
        XCTAssertEqual(prominent, 1, "one primary per screen")
        XCTAssertLessThanOrEqual(vc.tableView.frame.maxY, vc.startButton.frame.minY + 0.5, "Start sits below the form")
        await vc.startFromUI()
        XCTAssertEqual(creator.requests.count, 1)
    }

    func testIPadIsACentredFormSheetNoWiderThan640() {
        let vc = panel()
        let navigation = UINavigationController(rootViewController: vc)
        NewSessionViewController.configurePresentation(of: navigation, regularWidth: true)
        XCTAssertEqual(navigation.modalPresentationStyle, .formSheet)
        XCTAssertLessThanOrEqual(navigation.preferredContentSize.width, 640)
        XCTAssertGreaterThanOrEqual(navigation.preferredContentSize.width, 420)
        NewSessionViewController.configurePresentation(of: navigation, regularWidth: false)
        XCTAssertEqual(navigation.modalPresentationStyle, .pageSheet)
    }

    func testAppLightRowsSitOnAGreyGroupedPage() {
        let model = NewSessionModel(probe: NewSessionProbe(supportedKinds: [.herdr], herdrSpaces: [], tmuxSessions: []))
        let vc = NewSessionViewController(theme: .appLight, model: model, creator: FakeNewSessionCreator())
        vc.loadViewIfNeeded()
        XCTAssertEqual(vc.tableView.backgroundColor, ShinTheme.appLight.surfaceRaised.uiColor)
        let switcher = SessionSwitcherViewController(theme: .appLight, sessions: [], currentID: nil)
        switcher.loadViewIfNeeded()
        XCTAssertEqual(switcher.tableView.backgroundColor, ShinTheme.appLight.surfaceRaised.uiColor)
    }

    func testNameFieldAndModeControlFollowDynamicType() throws {
        let large = panel()
        let ax3 = panel(category: .accessibilityExtraExtraExtraLarge)
        let body = ShinTypography.font(for: .body, category: .large).pointSize
        XCTAssertEqual(large.nameField.textField.font?.pointSize ?? 0, body, accuracy: 0.5)
        XCTAssertGreaterThan(ax3.nameField.textField.font?.pointSize ?? 0, body + 4, "the field grows at AX3")
        XCTAssertEqual(ax3.nameField.labelView.font.pointSize,
                       ShinTypography.font(for: .footnote, category: .accessibilityExtraExtraExtraLarge).pointSize, accuracy: 0.5)
        func segmentFont(_ vc: NewSessionViewController) throws -> UIFont {
            try XCTUnwrap(vc.modeControl.titleTextAttributes(for: .normal)?[.font] as? UIFont)
        }
        XCTAssertGreaterThan(try segmentFont(ax3).pointSize, try segmentFont(large).pointSize + 4,
                             "the segments grow at AX3 (capped at XXXL so the titles never truncate)")
        XCTAssertGreaterThanOrEqual(ax3.modeControl.frame.height, ceil(try segmentFont(ax3).lineHeight))
    }

    /// R6 (#699): the "Run with" header is the shared grouped header (footnote role) and grows at AX3; the Start
    /// label follows Dynamic Type up to accessibilityMedium.
    func testSectionHeaderAndStartFollowDynamicType() throws {
        let large = panel()
        let ax3 = panel(category: .accessibilityExtraExtraExtraLarge)
        func header(_ vc: NewSessionViewController) throws -> ShinGroupedHeaderView {
            vc.tableView.scrollToRow(at: IndexPath(row: 0, section: 1), at: .bottom, animated: false)
            vc.tableView.layoutIfNeeded()
            let view = try XCTUnwrap(vc.tableView.headerView(forSection: 1) as? ShinGroupedHeaderView, "the table shows the shared header")
            return view
        }
        let largeHeader = try header(large)
        let ax3Header = try header(ax3)
        XCTAssertEqual(ax3Header.label.text, "Run with")
        XCTAssertEqual(largeHeader.label.font.pointSize, ShinTypography.font(for: .footnote, category: .large).pointSize)
        XCTAssertGreaterThan(ax3Header.label.font.pointSize, largeHeader.label.font.pointSize + 4)
        XCTAssertNil(large.tableView(large.tableView, viewForHeaderInSection: 0), "the fields section has no header")
        let largeStart = try XCTUnwrap(large.startButton.titleLabel?.font)
        let ax3Start = try XCTUnwrap(ax3.startButton.titleLabel?.font)
        XCTAssertGreaterThan(ax3Start.pointSize, largeStart.pointSize)
        XCTAssertGreaterThanOrEqual(ax3.startButton.frame.height, max(50, ceil(ax3Start.lineHeight + 16)) - 0.5)
    }

    func testAX3RowsWrap() throws {
        let vc = panel(category: .accessibilityExtraExtraExtraLarge)
        let folder = try XCTUnwrap(cell(vc, "newSession.folder")?.contentConfiguration as? UIListContentConfiguration)
        XCTAssertEqual(folder.textProperties.numberOfLines, 0)
        XCTAssertEqual(folder.secondaryTextProperties.numberOfLines, 0)
    }
}
#endif
