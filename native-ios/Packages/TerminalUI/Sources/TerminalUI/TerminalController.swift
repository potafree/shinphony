import CoreGraphics
import Foundation
import TerminalCore
import TerminalRenderer

/// Schedules a coalesced `onResize` after an interval and returns a cancel
/// token. `TerminalView` installs the trailing (60 ms) one; a bare
/// controller reports at once, which keeps SP-15's first-paint tests direct.
public typealias ResizeScheduler = (TimeInterval, @escaping () -> Void) -> () -> Void

extension TerminalController {
    /// Reports a grid change as soon as it is scheduled.
    public static let immediateResizeScheduler: ResizeScheduler = { _, work in
        work()
        return {}
    }

    /// Reports a grid change once it has been quiet for the interval: a
    /// single keyboard transition's 2-4 height steps send one `SIGWINCH`.
    public static let trailingResizeScheduler: ResizeScheduler = { interval, work in
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: item)
        return { item.cancel() }
    }
}

/// Platform-neutral state behind `TerminalView`: it owns the follow
/// decision, the text-input document, the key encoder and the selection
/// model, and keeps the TerminalCore terminal in step with them.
///
/// Main thread (or one serial context), like `Terminal` itself. Geometry is
/// in points; `scale` converts the renderer's pixel cells.
public final class TerminalController {
    public static let defaultKittyImageStorageBytes = 64 << 20

    public let terminal: Terminal
    public let follow: FollowTracker
    public let composer = InputComposer()
    public let selection: SelectionModel
    public let imageFeed = KittyImageFeed()
    /// The cursor's blink phase (NR-22).
    public let blinker = CursorBlinker()
    /// Monotonic seconds for the blink phase; tests substitute their own.
    public var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    private let keyInput: KeyInput
    private var outputCount = 0
    private var outputCountWhenHidden: Int?

    /// Bytes for the remote: typed text, keys, paste, query replies.
    /// Every caller (`deliver`, `TerminalKeyboard`, query replies) reads it
    /// through the #941 PR A arrow-trace hook: whole arrow/navigation
    /// sequences are recorded as hex in `inputTrace`; anything else is not.
    public var onSend: ((Data) -> Void)? {
        get {
            guard let sink = sendSink else { return nil }
            return { [weak self] data in
                self?.traceOutgoing(data)
                sink(data)
            }
        }
        set { sendSink = newValue }
    }
    private var sendSink: ((Data) -> Void)?
    /// #941 PR A: zero-PII floating-cursor / arrow trace.
    public let inputTrace = FloatingCursorTrace()

    private func traceOutgoing(_ data: Data) {
        // Cheap reject first: every traced sequence starts with ESC.
        guard data.first == 0x1B else { return }
        inputTrace.noteSend(Array(data), decckm: terminal.mode(DecMode.cursorKeys),
                            isAltScreen: terminal.isAltScreen)
    }
    /// The grid changed size (cols, rows).
    public var onResize: ((Int, Int) -> Void)?
    /// Fires alongside `onResize` when the report actually goes out (not when
    /// it is merely scheduled), so the view can arm its post-resize window at
    /// the right moment (TF-236).
    public var onDidReportResize: ((Int, Int) -> Void)?
    public var onCursorBlinkReset: (() -> Void)?

    /// How long a grid change waits for the layout to settle before it is
    /// reported. `TerminalView` uses 60 ms; the first layout always reports
    /// synchronously, whatever this is set to (SP-15).
    public var resizeCoalesceInterval: TimeInterval = 0.060
    /// How long a *height-only* grid change (keyboard/IME switch; cols
    /// unchanged) waits before it is reported. Longer than the width-change
    /// interval: an IME switch changes `rows` by 1-4 for ~200 ms and a fast
    /// `SIGWINCH` makes the remote replay its whole transcript (TF-236).
    public var heightOnlyResizeCoalesceInterval: TimeInterval = 0.300
    /// Schedules the trailing report of a coalesced grid change. Tests and a
    /// bare controller use `immediateResizeScheduler`.
    public var resizeScheduler: ResizeScheduler = TerminalController.immediateResizeScheduler

    /// Whether terminal query answers (DA, CPR, size reports) go to
    /// `onSend`. False for sources that answer themselves (Rex, M96).
    public var forwardsQueryReplies = true

    /// How height-only occlusion changes the grid (TF-239 §1.4.2).
    /// `TerminalView` sets this from its configuration (default
    /// `.viewportWindow`); a bare controller keeps today's `.resizeGrid` so
    /// the pure/first-paint tests stay the identity case.
    public var occlusionPolicy: OcclusionPolicy = .resizeGrid
    /// The grid latch for `occlusionPolicy == .viewportWindow`.
    private var gridLatch: GridPolicy.Latch?

    public private(set) var cellPixelWidth: Int
    public private(set) var cellPixelHeight: Int
    public private(set) var scale: Double
    /// The last grid sent to `onResize` (a bare controller reports at once;
    /// the view coalesces later changes); nil before the first layout. A
    /// source that opens after the view laid out opens at this size (SP-15).
    public private(set) var reportedGrid: (cols: Int, rows: Int)?
    private var interactiveTransitionFrozen = false
    private var pendingResizeGrid: (cols: Int, rows: Int)?
    private var pendingResizeCancel: (() -> Void)?

    public init(terminal: Terminal, cellPixelWidth: Int, cellPixelHeight: Int, scale: Double,
                kittyImageStorageBytes: Int? = TerminalController.defaultKittyImageStorageBytes) throws {
        self.terminal = terminal
        self.actualVisibleRows = max(terminal.rows, 1)
        self.cellPixelWidth = max(cellPixelWidth, 1)
        self.cellPixelHeight = max(cellPixelHeight, 1)
        self.scale = scale > 0 ? scale : 1
        follow = FollowTracker(tolerance: 1 / (scale > 0 ? scale : 1))
        keyInput = try KeyInput()
        let cell = GridSizer.cellSizeInPoints(cellWidth: self.cellPixelWidth, cellHeight: self.cellPixelHeight,
                                              scale: self.scale)
        selection = SelectionModel(geometry: GridGeometry(cellWidth: Double(cell.width), cellHeight: Double(cell.height),
                                                          cols: terminal.cols, rows: terminal.rows))
        installPngDecoder()
        if let kittyImageStorageBytes {
            try terminal.setKittyStorageLimit(kittyImageStorageBytes)
        }
        try terminal.setCellSize(width: self.cellPixelWidth, height: self.cellPixelHeight)
        terminal.setSizeReport(true)
        terminal.setWritePty { [weak self] bytes in
            guard let self, self.forwardsQueryReplies else { return }
            self.onSend?(Data(bytes))
        }
        follow.didLayout(maxOffset: scrollGeometry.maxOffset)
    }

    // MARK: Geometry

    public var cellSize: CGSize {
        GridSizer.cellSizeInPoints(cellWidth: cellPixelWidth, cellHeight: cellPixelHeight, scale: scale)
    }

    // MARK: Viewport window (TF-239 §1.4.3)

    /// Test seam: the whole rows the view shows. `nil` uses the terminal's own
    /// row count, which is the identity case (windowTop ≡ 0). P1-2 replaces
    /// this seam with the grid latch.
    public var visibleRowsOverrideForTesting: Int?

    /// Test seam: force `windowTop` before P1-2 enables the grid latch.
    public var forcedWindowTopForTesting: Int?

    /// The whole rows the last layout fitted into the view's current bounds.
    /// With the grid latch this is *not* `terminal.rows` while occluded; the
    /// window below shows only these rows of the taller grid.
    public private(set) var actualVisibleRows: Int

    /// The whole rows the view shows (the terminal's rows when unoccluded).
    public var visibleRows: Int {
        visibleRowsOverrideForTesting ?? actualVisibleRows
    }

    /// The first active-screen row shown at the top of the view.
    public var windowTop: Int {
        if let forced = forcedWindowTopForTesting { return max(0, forced) }
        return viewportWindow.windowTop
    }

    /// The whole active-screen rows in the window.
    public var shownRows: Int { min(visibleRows, terminal.rows) }

    /// The absolute display row shown at the top when following the bottom.
    public var maxTopRow: Int { terminal.scrollbackRows + windowTop }

    /// The absolute display row shown at the top of the view (TF-239 §1.4.3).
    /// In the window zone (`scrollbackRows ... maxTopRow`) ghostty stays at the
    /// bottom and this moves instead, so a sub-row offset's shift comes back
    /// from `windowShiftRows`.
    public private(set) var displayTop: Int = 0

    /// While reading inside the window zone, tracks the top shown cell so new
    /// output keeps that content row pinned instead of drifting (TF-239
    /// §1.4.6).
    private var windowPin: TrackedPosition?
    private var windowPinRow: Int?

    /// The whole rows the viewport window is shifted above ghostty's viewport.
    public var windowShiftRows: Int {
        let g = min(max(displayTop, 0), terminal.scrollbackRows)
        return max(0, min(displayTop - g, windowTop))
    }

    private var viewportWindow: ViewportWindow {
        ViewportWindow(gridRows: terminal.rows, visibleRows: visibleRows, scrollbackRows: terminal.scrollbackRows,
                       cursorRow: terminal.cursorScreenRow - terminal.scrollbackRows,
                       contentBottomRow: contentBottomRow)
    }

    /// Cached result of `contentBottomRow`. The scan is O(blank rows) and
    /// `windowTop` is read several times per layout/frame, so it is computed
    /// once per output/layout (TF-239 §1.4.2, budget ≤ 0.5 ms per feed).
    private var contentBottomCache: Int?

    /// The last active row whose text is not blank, never above the cursor.
    /// Only scanned while the grid is taller than the view; usually 0-3 rows
    /// (the status lines under an Ink input box).
    private var contentBottomRow: Int {
        let cursorRow = terminal.cursorScreenRow - terminal.scrollbackRows
        guard terminal.rows > visibleRows else { return cursorRow }
        if let cached = contentBottomCache, cached >= cursorRow { return cached }
        var value = cursorRow
        var row = terminal.rows - 1
        while row > cursorRow {
            let text = (try? terminal.rowText(terminal.scrollbackRows + row)) ?? ""
            if !text.trimmingCharacters(in: .whitespaces).isEmpty { value = row; break }
            row -= 1
        }
        contentBottomCache = value
        return value
    }

    /// Test seam: drop the cached `contentBottomRow` so the next read rescans
    /// (the budget test measures the scan, not a cache hit).
    func invalidateContentBottomCacheForTesting() {
        contentBottomCache = nil
    }

    private func clearWindowPin() {
        windowPin?.close()
        windowPin = nil
        windowPinRow = nil
    }

    /// Pins the cell at absolute row `row` while the user reads inside the
    /// window zone; anything outside (following, scrollback history above the
    /// zone) leaves the existing renumbering logic in charge.
    private func updateWindowPin(at row: Int?) {
        guard let row, !follow.isFollowing, row >= terminal.scrollbackRows else {
            clearWindowPin()
            return
        }
        guard windowPin == nil || windowPinRow != row else { return }
        windowPin = try? terminal.track(col: 0, row: row)
        windowPinRow = row
    }

    public var scrollGeometry: ScrollGeometry {
        let shown = shownRows
        let top = windowTop
        return ScrollGeometry(rowHeight: Double(cellSize.height),
                              totalRows: terminal.scrollbackRows + top + shown,
                              visibleRows: shown,
                              viewportHeight: Double(shown) * Double(cellSize.height), pixelScale: scale)
    }

    /// Insets the grid was last fitted into (SP-16 item 4). Grid-space
    /// points (caret, selection) stay inset-relative; the view adds
    /// the inset when converting to screen points.
    public private(set) var contentInsets: TerminalContentInsets = .zero

    /// Fits the grid to the view. Returns true when the terminal's grid
    /// changed. Rotation and the keyboard both land here. `insets` shrink
    /// the fitting area (SP-16 item 4). `onResize` fires whenever the grid
    /// differs from the last one reported, including the first layout when
    /// it matches the terminal's initial size: a remote that paints once at
    /// attach (hc) must learn the real grid (SP-15). A size with a zero
    /// dimension (a pass before constraints apply) is ignored.
    @discardableResult
    public func layout(viewSize: CGSize, insets: TerminalContentInsets = .zero,
                       windowSize: CGSize = .zero, isFrozen: Bool = false,
                       hintRows: Int? = nil) -> Bool {
        guard viewSize.width > 0, viewSize.height > 0 else { return false }
        contentInsets = insets
        contentBottomCache = nil
        let visible = GridSizer.grid(for: viewSize, scale: scale, cellWidth: cellPixelWidth,
                                     cellHeight: cellPixelHeight, insets: insets)
        actualVisibleRows = visible.rows
        let key = GridPolicy.LatchKey(cols: visible.cols, cellPixelHeight: cellPixelHeight,
                                      windowSize: windowSize)
        // A frozen layout may still change the visible rows; only the grid is
        // held. Before the first layout there is no `current` grid to hold.
        let decision = GridPolicy.targetGrid(GridPolicy.Input(
            policy: occlusionPolicy, isFrozen: isFrozen, isAltScreen: terminal.isAltScreen, key: key,
            visibleCols: visible.cols, visibleRows: visible.rows,
            currentCols: gridLatch == nil ? nil : terminal.cols,
            currentRows: gridLatch == nil ? nil : terminal.rows,
            latch: gridLatch, hintRows: hintRows))
        gridLatch = decision.latch
        let grid = (cols: decision.cols, rows: decision.rows)
        let cell = cellSize
        selection.geometry = GridGeometry(cellWidth: Double(cell.width), cellHeight: Double(cell.height),
                                          cols: grid.cols, rows: grid.rows)
        let colsChanged = grid.cols != terminal.cols
        let rowsChanged = grid.rows != terminal.rows
        guard colsChanged || rowsChanged else {
            // A height-only occlusion change keeps the grid but moves the
            // window: `actualVisibleRows` (and so `windowTop` / `maxOffset`)
            // changed while `terminal.cols`/`rows` did not. Re-anchor the top
            // shown row and re-measure follow before reporting (no `SIGWINCH`).
            displayTop = follow.isFollowing ? maxTopRow : min(max(displayTop, 0), maxTopRow)
            follow.didLayout(maxOffset: scrollGeometry.maxOffset)
            report(grid)
            return false
        }
        let wasFollowing = follow.isFollowing
        // Reading history: anchor the top visible cell so a resize (keyboard
        // or rotation) leaves that row on the top edge (TF-234). The tracked
        // position follows its text through reflow and pruning.
        let anchor: TrackedPosition? = !wasFollowing && !terminal.isAltScreen
            ? try? terminal.track(col: 0, row: terminal.scrollbar().offset)
            : nil
        defer { anchor?.close() }
        do {
            // Flutter's two-step resize: change the width first with the old
            // height, then the height, so a rotation (both change) keeps the
            // scrollback instead of clearing it.
            if colsChanged && rowsChanged {
                try terminal.resize(cols: grid.cols, rows: terminal.rows)
            }
            try terminal.resize(cols: grid.cols, rows: grid.rows)
        } catch {
            return false
        }
        if wasFollowing {
            terminal.scrollToBottom()
            displayTop = maxTopRow
        } else if let row = anchor?.position?.row {
            terminal.scrollToRow(row)
            displayTop = min(max(row, 0), maxTopRow)
        }
        if hasSelection { refreshSelectionFromEngine() }
        // The grid changed: any window-zone pin no longer tracks a shown row.
        clearWindowPin()
        follow.didLayout(maxOffset: scrollGeometry.maxOffset)
        report(grid)
        return true
    }

    /// The first grid goes out at once (SP-15: a source that opens after the
    /// first layout must attach at the real size with no delay). Later
    /// changes coalesce on the trailing edge, so one keyboard transition's
    /// 2-4 height steps reach the remote as a single `SIGWINCH` (TF-234).
    public func setInteractiveTransitionFrozen(_ frozen: Bool) {
        guard interactiveTransitionFrozen != frozen else { return }
        interactiveTransitionFrozen = frozen
        if frozen {
            pendingResizeCancel?()
            pendingResizeCancel = nil
        } else {
            report((terminal.cols, terminal.rows))
        }
    }

    private func report(_ grid: (cols: Int, rows: Int)) {
        if interactiveTransitionFrozen {
            pendingResizeGrid = grid
            return
        }
        guard let last = reportedGrid else {
            // The first grid goes to a remote that attaches afterwards
            // (SP-15); there is no earlier session to replay, so this is not
            // a "resize" the post-resize hold should window.
            cancelPendingResize()
            reportedGrid = grid
            onResize?(grid.cols, grid.rows)
            return
        }
        guard last.cols != grid.cols || last.rows != grid.rows else {
            // Back at the reported grid: the pending report is stale.
            cancelPendingResize()
            return
        }
        pendingResizeGrid = grid
        pendingResizeCancel?()
        // Width/rotation changes report on the short edge; a height-only
        // change (keyboard/IME) waits longer so one IME switch does not send
        // `SIGWINCH` (TF-236).
        let interval = grid.cols == last.cols ? heightOnlyResizeCoalesceInterval : resizeCoalesceInterval
        pendingResizeCancel = resizeScheduler(interval) { [weak self] in
            self?.flushPendingResizeReport()
        }
    }

    /// Reports a coalesced grid change now. A caller that needs the current
    /// grid before the trailing timer fires (a session that attaches and
    /// opens at `reportedGrid`) can flush it; tests call it instead of
    /// waiting.
    public func flushPendingResizeReport() {
        pendingResizeCancel?()
        pendingResizeCancel = nil
        guard !interactiveTransitionFrozen, let grid = pendingResizeGrid else { return }
        pendingResizeGrid = nil
        reportedGrid = grid
        onResize?(grid.cols, grid.rows)
        onDidReportResize?(grid.cols, grid.rows)
    }

    private func cancelPendingResize() {
        pendingResizeCancel?()
        pendingResizeCancel = nil
        pendingResizeGrid = nil
    }

    deinit {
        pendingResizeCancel?()
        clearWindowPin()
    }

    /// The font changed: new cell size in device pixels.
    public func setCellPixelSize(width: Int, height: Int, scale newScale: Double) {
        cellPixelWidth = max(width, 1)
        cellPixelHeight = max(height, 1)
        scale = newScale > 0 ? newScale : 1
        try? terminal.setCellSize(width: cellPixelWidth, height: cellPixelHeight)
    }

    // MARK: Output and scrolling

    /// Writes remote output. Returns what the view should do with its offset
    /// once it has laid out the new content height.
    @discardableResult
    public func feed(_ data: Data) -> FollowAction {
        guard !data.isEmpty else { return .none }
        let cursorBefore = (terminal.cursorX, terminal.cursorScreenRow)
        let hadSelection = hasSelection
        let wasAlt = terminal.isAltScreen
        follow.selectionPaused = hadSelection
        let viewportAnchor = hadSelection ? try? terminal.track(col: 0, row: displayTop) : nil
        defer { viewportAnchor?.close() }
        terminal.write(Array(data))
        if hadSelection {
            if wasAlt != terminal.isAltScreen {
                clearSelection()
            } else {
                refreshSelectionFromEngine()
            }
        }
        outputCount += 1
        contentBottomCache = nil
        if (terminal.cursorX, terminal.cursorScreenRow) != cursorBefore {
            blinker.reset(at: clock())
        } else {
            blinker.noteActivity(at: clock())
        }
        let action = follow.outputArrived()
        if action == .snapToBottom {
            terminal.scrollToBottom()
            displayTop = maxTopRow
            clearWindowPin()
        } else if hasSelection {
            let top = min(max(viewportAnchor?.position?.row ?? 0, 0), maxTopRow)
            displayTop = top
            terminal.scrollToRow(min(top, terminal.scrollbackRows))
            updateWindowPin(at: top)
        } else if windowPin != nil, let row = windowPin?.position?.row {
            // Reading inside the window zone: new output moves the tracked
            // cell, so the same row stays on screen instead of drifting.
            displayTop = min(max(row, 0), maxTopRow)
            windowPinRow = displayTop
        }
        selection.viewportTopRow = terminal.scrollbar().offset
        return action
    }

    /// The view set its content height from `scrollGeometry`: follow
    /// decisions now measure against that range (M102).
    public func contentLaidOut() {
        follow.didLayout(maxOffset: scrollGeometry.maxOffset)
    }

    /// The scroll view moved: show the matching rows. Returns the offset
    /// inside the top row (points) for sub-row smooth scrolling.
    @discardableResult
    public func applyScroll(offset: Double) -> Double {
        let geometry = scrollGeometry
        let top = geometry.topRow(forOffset: offset)
        // A ≥ scrollbackRows is inside the window zone: ghostty stays at the
        // bottom and the shift moves instead of the grid (TF-239 §1.4.3).
        let ghosttyOffset = min(max(top.row, 0), terminal.scrollbackRows)
        if ghosttyOffset >= terminal.scrollbackRows {
            terminal.scrollToBottom()
        } else if ghosttyOffset != terminal.scrollbar().offset {
            terminal.scrollToRow(ghosttyOffset)
        }
        displayTop = top.row
        updateWindowPin(at: top.row)
        selection.viewportTopRow = terminal.scrollbar().offset
        inRowOffset = top.row >= geometry.maxTopRow ? 0 : top.pixelOffset
        return inRowOffset
    }

    /// The in-row offset of the last `applyScroll`, in points.
    public private(set) var inRowOffset: Double = 0

    /// The scroll offset that shows the terminal's current viewport.
    /// Uses the tracked `displayTop`, not `terminal.viewportAtBottom`: ghostty
    /// is "at bottom" across the whole `[scrollbackRows, maxTopRow]` zone.
    public func contentOffsetForCurrentViewport() -> Double {
        let geometry = scrollGeometry
        if follow.isFollowing { return geometry.maxOffset }
        return geometry.offset(forTopRow: displayTop)
    }

    /// The view left the screen (another tab, the app switcher).
    public func didHide() {
        if outputCountWhenHidden == nil { outputCountWhenHidden = outputCount }
    }

    /// The view is back on screen. A visit that saw new output while away
    /// lands at the bottom and follows again, whatever it followed before
    /// (#494); without new output it keeps its place. Returns true when it
    /// moved to the bottom.
    @discardableResult
    public func didReturn() -> Bool {
        guard let mark = outputCountWhenHidden else { return false }
        outputCountWhenHidden = nil
        guard outputCount != mark else { return false }
        scrollToBottom()
        return true
    }

    public func scrollToBottom() {
        follow.didRequestBottom()
        terminal.scrollToBottom()
        selection.viewportTopRow = terminal.scrollbar().offset
        displayTop = maxTopRow
        clearWindowPin()
    }

    /// The dirty rows since the last capture; `full` sends every viewport
    /// row (a new renderer, or one that has not drawn this grid yet).
    public func captureFrame(full: Bool = false) throws -> FrameSnapshot {
        if full { imageFeed.reset() }
        var snapshot = try FrameSnapshot.capture(terminal, images: imageFeed)
        let cursor = snapshot.cursor
        blinker.setBlinking(cursor?.blinking == true && cursor?.visible == true, at: clock())
        snapshot.placement = FramePlacement(topRow: terminal.scrollbar().offset, inRowOffset: inRowOffset,
                                            scale: scale, windowShiftRows: windowShiftRows)
        if full {
            snapshot.dirty = .full
            // Map rows by the render state's own viewport rows, not the
            // enumeration index: the iterator may not start at viewport
            // row 0, and a shifted row would be dropped by the renderer
            // (SP-16 item 5).
            let rows = terminal.renderState.readRows()
            let viewportRows = terminal.renderState.viewportRows
            snapshot.dirtyRows = rows.enumerated().map { index, cells in
                DirtyRow(viewportRow: viewportRows.indices.contains(index) ? viewportRows[index] : index, cells: cells)
            }
        }
        if overscanRows > 0 {
            snapshot.rows = terminal.rows + overscanRows
            if snapshot.dirty == .full {
                let present = Set(snapshot.dirtyRows.map(\.viewportRow))
                for row in terminal.rows ..< snapshot.rows where !present.contains(row) {
                    snapshot.dirtyRows.append(DirtyRow(viewportRow: row, cells: blankRow(snapshot)))
                }
            }
        }
        return snapshot
    }

    public var overscanRows = 0 {
        didSet { try? terminal.renderState.setOverscan(above: 0, below: max(overscanRows, 0)) }
    }

    private func blankRow(_ snapshot: FrameSnapshot) -> [CellData] {
        var cell = CellData()
        cell.foreground = snapshot.defaultForeground
        cell.background = snapshot.defaultBackground
        return [CellData](repeating: cell, count: snapshot.cols)
    }

    public var scrollSource: ScrollSource = .plain

    public var scrollRoute: ScrollRoute {
        ScrollRouter.route(screen: terminal.isAltScreen ? .alternate : .primary,
                           mouseMode: MouseMode(tracking: terminal.mouseTracking,
                                                alternateScroll: terminal.mode(DecMode.alternateScroll)),
                           source: scrollSource)
    }

    public var reportsMouseClicks: Bool { terminal.mouseTracking != .none }

    private lazy var mouseReporter = try? MouseReporter()

    private func mouseBytes(_ button: MouseButton, _ action: MouseAction, at point: CGPoint) -> [UInt8] {
        let pixel = CGPoint(x: point.x * CGFloat(scale), y: point.y * CGFloat(scale))
        return (try? mouseReporter?.report(button, action: action, pixel: pixel, terminal: terminal,
                                           cellPixelWidth: cellPixelWidth, cellPixelHeight: cellPixelHeight)) ?? []
    }

    @discardableResult
    public func sendScrollEvents(_ events: Int, at point: CGPoint) -> Bool {
        guard events != 0 else { return false }
        var out: [UInt8] = []
        switch scrollRoute {
        case .scrollback:
            return false
        case .wheelReports:
            let report = mouseBytes(events < 0 ? .wheelUp : .wheelDown, .press, at: point)
            for _ in 0 ..< abs(events) { out += report }
        case .arrows:
            guard let key = try? { () throws -> [UInt8] in
                try keyInput.sync(from: terminal)
                return try keyInput.bytes(forKeyBar: events < 0 ? .up : .down)
            }() else { return false }
            for _ in 0 ..< abs(events) { out += key }
        }
        guard !out.isEmpty else { return false }
        onSend?(Data(out))
        return true
    }

    @discardableResult
    public func reportTap(at point: CGPoint) -> Bool {
        guard reportsMouseClicks else { return false }
        let out = mouseBytes(.left, .press, at: point) + mouseBytes(.left, .release, at: point)
        guard !out.isEmpty else { return false }
        onSend?(Data(out))
        return true
    }

    // MARK: Input

    public var latchedModifiers: KeyMods { keyInput.latched }

    /// Cursor-key steps from the spacebar trackpad (P2-1), sent as one
    /// `onSend` chunk through `deliver()` so it snaps to the bottom and
    /// resets the blink once. Read-only sessions are dropped by the bridge.
    /// Returns true when non-empty bytes were delivered.
    @discardableResult
    public func sendCursorSteps(horizontal: Int, vertical: Int) -> Bool {
        guard horizontal != 0 || vertical != 0 else { return false }
        guard let bytes = try? { () throws -> [UInt8] in
            try keyInput.sync(from: terminal)
            return try keyInput.cursorBytes(horizontal: horizontal, vertical: vertical)
        }() else { return false }
        guard !bytes.isEmpty else { return false }
        inputTrace.withSource(.trackpad) { deliver(bytes) }
        return true
    }

    private func send(_ events: [InputEvent]) -> Bool {
        guard !events.isEmpty else { return false }
        var out: [UInt8] = []
        do {
            try keyInput.sync(from: terminal)
            for event in events { out += try keyInput.bytes(for: event) }
        } catch {
            return false
        }
        deliver(out)
        return true
    }

    // MARK: DECSET 1004 focus events (#968)

    /// Minimum seconds between repeated Focus In reports (scroll / tap spam).
    public static let focusInCooldown: Double = 1.0
    private var focusReportedIn = false
    private var lastFocusInSentAt: Double?

    /// ESC [ I so a multi-client host (hc / tmux) makes this client the
    /// active one again. Sends nothing unless the app enabled DECSET 1004.
    /// Goes straight to `onSend`: it must not snap the viewport to the bottom
    /// or reset the cursor blink like typed input does.
    @discardableResult public func reportFocusIn(force: Bool = false) -> Bool {
        guard terminal.mode(DecMode.focusEvents) else {
            focusReportedIn = false
            return false
        }
        let now = clock()
        guard !focusReportedIn || force
            || now - (lastFocusInSentAt ?? -.infinity) >= Self.focusInCooldown else { return false }
        onSend?(Data([0x1B, 0x5B, 0x49]))
        focusReportedIn = true
        lastFocusInSentAt = now
        return true
    }

    /// ESC [ O, once per Focus In.
    @discardableResult public func reportFocusOut() -> Bool {
        guard terminal.mode(DecMode.focusEvents), focusReportedIn else {
            focusReportedIn = false
            return false
        }
        onSend?(Data([0x1B, 0x5B, 0x4F]))
        focusReportedIn = false
        return true
    }

    private func deliver(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        blinker.reset(at: clock())
        onCursorBlinkReset?()
        // Typing returns to the newest output, like every terminal.
        if !follow.isFollowing || !terminal.viewportAtBottom { scrollToBottom() }
        onSend?(Data(bytes))
    }

    /// Returns true when bytes were sent.
    @discardableResult public func insertText(_ text: String) -> Bool { send(composer.insertText(text)) }
    @discardableResult public func deleteBackward() -> Bool { send(composer.deleteBackward()) }
    @discardableResult public func unmarkText() -> Bool { send(composer.unmarkText()) }
    @discardableResult public func replace(_ range: NSRange, with text: String) -> Bool {
        send(composer.replace(range, with: text))
    }
    @discardableResult public func setMarkedText(_ text: String?, selectedRange: NSRange) -> Bool {
        send(composer.setMarkedText(text, selectedRange: selectedRange))
    }

    public func pressKeyBar(_ key: KeyBarKey) {
        guard let bytes = try? { () throws -> [UInt8] in
            try keyInput.sync(from: terminal)
            return try keyInput.bytes(forKeyBar: key)
        }() else { return }
        inputTrace.withSource(.keybar) { deliver(bytes) }
    }

    /// Returns false when the key should go on to the system (text keys,
    /// Command shortcuts, keys during composition).
    public func pressHardwareKey(_ key: HardwareKey) -> Bool {
        do {
            try keyInput.sync(from: terminal)
            guard let bytes = try keyInput.bytes(forHardwareKey: key, composing: composer.markedRange != nil)
            else { return false }
            inputTrace.withSource(.hwkey) { deliver(bytes) }
            return true
        } catch {
            return false
        }
    }

    public func paste(_ text: String) {
        guard !text.isEmpty, let bytes = try? keyInput.pasteBytes(text, terminal: terminal) else { return }
        deliver(bytes)
    }

    // MARK: Selection

    public var hasSelection: Bool { selection.range != nil }

    private var selectionStart: TrackedPosition?
    private var selectionEnd: TrackedPosition?

    private func refreshSelectionFromEngine() {
        if (selectionStart != nil && selectionStart?.position == nil)
            || (selectionEnd != nil && selectionEnd?.position == nil) {
            clearSelection()
            return
        }
        selection.range = terminal.selection
        if selection.range == nil { clearSelection() }
    }

    public func setSelection(_ range: SelectionRange?) {
        selection.range = range
        syncSelection()
    }

    @discardableResult
    public func selectWord(at point: CGPoint) -> Bool {
        selection.viewportTopRow = terminal.scrollbar().offset
        let found = selection.selectWord(at: point) { [terminal] cell in
            SelectionTapGestures.wordRange(in: terminal, at: cell)
        }
        syncSelection()
        return found
    }

    @discardableResult
    public func dragHandle(_ handle: SelectionHandle, to point: CGPoint) -> SelectionHandle {
        let held = selection.drag(handle, to: point)
        syncSelection()
        return held
    }

    public func selectAll() {
        selection.range = terminal.selectAllRange()
        syncSelection()
    }

    public func clearSelection() {
        selection.range = nil
        syncSelection()
    }

    public func copySelection() -> String? {
        guard selection.range != nil else { return nil }
        return try? terminal.selectedText()
    }

    /// What Copy puts on the pasteboard (#757): an agent answer the agent
    /// hard-wrapped comes back as its paragraphs, without the quote gutter
    /// or indent; anything else is `copySelection()` unchanged.
    ///
    /// Reads libghostty's live selection, which follows resize and reflow
    /// (the controller's range can be stale), and never loses a copy: any
    /// reflow error or empty result falls back to `copySelection()`.
    public func copySelectionForPasteboard() -> String? {
        guard selection.range != nil else { return nil }
        if let range = terminal.selection,
           let text = try? AgentCopyReflow.text(in: terminal, range: range), !text.isEmpty {
            return text
        }
        return copySelection()
    }

    private func syncSelection() {
        try? terminal.setSelection(selection.range)
        selectionStart?.close()
        selectionEnd?.close()
        selectionStart = selection.range.flatMap { try? terminal.track(col: $0.start.col, row: $0.start.row) }
        selectionEnd = selection.range.flatMap { try? terminal.track(col: $0.end.col, row: $0.end.row) }
        follow.selectionPaused = hasSelection
    }

    // MARK: Text-input geometry

    /// The cursor cell in grid points, for the IME's candidate window and
    /// the marked-text overlay. Zero-size at the origin when the cursor is
    /// scrolled out of view.
    public func caretRect() -> CGRect {
        let cell = cellSize
        let row = terminal.cursorScreenRow - terminal.scrollbar().offset
        let shift = windowShiftRows
        guard row >= shift, row < shift + shownRows, row >= 0, row < terminal.rows else {
            return CGRect(origin: .zero, size: .zero)
        }
        return CGRect(x: Double(terminal.cursorX) * Double(cell.width), y: Double(row) * Double(cell.height),
                      width: Double(cell.width), height: Double(cell.height))
    }
}
