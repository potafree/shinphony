import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// TF 235 (W1-3, #810) criteria 4 and the Wave 2 hookup: a 1 Hz live snapshot refresh updates an existing card's
/// `UIImageView` and capture chip in place, with no collection-view layout invalidation (0 pt height change), and
/// the list reports drag/deceleration so the refresher can pause while the person scrolls.
@MainActor
final class HomeLiveThumbnailUpdateTests: XCTestCase {
    private let now = HomeTestSupport.now

    private func phone(_ input: HomeListInput = R2aFixture.input()) -> HomeListViewController {
        let vc = HomeListViewController(theme: .appDark)
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark, contentSizeCategory: .large)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    func testUpdatingExistingCardThumbnailDoesNotInvalidateCollectionLayout() async throws {
        let provider = FakeHomeSnapshots([
            "o0": HomeSnapshot(data: FakeHomeSnapshots.image(.darkGray), capturedAt: now.addingTimeInterval(-120))
        ])
        let vc = phone()
        vc.snapshots = provider
        await vc.loadSnapshots()
        vc.collectionView.layoutIfNeeded()

        let path = try XCTUnwrap(vc.indexPath(ofItemId: "card:s1/o0"))
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeSessionCardCell)
        XCTAssertNotNil(cell.thumbnailView.image)
        let heightBefore = cell.frame.height

        var last: UIImage?
        for index in 0..<5 {
            let image = try XCTUnwrap(UIImage(data: FakeHomeSnapshots.image(index.isMultiple(of: 2) ? .systemBlue : .systemGreen)))
            last = image
            vc.updateLiveSnapshot(key: "tab:o0", image: image, capturedAt: now, now: now)
        }
        XCTAssertTrue(cell.thumbnailView.image === last, "the visible card's thumbnail is replaced in place")
        XCTAssertEqual(cell.captureLabel.text, "Just now")
        XCTAssertEqual(cell.frame.height, heightBefore, accuracy: 0, "live updates never reflow the grid")
    }

    /// Round 2 P0: a card with a remote target must be read by its canonical `target:<serverID>/<identity>` key
    /// first; only when that misses may it fall back to the pre-#810 bare session id.
    func testLoadSnapshotsQueriesCanonicalKeyFirstAndFallsBackToLegacySessionId() async throws {
        let target = RemoteSessionTarget(manager: .hc, name: "t2sh", hcSpace: "Shinphony")
        let tree = ConversationTree.build([
            MachineTreeInput(server: HomeTestSupport.server("s1", "Mac mini"), connected: true,
                             open: [OpenConversation(id: "o-target", title: "Targeted session", target: target)])
        ])
        let conversation = try XCTUnwrap(tree.machines.first?.conversations.first)
        let canonicalKey = HomeSnapshotKey.resolve(serverID: "s1", target: target, sessionID: conversation.id)
        XCTAssertNotEqual(canonicalKey, conversation.id)

        var input = HomeTestSupport.input(
            tree: tree,
            recent: [RecentCandidate(id: conversation.id, serverId: "s1", focusedAt: now, connected: true)],
            expandedMachines: ["s1"])
        input.layout = .cards

        // The canonical key is stored: it must be queried first and the thumbnail must show.
        let canonicalProvider = FakeHomeSnapshots([
            canonicalKey: HomeSnapshot(data: FakeHomeSnapshots.image(.systemBlue), capturedAt: now)
        ])
        let canonicalVC = phone(input)
        canonicalVC.snapshots = canonicalProvider
        await canonicalVC.snapshotTask?.value
        XCTAssertEqual(canonicalProvider.asked, [canonicalKey], "the canonical key is queried, not the bare id")
        let canonicalPath = try XCTUnwrap(canonicalVC.indexPath(ofItemId: "card:s1/\(conversation.id)"))
        let canonicalCell = try XCTUnwrap(canonicalVC.collectionView.cellForItem(at: canonicalPath) as? HomeSessionCardCell)
        XCTAssertNotNil(canonicalCell.thumbnailView.image)

        // Only the legacy session id is stored: the canonical miss falls back to it.
        let legacyProvider = FakeHomeSnapshots([
            conversation.id: HomeSnapshot(data: FakeHomeSnapshots.image(.systemGreen), capturedAt: now)
        ])
        let legacyVC = phone(input)
        legacyVC.snapshots = legacyProvider
        await legacyVC.snapshotTask?.value
        XCTAssertEqual(legacyProvider.asked, [canonicalKey, conversation.id],
                       "canonical key first, then the bare session id")
        let legacyPath = try XCTUnwrap(legacyVC.indexPath(ofItemId: "card:s1/\(conversation.id)"))
        let legacyCell = try XCTUnwrap(legacyVC.collectionView.cellForItem(at: legacyPath) as? HomeSessionCardCell)
        XCTAssertNotNil(legacyCell.thumbnailView.image)
    }

    func testScrollStateTracksDragAndDecelerationForTheRefresher() {
        let vc = phone()
        var states: [Bool] = []
        vc.onScrollStateChanged = { states.append($0) }
        XCTAssertFalse(vc.isUserScrolling)
        let scroll = vc.collectionView
        scroll.delegate?.scrollViewWillBeginDragging?(scroll)
        XCTAssertTrue(vc.isUserScrolling)
        scroll.delegate?.scrollViewDidEndDragging?(scroll, willDecelerate: true)
        XCTAssertTrue(vc.isUserScrolling)
        scroll.delegate?.scrollViewDidEndDecelerating?(scroll)
        XCTAssertFalse(vc.isUserScrolling)
        XCTAssertEqual(states, [true, false])
    }
}
#endif
