import CoreGraphics
import Foundation

/// TF-239 §1.4.2 — the pure grid-latch policy.
///
/// The grid is a contract with the foreground process, so a view that is only
/// *covered* (keyboard, IME switch, Composer, photo picker) must not resize it
/// in the primary screen. Instead the tallest grid seen for the current latch
/// key is kept, and `TerminalController` shows a cursor-anchored
/// `ViewportWindow` of it. Alt-screen apps (`vim`, `less`, `htop`, `tmux`) do
/// fit the visible rows; a modal cover freezes the grid entirely.
///
/// A pure value type: no UIKit, no terminal. Host-testable.
public enum GridPolicy {
    /// The identity of a latch: a height-only change to the view (keyboard)
    /// keeps the same key, so the latch survives it. A rotation changes
    /// `cols`; a font change changes `cellPixelHeight`; a real window resize
    /// (Stage Manager, Split View) changes `windowSize`.
    public struct LatchKey: Equatable {
        public var cols: Int
        public var cellPixelHeight: Int
        /// The owning window's bounds in points, normalized to whole points so
        /// sub-point layout jitter does not reset the latch.
        public var windowSize: CGSize

        public init(cols: Int, cellPixelHeight: Int, windowSize: CGSize) {
            self.cols = cols
            self.cellPixelHeight = cellPixelHeight
            self.windowSize = Self.normalized(windowSize)
        }

        /// Whole points, with any non-finite value treated as zero.
        static func normalized(_ size: CGSize) -> CGSize {
            func whole(_ value: CGFloat) -> CGFloat {
                value.isFinite ? value.rounded() : 0
            }
            return CGSize(width: whole(size.width), height: whole(size.height))
        }
    }

    /// The latched rows for one `LatchKey`. Grows only while the key is stable.
    public struct Latch: Equatable {
        public var key: LatchKey
        public var rows: Int

        public init(key: LatchKey, rows: Int) {
            self.key = key
            self.rows = max(rows, 1)
        }
    }

    /// Everything `targetGrid` needs. `current` is the grid the controller has
    /// already applied; nil before the first layout, so a frozen first layout
    /// still fits the view.
    public struct Input {
        public var policy: OcclusionPolicy
        public var isFrozen: Bool
        public var isAltScreen: Bool
        public var key: LatchKey
        public var visibleCols: Int
        public var visibleRows: Int
        public var currentCols: Int?
        public var currentRows: Int?
        public var latch: Latch?
        public var hintRows: Int?

        public init(policy: OcclusionPolicy, isFrozen: Bool, isAltScreen: Bool, key: LatchKey,
                    visibleCols: Int, visibleRows: Int, currentCols: Int? = nil, currentRows: Int? = nil,
                    latch: Latch? = nil, hintRows: Int? = nil) {
            self.policy = policy
            self.isFrozen = isFrozen
            self.isAltScreen = isAltScreen
            self.key = key
            self.visibleCols = visibleCols
            self.visibleRows = visibleRows
            self.currentCols = currentCols
            self.currentRows = currentRows
            self.latch = latch
            self.hintRows = hintRows
        }
    }

    /// The grid to apply and the latch to keep for the next call.
    public struct Decision: Equatable {
        public var cols: Int
        public var rows: Int
        public var latch: Latch?

        public init(cols: Int, rows: Int, latch: Latch?) {
            self.cols = cols
            self.rows = rows
            self.latch = latch
        }
    }

    public static func targetGrid(_ input: Input) -> Decision {
        // A cover freezes the grid (and the latch): the visible rows may still
        // change, but the remote contract does not.
        if input.isFrozen, let cols = input.currentCols, let rows = input.currentRows {
            return Decision(cols: cols, rows: rows, latch: input.latch)
        }
        var latch = input.latch
        let floor = max(input.visibleRows, input.hintRows ?? 0)
        if latch?.key != input.key {
            latch = Latch(key: input.key, rows: floor)
        } else if let current = latch {
            latch = Latch(key: current.key, rows: max(current.rows, floor))
        } else {
            latch = Latch(key: input.key, rows: floor)
        }
        let rows: Int
        switch input.policy {
        case .resizeGrid:
            rows = input.visibleRows
        case .viewportWindow:
            rows = input.isAltScreen ? input.visibleRows : (latch?.rows ?? input.visibleRows)
        }
        return Decision(cols: max(input.visibleCols, 1), rows: max(rows, 1), latch: latch)
    }
}
