#if canImport(UIKit)
import AppCore
import HostRender
import ShinDesign
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
private final class R7cToolProvider: TerminalToolProvider {
    let tools: [TerminalTool] = [.files, .git]
    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController { UIViewController() }
}

/// R7c (iPad run 3, B5): with the app's attach button and the mic in the fixed right group, the bar showed only
/// attach, mic and Enter spread across the width — the fixed group stretched and the scrolling row (keys, Compose,
/// Customize) got no width. DESIGN: the bar keeps attach, Compose and mic reachable on every width.
@MainActor
final class R7cKeyBarComposeUIKitTests: XCTestCase {
    /// The attach button exactly as AppM5 adds it: only ≥ 44 constraints, inserted first in the fixed group.
    private func attachButton() -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "paperclip"), for: .normal)
        button.accessibilityIdentifier = "terminal.attach"
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        return button
    }

    /// `installedFirst`: AppM5 installs the mic and attach button before the page is on screen.
    private func page(size: CGSize, installedFirst: Bool) throws -> TerminalPageViewController {
        let page = try PageFixtures.page(theme: .appDark, session: PageFixtures.session(.connected),
                                         tools: R7cToolProvider(), device: .iPad)
        let install = {
            let mic = VoiceMicButton(theme: .appDark, controller: VoiceFixtures.controller(recorder: FakeVoiceRecorder()),
                                     prominent: true)
            // The mic has only `width ≥ 44`; on the iPad simulator Auto Layout gave it 595 pt (run 3 hierarchy) and
            // squeezed the keys out. Make that choice deterministic here: the mic leans wide at low priority.
            let lean = mic.widthAnchor.constraint(equalToConstant: 600)
            lean.priority = .defaultLow
            lean.isActive = true
            page.keyBar.setVoiceButton(mic)
            page.keyBar.setSwitcherButton(KeyBarSwitcherButton(theme: .appDark))
            page.keyBar.setAttachButton(self.attachButton())
        }
        if installedFirst { page.loadViewIfNeeded(); install() }
        HostRender.host(page, size: size, theme: .dark)
        if !installedFirst { install() }
        PageFixtures.settle(page.view)
        page.keyBar.setNeedsLayout()
        page.keyBar.layoutIfNeeded()
        return page
    }

    func testComposeAndKeysKeepTheirRowWhenAttachAndMicAreInstalled() throws {
        for size in [HostRender.Device.iPad.size, CGSize(width: 1366 - 320, height: 1024), HostRender.Device.iPhone.size] {
            for installedFirst in [true, false] {
            let page = try page(size: size, installedFirst: installedFirst)
            let bar = page.keyBar
            let fixed = bar.trailingStack
            XCTAssertLessThanOrEqual(fixed.bounds.width, 44 + 44 + 90 + 3 * CGFloat(ShinSpacing.xs) + 1,
                                     "\(size): the fixed group hugs attach, mic and Enter: \(fixed.frame)")
            XCTAssertGreaterThan(bar.scrollView.bounds.width, bar.bounds.width / 2, "\(size): the keys keep the row")
            let compose = try XCTUnwrap(bar.composeButton)
            let frame = compose.convert(compose.bounds, to: bar)
            XCTAssertGreaterThan(frame.width, 0, "\(size)")
            for view in fixed.arrangedSubviews {
                XCTAssertFalse(view.hasAmbiguousLayout, "\(size): \(type(of: view)) width is decided, not left to chance")
                XCTAssertLessThanOrEqual(view.bounds.width, 90, "\(size): \(type(of: view)) does not stretch")
            }
        }
        }
    }
}
#endif
