import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// A snapshot store stand-in: a solid image per known session.
final class FakeHomeSnapshots: HomeSnapshotProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _stored: [String: HomeSnapshot]
    private var _asked: [String] = []

    var stored: [String: HomeSnapshot] {
        get { lock.withLock { _stored } }
        set { lock.withLock { _stored = newValue } }
    }

    var asked: [String] {
        lock.withLock { _asked }
    }

    init(_ stored: [String: HomeSnapshot] = [:]) {
        self._stored = stored
    }

    func snapshot(for sessionId: String) async -> HomeSnapshot? {
        lock.withLock {
            _asked.append(sessionId)
            return _stored[sessionId]
        }
    }

    @MainActor
    static func image(_ color: UIColor, size: CGSize = CGSize(width: 320, height: 200)) -> Data {
        UIGraphicsImageRenderer(size: size).pngData { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            for row in 0..<8 {
                context.fill(CGRect(x: 12, y: 14 + row * 22, width: 60 + (row * 37) % 200, height: 8))
            }
        }
    }
}

@MainActor
final class HomeR2aUIKitTests: XCTestCase {
    private func phone(_ input: HomeListInput = R2aFixture.input(), category: UIContentSizeCategory = .large,
                       theme: ShinTheme = .appDark) -> HomeListViewController {
        let vc = HomeListViewController(theme: theme)
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: theme.isDark ? .dark : .light,
                            contentSizeCategory: category)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    func testNavigationTitleIsHomeWithSearchAndLargeTitle() {
        let vc = HomeListViewController(theme: .appLight)
        vc.loadViewIfNeeded()
        XCTAssertEqual(vc.title, "Home")
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .always)
        XCTAssertNotNil(vc.navigationItem.searchController)
        XCTAssertTrue(vc.navigationItem.searchController?.searchResultsUpdater === vc)
    }

    func testSearchFiltersTheVisibleHome() {
        let vc = phone()
        vc.search("Session 3")
        let cards = vc.snapshot.allItems.filter { $0.kind == .sessionCard }
        XCTAssertEqual(cards.compactMap { $0.card?.sessionId }, ["o3"])
        vc.search("")
        XCTAssertEqual(vc.snapshot.allItems.filter { $0.kind == .sessionCard }.count, 4)
    }

    func testCardLayoutUsesTwoColumnsOnPhoneAndOneAtAX3() {
        let regular = phone()
        XCTAssertEqual(regular.currentInput.cardMetrics, .phone(accessibility: false))
        let ax = phone(category: .accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(ax.currentInput.cardMetrics, .phone(accessibility: true))
        XCTAssertEqual(ax.snapshot.allItems.filter { $0.kind == .sessionCard }.count, 2)
    }

    func testCardsAreAtLeast44AndOpenTheirSession() throws {
        let vc = phone()
        var opened: [String] = []
        vc.onSelect = { opened.append($0) }
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "card:s1/o0"))
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path))
        XCTAssertGreaterThanOrEqual(cell.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(cell.bounds.width, 44)
        vc.collectionView(vc.collectionView, didSelectItemAt: path)
        XCTAssertEqual(opened, ["o0"])
    }

    func testCardsInARowNeverOverlapAndStayInsideTheScreen() {
        let vc = phone()
        let frames = vc.snapshot.allItems.filter { $0.kind == .sessionCard }.compactMap { item -> CGRect? in
            guard let path = vc.indexPath(ofItemId: item.id) else { return nil }
            return vc.collectionView.layoutAttributesForItem(at: path)?.frame
        }
        XCTAssertEqual(frames.count, 4)
        for (index, frame) in frames.enumerated() {
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, 393)
            for other in frames[(index + 1)...] { XCTAssertFalse(frame.intersects(other), "\(frame) \(other)") }
        }
    }

    func testComputerHeaderAddButtonIs44AndStartsANewSession() throws {
        let vc = phone()
        var selected: [String] = []
        vc.onSelect = { selected.append($0) }
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "computer:s1"))
        vc.collectionView.scrollToItem(at: path, at: .top, animated: false)
        vc.collectionView.layoutIfNeeded()
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeListCell)
        XCTAssertFalse(cell.addButton.isHidden)
        XCTAssertGreaterThanOrEqual(cell.addButton.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(cell.addButton.bounds.height, 44)
        XCTAssertEqual(cell.addButton.accessibilityLabel, "New session on Mac mini")
        cell.addButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(selected, ["new-session:s1"])
        XCTAssertGreaterThanOrEqual(cell.foldButton.bounds.width, 44)
    }

    func testOfflineComputerReconnectRowConnects() throws {
        let vc = phone()
        var connected: [String] = []
        vc.onConnectComputer = { connected.append($0) }
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "reconnect:s2"))
        vc.collectionView(vc.collectionView, didSelectItemAt: path)
        XCTAssertEqual(connected, ["s2"])
    }

    func testAX3KeepsComputerNamesUpTo24CharactersWhole() throws {
        let name = "Shinphony Build Server 2"
        XCTAssertEqual(name.count, 24)
        let machine = HomeTestSupport.treeMachine("s9", name, groups: [])
        var input = R2aFixture.input(recents: 0)
        input.tree = ConversationTree(machines: [machine])
        input.expandedMachines = ["s9"]
        let vc = phone(input, category: .accessibilityExtraExtraExtraLarge, theme: .appLight)
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "computer:s9"))
        vc.collectionView.scrollToItem(at: path, at: .top, animated: false)
        vc.collectionView.layoutIfNeeded()
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeListCell)
        let title = try XCTUnwrap(cell.titleText)
        XCTAssertEqual(title.text, name)
        XCTAssertEqual(title.numberOfLines, 0)
        let needed = (name as NSString).boundingRect(
            with: CGSize(width: max(title.bounds.width, 1), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: title.font as Any], context: nil).height
        XCTAssertGreaterThanOrEqual(title.bounds.height + 1, needed, "name truncated at AX3")
        XCTAssertGreaterThanOrEqual(cell.addButton.bounds.height, 44)
    }

    func testComputerSectionsAreBorderedGroupedSurfaces() {
        let vc = phone(theme: .appLight)
        let decorations = vc.collectionView.subviews.compactMap { $0 as? HomeGroupBackgroundView }
        XCTAssertFalse(decorations.isEmpty)
        for decoration in decorations {
            XCTAssertEqual(decoration.layer.borderWidth, 0.5)
            XCTAssertEqual(decoration.layer.borderColor, ShinTheme.appLight.cardBorder.uiColor.cgColor)
            XCTAssertEqual(decoration.layer.cornerCurve, .continuous)
        }
    }

    func testSnapshotProviderFillsCardThumbnailsAndCaptureTime() async throws {
        let provider = FakeHomeSnapshots(["o0": HomeSnapshot(data: FakeHomeSnapshots.image(.darkGray), capturedAt: R2aFixture.now.addingTimeInterval(-120))])
        let vc = phone()
        vc.snapshots = provider
        await vc.loadSnapshots()
        XCTAssertEqual(Set(provider.asked), ["tab:o0", "o0", "tab:o1", "o1", "tab:o2", "o2", "tab:o3", "o3"],
                       "the canonical key is asked for, and the pre-#810 bare id is the fallback")
        XCTAssertEqual(vc.currentInput.snapshotTimes["o0"], R2aFixture.now.addingTimeInterval(-120))
        vc.collectionView.layoutIfNeeded()
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "card:s1/o0"))
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeSessionCardCell)
        XCTAssertNotNil(cell.thumbnailView.image)
        XCTAssertFalse(cell.thumbnailView.isHidden)
        XCTAssertEqual(cell.captureLabel.text, "2m ago")
        let bare = try XCTUnwrap(vc.collectionView.cellForItem(at: XCTUnwrap(vc.indexPath(ofItemId: "card:s1/o2"))) as? HomeSessionCardCell)
        XCTAssertTrue(bare.thumbnailView.isHidden, "no fake placeholder without a snapshot")
        // Astra on #670: a uniform grid; the 16:10 area says "No preview yet" over surface-raised.
        XCTAssertFalse(bare.placeholderView.isHidden)
        XCTAssertEqual(bare.placeholderView.backgroundColor, ShinTheme.appDark.surfaceRaised.uiColor)
        XCTAssertEqual(bare.bounds.height, cell.bounds.height, accuracy: 0.5)
        XCTAssertEqual(bare.placeholderView.frame.height, cell.thumbnailView.frame.height, accuracy: 0.5)
        // The capture time sits top-right inside the thumbnail, on an opaque surface.
        XCTAssertEqual(cell.captureLabel.frame.maxX, cell.thumbnailView.frame.maxX - 8, accuracy: 0.5)
        XCTAssertEqual(cell.captureLabel.frame.minY, cell.thumbnailView.frame.minY + 8, accuracy: 0.5)
        XCTAssertEqual(cell.captureLabel.textColor, .white)
        // The latest output (bottom-left of the snapshot) stays in view.
        let crop = HomeSessionCardCell.latestOutputRect(image: CGSize(width: 320, height: 400), view: CGSize(width: 160, height: 100))
        XCTAssertEqual(crop.maxY, 1, accuracy: 0.0001)
        XCTAssertEqual(crop.minX, 0, accuracy: 0.0001)
    }

    func testStatusDotsUseSemanticColoursNeverAccent() throws {
        let vc = phone(theme: .appLight)
        let needsPath = try XCTUnwrap(vc.indexPath(ofItemId: "needsyou:capture-prod/n1"))
        let needsCard = try XCTUnwrap(vc.collectionView.cellForItem(at: needsPath) as? HomeSessionCardCell)
        XCTAssertEqual(needsCard.statusDot.backgroundColor, ShinTheme.appLight.warning.uiColor)
        let working = try XCTUnwrap(vc.collectionView.cellForItem(at: XCTUnwrap(vc.indexPath(ofItemId: "card:s1/o0"))) as? HomeSessionCardCell)
        XCTAssertEqual(working.statusDot.backgroundColor, ShinTheme.appLight.success.uiColor)
        XCTAssertEqual(working.layer.borderWidth, 0.5)
        XCTAssertEqual(working.layer.borderColor, ShinTheme.appLight.cardBorder.uiColor.cgColor)
    }

    /// #883 / DESIGN.md D4: updated from 260pt (3/4/3) to 196pt minimum / stride 208pt (984pt -> 4, 1326pt -> 5,
    /// 794pt -> 3).
    func testDashboardRoleShowsCardsOnlyWithAdaptiveColumns() {
        for (width, columns) in [(CGFloat(1024), 4), (1366, 5), (834, 3)] {
            let vc = HomeListViewController(theme: .appDark, presentation: .dashboard)
            vc.apply(R2aFixture.input(recents: 10, sessionCount: 10))
            _ = HostRender.host(vc, size: CGSize(width: width, height: 1000), theme: .dark)
            XCTAssertEqual(vc.currentInput.cardMetrics.columns, columns, "\(width)")
            XCTAssertFalse(vc.snapshot.sections.contains { $0.id.hasPrefix("computers") })
            XCTAssertEqual(vc.title, "Home")
        }
    }

    func testDashboardWithNothingOpenOffersStartCards() throws {
        let vc = HomeListViewController(theme: .appLight, presentation: .dashboard)
        vc.apply(R2aFixture.input(recents: 0, sessionCount: 0))
        _ = HostRender.host(vc, size: CGSize(width: 1024, height: 1000), theme: .light)
        var selected: [String] = []
        vc.onSelect = { selected.append($0) }
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "start:s1"))
        vc.collectionView(vc.collectionView, didSelectItemAt: path)
        XCTAssertEqual(selected, ["new-session:s1"])
    }

    /// #882 / DESIGN.md D4: primary `.sidebar` keeps the sidebar surface AND owns `[Settings | +]` so actions stay
    /// reachable when Terminal/Files/Git opens; `.dashboard` beside `.sidebar` hides its trailing bar items instead.
    func testSidebarRoleUsesSidebarSurfaceAndHidesBarItems() {
        let vc = HomeListViewController(theme: .appLight, presentation: .sidebar)
        let gear = UIBarButtonItem(image: UIImage(systemName: "gearshape"))
        vc.barItemGroups = [UIBarButtonItemGroup(barButtonItems: [gear], representativeItem: nil)]
        vc.loadViewIfNeeded()
        XCTAssertEqual(vc.collectionView.backgroundColor, ShinTheme.appLight.sidebar.uiColor)
        XCTAssertEqual(vc.navigationItem.trailingItemGroups.count, 1)
        let dashboard = HomeListViewController(theme: .appLight, presentation: .dashboard)
        dashboard.barItemGroups = [UIBarButtonItemGroup(barButtonItems: [gear], representativeItem: nil)]
        dashboard.loadViewIfNeeded()
        XCTAssertTrue(dashboard.navigationItem.trailingItemGroups.isEmpty)
        let full = HomeListViewController(theme: .appLight)
        full.barItemGroups = [UIBarButtonItemGroup(barButtonItems: [gear], representativeItem: nil)]
        full.loadViewIfNeeded()
        XCTAssertEqual(full.navigationItem.trailingItemGroups.count, 1)
    }

    func testCommandNAndCommandFAreOffered() {
        let vc = HomeListViewController(theme: .appDark)
        vc.loadViewIfNeeded()
        let commands = vc.keyCommands ?? []
        XCTAssertTrue(commands.contains { $0.input == "n" && $0.modifierFlags == .command })
        XCTAssertTrue(commands.contains { $0.input == "f" && $0.modifierFlags == .command })
    }

    func testListLayoutKeepsRowsAndNoCards() {
        let vc = phone(R2aFixture.input(layout: .list))
        XCTAssertFalse(vc.snapshot.allItems.contains { $0.kind == .sessionCard })
        // Continue Working caps at 3 rows; the still-working remainder falls through to the compact Working list.
        XCTAssertEqual(vc.snapshot.sections.first { $0.id == "recent" }?.items.filter { $0.kind == .recentRow }.count, 3)
        XCTAssertEqual(vc.snapshot.sections.first { $0.id == "working" }?.items.filter { $0.kind == .treeRow }.count, 3)
    }

    /// R2c wiring: Home tells the app it is about to show (capture the page leaving) and reads the cards again.
    func testAppearingAsksForCaptureAndReloadsSnapshots() async throws {
        let provider = FakeHomeSnapshots()
        let vc = phone()
        vc.snapshots = provider
        await vc.snapshotTask?.value
        await vc.loadSnapshots()
        var appeared = 0
        vc.onWillAppear = { appeared += 1 }
        provider.stored["o2"] = HomeSnapshot(data: FakeHomeSnapshots.image(.darkGray), capturedAt: R2aFixture.now)
        vc.beginAppearanceTransition(true, animated: false)
        vc.endAppearanceTransition()
        XCTAssertEqual(appeared, 1)
        await vc.snapshotTask?.value
        XCTAssertEqual(vc.currentInput.snapshotTimes["o2"], R2aFixture.now)
    }
}
#endif
