import ShinModels
import XCTest
@testable import TerminalUI

/// #979 PW-B (P0-4): one pure reducer decides whether the grid is frozen, whether frames are drawn, whether the
/// cursor blinks and whether focus is reported. The truth table covers every cover, hidden, window and app-phase
/// state, so `isFrozen` and "on screen" can no longer disagree behind a sheet.
final class TerminalPresenceTests: XCTestCase {
    private func reduce(inWindow: Bool = true, hasBeenInWindow: Bool = true, isHidden: Bool = false,
                        cover: TerminalCoverKind = .none, appPhase: TerminalAppPhase = .active) -> TerminalPresence {
        TerminalPresence.reduce(TerminalPresence.Input(
            inWindow: inWindow, hasBeenInWindow: hasBeenInWindow, isHidden: isHidden, cover: cover, appPhase: appPhase))
    }

    private func assert(_ presence: TerminalPresence, frozen: Bool, render: Bool, blink: Bool, focus: Bool,
                        demand: FrameDemand, _ label: String, line: UInt = #line) {
        XCTAssertEqual(presence.gridFrozen, frozen, "\(label): gridFrozen", line: line)
        XCTAssertEqual(presence.renderEnabled, render, "\(label): renderEnabled", line: line)
        XCTAssertEqual(presence.blinkEnabled, blink, "\(label): blinkEnabled", line: line)
        XCTAssertEqual(presence.focusReported, focus, "\(label): focusReported", line: line)
        XCTAssertEqual(presence.outputDemand, demand, "\(label): outputDemand", line: line)
    }

    func testVisibleActiveUncoveredViewDrawsBlinksAndFollowsTheView() {
        assert(reduce(), frozen: false, render: true, blink: true, focus: true, demand: .output, "visible")
    }

    func testFullCoverFreezesTheGridAndStopsDrawingAndBlinking() {
        assert(reduce(cover: .full), frozen: true, render: false, blink: false, focus: false, demand: .output,
               "full-screen modal")
        assert(reduce(isHidden: true), frozen: true, render: false, blink: false, focus: false, demand: .output,
               "hidden (Files / Git tab)")
        assert(reduce(inWindow: false), frozen: true, render: false, blink: false, focus: false, demand: .output,
               "pushed out of the window")
        assert(reduce(appPhase: .background), frozen: true, render: false, blink: false, focus: false,
               demand: .output, "background")
    }

    func testPartialCoverFreezesTheGridDrawsOutputAtTheLowRateAndNeverBlinks() {
        assert(reduce(cover: .partial), frozen: true, render: true, blink: false, focus: true,
               demand: .partialOutput, "page sheet / form sheet / popover / alert")
        assert(reduce(appPhase: .inactive), frozen: true, render: true, blink: false, focus: true,
               demand: .partialOutput, "scene inactive (system alert, Control Center)")
    }

    func testTheStrongestCoverWins() {
        for phase in [TerminalAppPhase.active, .inactive, .background] {
            for cover in [TerminalCoverKind.none, .partial, .full] {
                for hidden in [false, true] {
                    for inWindow in [false, true] {
                        let presence = reduce(inWindow: inWindow, isHidden: hidden, cover: cover, appPhase: phase)
                        let full = hidden || !inWindow || cover == .full || phase == .background
                        let partial = !full && (cover == .partial || phase == .inactive)
                        let label = "phase=\(phase) cover=\(cover) hidden=\(hidden) inWindow=\(inWindow)"
                        XCTAssertEqual(presence.gridFrozen, full || partial, label)
                        XCTAssertEqual(presence.renderEnabled, !full, label)
                        XCTAssertEqual(presence.blinkEnabled, !full && !partial, label)
                        XCTAssertEqual(presence.focusReported, !full, label)
                        XCTAssertEqual(presence.outputDemand, partial ? .partialOutput : .output, label)
                    }
                }
            }
        }
    }

    /// A view that was never in a window (headless host tests, a view built before it is shown) is not frozen and
    /// keeps drawing, exactly as before: `window == nil` only means "off screen" once it has been shown.
    func testANeverShownViewIsNotFrozenAndDoesNotBlink() {
        assert(reduce(inWindow: false, hasBeenInWindow: false), frozen: false, render: true, blink: false,
               focus: false, demand: .output, "headless")
        assert(reduce(inWindow: false, hasBeenInWindow: false, isHidden: true), frozen: true, render: false,
               blink: false, focus: false, demand: .output, "headless and hidden")
    }
}
