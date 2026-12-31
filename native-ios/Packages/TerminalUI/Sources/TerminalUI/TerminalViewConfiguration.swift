import ShinModels

/// How a height-only change to the view (keyboard, IME switch, Composer,
/// photo picker or another modal cover) affects the remote grid (TF-239
/// §1.4.2). The grid is a contract with the foreground process
/// (`TIOCSWINSZ` → `SIGWINCH`), so a cover that only hides part of the view
/// must not resize it in the primary screen.
public enum OcclusionPolicy: Equatable {
    /// Latch the grid at the tallest height seen for the current latch key
    /// `(cols, cellPixelHeight, windowSize)` and show a cursor-anchored
    /// window of it. Default: 0 `SIGWINCH` for keyboard/IME/Composer/picker
    /// in the primary screen (TF-239).
    case viewportWindow
    /// Fit the grid to the visible rows every time: the pre-TF-239
    /// behaviour, kept as the kill switch for a quick rollback in a TF build.
    case resizeGrid
}

/// Options for `TerminalView` / `TerminalViewController`.
public struct TerminalViewConfiguration: Equatable {
    /// Send terminal query answers (DA, CPR, size reports) to `onSend`.
    /// Set false for sources that answer themselves (Rex: M96).
    public var forwardsQueryReplies: Bool
    /// Show the key bar above the keyboard (`inputAccessoryView`).
    public var showsKeyBar: Bool
    public var keyBarKeys: [KeyBarKey]
    /// Accessibility identifier of the terminal view.
    public var accessibilityIdentifier: String
    /// Identifier of the marker element that appears after the first frame
    /// is presented (Bench SP-12 `BENCH_READY_ID` default).
    public var readyIdentifier: String
    public var scrollSource: ScrollSource
    public var coalescesWheelUntilOutput: Bool
    /// Font, size and cursor from Settings; a change applies on the view's next frame.
    public var appearance: TerminalAppearance
    /// Grid-latch policy for height-only occlusion (TF-239). Default
    /// `.viewportWindow`; `.resizeGrid` is the kill switch.
    public var occlusionPolicy: OcclusionPolicy

    public init(forwardsQueryReplies: Bool = true, showsKeyBar: Bool = true,
                keyBarKeys: [KeyBarKey] = KeyBarKey.standard,
                accessibilityIdentifier: String = "terminal-view",
                readyIdentifier: String = "terminal-ready",
                scrollSource: ScrollSource = .plain, coalescesWheelUntilOutput: Bool = false,
                appearance: TerminalAppearance = TerminalAppearance(),
                occlusionPolicy: OcclusionPolicy = .viewportWindow) {
        self.forwardsQueryReplies = forwardsQueryReplies
        self.showsKeyBar = showsKeyBar
        self.keyBarKeys = keyBarKeys
        self.accessibilityIdentifier = accessibilityIdentifier
        self.readyIdentifier = readyIdentifier
        self.scrollSource = scrollSource
        self.coalescesWheelUntilOutput = coalescesWheelUntilOutput
        self.appearance = appearance
        self.occlusionPolicy = occlusionPolicy
    }
}
