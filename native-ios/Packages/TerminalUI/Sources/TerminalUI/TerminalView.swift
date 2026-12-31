#if os(iOS)
import Metal
import QuartzCore
import ShinDesign
import ShinKit
import ShinL10n
import ShinModels
import TerminalCore
import TerminalRenderer
import UIKit

/// The UIKit terminal view (SP-04).
///
/// - A fixed Metal layer draws the visible rows; an invisible `UIScrollView`
///   on top drives scrollback, so momentum, bounce, the indicator,
///   interactive keyboard dismissal and the status-bar tap are the system's
///   (research §1.2). Its offset maps to the terminal's top row plus an
///   in-row offset (the Metal layer moves by that fraction).
/// - Follow output is `FollowTracker` (M102).
/// - Text input is this view's own `UITextInput` over `InputComposer`
///   (marked text, dictation, M66 deletes); hardware keys go through
///   `pressesBegan` to libghostty's encoder; the key bar is the
///   `inputAccessoryView`.
/// - Selection uses self-drawn handles plus the system edit menu (see
///   STATE-SP-04 for why not `UITextInteraction`). A finger touch-down
///   changes nothing; the keyboard comes up on a confirmed tap (M65, M101).
///
/// Main thread only.
public final class TerminalView: UIView {
    public let controller: TerminalController
    public private(set) var renderer: TerminalRenderer

    public var onSend: ((Data) -> Void)? {
        get { storedOnSend }
        set {
            storedOnSend = newValue
            // NR-20: outgoing bytes are the keystroke funnel (text
            // input, hardware keys, key bar); their time stamps the
            // announcer's echo window.
            controller.onSend = { [weak self] data in
                self?.outputAnnouncer.noteKeystroke(at: Date())
                self?.updateCursorBlink()
                newValue?(data)
            }
        }
    }
    var storedOnSend: ((Data) -> Void)?
    /// NR-20: row-element cache and new-output announcer.
    lazy var rowAccessibilityCache = TerminalRowAccessibilityCache(terminal: terminal) { [weak self] in
        self?.outputAnnouncer.isVoiceOverRunning() ?? false
    }
    /// NR-20 round 2: the selection range the accessibility value was
    /// last computed for; recomputed only when it changes. The provider
    /// defaults to the terminal's selected text (tests substitute a
    /// counter).
    var lastSelectionValueRange: SelectionRange?
    var selectedTextProvider: (() -> String)?
    let outputAnnouncer = TerminalOutputAnnouncer(isVoiceOverRunning: { UIAccessibility.isVoiceOverRunning })
    var rowAccessibilityElements: [UIAccessibilityElement] = []
    public var onResize: ((Int, Int) -> Void)? {
        get { controller.onResize }
        set { controller.onResize = newValue }
    }
    public var onTitleChange: ((String) -> Void)? {
        didSet { terminal.onTitleChanged = onTitleChange }
    }
    public var onBell: (() -> Void)? {
        didSet { terminal.onBell = onBell }
    }
    public var onDidFeedOutput: ((Data) -> Void)?

    public var configuration: TerminalViewConfiguration {
        didSet { applyConfiguration() }
    }

    public var terminal: Terminal { controller.terminal }
    public var isFollowingOutput: Bool { controller.follow.isFollowing }

    // Text input state read by the UITextInput extension.
    /// Runs when the view takes or gives up text input (first responder): true means the keyboard is asked for.
    public var onInputFocusChange: ((Bool) -> Void)?

    weak var textInputDelegate: UITextInputDelegate?
    lazy var textTokenizer = UITextInputStringTokenizer(textInput: self)
    /// The spacebar-trackpad (floating cursor) gesture state (P2-1).
    var trackpad = CursorTrackpadState()

    let scrollView = UIScrollView()
    let metalView = MetalHostView()
    /// Link underlines over the grid (NR-49a).
    let linkUnderlines = LinkUnderlineView()
    /// Pasteboard, opener, presentation, paste confirmation, marked text.
    public var services = TerminalViewServices.system
    /// The app theme for the pages this view presents (Clean Up & Copy); nil follows the system appearance.
    public var chromeTheme: ShinTheme?
    let wiring = TerminalWiringState()
    let startHandle = SelectionHandleView(handle: .start)
    let endHandle = SelectionHandleView(handle: .end)
    let readyMarker = UIView()
    var renderLoop: RenderLoop?
    /// The colours this view draws with, read on the main thread (the renderer's copy changes on its queue, #721).
    public internal(set) lazy var theme: TerminalTheme = renderer.theme
    /// The view's one display clock: scroll step, capture, render (NR-16c).
    let frameClock = FrameClock(source: DisplayLinkTickSource(), budgeted: true)
    let frameTrace = FrameTrace.standard
    var captureSequence = 0
    lazy var keyBar = KeyBarView(keys: configuration.keyBarKeys) { [weak self] key in
        self?.outputAnnouncer.noteKeystroke(at: Date())
        self?.keyBarPressed(key)
    }
    var editMenu: UIEditMenuInteraction?
    /// Where the edit menu was last asked to open: its anchor when there is no selection.
    var lastEditMenuSourcePoint: CGPoint?
    var pendingTargetOffset: CGFloat = 0
    var inRowOffset: CGFloat = 0
    /// Placement of the drawable last handed to the screen.
    var presentedPlacement: FramePlacement?
    var frameScheduled = false
    /// Output arrived while the user scrolls; laid out at the next frame.
    var outputLayoutPending = false
    /// Rows the scrollback trimmed above the viewport since the last layout.
    var renumberedRows = 0
    var needsFullFrame = true
    var readyShown = false
    var readyPolling = false
    var handledPresses = Set<UIPress>()
    let longPress = TerminalSelectionPressRecognizer(target: nil, action: nil)
    weak var interactivePopRecognizer: UIGestureRecognizer?
    public var extraEditMenuBuilder: ((SelectionMenuContext) -> [UIMenuElement])?
    var loupeSession: UITextLoupeSession?
    var heldSelectionPoint: CGPoint?
    var pressAnchor: SelectionRange?
    var pressAnchorStart: TrackedPosition?
    var pressAnchorEnd: TrackedPosition?
    var previousSelectionStart: TrackedPosition?
    var previousSelectionEnd: TrackedPosition?
    var previousSelectionRectangle = false
    var selectionEdgeTime: Double?
    var heldHandle: SelectionHandle?
    var handleGrabOffset = CGPoint.zero
    var handleRowNudge: CGFloat = 0
    /// Re-entrant `scrollViewDidScroll` suppression. Geometry the view sets
    /// itself (layout, content size, its own offsets) must not be read back
    /// as a user scroll (TF-234).
    var scrollCallbackSuppressionDepth = 0
    /// A status-bar / scroll-to-top tap has asked the scroll view to go to
    /// the top; UIKit moves the offset with no drag, so reads as user-driven
    /// until the scroll lands (`scrollViewDidScrollToTop`). Cleared by a drag
    /// or an explicit scroll-to-bottom (TF-236).
    var scrollingToTop = false
    /// #898: the user scrolled to the top of the local scrollback (not following the bottom). Fires once per
    /// drag (or fling); never for layout, replay or programmatic offsets.
    public var onReachedHistoryTop: (() -> Void)?
    var historyTopFired = false
    /// While a synchronized-output (DECSET 2026) frame or a post-resize clear
    /// replay is in flight, layout and frames wait for the settled bottom
    /// frame instead of presenting every TCP chunk (TF-234).
    var renderHoldActive = false
    var renderHoldAction: FollowAction = .none
    var renderHoldWatchdog: (() -> Void)?
    /// The replay-drain state machine (TF-239 §4.4, P3-1).
    var replayDrain = ReplayDrainPolicy()
    var replayDrainAction: FollowAction = .none
    var replayDrainQuiet: (() -> Void)?
    var replayDrainMaxHold: (() -> Void)?
    var replayDrainIndicator: (() -> Void)?
    /// The last time a non-nil drain status was emitted (throttles pill updates).
    var lastReplayDrainStatusEmitAt = -Double.infinity
    /// Drain status callbacks are throttled to one per this interval.
    var replayDrainStatusEmitInterval: TimeInterval = 0.100
    /// Draining progress (and `nil` on release); `TerminalScreen` draws the pill.
    public var onReplayDrainStatusChanged: ((ReplayDrainStatus?) -> Void)?
    /// Test seam: counts `layOutOutput` calls (P3-1).
    var layOutOutputCount = 0
    /// Test seam: counts overlay refreshes (each schedules a link scan; P3-1).
    var overlayUpdateCount = 0
    /// Test seam: schedules a delayed flush and returns its cancel token.
    var renderHoldScheduler: (TimeInterval, @escaping () -> Void) -> () -> Void = { interval, work in
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: item)
        return { item.cancel() }
    }
    /// Test seam for the drain clock and the flush deadlines.
    var renderHoldClock: () -> Double = { CACurrentMediaTime() }
    static let renderHoldWatchdogInterval: TimeInterval = 0.600
    /// Insets applied at the last layout (SP-16 item 4); grid-space
    /// points convert through these.
    var currentInsets: TerminalContentInsets = .zero
    var lastLayoutSize: CGSize = .zero
    let touchScroller = TouchScroller(lineHeight: 17)
    let scrollPan = UIPanGestureRecognizer()
    let scrollTouch = UILongPressGestureRecognizer()
    var scrollPoint: CGPoint = .zero
    var scrollRoute: ScrollRoute = .scrollback
    var appliedAppearance: TerminalAppearance
    /// NR-22: one-shot timer for the next blink phase change.
    var cursorBlinkTimer: Timer?
    var scheduledBlinkFlip: Double?
    /// Tests stand in for a window (Catalyst hosts have none).
    var onScreenOverride: Bool?
    var reduceMotionOverride: Bool?
    /// Test seam: force the modal-cover freeze (TF-239 §1.4.6).
    var frozenOverride: Bool?
    /// True once the view has been in a window. A later `window == nil` then
    /// means it was pushed off-screen (Settings, Switcher), not that it never
    /// attached (headless host tests).
    var hasBeenInWindow = false
    /// #979 PW-B: the presence last applied by `reevaluatePresence` (nil before the first evaluation).
    var appliedPresence: TerminalPresence?
    /// The cover read by the last evaluation.
    var evaluatedCover: TerminalCoverKind = .none
    /// Whether the last applied presence counted as on screen (for re-entry at the bottom).
    var lastOnScreen = false
    /// Test seam: the cover, instead of the view-controller chain and the window.
    var coverProvider: (() -> TerminalCoverKind)?
    public var overlayCover: TerminalCoverKind = .none {
        didSet { if overlayCover != oldValue { reevaluatePresence() } }
    }
    /// Test seam: the object window notifications must come from (Catalyst host tests cannot create a window).
    var windowIdentityOverride: AnyObject?
    /// The scene phase from app and scene notifications.
    var appPhase: TerminalAppPhase = .active
    /// Overlays and a capture held while nothing is drawn; run once frames are drawn again.
    var overlaysDeferred = false
    var captureDeferred = false
    /// Test seam: layout passes that did work (an unchanged layout does nothing).
    var layoutPassCount = 0
    var layoutRequestCount = 0
    var lastLayoutKey: TerminalLayoutKey?
    /// Bumped by changes that need a layout with unchanged geometry (a new renderer).
    var layoutGeneration = 0
    /// User-driven scroll speed in points per second (frame demand).
    var scrollSpeed: Double = 0
    var lastScrollSample: (offset: CGFloat, time: Double)?
    var powerObservation: (@Sendable () -> Void)?
    /// Link scans: a test seam that schedules the scan and returns its cancel token.
    var linkScanScheduler: (TimeInterval, @escaping () -> Void) -> () -> Void = { interval, work in
        let timer = Timer(timeInterval: interval, repeats: false) { _ in work() }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }
    var linkScanCancel: (() -> Void)?
    /// When the scan waiting now was first asked for, and the last two output chunks (P2-3b).
    var linkScanPendingSince: Double?
    var lastOutputAt = -Double.infinity
    var outputBeforeLastAt = -Double.infinity
    /// Set while output is being laid out, so its link scan can be debounced.
    var linkScanFromOutput = false

    /// Power state for the frame budget and the cursor blink (#979 PW-B). The app injects
    /// `ProcessInfoPowerStateSource`; the default never changes.
    public var powerStateSource: any PowerStateSource = StaticPowerStateSource.nominal {
        didSet { observePowerState() }
    }

    /// Settings ▸ Terminal ▸ Frame rate on this view's display link (#802).
    public var frameRateSetting: TerminalFrameRateSetting {
        get { frameClock.frameRateSetting }
        set { frameClock.frameRateSetting = newValue }
    }
    /// P1-3: the view height with no keyboard or Composer on screen, so the
    /// first layout and rotation with the keyboard up latch the full rows at
    /// once (TF-239 §1.4.7). Points; nil until `TerminalScreen` sets it.
    public var unobstructedHeightHint: CGFloat?
    /// Between didEnterBackground and willEnterForeground (RD-1).
    var appInBackground: Bool { appPhase == .background }
    var fontSetBuilder = TerminalView.defaultFontSetBuilder
    /// Font sets built ahead by `prepareAppearances` (#512), by family and pixel size.
    var preparedFontSets: [String: FontSet] = [:]
    let fontPreparation = DispatchGroup()

    /// Device pixels per point; fixed when set (host tests render a 3x
    /// phone on a 2x Mac), else the window's screen.
    let fixedScale: CGFloat?
    var deviceScale: CGFloat { fixedScale ?? window?.screen.scale ?? UIScreen.main.scale }

    public init(terminal: Terminal, renderer: TerminalRenderer,
                configuration: TerminalViewConfiguration = TerminalViewConfiguration(),
                scale fixedScale: CGFloat? = nil) throws {
        self.fixedScale = fixedScale
        let scale = fixedScale ?? UIScreen.main.scale
        controller = try TerminalController(
            terminal: terminal, cellPixelWidth: renderer.fonts.metrics.cellWidth,
            cellPixelHeight: renderer.fonts.metrics.cellHeight, scale: Double(scale))
        self.renderer = renderer
        renderer.imageFeed = controller.imageFeed
        self.configuration = configuration
        appliedAppearance = configuration.appearance
        super.init(frame: .zero)
        try? renderer.theme.apply(to: terminal)
        terminal.write(Array(TerminalAppearance.cursorSequence(configuration.appearance).utf8))
        setUp()
        applyConfiguration()
        startRendering()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        loupeSession?.invalidate()
        cursorBlinkTimer?.invalidate()
        frameClock.invalidate()
        powerObservation?()
        linkScanCancel?()
        replayDrainQuiet?()
        replayDrainMaxHold?()
        replayDrainIndicator?()
        NotificationCenter.default.removeObserver(self)
    }

    /// NR-20 round 2: VoiceOver turning on builds the row elements
    /// lazily — a full capture refreshes them on the next frame.
    @objc func voiceOverStatusDidChange() {
        if UIAccessibility.isVoiceOverRunning { scheduleFrame(full: true) }
    }

    // MARK: Public API

    /// Remote output. Main thread.
    ///
    /// While a finger or its fling moves the view, a chunk only reaches the
    /// terminal; its content size, viewport anchoring and overlays are laid
    /// out once at the next frame, however many chunks arrive (NR-HITCH).
    public func feed(_ data: Data) {
        let hadSelection = controller.hasSelection
        let wasAltScreen = terminal.isAltScreen
        let totalBefore = terminal.totalRows
        let rowBefore = terminal.scrollbar().offset
        let action = controller.feed(data)
        outputBeforeLastAt = lastOutputAt
        lastOutputAt = renderHoldClock()
        if terminal.isAltScreen != wasAltScreen { altScreenDidFlip() }
        if terminal.isAltScreen != wasAltScreen || (hadSelection && !controller.hasSelection) {
            cancelCanvasSelectionDrag()
            editMenu?.dismissMenu()
        }
        if !terminal.viewportAtBottom { renumberedRows += rowBefore - terminal.scrollbar().offset }
        touchScroller.outputArrived()
        onDidFeedOutput?(data)

        // A genuine bulk replay drains: feed libghostty only and keep the last
        // Metal frame frozen until the stream settles (TF-239 §4.4, P3-1).
        let wasDraining = replayDrain.isDraining
        switch replayDrain.noteChunk(data, at: renderHoldClock(),
                                     totalRows: terminal.totalRows, totalBefore: totalBefore,
                                     isSynchronizedOutput: terminal.synchronizedOutput) {
        case .draining:
            if wasDraining {
                replayDrainAction = mergeRenderHoldActions(replayDrainAction, action)
                rearmReplayDrainQuiet()
                emitReplayDrainStatusIfVisible()
            } else {
                beginReplayDrain(action)
            }
            return
        case .release:
            // `?2026l` closed the block that held the clear: keep the closing
            // chunk's action (it is lost when the user reads history), then
            // present once.
            replayDrainAction = mergeRenderHoldActions(replayDrainAction, action)
            releaseReplayDrain()
            return
        case .none:
            break
        }
        if wasDraining { releaseReplayDrain(); return }

        if renderHoldActive { renderHoldAction = mergeRenderHoldActions(renderHoldAction, action) }
        if terminal.synchronizedOutput {
            // DECSET 2026: the remote is mid-frame; hold layout until `?2026l`
            // or the watchdog, so only the settled frame is presented. A small
            // block keeps this fast path; a >256 KiB one becomes a drain.
            beginRenderHold(action)
            return
        }
        if renderHoldActive {
            // The synchronized block closed in this chunk: present once.
            releaseRenderHold()
            return
        }
        deliverOutput(action)
    }

    /// `1049h`/`1049l`: fit the visible rows for the alt screen (or restore the
    /// latched grid) and report at once, with no 300 ms height-only wait
    /// (TF-239 §1.4.6). The redraw that follows starts with a clear, so the
    /// post-resize hold presents only its settled frame.
    private func altScreenDidFlip() {
        setNeedsLayout()
        layoutIfNeeded()
        controller.flushPendingResizeReport()
    }

    private func mergeRenderHoldActions(_ a: FollowAction, _ b: FollowAction) -> FollowAction {
        if a == .snapToBottom || b == .snapToBottom { return .snapToBottom }
        if a == .afterSettling || b == .afterSettling { return .afterSettling }
        return .none
    }

    /// The small-block `DECSET 2026` hold: the remote is mid-frame, so hold
    /// layout until `?2026l` or the 600 ms watchdog. A block past the bulk
    /// threshold is a replay and goes through the drain instead.
    private func beginRenderHold(_ action: FollowAction) {
        guard !renderHoldActive else { return }
        renderHoldActive = true
        renderHoldAction = action
        renderHoldWatchdog = renderHoldScheduler(TerminalView.renderHoldWatchdogInterval) { [weak self] in
            self?.releaseRenderHold()
        }
    }

    private func releaseRenderHold() {
        guard renderHoldActive else { return }
        renderHoldWatchdog?(); renderHoldWatchdog = nil
        renderHoldActive = false
        let action = renderHoldAction
        renderHoldAction = .none
        deliverOutput(action)
    }

    // MARK: Replay drain (TF-239 §4.4, P3-1)

    /// The bridge attached / re-attached a session: the remote may now replay a
    /// long transcript, so a clear within the attach window starts a drain.
    public func noteAttached() {
        replayDrain.lastAttachAt = renderHoldClock()
    }

    private func beginReplayDrain(_ action: FollowAction) {
        var merged = action
        if renderHoldActive {
            // A small sync block grew past the bulk threshold: take over its
            // held action and cancel its watchdog without presenting.
            merged = mergeRenderHoldActions(merged, renderHoldAction)
            renderHoldWatchdog?(); renderHoldWatchdog = nil
            renderHoldActive = false
            renderHoldAction = .none
        }
        replayDrainAction = merged
        lastReplayDrainStatusEmitAt = -Double.infinity
        rearmReplayDrainQuiet()
        replayDrainMaxHold?()
        replayDrainMaxHold = renderHoldScheduler(replayDrain.config.maxHoldInterval) { [weak self] in
            self?.releaseReplayDrain()
        }
        replayDrainIndicator?()
        replayDrainIndicator = renderHoldScheduler(replayDrain.config.indicatorDelay) { [weak self] in
            guard let self, self.replayDrain.isDraining,
                  let status = self.replayDrain.status(at: self.renderHoldClock()) else { return }
            self.lastReplayDrainStatusEmitAt = self.renderHoldClock()
            self.onReplayDrainStatusChanged?(status)
        }
    }

    /// Re-arms the quiet watchdog for the current `Q` after every byte.
    private func rearmReplayDrainQuiet() {
        replayDrainQuiet?()
        replayDrainQuiet = renderHoldScheduler(replayDrain.quietThreshold) { [weak self] in
            self?.pollReplayDrainQuiet()
        }
    }

    private func pollReplayDrainQuiet() {
        guard replayDrain.isDraining else { return }
        let elapsed = renderHoldClock() - replayDrain.lastByteAt
        if elapsed >= replayDrain.quietThreshold {
            releaseReplayDrain()
            return
        }
        // The timer fired a hair early; wait out the remainder.
        replayDrainQuiet = renderHoldScheduler(max(0.002, replayDrain.quietThreshold - elapsed)) { [weak self] in
            self?.pollReplayDrainQuiet()
        }
    }

    private func emitReplayDrainStatusIfVisible() {
        let now = renderHoldClock()
        guard let status = replayDrain.status(at: now), status.showsIndicator else { return }
        // A 10 MiB burst must not fire one UILabel update per 32 KiB chunk.
        guard now - lastReplayDrainStatusEmitAt >= replayDrainStatusEmitInterval else { return }
        lastReplayDrainStatusEmitAt = now
        onReplayDrainStatusChanged?(status)
    }

    /// The drain ended: lay the merged output out once and present one frame.
    func releaseReplayDrain() {
        guard replayDrain.isDraining else { return }
        replayDrainQuiet?(); replayDrainQuiet = nil
        replayDrainMaxHold?(); replayDrainMaxHold = nil
        replayDrainIndicator?(); replayDrainIndicator = nil
        let action = mergeRenderHoldActions(replayDrainAction,
                                            controller.follow.isFollowing ? .snapToBottom : .none)
        replayDrainAction = .none
        replayDrain.release()
        onReplayDrainStatusChanged?(nil)
        lastReplayDrainStatusEmitAt = -Double.infinity
        layOutOutput(action)
        scheduleFrame(full: true)
    }

    /// A user grabbed the view: end the drain at once, and do not re-enter while
    /// the replay keeps arriving, so scrolling stays responsive.
    func endReplayDrainForUserDrag() {
        guard replayDrain.isDraining else { return }
        replayDrain.suppressReentry()
        releaseReplayDrain()
    }

    /// Laid output: immediately, or deferred to the next frame while a finger
    /// or its fling moves the view (NR-HITCH).
    private func deliverOutput(_ action: FollowAction) {
        if controller.follow.isUserScrolling && action != .snapToBottom {
            outputLayoutPending = true
            scheduleFrame()
            return
        }
        layOutOutput(action)
    }

    func layOutOutput(_ requestedAction: FollowAction) {
        let action = controller.hasSelection ? .none : requestedAction
        layOutOutputCount += 1
        updateScrollRoute()
        let renumbered = renumberedRows
        renumberedRows = 0
        let anchors = action == .none && controller.follow.isUserScrolling && renumbered > 0
        if anchors { moveOffset(byRows: -renumbered) }
        let targetMax = CGFloat(controller.scrollGeometry.maxOffset)
        if action == .snapToBottom, targetMax + bounds.height < scrollView.contentSize.height {
            // #494: `ESC[3J` shrank the scrollback, so the content size is
            // about to shrink under the offset. Move the offset down to the
            // new end *before* shrinking, or UIKit clamps a stale offset and
            // drags libghostty into history.
            withScrollCallbacksSuppressed {
                scrollView.contentOffset = CGPoint(x: 0, y: targetMax)
            }
        }
        updateContentSize()
        switch action {
        case .snapToBottom:
            setOffset(targetMax)
            // Heal a terminal that drifted (or a stale in-row offset) even
            // when the scroll offset already matched the new end (#494).
            applyScroll()
        case .afterSettling:
            break
        case .none:
            if anchors {
                applyScroll()
            } else if !scrollView.isDragging && !scrollView.isDecelerating && !controller.follow.isFollowing {
                // Scrollback trimming can renumber rows; keep the same rows in view.
                setOffset(CGFloat(controller.contentOffsetForCurrentViewport()) + inRowOffset)
            }
        }
        linkScanFromOutput = true
        updateOverlays()
        linkScanFromOutput = false
        scheduleFrame()
    }

    /// Output laid out at the start of a frame, before its capture.
    func layOutPendingOutput() {
        guard outputLayoutPending else { return }
        outputLayoutPending = false
        layOutOutput(.none)
    }

    public func scrollToBottom(animated: Bool) {
        scrollingToTop = false
        controller.scrollToBottom()
        updateContentSize()
        setOffset(CGFloat(controller.scrollGeometry.maxOffset), animated: animated)
        // Heal a drifted terminal/stale in-row offset even when the scroll
        // offset already matched the end (the `setOffset` guard short-circuits
        // and never called `applyScroll`) — #494.
        inRowOffset = 0
        updateOverlays()
        scheduleFrame(full: true)
    }

    /// Raises the keyboard.
    public func focusInput() {
        _ = becomeFirstResponder()
    }

    /// New font size or theme: the app builds a new renderer.
    public func setRenderer(_ newRenderer: TerminalRenderer) {
        renderer.imageFeed = nil
        renderer = newRenderer
        newRenderer.imageFeed = controller.imageFeed
        controller.imageFeed.reset()
        controller.setCellPixelSize(width: newRenderer.fonts.metrics.cellWidth,
                                    height: newRenderer.fonts.metrics.cellHeight,
                                    scale: Double(deviceScale))
        try? newRenderer.theme.apply(to: terminal)
        startRendering()
        layoutGeneration += 1
        // The new renderer has no marked text yet.
        wiring.lastMarked = .none
        updateMarkedText()
        setNeedsLayout()
    }

    /// Test seam: explicit layout requests (#979 PW-B: none may come from a timer).
    public override func setNeedsLayout() {
        layoutRequestCount += 1
        super.setNeedsLayout()
    }

    // MARK: Setup

    public override var isHidden: Bool {
        didSet { if isHidden != oldValue { screenPresenceDidChange() } }
    }

    /// A modal cover, a hidden view, or a view pushed off-screen freezes the
    /// grid (TF-239 §1.4.6). A headless view that was never in a window is
    /// not frozen: `window == nil` only means off-screen once it has been
    /// shown, and Catalyst host tests lay a bare view out with no window.
    /// #979 PW-B: one predicate, `TerminalPresence`, read on events only.
    public var isFrozen: Bool {
        if let frozenOverride { return frozenOverride }
        return evaluatePresence().gridFrozen
    }

    /// The owning controller through the responder chain (the cover can be
    /// presented by any ancestor).
    var owningViewController: UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }

    private func setUp() {
        // Later grid changes coalesce on a 60 ms trailing edge (TF-234); the
        // first layout is still reported synchronously (SP-15).
        controller.resizeCoalesceInterval = 0.060
        controller.resizeScheduler = TerminalController.trailingResizeScheduler
        // The 300-600 ms SSH transcript replay after a real SIGWINCH starts
        // *after* the remote is told; arm the post-resize window when the
        // report actually fires, not 300 ms early in `layoutSubviews`.
        controller.onDidReportResize = { [weak self] _, _ in
            guard let self else { return }
            self.replayDrain.lastResizeReportAt = self.renderHoldClock()
        }
        observeAppActivity()
        observePresenceTriggers()
        observePowerState()
        NotificationCenter.default.addObserver(
            self, selector: #selector(voiceOverStatusDidChange),
            name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        backgroundColor = UIColor(argb: renderer.theme.background)
        clipsToBounds = true
        // A container (not an element itself), so the ready marker and the
        // handles inside stay visible to XCUITest and VoiceOver.
        isAccessibilityElement = false

        addSubview(metalView)
        metalView.isUserInteractionEnabled = false
        metalView.metalLayer.isOpaque = true

        scrollView.backgroundColor = .clear
        scrollView.delegate = self
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        scrollView.scrollsToTop = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.indicatorStyle = .white
        scrollView.isAccessibilityElement = true
        scrollView.accessibilityLabel = L10n.TerminalKit.terminal
        scrollView.accessibilityTraits = [.allowsDirectInteraction]
        addSubview(scrollView)

        addSubview(linkUnderlines)

        for handle in [startHandle, endHandle] {
            handle.isHidden = true
            handle.tintColor = UIColor(argb: renderer.theme.cursor)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.delegate = self
            handle.addGestureRecognizer(pan)
            addSubview(handle)
        }

        // Only confirmed gestures act: nothing on touch-down (M65, M101).
        // A tap opens a link or follows the touch policy; double and
        // triple taps select a word and a line (NR-49a).
        let tap = UITapGestureRecognizer(target: self, action: #selector(singleTapped(_:)))
        scrollView.addGestureRecognizer(tap)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        let tripleTap = UITapGestureRecognizer(target: self, action: #selector(tripleTapped(_:)))
        tripleTap.numberOfTapsRequired = 3
        scrollView.addGestureRecognizer(tripleTap)
        longPress.addTarget(self, action: #selector(longPressedWithLinks(_:)))
        longPress.delegate = self
        scrollView.addGestureRecognizer(longPress)
        tap.require(toFail: longPress)
        tap.require(toFail: doubleTap)
        doubleTap.require(toFail: tripleTap)

        setUpTouchScrolling()
        frameClock.capture = { [weak self] tick in self?.captureScheduledFrame(tick) }

        let menu = UIEditMenuInteraction(delegate: self)
        addInteraction(menu)
        editMenu = menu

        readyMarker.isAccessibilityElement = true
        readyMarker.accessibilityLabel = L10n.TerminalKit.terminalReady
        readyMarker.isUserInteractionEnabled = false
        readyMarker.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    private func applyConfiguration() {
        controller.forwardsQueryReplies = configuration.forwardsQueryReplies
        controller.occlusionPolicy = configuration.occlusionPolicy
        controller.scrollSource = configuration.scrollSource
        touchScroller.coalescesUntilOutput = configuration.coalescesWheelUntilOutput
        updateScrollRoute()
        accessibilityIdentifier = configuration.accessibilityIdentifier
        readyMarker.accessibilityIdentifier = configuration.readyIdentifier
        keyBar.setKeys(configuration.keyBarKeys)
        controller.blinker.setBlinkAllowed(configuration.appearance.cursorBlink, at: controller.clock())
        updateCursorBlink()
        if isFirstResponder { reloadInputViews() }
        if configuration.appearance != appliedAppearance { scheduleFrame(full: true) }
    }

    private func startRendering() {
        metalView.metalLayer.device = renderer.device
        let target = MetalLayerTarget(device: renderer.device, layer: metalView.metalLayer)
        renderLoop = RenderLoop(renderer: renderer, target: target, driver: frameClock.makeRenderDriver(),
                                presenter: makePresenter())
        updateCursorBlink()
        // A new renderer has no rows yet: redraw everything.
        scheduleFrame(full: true)
    }


    // MARK: Rendering

    /// Coalesces to one capture per display refresh: the frame clock
    /// captures on its next tick, after the scroll step (NR-16c).
    func scheduleFrame(full: Bool = false) {
        if full { needsFullFrame = true }
        frameScheduled = true
        // #979 PW-B: nothing is captured while nothing is drawn; the frame runs once the cover ends.
        guard appliedPresence?.renderEnabled ?? true else {
            captureDeferred = true
            return
        }
        frameClock.requestCapture(frameDemand())
    }

    func makePresenter() -> FramePresenter {
        DrawablePresenter(trace: frameTrace) { [weak self] placement, _ in
            DispatchQueue.main.async { self?.presentedPlacement = placement }
        }
    }

    func captureScheduledFrame(_ tick: FrameTick) {
        // Replay drain: keep the last rendered Metal drawable frozen. Leave
        // `frameScheduled`/`needsFullFrame` set, so the release repaints all.
        if replayDrain.isDraining { return }
        guard appliedPresence?.renderEnabled ?? true else {
            if frameScheduled { captureDeferred = true }
            return
        }
        applyPendingAppearance()
        layOutPendingOutput()
        guard frameScheduled else { return }
        frameScheduled = false
        let full = needsFullFrame
        needsFullFrame = false
        guard let loop = renderLoop, var snapshot = try? controller.captureFrame(full: full) else { return }
        captureSequence += 1
        snapshot.stamp = FrameStamp(
            sequence: captureSequence, linkTime: tick.timestamp, targetTime: tick.targetTimestamp,
            scrollOffset: Double(scrollView.contentOffset.y),
            layerOriginY: Double(metalView.frame.minY) - currentInsets.top,
            windowShiftRows: controller.windowShiftRows)
        loop.submit(snapshot)
        updateCursorBlink()
        if let topRow = snapshot.placement?.topRow {
            let dirtyBufferRows = Set(snapshot.dirtyRows.map { topRow + $0.viewportRow })
            refreshRowAccessibility(dirtyBufferRows: dirtyBufferRows)
        }
        markReadyWhenPresented(loop)
    }
}

// MARK: - Helpers

/// A view whose layer is the Metal drawable.
final class MetalHostView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
}

extension UIColor {
    convenience init(argb: UInt32) {
        self.init(red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
                  blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
    }
}
#endif
