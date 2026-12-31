#if canImport(UIKit)
import AppCore
import AppCoreTesting
import HostRender
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// PR-2 (#809): while a session connects with no live output yet, the page shows the last cached snapshot honestly
/// (dimmed, timestamped) and never blocks the key bar or navigation; the first live byte dismisses it.
@MainActor
final class TerminalPageConnectingPreviewTests: XCTestCase {
    func testCachedSnapshotPreviewShowsWhileConnectingAndHidesOnFirstLiveOutput() throws {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let page = PageFixtures.host(
            try PageFixtures.page(session: PageFixtures.session(.connecting)), device: .iPhone)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 24)).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 24))
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        page.setConnectingSnapshotPreview(image: image, capturedAt: now.addingTimeInterval(-120), now: now)
        PageFixtures.settle(page.view)

        XCTAssertFalse(page.connectingPreviewView.isHidden)
        XCTAssertEqual(page.connectingSnapshotImageView.alpha, 0.32, accuracy: 0.001)
        XCTAssertEqual(page.connectingSnapshotPillLabel.text, "Last snapshot · 2m ago")
        XCTAssertFalse(page.connectingPreviewView.isUserInteractionEnabled)
        XCTAssertFalse(page.connectingSnapshotImageView.isUserInteractionEnabled)

        var notified = 0
        page.onDidReceiveTerminalOutput = { notified += 1 }
        page.terminalView.feed(Data("prompt$ ".utf8))
        XCTAssertEqual(notified, 1)
        XCTAssertTrue(page.connectingPreviewView.isHidden, "the first live byte dismisses the cached snapshot")
    }

    /// Round 2: the fade-out is asynchronous, so a snapshot shown again before it ends must survive the old
    /// completion. The test holds the fade open by hand so the race is deterministic.
    func testShowingAgainWhileTheFadeOutIsStillRunningKeepsTheNewPreview() throws {
        let page = PageFixtures.host(
            try PageFixtures.page(session: PageFixtures.session(.connecting)), device: .iPhone)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 24)).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 24))
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var pendingFade: ((Bool) -> Void)?
        page.connectingPreviewFadeOut = { _, completion in pendingFade = completion }
        defer { page.connectingPreviewFadeOut = nil }

        page.setConnectingSnapshotPreview(image: image, capturedAt: now.addingTimeInterval(-120), now: now)
        XCTAssertFalse(page.connectingPreviewView.isHidden)

        // The connect clears the base: the fade starts but is held open.
        page.apply(session: PageFixtures.session(.disconnected))
        XCTAssertNotNil(pendingFade, "the fade-out ran")

        // A new connect shows a fresh snapshot before the first fade has ended.
        page.apply(session: PageFixtures.session(.connecting))
        page.setConnectingSnapshotPreview(image: image, capturedAt: now.addingTimeInterval(-60), now: now)
        XCTAssertFalse(page.connectingPreviewView.isHidden)

        // The stale completion runs now; it must not hide the new preview.
        pendingFade?(true)
        XCTAssertFalse(page.connectingPreviewView.isHidden, "a stale fade completion hid the new preview")
    }
}
#endif
