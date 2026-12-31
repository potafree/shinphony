#if canImport(UIKit)
import Foundation
import HostRender
import Inventory
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// Issue #895 (Line B — HomeUI): RED-first regression tests for
/// - P0-4: Home iPhone search bar placement + bottom inset clearing 'Show all >'
/// - P1-3: NewSession iPad regular-width .formSheet height + nav sync + no forced .large detent
/// - P1-5: SessionSwitcher searchField & emptyLabel clearing Duo right safe-area rail
/// - P1-8: Home card metaLine preserving ' · hostName' without middle-truncating the separator
@MainActor
final class AtlasFixBHomeUIKitTests: XCTestCase {
    private func allLabels(in root: UIView) -> [UILabel] {
        var result: [UILabel] = []
        if let label = root as? UILabel { result.append(label) }
        for child in root.subviews { result += allLabels(in: child) }
        return result
    }

    // MARK: - P0-4: Home iPhone search bar & bottom inset

    func testHomePhoneSearchPlacementAndBottomInsetClearShowAll() throws {
        let vc = HomeListViewController(theme: .appDark)
        vc.apply(R2aFixture.input(recents: 6, sessionCount: 6))
        let nav = UINavigationController(rootViewController: vc)
        nav.navigationBar.prefersLargeTitles = true
        HostRender.host(nav, size: CGSize(width: 393, height: 852), theme: .dark)
        nav.view.layoutIfNeeded()
        vc.view.layoutIfNeeded()
        vc.collectionView.layoutIfNeeded()

        XCTAssertEqual(
            vc.navigationItem.preferredSearchBarPlacement,
            .stacked,
            "Home iPhone must stack UISearchController under the navigation bar instead of docking a bottom pill over 'Show all >'"
        )
        if #available(iOS 26.0, *) {
            XCTAssertFalse(
                vc.navigationItem.searchBarPlacementAllowsToolbarIntegration,
                "Home iPhone must disable bottom toolbar search integration so the pill never buries 'Show all >'"
            )
        }
        XCTAssertGreaterThanOrEqual(
            vc.collectionView.contentInset.bottom,
            CGFloat(ShinSpacing.lg),
            "Home iPhone collectionView must reserve bottom contentInset clearance"
        )
        XCTAssertEqual(
            vc.collectionView.verticalScrollIndicatorInsets.bottom,
            vc.collectionView.contentInset.bottom,
            accuracy: 0.5
        )
    }

    // MARK: - P1-3: NewSession iPad .formSheet height & nav sync

    func testNewSessionIPadFormSheetTightensHeightAndSyncsNavigationSize() {
        let probe = NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [HerdrSpace(id: "sp1", name: "fieldnotes", live: 1)],
            tmuxSessions: ["main", "work"]
        )
        let model = NewSessionModel(
            probe: probe,
            operationId: "0123456789abcdef0123456789abcdef",
            nowMillis: { 1_763_250_000_000 }
        )
        let panel = NewSessionViewController(
            theme: .appDark,
            model: model,
            creator: FakeNewSessionCreator(),
            computerName: "Production"
        )
        let nav = UINavigationController(rootViewController: panel)
        NewSessionViewController.configurePresentation(of: nav, regularWidth: true)

        XCTAssertEqual(nav.modalPresentationStyle, .formSheet)
        XCTAssertEqual(nav.preferredContentSize.width, NewSessionViewController.formSheetWidth, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(nav.preferredContentSize.height, 640)
        XCTAssertLessThanOrEqual(
            nav.preferredContentSize.height,
            660,
            "iPad NewSession .formSheet height must fit all 7 rows cleanly above Start (640–660pt)"
        )
        XCTAssertEqual(
            panel.preferredContentSize.width,
            NewSessionViewController.formSheetWidth,
            accuracy: 0.5,
            "root panel preferredContentSize must stay synced with navigation controller"
        )
        XCTAssertGreaterThan(panel.preferredContentSize.height, 0)
        XCTAssertLessThanOrEqual(panel.preferredContentSize.height, nav.preferredContentSize.height)

        HostRender.host(nav, size: nav.preferredContentSize, theme: .dark)
        nav.view.layoutIfNeeded()
        panel.view.layoutIfNeeded()
        panel.tableView.layoutIfNeeded()
        XCTAssertNotEqual(
            nav.sheetPresentationController?.selectedDetentIdentifier,
            .large,
            "iPad .formSheet must not force .large detent on viewDidLoad (which blew up the sheet to full screen height)"
        )
        let tmuxPath = panel.indexPath(ofKind: .tmux)!
        let tmuxRect = panel.tableView.convert(panel.tableView.rectForRow(at: tmuxPath), to: panel.view)
        XCTAssertLessThanOrEqual(
            tmuxRect.maxY,
            panel.startButton.frame.minY + 0.5,
            "all 3 Run-with rows including tmux must sit cleanly above Start (tmux maxY=\(tmuxRect.maxY), start minY=\(panel.startButton.frame.minY))"
        )
    }

    // MARK: - P1-5: SessionSwitcher Duo safeArea

    func testSessionSwitcherSearchFieldAndEmptyLabelClearDuoRightRail() {
        let sessions = [
            SwitcherSession(id: "a", name: "cl · add search to notes", hostName: "Production", isCurrent: true),
            SwitcherSession(id: "b", name: "work", hostName: "Production"),
        ]
        let vc = SessionSwitcherViewController(theme: .appDark, sessions: sessions, currentID: "a")
        HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        vc.applyFilter("zzz-no-match")
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        let guide = vc.view.safeAreaLayoutGuide
        func pinnedToSafeArea(_ item: AnyObject, _ attr: NSLayoutConstraint.Attribute) -> Bool {
            vc.view.constraints.contains { c in
                let a = (c.firstItem === item && c.firstAttribute == attr && c.secondItem === guide && c.secondAttribute == attr)
                let b = (c.secondItem === item && c.secondAttribute == attr && c.firstItem === guide && c.firstAttribute == attr)
                return a || b
            }
        }
        XCTAssertTrue(pinnedToSafeArea(vc.searchField, .leading), "searchField leading must pin to view.safeAreaLayoutGuide")
        XCTAssertTrue(pinnedToSafeArea(vc.searchField, .trailing), "searchField trailing must pin to view.safeAreaLayoutGuide so it clears Duo right rail")
        XCTAssertTrue(pinnedToSafeArea(vc.emptyLabel, .leading), "emptyLabel leading must pin to view.safeAreaLayoutGuide")
        XCTAssertTrue(pinnedToSafeArea(vc.emptyLabel, .trailing), "emptyLabel trailing must pin to view.safeAreaLayoutGuide so it clears Duo right rail")
        XCTAssertEqual(
            vc.tableView.frame.width,
            466,
            accuracy: 0.5,
            "insetGrouped tableView stays pinned to view edges so UIKit preserves 16pt corners on Duo"
        )
    }

    // MARK: - P1-8: Home card metaLine keeps ' · hostName' intact

    func testHomeCardMetaLinePreservesSeparatorAndHostNameOnNarrowPhoneCards() throws {
        let now = HomeTestSupport.now
        let conv = TreeConversation(
            id: "c1",
            title: "cl · add search to notes",
            agent: "claude",
            activity: "working",
            updatedAt: now.addingTimeInterval(-30),
            isOpen: true,
            panes: [TreePane(id: "p1", title: "zsh", directory: "/home/me/fieldnotes", active: true)]
        )
        let machine = HomeTestSupport.treeMachine(
            "prod",
            "Production",
            groups: [TreeGroup(id: "g1", label: "fieldnotes", kind: .hcSpace, conversations: [conv])]
        )
        let recent = [RecentCandidate(id: "c1", serverId: "prod", focusedAt: now.addingTimeInterval(-30), connected: true)]
        var input = HomeTestSupport.input(
            entries: [],
            tree: ConversationTree(machines: [machine]),
            recent: recent,
            expandedMachines: ["prod"],
            layout: .cards
        )
        input.snapshotTimes["tab:c1"] = now

        let vc = HomeListViewController(theme: .appDark)
        vc.apply(input)
        HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()

        let path = try XCTUnwrap(vc.indexPath(ofItemId: "card:prod/c1"))
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeSessionCardCell)
        cell.layoutIfNeeded()

        let visibleMetaLabels = allLabels(in: cell.contentView).filter {
            !$0.isHidden && (($0.text?.contains("Production") == true) || ($0.text?.contains("fieldnotes") == true))
        }
        let hostLabel = try XCTUnwrap(
            visibleMetaLabels.first { $0.text?.contains("Production") == true },
            "expected visible host metadata label on session card"
        )
        let hostText = try XCTUnwrap(hostLabel.text)
        let hostFont = try XCTUnwrap(hostLabel.font)
        let naturalWidth = ceil((hostText as NSString).size(withAttributes: [.font: hostFont]).width)

        XCTAssertTrue(
            hostText.contains(" · Production"),
            "host label must preserve ' · Production' separator + host intact, got '\(hostText)'"
        )
        XCTAssertLessThanOrEqual(
            naturalWidth,
            hostLabel.bounds.width + 0.5,
            "narrow phone card must not truncate '\(hostText)' (needs \(naturalWidth)pt, has \(hostLabel.bounds.width)pt — eating ' · ' into 'fieldnote...roduction')"
        )
    }

    func testTierAHostRendersForAtlasFixBHomeAndNewSession() throws {
        guard let dir = HostRender.outputDirectory else { return }
        let now = HomeTestSupport.now
        let convs: [TreeConversation] = [
            TreeConversation(id: "c1", title: "cl · add search to notes", agent: "claude", activity: "working",
                             updatedAt: now.addingTimeInterval(-30), isOpen: true,
                             panes: [TreePane(id: "p1", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
            TreeConversation(id: "c2", title: "work", agent: nil, activity: "working",
                             updatedAt: now.addingTimeInterval(-60), isOpen: true,
                             panes: [TreePane(id: "p2", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
            TreeConversation(id: "c3", title: "cx · benchmark fts query", agent: "codex", activity: "working",
                             updatedAt: now.addingTimeInterval(-120), isOpen: true,
                             panes: [TreePane(id: "p3", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
            TreeConversation(id: "c4", title: "api-logs", agent: nil, activity: "working",
                             updatedAt: now.addingTimeInterval(-240), isOpen: true,
                             panes: [TreePane(id: "p4", title: "zsh", directory: "/home/me/gateway", active: true)]),
            TreeConversation(id: "c5", title: "cx · rate-limit uploads", agent: "codex", activity: "done",
                             updatedAt: now.addingTimeInterval(-360), isOpen: true,
                             panes: [TreePane(id: "p5", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
        ]
        let prod = HomeTestSupport.treeMachine("prod", "Production", groups: [
            TreeGroup(id: "g1", label: "fieldnotes", kind: .hcSpace, conversations: convs)
        ])
        let recents = convs.enumerated().map { idx, conv in
            RecentCandidate(id: conv.id, serverId: "prod", focusedAt: now.addingTimeInterval(Double(-30 * (idx + 1))), connected: true)
        }
        let entries = [
            HomeTestSupport.entry("ny1", title: "cl · tidy error messages", state: .question,
                                  message: "Keep the old error codes as aliases?",
                                  since: now.addingTimeInterval(-60), hostId: "prod", hostName: "Production"),
        ]
        var input = HomeTestSupport.input(
            entries: entries, tree: ConversationTree(machines: [prod]),
            recent: recents, expandedMachines: ["prod"], layout: .cards
        )
        for c in convs { input.snapshotTimes["tab:\(c.id)"] = now }
        let homeVC = HomeListViewController(theme: .appDark)
        homeVC.apply(input)
        let homeNav = UINavigationController(rootViewController: homeVC)
        homeNav.navigationBar.prefersLargeTitles = true
        let homePng = try HostRender.png(of: homeNav, size: CGSize(width: 393, height: 852), theme: .dark)
        try HostRender.write(homePng, name: "atlas-fix-b-home-iphone-cards", to: dir)

        let probe = NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [HerdrSpace(id: "sp1", name: "fieldnotes", live: 1)],
            tmuxSessions: ["main", "work"]
        )
        let model = NewSessionModel(probe: probe, operationId: "0123456789abcdef0123456789abcdef",
                                    nowMillis: { 1_763_250_000_000 })
        model.folder = "/home/me/fieldnotes"
        let opaque = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
        let panel = NewSessionViewController(theme: .appDark, model: model, creator: FakeNewSessionCreator(),
                                             computerName: "Production", glassEnvironment: opaque)
        let sheetNav = UINavigationController(rootViewController: panel)
        NewSessionViewController.configurePresentation(of: sheetNav, regularWidth: true)
        let sheetPng = try HostRender.png(of: sheetNav, size: sheetNav.preferredContentSize, theme: .dark)
        try HostRender.write(sheetPng, name: "atlas-fix-b-newsession-ipad-sheet", to: dir)
    }
}
#endif
