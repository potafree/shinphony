import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// Wave F3b (#753, A4): the capsule carries the warning status dot beside its words, shows a pressed state, fades in
/// 160 ms under Reduce Motion, and its controller's view is as tall as the capsule so the overlay that holds it
/// never has a fixed height.
@MainActor
final class F3bCapsuleUIKitTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_763_250_000)

    private func entry(title: String = "fix tap routing", message: String? = "Which branch?") -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(
                id: "c_a", title: title, mux: "hc", directory: "/Users/me/repos/Shinphony", agent: "claude",
                state: .question, stateSource: .hook, since: Self.now, message: message),
            hostId: "s1", hostName: "Mac mini")
    }

    private func controller(theme: ShinTheme = .appDark) -> NeedsYouCapsuleViewController {
        NeedsYouCapsuleViewController(
            theme: theme, seenMarker: FakeSeenMarker(), hapticSink: FakeWarningHaptic(), announcer: FakeAnnouncer(),
            scheduler: FakeHoldScheduler().schedule, reduceMotionProvider: { false })
    }

    private func colorEqual(_ a: UIColor?, _ b: UIColor) -> Bool {
        guard let a else { return false }
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return abs(r1 - r2) < 0.01 && abs(g1 - g2) < 0.01 && abs(b1 - b2) < 0.01 && abs(a1 - a2) < 0.01
    }

    func testTheCapsuleShowsTheWarningStatusDotBesideTheHeadline() {
        for theme in [ShinTheme.appDark, ShinTheme.appLight] {
            let vc = controller(theme: theme)
            _ = HostRender.host(vc, size: CGSize(width: 393, height: 700), theme: theme.isDark ? .dark : .light)
            vc.show(NeedsYouAnnouncement(pending: [entry()]), animated: false)
            vc.capsuleView.setNeedsLayout()
            vc.view.setNeedsLayout()
            vc.view.layoutIfNeeded()
            let dot = vc.capsuleView.statusDot
            XCTAssertEqual(dot.accessibilityIdentifier, "needsYou.statusDot")
            XCTAssertTrue(dot.isDescendant(of: vc.capsuleView))
            XCTAssertEqual(dot.bounds.size, CGSize(width: 6, height: 6), "DESIGN: status colours live in 6 pt dots")
            XCTAssertEqual(dot.layer.cornerRadius, 3)
            XCTAssertTrue(colorEqual(dot.backgroundColor, theme.warning.uiColor), theme.isDark ? "dark" : "light")
            let dotFrame = dot.convert(dot.bounds, to: vc.capsuleView)
            let headline = vc.capsuleView.headlineLabel.convert(vc.capsuleView.headlineLabel.bounds, to: vc.capsuleView)
            XCTAssertLessThanOrEqual(dotFrame.maxX, headline.minX, "the dot leads the words it colours")
            XCTAssertEqual(dotFrame.midY, headline.midY, accuracy: 6, "dot \(dotFrame) box \(dot.superview!.frame) row \(dot.superview!.superview!.frame) headline \(headline) capsule \(vc.capsuleView.bounds)")
            XCTAssertFalse(dot.isAccessibilityElement)
        }
    }

    func testPressingTheCapsuleShowsAHighlight() {
        let vc = controller()
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 700), theme: .dark)
        vc.show(NeedsYouAnnouncement(pending: [entry()]), animated: false)
        vc.view.layoutIfNeeded()
        let capsule = vc.capsuleView
        XCTAssertTrue(capsule.highlightView.isHidden)
        capsule.isHighlighted = true
        capsule.layoutIfNeeded()
        XCTAssertFalse(capsule.highlightView.isHidden)
        XCTAssertEqual(capsule.highlightView.frame, capsule.bounds)
        XCTAssertEqual(capsule.highlightView.layer.cornerRadius, capsule.bounds.height / 2, accuracy: 0.5)
        XCTAssertFalse(capsule.highlightView.isUserInteractionEnabled)
        capsule.isHighlighted = false
        XCTAssertTrue(capsule.highlightView.isHidden)
    }

    func testReduceMotionFadeIs160ms() {
        XCTAssertEqual(NeedsYouCapsuleViewController.fadeDuration, 0.16, accuracy: 0.0001)
    }

    /// The App pinned the overlay at 96 pt; at accessibility sizes the capsule wraps and is taller than that, so its
    /// lower part took no touches. The controller's view now follows the capsule.
    func testTheControllersViewIsAsTallAsTheCapsuleAtEveryTextSize() {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let vc = controller()
            let host = UIViewController()
            host.addChild(vc)
            vc.view.translatesAutoresizingMaskIntoConstraints = false
            host.view.addSubview(vc.view)
            NSLayoutConstraint.activate([
                vc.view.topAnchor.constraint(equalTo: host.view.topAnchor),
                vc.view.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
                vc.view.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            ])
            vc.didMove(toParent: host)
            HostRender.host(host, size: CGSize(width: 393, height: 852), theme: .dark, contentSizeCategory: category)
            vc.show(NeedsYouAnnouncement(pending: [entry(
                title: "Refactor the pairing confirm page and its tests",
                message: "Which of the two branches should I rebase onto before I continue with the change?")]),
                animated: false)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            let capsule = vc.capsuleView.frame
            XCTAssertGreaterThan(capsule.height, 40)
            XCTAssertEqual(vc.view.bounds.height, capsule.maxY + 8, accuracy: 0.5, "\(category.rawValue)")
            if category.isAccessibilityCategory {
                XCTAssertGreaterThan(capsule.maxY, 96, "taller than the old fixed overlay")
            }
        }
    }
}
#endif
