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
final class HomeListUIKitTests: XCTestCase {
    static let now = Date(timeIntervalSince1970: 1_763_200_000)

    private func entry(_ id: String, title: String = "fix tap routing", state: AgentState = .working, message: String? = nil) -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(id: id, title: title, mux: "hc", group: AgentGroup(name: "shinphony"),
                                            directory: "/Users/me/repos/Shinphony", agent: "claude", state: state,
                                            stateSource: .hook, since: Self.now.addingTimeInterval(-120), message: message),
            hostId: "s1", hostName: "Mac mini", asOf: Self.now.addingTimeInterval(-600)
        )
    }

    private func input(entries: [AgentEntry], expandedMachines: Set<String> = []) -> HomeListInput {
        HomeListInput(entries: entries, now: Self.now, expandedMachines: expandedMachines)
    }

    private func makeVC(_ input: HomeListInput) -> HomeListViewController {
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        return vc
    }

    /// #716: before the app's first apply (the saved computers are still loading) Home shows nothing, never the
    /// first-run "Add your first computer" row; the computers appear with the first apply.
    func testHomeBeforeItsFirstApplyIsNeutralNotTheFirstRunState() {
        for presentation in [HomePresentation.full, .dashboard] {
            let vc = HomeListViewController(theme: .shinphonyDark, presentation: presentation)
            _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
            vc.collectionView.layoutIfNeeded()
            XCTAssertNil(vc.indexPath(ofItemId: "empty-home"), "\(presentation): no first-run state while loading")
            XCTAssertEqual(vc.dataSourceItemCount, 0, "\(presentation): a neutral, empty list while loading")
        }
        let vc = HomeListViewController(theme: .shinphonyDark)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        let tree = ConversationTree.build([
            MachineTreeInput(server: ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me"),
                             connected: false, open: [], discovered: []),
        ])
        vc.apply(HomeListInput(tree: tree, now: Self.now, expandedMachines: ["s1"]))
        vc.collectionView.layoutIfNeeded()
        XCTAssertNotNil(vc.indexPath(ofItemId: "computer:s1"))
        XCTAssertNil(vc.indexPath(ofItemId: "empty-home"))
        // An app with no computers still gets the first-run state once it has loaded.
        vc.apply(HomeListInput(now: Self.now))
        XCTAssertNotNil(vc.indexPath(ofItemId: "empty-home"))
    }

    func testDiffableApplyTwiceHasNoDuplicates() {
        let vc = makeVC(input(entries: [entry("a"), entry("b")]))
        let first = vc.snapshot.itemIds
        vc.apply(input(entries: [entry("a"), entry("b")]))
        vc.collectionView.layoutIfNeeded()
        XCTAssertEqual(vc.snapshot.itemIds, first)
        XCTAssertEqual(Set(first).count, first.count)
    }

    func testUnchangedRefreshKeepsEveryRowWithoutFlicker() {
        let vc = makeVC(input(entries: [entry("a"), entry("b"), entry("c")]))
        let before = vc.snapshot.itemIds
        vc.apply(input(entries: [entry("a"), entry("b"), entry("c")]))
        XCTAssertEqual(vc.snapshot.itemIds, before)
        XCTAssertEqual(vc.dataSourceItemCount, before.count)
    }

    func testInsertRowAppearsAndRemoveRowDisappears() {
        let vc = makeVC(input(entries: [entry("a")]))
        vc.apply(input(entries: [entry("a"), entry("new")]))
        XCTAssertTrue(vc.snapshot.itemIds.contains { $0.contains("new") })
        vc.apply(input(entries: [entry("a")]))
        XCTAssertFalse(vc.snapshot.itemIds.contains { $0.contains("new") })
    }

    func testReorderMatchesModelOrder() {
        let entries = [entry("n1", state: .question), entry("n2", state: .question)]
        let vc = makeVC(input(entries: entries))
        let model = HomeListSnapshot.build(input(entries: entries))
        XCTAssertEqual(vc.snapshot.itemIds, model.itemIds)
    }

    func testNeedsYouMoreRowExpandsOnSelection() {
        let entries = (0..<5).map { entry("n\($0)", state: .question) }
        let vc = makeVC(input(entries: entries))
        var expanded: HomeListInput? { vc.currentInput }
        XCTAssertEqual(expanded?.needsYouExpanded, false)
        guard let moreIndex = vc.snapshot.allItems.firstIndex(where: { $0.kind == .needsYouMore }) else {
            return XCTFail("no more row")
        }
        vc.selectItem(atSection: 0, item: moreIndex)
        XCTAssertTrue(vc.currentInput.needsYouExpanded)
        XCTAssertFalse(vc.snapshot.allItems.contains { $0.kind == .needsYouMore })
    }

    func testPullToRefreshCallsOnlyRefreshCallback() {
        let vc = makeVC(input(entries: [entry("a")]))
        var calls = 0
        vc.onRefresh = { calls += 1 }
        XCTAssertNotNil(vc.collectionView.refreshControl)
        vc.collectionView.refreshControl?.beginRefreshing()
        vc.collectionView.refreshControl?.sendActions(for: .valueChanged)
        XCTAssertEqual(calls, 1)
    }

    func testConversationRowHasVoiceOverLabel() {
        let vc = makeVC(input(entries: [entry("a", state: .question, message: "Which branch?")]))
        let labels = vc.visibleAccessibilityLabels()
        XCTAssertTrue(labels.contains { $0.contains("fix tap routing") && $0.lowercased().contains("question") }, "\(labels)")
    }

    func testComputerHeaderHasVoiceOverLabel() {
        let m1 = TreeMachine(server: ServerProfile(id: "s1", name: "Mac mini", host: "h", port: 22, username: "me"), connected: true, stateLabel: "Connected", groups: [])
        let m2 = TreeMachine(server: ServerProfile(id: "s2", name: "devbox", host: "h2", port: 22, username: "me"), connected: false, stateLabel: "Not connected", groups: [])
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(HomeListInput(tree: ConversationTree(machines: [m1, m2]), now: Self.now))
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        let labels = vc.visibleAccessibilityLabels()
        XCTAssertTrue(labels.contains { $0.contains("Mac mini") }, "\(labels)")
    }

    func testLongPressMenuOffersOpenCopyAndHelpers() {
        let helper = TreeConversation(id: "h1", title: "helper", activity: "working")
        let conv = TreeConversation(id: "t1", title: "Fix", activity: "blocked", helpers: [helper])
        let machine = TreeMachine(server: ServerProfile(id: "s1", name: "Mac mini", host: "h", port: 22, username: "me"), connected: true, stateLabel: "Connected",
                                  groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [conv])])
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(HomeListInput(tree: ConversationTree(machines: [machine]), now: Self.now, expandedMachines: ["s1"]))
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        guard let item = vc.snapshot.allItems.first(where: { $0.tree?.id == "t1" }),
              let index = vc.indexPath(ofItemId: item.id) else { return XCTFail("no tree row") }
        XCTAssertNotNil(vc.contextMenuConfiguration(indexPath: index))
        let titles = vc.contextMenuActions(indexPath: index).map(\.title)
        XCTAssertTrue(titles.contains("Open"), "\(titles)")
        XCTAssertTrue(titles.contains("Copy address"), "\(titles)")
        XCTAssertTrue(titles.contains("Show helpers"), "\(titles)")
    }

    func testSwipeActionsHaveDestructiveActionLast() {
        let vc = makeVC(input(entries: [entry("a")]))
        guard let index = vc.indexPath(ofItemId: vc.snapshot.itemIds.first { $0.contains("a") } ?? "") else {
            return XCTFail("no row")
        }
        let actions = vc.trailingSwipeActions(indexPath: index)
        let uiActions = actions?.actions ?? []
        XCTAssertEqual(uiActions.last?.style, .destructive, "\(uiActions.map { $0.title ?? "" })")
        XCTAssertTrue(uiActions.dropLast().allSatisfy { $0.style != .destructive })
    }

    func testRowsKeep44PointTouchFloor() {
        let vc = makeVC(input(entries: [entry("a"), entry("b")]))
        vc.view.layoutIfNeeded()
        for cell in vc.visibleCells() {
            XCTAssertGreaterThanOrEqual(cell.bounds.height, 44)
        }
        XCTAssertFalse(vc.visibleCells().isEmpty)
    }


    private func labeledView(in cell: UIView, tag: Int) -> UIView? {
        if cell.tag == tag { return cell }
        for subview in cell.subviews {
            if let found = labeledView(in: subview, tag: tag) { return found }
        }
        return nil
    }

    private func frameInCell(ofTag tag: Int, in cell: HomeListCell) -> CGRect? {
        guard let view = labeledView(in: cell.contentView, tag: tag) else { return nil }
        return view.convert(view.bounds, to: cell)
    }

    func testTimeLabelPinnedToTrailingEdgeInOneColumn() {
        let entries = [entry("a", state: .question, message: "Which branch?"), entry("b"), entry("c")]
        let vc = makeVC(input(entries: entries))
        vc.collectionView.layoutIfNeeded()
        let timeFrames = vc.visibleCells().compactMap { frameInCell(ofTag: 102, in: $0) }
            .filter { $0.width > 0 }
        XCTAssertGreaterThanOrEqual(timeFrames.count, 2)
        let maxXs = timeFrames.map(\.maxX)
        XCTAssertLessThanOrEqual(maxXs.max()! - maxXs.min()!, 1, "\(maxXs)")
    }

    func testTitleXEqualWithAndWithoutUnreadDot() {
        let entries = [entry("a", state: .question, message: "Which branch?"), entry("b"), entry("c", state: .working)]
        let vc = makeVC(input(entries: entries))
        vc.collectionView.layoutIfNeeded()
        let computerIds = vc.snapshot.sections.first { $0.id == "computers" }?.items.compactMap { $0.kind == .agentRow ? $0.id : nil } ?? []
        let titleXs = computerIds.compactMap { id -> CGFloat? in
            guard let indexPath = vc.indexPath(ofItemId: id),
                  let cell = vc.collectionView.cellForItem(at: indexPath) as? HomeListCell else { return nil }
            return frameInCell(ofTag: 101, in: cell)?.origin.x
        }
        XCTAssertGreaterThanOrEqual(titleXs.count, 3)
        XCTAssertLessThanOrEqual(titleXs.max()! - titleXs.min()!, 1, "\(titleXs)")
    }

    func testGroupAndComputerHeaderSameHeightAndTextCentred() {
        let conv = TreeConversation(id: "t1", title: "Fix", activity: "working")
        func machine(_ id: String, _ name: String) -> TreeMachine {
            TreeMachine(server: ServerProfile(id: id, name: name, host: "h", port: 22, username: "me"), connected: true, stateLabel: "Connected",
                        groups: [TreeGroup(id: "g-\(id)", label: "shinphony", kind: .hcSpace, conversations: [conv])])
        }
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(HomeListInput(tree: ConversationTree(machines: [machine("s1", "Mac mini"), machine("s2", "devbox")]), now: Self.now, expandedMachines: ["s1"]))
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()
        func cell(forItemId id: String) -> HomeListCell? {
            guard let indexPath = vc.indexPath(ofItemId: id) else { return nil }
            return vc.collectionView.cellForItem(at: indexPath) as? HomeListCell
        }
        guard let computer = cell(forItemId: "computer:s1"), let group = cell(forItemId: "group:s1/g-s1") else {
            return XCTFail("header cells not visible")
        }
        XCTAssertEqual(computer.bounds.height, group.bounds.height, accuracy: 1)
        guard let titleFrame = frameInCell(ofTag: 101, in: group) else { return XCTFail("no title") }
        XCTAssertEqual(titleFrame.midY, group.bounds.height / 2, accuracy: 6)
    }


    private func tapToConnectVC() -> HomeListViewController {
        let server = ServerProfile(id: "s1", name: "M3 Host", host: "h", port: 22, username: "me")
        let tree = ConversationTree.build([MachineTreeInput(server: server, connected: false)]).markingNeedsUser(["s1"])
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(HomeListInput(tree: tree, now: Self.now, expandedMachines: ["s1"]))
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    func testANewComputerHeaderIsOnScreenWithNameAndState() {
        let vc = tapToConnectVC()
        guard let path = vc.indexPath(ofItemId: "computer:s1"),
              let cell = vc.collectionView.cellForItem(at: path) as? HomeListCell else { return XCTFail("no header cell") }
        XCTAssertEqual(cell.accessibilityLabel, "M3 Host, Not connected · Tap to connect")
    }

    func testTappingAHeaderThatAsksToConnectConnectsAndKeepsTheFold() {
        let vc = tapToConnectVC()
        var connected: [String] = []
        vc.onConnectComputer = { connected.append($0) }
        guard let path = vc.indexPath(ofItemId: "computer:s1") else { return XCTFail("no header") }
        vc.collectionView(vc.collectionView, didSelectItemAt: path)
        XCTAssertEqual(connected, ["s1"])
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s1"])
    }

    func testTheChevronFoldsAHeaderThatAsksToConnect() {
        let vc = tapToConnectVC()
        var connected: [String] = []
        vc.onConnectComputer = { connected.append($0) }
        guard let path = vc.indexPath(ofItemId: "computer:s1"),
              let cell = vc.collectionView.cellForItem(at: path) as? HomeListCell else { return XCTFail("no header cell") }
        XCTAssertFalse(cell.foldButton.isHidden)
        XCTAssertEqual(cell.foldButton.accessibilityIdentifier, "home.computer.fold")
        cell.foldButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(vc.currentInput.expandedMachines, [])
        XCTAssertEqual(connected, [])
        XCTAssertTrue(cell.accessibilityCustomActions?.contains { $0.name == "Collapse" } == true)
    }

    func testUnreadDotIsCircularAfterLayout() {
        let vc = makeVC(input(entries: [entry("a", state: .question, message: "Which branch?")]))
        vc.collectionView.layoutIfNeeded()
        let dots = vc.visibleCells().compactMap { labeledView(in: $0.contentView, tag: 104) }
        XCTAssertFalse(dots.isEmpty)
        for dot in dots where !dot.isHidden {
            XCTAssertGreaterThan(dot.bounds.width, 0)
            XCTAssertEqual(dot.layer.cornerRadius, dot.bounds.width / 2, accuracy: 0.01)
        }
    }

    func testAX3MetadataLineShowsFullTextOrEllipsis() {
        let vc = HomeListViewController(theme: .solarizedLight)
        vc.apply(input(entries: [entry("a", state: .question, message: "Which branch?"), entry("b")]))
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .light, contentSizeCategory: .accessibilityExtraExtraLarge)
        vc.collectionView.layoutIfNeeded()
        // Pick an actual `.agentRow` deterministically (`collectionView.visibleCells` order is unspecified in UIKit
        // and may list the `.groupHeader` row — which has no metadata line — first).
        guard let agentItem = vc.snapshot.allItems.first(where: { $0.kind == .agentRow }),
              let path = vc.indexPath(ofItemId: agentItem.id),
              let firstCell = vc.collectionView.cellForItem(at: path) as? HomeListCell else {
            return XCTFail("no agent row cell")
        }
        guard let line2 = labeledView(in: firstCell.contentView, tag: 105) as? UILabel else {
            return XCTFail("no metadata label")
        }
        let full = line2.text ?? ""
        XCTAssertFalse(full.isEmpty)
        let font = line2.font ?? UIFont.systemFont(ofSize: 13)
        let needed = (full as NSString).boundingRect(
            with: CGSize(width: max(line2.bounds.width, 1), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
        ).height
        XCTAssertGreaterThanOrEqual(line2.bounds.height + 1, needed, "metadata drops text silently at AX3: '\(full)' needs \(needed)pt, has \(line2.bounds.height)pt")
    }

    func testEmptyStateCellOffersAddComputer() {
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(HomeListInput(now: Self.now))
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        var tapped = false
        vc.onAddComputer = { tapped = true }
        guard let index = vc.indexPath(ofItemId: vc.snapshot.itemIds.first ?? "") else { return XCTFail("no empty row") }
        vc.selectItem(atSection: index.section, item: index.item)
        XCTAssertTrue(tapped)
        XCTAssertTrue(vc.visibleAccessibilityLabels().contains { $0.lowercased().contains("add") })
    }
}

#if canImport(Foundation)
private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}
#endif

@MainActor
final class HomeListPerfTests: XCTestCase {
    func testApplying1000RowSnapshotWithin16ms() throws {
        try perfBudgetGate()
        let now = Date(timeIntervalSince1970: 1_763_200_000)
        let entries = (0..<1000).map { i in
            AgentEntry(conversation: AgentConversation(id: "c\(i)", title: "task \(i)", mux: "hc", agent: "claude", state: .working, stateSource: .hook, since: now.addingTimeInterval(-60)),
                       hostId: "s1", hostName: "Mac mini")
        }
        let input = HomeListInput(entries: entries, now: now)
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<5 {
            let vc = HomeListViewController(theme: .shinphonyDark)
            vc.loadViewIfNeeded()
            let start = Date()
            vc.apply(input)
            best = min(best, Date().timeIntervalSince(start) * 1000)
        }
        print(String(format: "PERF_BUDGET name=homeui-1000-snapshot best_ms=%.3f budget_ms=16", best))
        XCTAssertLessThanOrEqual(best, 16)
    }

    func testCellConfigurationWithin0_2ms() throws {
        try perfBudgetGate()
        let now = Date(timeIntervalSince1970: 1_763_200_000)
        let entry = AgentEntry(conversation: AgentConversation(id: "c1", title: "fix tap routing", mux: "hc", agent: "claude", state: .question, stateSource: .hook, since: now, message: "Which branch?"),
                               hostId: "s1", hostName: "Mac mini")
        let data = homeAgentRowData(entry: entry, unread: true, now: now)
        let item = HomeListItem(id: "x", kind: .agentRow, agent: data)
        let cell = HomeListCell(frame: CGRect(x: 0, y: 0, width: 393, height: 64))
        cell.configure(item: item, theme: .shinphonyDark)
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<3 {
            let start = Date()
            for _ in 0..<1000 { cell.configure(item: item, theme: .shinphonyDark) }
            best = min(best, Date().timeIntervalSince(start) * 1000 / 1000)
        }
        print(String(format: "PERF_BUDGET name=homeui-cell-config best_ms=%.4f budget_ms=0.2", best))
        XCTAssertLessThanOrEqual(best, 0.2)
    }
}
#endif
