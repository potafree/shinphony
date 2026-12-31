import Foundation
import ShinModels

/// How much of the terminal a presentation hides (#979 PW-B, P0-4).
public enum TerminalCoverKind: Equatable, Sendable {
    /// Nothing over the terminal.
    case none
    /// A sheet, form sheet, popover or alert: part of the terminal stays visible (D4).
    case partial
    /// A full-screen presentation: nothing of the terminal is visible.
    case full

    static func maximum(_ lhs: Self, _ rhs: Self) -> Self {
        if lhs == .full || rhs == .full { return .full }
        if lhs == .partial || rhs == .partial { return .partial }
        return .none
    }
}

/// The scene's phase as the terminal sees it.
public enum TerminalAppPhase: Equatable, Sendable {
    case active
    /// The scene is visible but not active (system alert, Control Center, the app switcher).
    case inactive
    case background
}

/// The pure presence reducer (#979 PW-B, P0-4; TF-239 §1.4.6).
///
/// One place decides whether the grid is frozen, whether frames are drawn, whether the cursor blinks and whether
/// focus is reported. Before it these four were computed in four places with different predicates, which is how
/// `isFrozen` and "on screen" came to disagree behind a sheet. No UIKit, no terminal: host-testable.
public struct TerminalPresence: Equatable, Sendable {
    public struct Input: Equatable, Sendable {
        public var inWindow: Bool
        /// A view that was never in a window (headless host tests, a page built before it is shown) is not
        /// off screen: `window == nil` only means "pushed away" once it has been shown.
        public var hasBeenInWindow: Bool
        public var isHidden: Bool
        public var cover: TerminalCoverKind
        public var appPhase: TerminalAppPhase

        public init(inWindow: Bool, hasBeenInWindow: Bool = true, isHidden: Bool, cover: TerminalCoverKind,
                    appPhase: TerminalAppPhase) {
            self.inWindow = inWindow
            self.hasBeenInWindow = hasBeenInWindow
            self.isHidden = isHidden
            self.cover = cover
            self.appPhase = appPhase
        }
    }

    /// The grid is a contract with the remote: it does not change while anything covers the view.
    public var gridFrozen: Bool
    /// Frames are encoded and committed (RD-1).
    public var renderEnabled: Bool
    /// The cursor may blink (NR-22).
    public var blinkEnabled: Bool
    /// Focus-in is reported to programs that asked for it (DECSET 1004).
    public var focusReported: Bool
    /// The frame demand output asks for: the low `partialOutput` band under a partial cover (D4).
    public var outputDemand: FrameDemand

    public init(gridFrozen: Bool, renderEnabled: Bool, blinkEnabled: Bool, focusReported: Bool,
                outputDemand: FrameDemand) {
        self.gridFrozen = gridFrozen
        self.renderEnabled = renderEnabled
        self.blinkEnabled = blinkEnabled
        self.focusReported = focusReported
        self.outputDemand = outputDemand
    }

    public static func reduce(_ input: Input) -> TerminalPresence {
        let pushedAway = !input.inWindow && input.hasBeenInWindow
        if input.isHidden || pushedAway || input.cover == .full || input.appPhase == .background {
            return TerminalPresence(gridFrozen: true, renderEnabled: false, blinkEnabled: false,
                                    focusReported: false, outputDemand: .output)
        }
        if input.cover == .partial || input.appPhase == .inactive {
            return TerminalPresence(gridFrozen: true, renderEnabled: true, blinkEnabled: false,
                                    focusReported: input.inWindow, outputDemand: .partialOutput)
        }
        if !input.inWindow {
            // Never shown: lay out and draw as before, but nothing blinks or reports focus.
            return TerminalPresence(gridFrozen: false, renderEnabled: true, blinkEnabled: false,
                                    focusReported: false, outputDemand: .output)
        }
        return TerminalPresence(gridFrozen: false, renderEnabled: true, blinkEnabled: true, focusReported: true,
                                outputDemand: .output)
    }
}
